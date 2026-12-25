#define NOMINMAX
#include <windows.h>
#include <initguid.h>
#include <mmdeviceapi.h>
#include <mfapi.h>
#include <mfidl.h>
#include <mfreadwrite.h>
#include <propsys.h>
#include <xaudio2.h>
#include <wrl/client.h>
#include <algorithm>
#include <atomic>
#include <cstdint>
#include <cstring>
#include <deque>
#include <functional>
#include <map>
#include <memory>
#include <mutex>
#include <string>
#include <thread>
#include <vector>

#include "../../common/nb_samples.h"
#include "../../common/nb_services.h"
#include "../../common/nb_stream.h"
namespace {
using Microsoft::WRL::ComPtr;
enum State { Cold, Warming, Ready, Resting, NoDevice };

struct Events {
  HANDLE wake = CreateEventW(nullptr, FALSE, FALSE, nullptr);
  std::atomic<bool> reset{false}, online{false};
  // The system has another default output, or the choice may give another one.
  std::atomic<bool> system{false}, outputs{false};
  // A failed open can itself trigger a critical error. Wait for an endpoint
  // notification instead of feeding the worker another failing open.
  void fault() { if (online.load()) changed(); }
  ~Events() { if (wake) CloseHandle(wake); }
  void changed() { reset = true; SetEvent(wake); }
};

// The output of the app. It stays until the process ends, for late callbacks.
struct Outputs {
  std::mutex lock;
  std::wstring chosen;
  std::vector<std::weak_ptr<Events>> engines;
  std::vector<std::pair<int64_t, int32_t>> waiting; // For the next change of the devices.
  std::wstring choice() {
    std::lock_guard<std::mutex> guard(lock);
    return chosen;
  }
  void follow() {
    std::lock_guard<std::mutex> guard(lock);
    for (auto &weak : engines) if (auto e = weak.lock()) {
      e->outputs = true;
      SetEvent(e->wake);
    }
  }
  void changed() {
    std::vector<std::pair<int64_t, int32_t>> all;
    {
      std::lock_guard<std::mutex> guard(lock);
      all.swap(waiting);
    }
    follow();
    for (auto [bus, ticket] : all) nb_services_done(bus, ticket, 0);
  }
};
Outputs &outputs() { static auto *all = new Outputs; return *all; }

// The endpoint service can retain a callback beyond the last UI command.
// Without events it speaks for the list of devices.
struct Watch final : IMMNotificationClient {
  std::atomic<ULONG> refs{1};
  std::shared_ptr<Events> events;
  explicit Watch(std::shared_ptr<Events> e) : events(std::move(e)) {}
  HRESULT STDMETHODCALLTYPE QueryInterface(REFIID id, void **out) override {
    if (!out) return E_POINTER;
    *out = nullptr;
    if (id != __uuidof(IUnknown) && id != __uuidof(IMMNotificationClient)) return E_NOINTERFACE;
    *out = static_cast<IMMNotificationClient *>(this);
    AddRef();
    return S_OK;
  }
  ULONG STDMETHODCALLTYPE AddRef() override { return ++refs; }
  ULONG STDMETHODCALLTYPE Release() override {
    auto n = --refs;
    if (!n) delete this;
    return n;
  }
  HRESULT STDMETHODCALLTYPE OnDefaultDeviceChanged(EDataFlow flow, ERole role, LPCWSTR) override {
    if (role != eConsole) return S_OK;
    if (events && flow == eRender) {
      events->system = true;
      SetEvent(events->wake);
    }
    return listed();
  }
  HRESULT listed() {
    if (!events) outputs().changed();
    return S_OK;
  }
  HRESULT STDMETHODCALLTYPE OnDeviceAdded(LPCWSTR) override { return listed(); }
  HRESULT STDMETHODCALLTYPE OnDeviceRemoved(LPCWSTR) override { return listed(); }
  HRESULT STDMETHODCALLTYPE OnDeviceStateChanged(LPCWSTR, DWORD) override { return listed(); }
  HRESULT STDMETHODCALLTYPE OnPropertyValueChanged(LPCWSTR, const PROPERTYKEY) override { return S_OK; }
};

struct PCM {
  int hz;
  std::vector<int16_t> samples;
};

// Media Foundation is optional on N editions. Resolve only on a compressed load.
template<typename Fn>
Fn audio_proc(HMODULE module, const char *name) {
  auto p = module ? GetProcAddress(module, name) : nullptr;
  Fn fn;
  static_assert(sizeof(fn) == sizeof(p));
  std::memcpy(&fn, &p, sizeof(fn));
  return fn;
}

int decode_clip(const BYTE *bytes, UINT len, PCM &out, int &format, NBReader *r) {
  static HMODULE mf = LoadLibraryExW(L"mfplat.dll", nullptr, LOAD_LIBRARY_SEARCH_SYSTEM32);
  static HMODULE rw = LoadLibraryExW(L"mfreadwrite.dll", nullptr, LOAD_LIBRARY_SEARCH_SYSTEM32);
  static HMODULE sh = LoadLibraryExW(L"shlwapi.dll", nullptr, LOAD_LIBRARY_SEARCH_SYSTEM32);
  auto start = audio_proc<decltype(&MFStartup)>(mf, "MFStartup");
  auto stop = audio_proc<decltype(&MFShutdown)>(mf, "MFShutdown");
  auto type = audio_proc<decltype(&MFCreateMediaType)>(mf, "MFCreateMediaType");
  auto stream = audio_proc<HRESULT(WINAPI *)(IStream *, IMFByteStream **)>(mf, "MFCreateMFByteStreamOnStream");
  auto memory = audio_proc<IStream *(WINAPI *)(const BYTE *, UINT)>(sh, "SHCreateMemStream");
  auto open = audio_proc<decltype(&MFCreateSourceReaderFromByteStream)>(rw, "MFCreateSourceReaderFromByteStream");
  if (!start || !stop || !type || !memory || !stream || !open || FAILED(start(MF_VERSION, MFSTARTUP_LITE))) return -1;
  struct Session { decltype(stop) end; ~Session() { end(); } } session{stop};
  ComPtr<IStream> data;
  data.Attach(memory(bytes,len));
  ComPtr<IMFByteStream> input;
  ComPtr<IMFSourceReader> reader;
  ComPtr<IMFMediaType> request, actual;
  const DWORD audio = static_cast<DWORD>(MF_SOURCE_READER_FIRST_AUDIO_STREAM);
  UINT32 hz = 0, channels = 0, bits = 0;
  if (!data || FAILED(stream(data.Get(), &input)) || FAILED(open(input.Get(), nullptr, &reader)) ||
      FAILED(type(&request)) || FAILED(request->SetGUID(MF_MT_MAJOR_TYPE, MFMediaType_Audio)) ||
      FAILED(request->SetGUID(MF_MT_SUBTYPE, MFAudioFormat_PCM)) ||
      FAILED(request->SetUINT32(MF_MT_AUDIO_BITS_PER_SAMPLE, 16)) ||
      FAILED(reader->SetCurrentMediaType(audio, nullptr, request.Get())) ||
      FAILED(reader->GetCurrentMediaType(audio, &actual)) ||
      FAILED(actual->GetUINT32(MF_MT_AUDIO_BITS_PER_SAMPLE, &bits)) || bits != 16 ||
      FAILED(actual->GetUINT32(MF_MT_AUDIO_NUM_CHANNELS, &channels)) || !channels || channels > (r ? 8U : 2U) ||
      FAILED(actual->GetUINT32(MF_MT_AUDIO_SAMPLES_PER_SECOND, &hz)) || !hz || hz > INT32_MAX) return -1;
  if (r) {
    r->hz = static_cast<int>(hz); r->channels = static_cast<int>(channels);
    PROPVARIANT duration{};
    if (SUCCEEDED(reader->GetPresentationAttribute(static_cast<DWORD>(MF_SOURCE_READER_MEDIASOURCE),
        MF_PD_DURATION, &duration)) && duration.vt == VT_UI8)
      r->total = static_cast<int64_t>(duration.uhVal.QuadPart / 1e7 * hz + 0.5);
    PropVariantClear(&duration);
  } else if (hz < 8000 || hz > 48000) return -1;
  out.hz = static_cast<int>(hz);
  if (!r) format = 2*out.hz + static_cast<int>(channels)-1;
  bool any = false;
  for (unsigned i = 0; r || i < 8192; ++i) {
    if (r) {
      PCM_LOCK;
      int stopRequested = r->cancelled;
      PCM_UNLOCK;
      if (stopRequested) return -3;
    }
    DWORD flags = 0;
    ComPtr<IMFSample> sample;
    if (FAILED(reader->ReadSample(audio, 0, nullptr, &flags, nullptr, &sample)) ||
        flags & (MF_SOURCE_READERF_CURRENTMEDIATYPECHANGED | MF_SOURCE_READERF_ERROR)) return -3;
    if (sample) {
      ComPtr<IMFMediaBuffer> buffer;
      DWORD n = 0;
      BYTE *p = nullptr;
      if (FAILED(sample->ConvertToContiguousBuffer(&buffer)) || FAILED(buffer->GetCurrentLength(&n))) return -3;
      size_t count = n / (channels*2);
      if (!r && count + out.samples.size()/2 > 5*hz) return -2;
      if (n % (channels*2) || FAILED(buffer->Lock(&p, nullptr, nullptr))) return -3;
      const auto *values = reinterpret_cast<const int16_t *>(p);
      if (r) {
        any = any || count != 0;
        if (!pcm_offer(r,values,static_cast<int>(count))) { buffer->Unlock(); return -3; }
      } else for (size_t j = 0; j < count; ++j) {
        out.samples.push_back(values[channels*j]);
        out.samples.push_back(values[channels*(j+1)-1]);
      }
      buffer->Unlock();
    }
    if (r && (flags & MF_SOURCE_READERF_ENDOFSTREAM)) return any ? -4 : -3;
    if (flags & MF_SOURCE_READERF_ENDOFSTREAM)
      return out.samples.empty() ? -3 : static_cast<int>(out.samples.size()/2);
  }
  return -3;
}

struct Voice final : IXAudio2VoiceCallback {
  std::atomic<uintptr_t> ticket{0};
  IXAudio2SourceVoice *source = nullptr;
  Events *events = nullptr;
  int clip = 0;
  // A stream goes round three buffers of 20 ms.
  StreamRing *ring = nullptr;
  std::atomic<bool> feeding{false};
  std::vector<float> blocks;
  bool feed(uintptr_t i) {
    const int c = ring->channels, n = ring->rate / 50;
    float *p = blocks.data() + i * static_cast<size_t>(n * c);
    stream_pull(ring, p, c > 1 ? p + 1 : nullptr, c, n);
    XAUDIO2_BUFFER b{};
    b.pAudioData = reinterpret_cast<const BYTE *>(p);
    b.AudioBytes = static_cast<UINT32>(n * c) * sizeof(float);
    b.pContext = reinterpret_cast<void *>(i);
    return SUCCEEDED(source->SubmitSourceBuffer(&b, nullptr));
  }
  void STDMETHODCALLTYPE OnVoiceProcessingPassStart(UINT32) override {}
  void STDMETHODCALLTYPE OnVoiceProcessingPassEnd() override {}
  void STDMETHODCALLTYPE OnStreamEnd() override {}
  void STDMETHODCALLTYPE OnBufferStart(void *) override {}
  void STDMETHODCALLTYPE OnLoopEnd(void *) override {}
  void STDMETHODCALLTYPE OnBufferEnd(void *context) override {
    auto expected = reinterpret_cast<uintptr_t>(context);
    if (ring) {
      // Without the refill no buffer ends any more.
      if (feeding && !feed(expected)) events->fault();
      return;
    }
    if (ticket.compare_exchange_strong(expected, 0)) SetEvent(events->wake);
  }
  void STDMETHODCALLTYPE OnVoiceError(void *, HRESULT) override { events->fault(); }
  void destroy() {
    feeding = false;
    if (source) source->DestroyVoice();
    source = nullptr;
    clip = 0;
  }
};

struct Device final : IXAudio2EngineCallback {
  std::shared_ptr<Events> events = std::make_shared<Events>();
  ComPtr<IMMDeviceEnumerator> endpoints;
  ComPtr<Watch> watch;
  ComPtr<IXAudio2> engine;
  IXAudio2MasteringVoice *master = nullptr;
  std::wstring picked;
  Voice voices[16];
  std::atomic<int> state{Cold}, frames{0}, decodedFormat{0};
  std::atomic<bool> unplug{false}, uploading{false};
  bool headphones = false, track = false, quitting = false, loaded = false;
  HMODULE library = nullptr;
  uintptr_t serial = 0;
  std::map<int, PCM> bank;
  std::mutex lock;
  std::deque<std::function<void()>> work;
  StreamRing *ring = nullptr; // Plays in place of the voices.
  ~Device() { stream_free(ring); }
  void STDMETHODCALLTYPE OnProcessingPassStart() override {}
  void STDMETHODCALLTYPE OnProcessingPassEnd() override {}
  void STDMETHODCALLTYPE OnCriticalError(HRESULT) override { events->fault(); }

