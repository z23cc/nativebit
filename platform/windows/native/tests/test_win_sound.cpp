#include "../nb_win_sound.cpp"
#include <mmsystem.h>
#ifdef _MSC_VER
#pragma comment(lib, "winmm.lib")
#endif
#include <cassert>
#include "../../../../tests/sound/capture_test.h"
#include "../../../../tests/sound/samples_test.h"
#include "../../../../tests/sound/stream_test.h"
#include <cstdio>
#include <future>
#include <fstream>

static void drain(Device *d) {
  std::promise<void> ready;
  auto future = ready.get_future();
  d->post([&] { ready.set_value(); });
  future.get();
}

static std::atomic<int> held{0}, told{0};
extern "C" void nb_services_hold(int64_t bus) { assert(bus == 5); held++; }
extern "C" void nb_services_done(int64_t bus, int32_t ticket, int32_t code) {
  assert(bus == 5 && !code);
  told = ticket;
}

// Reads the list and follows a choice. No device is opened.
static void test_devices() {
  std::vector<uint8_t> text(65536);
  const int n = nb_sound_devices(text.data(), 65536);
  std::vector<std::string> parts(1);
  for (int i = 0; i < n; i++) if (text[i]) parts.back() += static_cast<char>(text[i]); else parts.emplace_back();
  assert(parts.size() % 3 == 1 && nb_sound_devices(text.data(), 1) == std::min(n, 1));
  auto h = nb_sound_new();
  auto *d = reinterpret_cast<Device *>(h);
  outputs().engines.emplace_back(); // One that has ended.
  nb_sound_cmd(h, 5, 1);
  drain(d);
  assert(outputs().engines.size() == 1 && !outputs().engines[0].expired());
  int found = 0;
  for (size_t i = 0; i + 3 < parts.size(); i += 3) {
    if (parts[i] != "o" && parts[i] != "O") continue;
    const std::wstring id(parts[i + 1].begin(), parts[i + 1].end());
    nb_sound_choose(reinterpret_cast<const uint16_t *>(id.data()), static_cast<int>(id.size()));
    d->post([=] { assert(d->output() == id); });
    drain(d);
    found++;
  }
  const uint16_t gone[] = {'x'};
  nb_sound_choose(gone, 1);
  d->post([=] { assert(d->output().empty() && d->picked.empty() && !d->engine); });
  drain(d);
  nb_sound_choose(gone, 0);
  nb_sound_watch(5, 7);
  assert(held == 1);
  outputs().changed();
  assert(told == 7 && outputs().waiting.empty());
  nb_sound_cmd(h, 6, 0);
  std::printf("Core Audio outputs %d\n", found);
}

