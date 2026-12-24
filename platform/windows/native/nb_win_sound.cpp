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
#include <atomic>
#include <cstdint>
#include <cstring>
#include <deque>
#include <functional>
#include <map>
#include <memory>
#include <mutex>
#include <thread>
#include <vector>

#include "../../common/nb_samples.h"
namespace {
using Microsoft::WRL::ComPtr;
enum State { Cold, Warming, Ready, Resting, NoDevice };

struct Events {
  HANDLE wake = CreateEventW(nullptr, FALSE, FALSE, nullptr);
  std::atomic<bool> reset{false}, online{false};
  // A failed open can itself trigger a critical error. Wait for an endpoint
  // notification instead of feeding the worker another failing open.
  void fault() { if (online.load()) changed(); }
  ~Events() { if (wake) CloseHandle(wake); }
  void changed() { reset = true; SetEvent(wake); }
};

// The endpoint service can retain a callback beyond the last UI command.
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
    if (flow == eRender && role == eConsole) events->changed();
    return S_OK;
  }
  HRESULT STDMETHODCALLTYPE OnDeviceAdded(LPCWSTR) override { return S_OK; }
  HRESULT STDMETHODCALLTYPE OnDeviceRemoved(LPCWSTR) override { return S_OK; }
  HRESULT STDMETHODCALLTYPE OnDeviceStateChanged(LPCWSTR, DWORD) override { return S_OK; }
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
  void STDMETHODCALLTYPE OnVoiceProcessingPassStart(UINT32) override {}
  void STDMETHODCALLTYPE OnVoiceProcessingPassEnd() override {}
  void STDMETHODCALLTYPE OnStreamEnd() override {}
  void STDMETHODCALLTYPE OnBufferStart(void *) override {}
  void STDMETHODCALLTYPE OnLoopEnd(void *) override {}
  void STDMETHODCALLTYPE OnBufferEnd(void *context) override {
    auto expected = reinterpret_cast<uintptr_t>(context);
    if (ticket.compare_exchange_strong(expected, 0)) SetEvent(events->wake);
  }
  void STDMETHODCALLTYPE OnVoiceError(void *, HRESULT) override { events->fault(); }
  void destroy() {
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
  Voice voices[16];
  std::atomic<int> state{Cold}, frames{0}, decodedFormat{0};
  std::atomic<bool> unplug{false}, uploading{false};
  bool headphones = false, track = false, quitting = false, loaded = false;
  HMODULE library = nullptr;
  uintptr_t serial = 0;
  std::map<int, PCM> bank;
  std::mutex lock;
  std::deque<std::function<void()>> work;
  void STDMETHODCALLTYPE OnProcessingPassStart() override {}
  void STDMETHODCALLTYPE OnProcessingPassEnd() override {}
  void STDMETHODCALLTYPE OnCriticalError(HRESULT) override { events->fault(); }

  void post(std::function<void()> action) {
    std::lock_guard<std::mutex> guard(lock);
    work.push_back(std::move(action));
    SetEvent(events->wake);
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
    headphones = personal();
  }

  bool make(Voice &v) {
    WAVEFORMATEX format{WAVE_FORMAT_PCM, 2, 48000, 192000, 4, 16, 0};
    v.events = events.get();
    return SUCCEEDED(engine->CreateSourceVoice(&v.source, &format, 0, 2.f, &v, nullptr, nullptr)) &&
           SUCCEEDED(v.source->Start(0, XAUDIO2_COMMIT_NOW));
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
    if (FAILED(engine->RegisterForCallbacks(this)) ||
        FAILED(engine->CreateMasteringVoice(&master, 0, 0, 0, nullptr, nullptr, AudioCategory_GameEffects))) return false;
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

  void reset() {
    const bool current = personal();
    if (headphones && !current && track) unplug = true;
    headphones = current;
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
      if (events->reset.exchange(false)) reset();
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

extern "C" int64_t nb_sound_new() {
  auto d = std::make_unique<Device>();
  if (!d->events->wake) return 0;
  try {
    std::thread([worker = d.get()] { worker->run(); delete worker; }).detach();
  } catch (const std::system_error &) { return 0; }
  return reinterpret_cast<int64_t>(d.release());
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