  void post(std::function<void()> action) {
    std::lock_guard<std::mutex> guard(lock);
    work.push_back(std::move(action));
    SetEvent(events->wake);
  }

  // The chosen output while it can play, else none for that of the system.
  std::wstring output() {
    auto id = outputs().choice();
    ComPtr<IMMDevice> found;
    DWORD active = 0;
    if (id.empty() || !endpoints || FAILED(endpoints->GetDevice(id.c_str(), &found)) ||
        FAILED(found->GetState(&active)) || active != DEVICE_STATE_ACTIVE) return {};
    return id;
  }

  bool personal() {
    ComPtr<IMMDevice> current;
    ComPtr<IPropertyStore> properties;
    if (!endpoints || FAILED(endpoints->GetDefaultAudioEndpoint(eRender, eConsole, &current)) ||
        FAILED(current->OpenPropertyStore(STGM_READ, &properties))) return false;
    PROPVARIANT value{};
    if (FAILED(properties->GetValue(PKEY_AudioEndpoint_FormFactor, &value))) return false;
    bool found = value.vt == VT_UI4 && (value.ulVal == Headphones || value.ulVal == Headset);
    PropVariantClear(&value);
    return found;
  }

  void observe() {
    if (watch) return;
    if (FAILED(CoCreateInstance(__uuidof(MMDeviceEnumerator), nullptr, CLSCTX_INPROC_SERVER,
                                IID_PPV_ARGS(&endpoints)))) return;
    watch.Attach(new Watch(events));
    endpoints->RegisterEndpointNotificationCallback(watch.Get());
    {
      std::lock_guard<std::mutex> guard(outputs().lock);
      auto &all = outputs().engines;
      all.erase(std::remove_if(all.begin(), all.end(), [](auto &e) { return e.expired(); }), all.end());
      all.push_back(events);
    }
    headphones = personal();
  }