int main() {
  test_samples(); test_capture_ring(); test_stream_ring();
  test_devices();
  auto h = nb_sound_new();
  assert(h != 0);
  auto *d = reinterpret_cast<Device *>(h);
  assert(nb_sound_cmd(h, 0, 0) == Cold && d->timeout() == INFINITE);
  static const int16_t silence[24000]{};
  assert(nb_sound_upload(h, 1, reinterpret_cast<const uint8_t *>(silence), 0, 24000, 1, 48000));
  drain(d);
  assert(d->bank[1].samples.size() == 48000);
  for (const std::string ext : {"mp3", "flac", "long.flac", "m4a", "ogg"}) {
    std::ifstream f("tests/sound/clip." + ext, std::ios::binary);
    std::vector<BYTE> bytes;
    for (char value; f.get(value); ) bytes.push_back(static_cast<BYTE>(value));
    assert(!bytes.empty());
    assert(nb_sound_upload(h, 2, bytes.data(), -1, static_cast<int>(bytes.size()), 0, 0));
    drain(d);
    int frames = nb_sound_cmd(h, 8, 0);
    std::printf("Media Foundation %s frames=%d\n", ext.c_str(), frames);
    std::fflush(stdout);
    if (ext == "mp3") assert(frames > 0);
    if (ext == "long.flac") assert(frames == -2 || frames == -1);
    else if (frames > 0) {
      assert(nb_sound_cmd(h, 9, 0) == 96001);
      if (ext == "flac") assert(d->bank[2].samples[0] == 16384);
    } else assert(frames == -1);
    nb_sound_cmd(h, 4, 2);
    drain(d);
    assert(d->bank.size() == 1);
  }
  Voice &v = d->voices[0];
  v.events = d->events.get();
  v.ticket = 22;
  v.OnBufferEnd(reinterpret_cast<void *>(uintptr_t{21}));
  assert(nb_sound_cmd(h, 2, 0));
  v.OnBufferEnd(reinterpret_cast<void *>(uintptr_t{22}));
  assert(!nb_sound_cmd(h, 2, 0));
  // Only the CI runner may create a real graph. The entire buffer is zero.
  if (GetEnvironmentVariableW(L"CI", nullptr, 0) > 0) {
    nb_sound_cmd(h, 1, 0);
    drain(d);
    if (waveOutGetNumDevs() == 0) {
      assert(nb_sound_cmd(h, 0, 0) == NoDevice);
      assert(!nb_sound_play(h, 0, 1, 0.0, 1.0, 0, 0));
      d->post([=] {
        assert(!d->engine && !d->master && d->timeout() == INFINITE);
        d->OnCriticalError(XAUDIO2_E_DEVICE_INVALIDATED);
        assert(!d->events->reset);
      });
      drain(d);
      std::puts("XAudio2: NoDevice, no retries");
    } else {
      assert(nb_sound_cmd(h, 0, 0) == Ready);
      nb_sound_cmd(h, 5, 1);
      d->post([=] { assert(d->timeout() == INFINITE); });
      nb_sound_cmd(h, 5, 0);
      d->post([=] { assert(d->timeout() == 30000); d->rest(); });
      drain(d);
      assert(nb_sound_cmd(h, 0, 0) == Resting);
      ULONGLONG start = GetTickCount64();
      for (int i = 0; i < 16; i++) assert(nb_sound_play(h, i, 1, 0.0, 1.0, 0, 0));
      drain(d);
      std::printf("XAudio2 restart through submit %llu ms\n", GetTickCount64() - start);
      for (int i = 0; i < 16; i++) assert(nb_sound_cmd(h, 2, i));
      for (int i = 0; i < 300 && nb_sound_cmd(h, 2, 0); i++) Sleep(10);
      assert(!nb_sound_cmd(h, 2, 0) && nb_sound_cmd(h, 0, 0) == Ready);
      std::puts("XAudio2: 16 submissions and natural completion");
      // A silent stream drains, goes on after a new device and ends.
      auto s = nb_stream_open(44100, 1, 44100, 1);
      auto *e = reinterpret_cast<Device *>(s);
      const std::vector<float> zero(22050);
      nb_stream_write(s, zero.data(), 22050);
      nb_sound_cmd(s, 5, 1);
      nb_sound_cmd(s, 1, 0);
      drain(e);
      assert(nb_sound_cmd(s, 0, 0) == Ready);
      for (int i = 0; i < 300 && nb_stream_cmd(s, 0, 0) < 26000; i++) Sleep(10);
      int room = nb_stream_cmd(s, 0, 0);
      assert(room >= 26000 && room < 44100);
      e->events->changed();
      nb_stream_cmd(s, 2, 0);
      for (int i = 0; i < 300 && !nb_stream_cmd(s, 3, 0); i++) Sleep(10);
      assert(nb_stream_cmd(s, 3, 0) && !nb_stream_cmd(s, 1, 0) && nb_sound_cmd(s, 0, 0) == Ready);
      nb_sound_cmd(s, 6, 0);
      std::puts("XAudio2: stream across a device change");
    }
  }
  nb_sound_cmd(h, 4, 1);
  drain(d);
  assert(d->bank.empty());
  nb_sound_cmd(h, 6, 0);
  std::puts("WIN_SOUND_TEST_PASS");
}