  bool route() {
    picked = output();
    const auto to = [&](LPCWSTR id) {
      return SUCCEEDED(engine->CreateMasteringVoice(&master, 0, 0, 0, id, nullptr, AudioCategory_GameEffects));
    };
    if (!picked.empty() && to(picked.c_str())) return true;
    picked.clear();
    return to(nullptr);
  }

  bool make(Voice &v) {
    WAVEFORMATEX format{WAVE_FORMAT_PCM, 2, 48000, 192000, 4, 16, 0};
    v.events = events.get();
    return SUCCEEDED(engine->CreateSourceVoice(&v.source, &format, 0, 2.f, &v, nullptr, nullptr)) &&
           SUCCEEDED(v.source->Start(0, XAUDIO2_COMMIT_NOW));
  }

  bool play(Voice &v) {
    const WORD c = static_cast<WORD>(ring->channels), size = static_cast<WORD>(4 * c);
    const DWORD hz = static_cast<DWORD>(ring->rate);
    WAVEFORMATEX format{WAVE_FORMAT_IEEE_FLOAT, c, hz, hz * size, size, 32, 0};
    v.events = events.get();
    v.ring = ring;
    v.blocks.resize(static_cast<size_t>(hz / 50 * c * 3));
    if (FAILED(engine->CreateSourceVoice(&v.source, &format, 0, 2.f, &v, nullptr, nullptr))) return false;
    for (uintptr_t i = 0; i < 3; ++i) if (!v.feed(i)) return false;
    v.feeding = true;
    return SUCCEEDED(v.source->Start(0, XAUDIO2_COMMIT_NOW));
  }

  bool open() {
    if (!library) library = LoadLibraryExW(L"xaudio2_9.dll", nullptr, LOAD_LIBRARY_SEARCH_SYSTEM32);
    if (!library) return false;
    auto addr = GetProcAddress(library, "XAudio2Create");
    using Factory = HRESULT (WINAPI *)(IXAudio2 **, UINT32, XAUDIO2_PROCESSOR);
    Factory create = nullptr;
    static_assert(sizeof(create) == sizeof(addr));
    std::memcpy(&create, &addr, sizeof(create));
    if (!create || FAILED(create(&engine, 0, XAUDIO2_DEFAULT_PROCESSOR))) return false;
    if (FAILED(engine->RegisterForCallbacks(this)) || !route()) return false;
    if (ring) return play(voices[0]);
    for (auto &v : voices) if (!make(v)) return false;
    return true;
  }

  void down() {
    events->online = false;
    for (auto &v : voices) v.destroy();
    if (master) master->DestroyVoice();
    master = nullptr;
    if (engine) engine->UnregisterForCallbacks(this);
    engine.Reset();
  }

  void enable() {
    observe();
    // The UI thread can set Warming again just after this thread set Ready.
    if (engine) {
      state = Ready;
      return;
    }
    if (open()) {
      events->online = true;
      state = Ready;
    }
    else {
      down();
      state = NoDevice;
    }
  }

  // For the app's track, which stays on the system's output.
  void plugs() {
    const bool current = personal();
    if (headphones && !current && track) unplug = true;
    headphones = current;
  }

  void reset() {
    if (state == Cold || state == Resting) return;
    for (auto &v : voices) v.ticket = 0;
    down();
    state = Warming;
    enable();
  }

  void play(int slot, uintptr_t ticket, int clip, double gain, double rate, double pan, int looping) {
    Voice &v = voices[slot];
    if (v.ticket != ticket) return;
    if (state == Resting) enable();
    auto it = bank.find(clip);
    if (state == Ready && it != bank.end() && (v.source || make(v))) {
      const PCM &p = it->second;
      XAUDIO2_BUFFER b{};
      b.pAudioData = reinterpret_cast<const BYTE *>(p.samples.data());
      b.AudioBytes = static_cast<UINT32>(p.samples.size() * sizeof(int16_t));
      b.Flags = XAUDIO2_END_OF_STREAM;
      b.pContext = reinterpret_cast<void *>(ticket);
      b.LoopCount = looping ? XAUDIO2_LOOP_INFINITE : 0;
      float balance[] = {float(1 - (pan > 0 ? pan : 0)), float(1 + (pan < 0 ? pan : 0))};
      v.clip = clip;
      if (SUCCEEDED(v.source->SetChannelVolumes(2, balance, XAUDIO2_COMMIT_NOW)) &&
          SUCCEEDED(v.source->SetVolume(static_cast<float>(gain), XAUDIO2_COMMIT_NOW)) &&
          SUCCEEDED(v.source->SetFrequencyRatio(static_cast<float>(rate * p.hz / 48000), XAUDIO2_COMMIT_NOW)) &&
          SUCCEEDED(v.source->SubmitSourceBuffer(&b, nullptr))) return;
    }
    v.ticket.compare_exchange_strong(ticket, 0);
  }

  DWORD timeout() const {
    if (!loaded || track || state != Ready) return INFINITE;
    for (const auto &v : voices) if (v.ticket) return INFINITE;
    return 30000;
  }

  void rest() {
    if (timeout() != INFINITE) {
      state = Resting;
      down();
    }
  }

  void run() {
    HRESULT hr = CoInitializeEx(nullptr, COINIT_MULTITHREADED);
    while (!quitting) {
      if (WaitForSingleObject(events->wake, timeout()) == WAIT_TIMEOUT) rest();
      const bool fault = events->reset.exchange(false), system = events->system.exchange(false);
      const bool moved = events->outputs.exchange(false) && output() != picked;
      if (fault || system) plugs();
      if (fault || moved || (system && picked.empty())) reset();
      std::deque<std::function<void()>> batch;
      {
        std::lock_guard<std::mutex> guard(lock);
        batch.swap(work);
      }
      for (auto &action : batch) action();
    }
    down();
    if (watch) endpoints->UnregisterEndpointNotificationCallback(watch.Get());
    watch.Reset();
    endpoints.Reset();
    if (library) FreeLibrary(library);
    if (SUCCEEDED(hr)) CoUninitialize();
  }
};
}  // namespace

static std::wstring endpoint_id(IMMDevice *device) {
  LPWSTR id = nullptr;
  if (!device || FAILED(device->GetId(&id))) return {};
  std::wstring text = id;
  CoTaskMemFree(id);
  return text;
}

static std::wstring endpoint_name(IMMDevice *device) {
  // PKEY_Device_FriendlyName
  static const PROPERTYKEY key = {{0xa45c254e, 0xdf1c, 0x4efd, {0x80, 0x20, 0x67, 0xd1, 0x46, 0xa8, 0x50, 0xe0}}, 14};
  ComPtr<IPropertyStore> properties;
  PROPVARIANT value{};
  if (FAILED(device->OpenPropertyStore(STGM_READ, &properties)) || FAILED(properties->GetValue(key, &value))) return {};
  std::wstring text = value.vt == VT_LPWSTR ? value.pwszVal : L"";
  PropVariantClear(&value);
  return text;
}

extern "C" int nb_sound_devices(uint8_t *out, int cap) {
  static IMMDeviceEnumerator *endpoints = [] {
    // The calling thread may have no apartment.
    CO_MTA_USAGE_COOKIE keep;
    CoIncrementMTAUsage(&keep);
    IMMDeviceEnumerator *all = nullptr;
    if (SUCCEEDED(CoCreateInstance(__uuidof(MMDeviceEnumerator), nullptr, CLSCTX_INPROC_SERVER, IID_PPV_ARGS(&all))))
      all->RegisterEndpointNotificationCallback(new Watch(nullptr));
    return all;
  }();
  std::string text;
  for (auto flow : {eRender, eCapture}) {
    ComPtr<IMMDevice> standard;
    ComPtr<IMMDeviceCollection> all;
    UINT count = 0;
    if (!endpoints || FAILED(endpoints->EnumAudioEndpoints(flow, DEVICE_STATE_ACTIVE, &all)) ||
        FAILED(all->GetCount(&count))) break;
    endpoints->GetDefaultAudioEndpoint(flow, eConsole, &standard);
    const auto system = endpoint_id(standard.Get());
    for (UINT i = 0; i < count; ++i) {
      ComPtr<IMMDevice> device;
      if (FAILED(all->Item(i, &device))) continue;
      const auto id = endpoint_id(device.Get());
      const wchar_t kind = id == system ? (flow == eRender ? L'O' : L'I') : flow == eRender ? L'o' : L'i';
      const auto row = std::wstring(1, kind) + L'\0' + id + L'\0' + endpoint_name(device.Get()) + L'\0';
      char bytes[4096];
      const int n = WideCharToMultiByte(CP_UTF8, 0, row.data(), static_cast<int>(row.size()), bytes, sizeof(bytes), nullptr, nullptr);
      if (!id.empty()) text.append(bytes, static_cast<size_t>(n));
    }
  }
  const int n = std::min(static_cast<int>(text.size()), cap);
  std::memcpy(out, text.data(), static_cast<size_t>(n));
  return n;
}

extern "C" void nb_sound_watch(int64_t bus, int32_t ticket) {
  nb_services_hold(bus);
  std::lock_guard<std::mutex> guard(outputs().lock);
  outputs().waiting.emplace_back(bus, ticket);
}

extern "C" void nb_sound_choose(const uint16_t *id, int n) {
  {
    std::lock_guard<std::mutex> guard(outputs().lock);
    outputs().chosen.assign(reinterpret_cast<const wchar_t *>(id), static_cast<size_t>(n));
  }
  outputs().follow();
}

static int64_t new_device(StreamRing *ring) {
  auto d = std::make_unique<Device>();
  d->ring = ring;
  d->loaded = ring != nullptr;
  if (!d->events->wake) return 0;
  try {
    std::thread([worker = d.get()] { worker->run(); delete worker; }).detach();
  } catch (const std::system_error &) { return 0; }
  return reinterpret_cast<int64_t>(d.release());
}

static StreamRing *stream_of(int64_t h) { return reinterpret_cast<Device *>(h)->ring; }
extern "C" int64_t nb_sound_new() { return new_device(nullptr); }
extern "C" int64_t nb_stream_open(int rate, int channels, int frames, double gain) {
  auto *r = stream_new(rate, channels, frames, gain);
  return r ? new_device(r) : 0;
}
extern "C" int nb_stream_cmd(int64_t h, int op, int arg) { return stream_cmd(stream_of(h), op, arg); }
extern "C" void nb_stream_gain(int64_t h, double gain) { stream_of(h)->gain = static_cast<float>(gain); }
extern "C" void nb_stream_write(int64_t h, const float *samples, int frames) {
  stream_write(stream_of(h), samples, frames);
}

extern "C" int nb_sound_upload(int64_t h, int key, const uint8_t *bytes, int start, int n, int c, int hz) {
  auto *d = reinterpret_cast<Device *>(h);
  if (!d || d->uploading.exchange(true)) return 0;
  if (start < 0) {
    d->post([d, key, encoded = std::vector<BYTE>(bytes, bytes + n)] {
      PCM p{};
      int format = 0;
      int frames = decode_clip(encoded.data(), static_cast<UINT>(encoded.size()), p, format, nullptr);
      if (frames > 0) {
        d->bank[key] = std::move(p);
        d->loaded = true;
      }
      d->frames = frames;
      d->decodedFormat = format;
      d->uploading = false;
    });
    return 1;
  }
  std::vector<int16_t> input(static_cast<size_t>(n) * c);
  std::memcpy(input.data(), bytes + start, input.size() * sizeof(int16_t));
  d->post([d, key, hz, c, n, input = std::move(input)]() mutable {
    PCM &p = d->bank[key];
    p.hz = hz;
    if (c == 2) p.samples = std::move(input);
    else {
      p.samples.resize(static_cast<size_t>(n) * 2);
      for (int i = 0; i < n; i++) p.samples[2*i] = p.samples[2*i + 1] = input[i];
    }
    d->loaded = true;
    d->uploading = false;
  });
  return 1;
}

extern "C" int nb_sound_play(int64_t h, int slot, int key, double gain, double rate, double pan, int looping) {
  auto *d = reinterpret_cast<Device *>(h);
  if (!d || d->state == NoDevice) return 0;
  if (!key) {
    uintptr_t current = d->voices[slot].ticket;
    d->post([=] {
      Voice &v = d->voices[slot];
      if (current && current == v.ticket && v.source) v.source->SetVolume(float(gain), XAUDIO2_COMMIT_NOW);
    });
    return 1;
  }
  if (!++d->serial) ++d->serial;
  uintptr_t ticket = d->serial;
  d->voices[slot].ticket = ticket;
  d->post([=] { d->play(slot, ticket, key, gain, rate, pan, looping); });
  return 1;
}

extern "C" int nb_sound_cmd(int64_t h, int op, int arg) {
  auto *d = reinterpret_cast<Device *>(h);
  if (!d) return op == 0 ? NoDevice : 0;
  switch (op) {
    case 0: return d->uploading ? Warming : d->state.load();
    case 1:
      if (d->state != Ready) d->state = Warming;
      d->post([=] { d->enable(); });
      break;
    case 2: return d->voices[arg].ticket != 0;
    case 3:
      d->voices[arg].ticket = 0;
      d->post([=] { d->voices[arg].destroy(); });
      break;
    case 4:
      d->post([=] {
        for (auto &v : d->voices) if (v.clip == arg) v.destroy();
        d->bank.erase(arg);
      });
      break;
    case 5: d->post([=] { if (arg) d->observe(); d->track = arg != 0; }); break;
    case 6: d->post([=] { d->quitting = true; }); break;
    case 7: return d->unplug.exchange(false);
    case 8: return d->frames;
    case 9: return d->decodedFormat;
  }
  return 0;
}

#include <audioclient.h>
#include "../../common/nb_capture.h"

namespace {
struct Recorder {
  CaptureRing ring{};
  std::atomic<bool> stopped{false};
  std::thread worker;

  HRESULT capture() {
    ComPtr<IMMDeviceEnumerator> devices;
    ComPtr<IMMDevice> mic;
    ComPtr<IAudioClient> client;
    ComPtr<IAudioCaptureClient> source;
    WAVEFORMATEX fmt{WAVE_FORMAT_PCM, 1, 48000, 96000, 2, 16, 0};
#define MIC_CHECK(call) do { HRESULT result = (call); if (FAILED(result)) return result; } while (0)
    MIC_CHECK(CoCreateInstance(__uuidof(MMDeviceEnumerator), nullptr, CLSCTX_ALL, IID_PPV_ARGS(&devices)));
    MIC_CHECK(devices->GetDefaultAudioEndpoint(eCapture, eConsole, &mic));
    MIC_CHECK(mic->Activate(__uuidof(IAudioClient), CLSCTX_ALL, nullptr, reinterpret_cast<void **>(client.GetAddressOf())));
    MIC_CHECK(client->Initialize(AUDCLNT_SHAREMODE_SHARED, AUDCLNT_STREAMFLAGS_AUTOCONVERTPCM |
              AUDCLNT_STREAMFLAGS_SRC_DEFAULT_QUALITY, 1000000, 0, &fmt, nullptr));
    MIC_CHECK(client->GetService(IID_PPV_ARGS(&source)));
    if (stopped) return S_OK;
    MIC_CHECK(client->Start());
    ring.hz = 48000;
    ring.state = Capturing;
    while (!stopped && ring.state == Capturing) {
      BYTE *data = nullptr;
      UINT32 count = 0;
      DWORD flags = 0;
      MIC_CHECK(source->GetBuffer(&data, &count, &flags, nullptr, nullptr));
      if (!count) { Sleep(5); continue; }
      capture_push(&ring, (flags & AUDCLNT_BUFFERFLAGS_SILENT) ? nullptr :
                   reinterpret_cast<int16_t *>(data), static_cast<int>(count));
      MIC_CHECK(source->ReleaseBuffer(count));
    }
    client->Stop();
    return S_OK;
#undef MIC_CHECK
  }

  void run() {
    HRESULT hr = CoInitializeEx(nullptr, COINIT_MULTITHREADED);
    if (SUCCEEDED(hr)) {
      hr = capture();
      CoUninitialize();
    }
    if (ring.state <= Capturing)
      ring.state = SUCCEEDED(hr) ? Ended : hr == E_ACCESSDENIED ? Refused : hr == E_NOTFOUND ? Missing : Broken;
  }
};
}

extern "C" int nb_mic_permission() { return 0; }

extern "C" int64_t nb_mic_open(int limit) {
  auto r = std::make_unique<Recorder>();
  r->ring.state = Asking;
  r->ring.limit = static_cast<uint64_t>(limit);
  try { r->worker = std::thread(&Recorder::run, r.get()); }
  catch (const std::system_error &) { r->ring.state = Broken; }
  return reinterpret_cast<int64_t>(r.release());
}

extern "C" int nb_mic_cmd(int64_t handle, int op) {
  auto r = reinterpret_cast<Recorder *>(handle);
  if (!op) return r->ring.state;
  if (op == 1) return r->ring.hz;
  r->stopped = true;
  if (r->worker.joinable()) r->worker.join();
  if (op == 3) delete r;
  return 0;
}

extern "C" int nb_mic_pull(int64_t handle, int16_t *data, int n) {
  return capture_pull(&reinterpret_cast<Recorder *>(handle)->ring, data, n);
}

static int pcm_decode(NBReader *r) {
  if (FAILED(CoInitializeEx(nullptr, COINIT_MULTITHREADED))) return -1;
  PCM out{};
  int format=0;
  int result=decode_clip(r->bytes, static_cast<UINT>(r->size), out, format, r);
  CoUninitialize();
  return result;
}
