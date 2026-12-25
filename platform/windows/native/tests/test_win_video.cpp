#include <windows.h>
#include <mmsystem.h>
#pragma comment(lib, "winmm.lib")
#include "../nb_host_win.h"
#include "../../../common/tests/video_pixels.h"
#include <cmath>
#include <cwchar>

#include <mutex>
#include <vector>
#include <algorithm>
#include <thread>

// Capture worker notifications in this executable only.
static std::mutex trace_lock;
static std::vector<DWORD> trace;
static void record_event(DWORD event) {
  std::lock_guard<std::mutex> lock(trace_lock);
  if (trace.size() < 256) trace.push_back(event);
}
#define NB_VIDEO_TRACE record_event
static int ticks;
#define NB_VIDEO_TICK() (++ticks)
#include "../nb_win_video.cpp"
#include "../nb_win_camera.cpp"

static void diagnose(int64_t player) {
  auto *p = video(player);
  auto *e = p->engine.Get();
  fprintf(stderr, "tick=%08lx pts=%lld transfer=%08lx\n",
          (unsigned long)p->tick, p->pts, (unsigned long)p->transfer_result);
  ComPtr<IMFMediaError> error;
  const HRESULT hr = e->GetError(&error);
  fprintf(stderr, "ready=%u network=%u GetError=%08lx code=%d hr=%08lx HasVideo=%d seeking=%d "
          "time=%.3f duration=%.3f request=%d in_flight=%d completed=%d frame=%d events:",
          unsigned(e->GetReadyState()), unsigned(e->GetNetworkState()), (unsigned long)hr,
          error ? int(error->GetErrorCode()) : 0, error ? (unsigned long)error->GetExtendedErrorCode() : 0UL,
          int(e->HasVideo()), int(e->IsSeeking()), e->GetCurrentTime(), e->GetDuration(),
          p->request, p->in_flight, p->completed, int(p->frame));
  std::lock_guard<std::mutex> lock(trace_lock);
  for (DWORD event : trace) fprintf(stderr, " %lu", event);
  fputc('\n', stderr);
}

#define CHECK(expr) do { if (!(expr)) { \
  fprintf(stderr, "WIN_VIDEO_FAIL line=%d %s\n", __LINE__, #expr); exit(1); \
} } while (0)

static bool system_library(const wchar_t *name) {
  HMODULE lib = LoadLibraryExW(name, nullptr, LOAD_LIBRARY_SEARCH_SYSTEM32);
  if (!lib) return false;
  FreeLibrary(lib);
  return true;
}

static int64_t open_player(int64_t app, const wchar_t *path) {
  wchar_t absolute[32768];
  const DWORD n = GetFullPathNameW(path, 32768, absolute, nullptr);
  CHECK(n && n < 32768);
  return nb_video_open(app, absolute, static_cast<int32_t>(n));
}

static void seek_to(int64_t player, int request, double seconds, double *out) {
  ticks = 0;
  nb_video_seek(player, request, seconds);
  for (int i = 0; i < 1000; ++i) {
    if (!i || nb_video_changed(player, 10000)) {
      const int error = nb_video_sample(player, out);
      if (error) diagnose(player);
      CHECK(!error);
      if (out[4] == request) break;
    }
    Sleep(10);
  }
  const bool ready = out[4] == request && (out[5] == 1 || (request == 2 && out[5] == 2)) &&
      std::abs(out[2] - seconds) < 0.1;
  if (!ready) diagnose(player);
  CHECK(ready);
  printf("WARP seek %d to %.1fs passed: %d ticks, pts=%lld\n", request, seconds, ticks, video(player)->pts);
}

static void decode(int64_t app) {
  constexpr auto clip = L"apps/catalog/sunrise.mp4";
  CHECK(GetFileAttributesW(clip) != INVALID_FILE_ATTRIBUTES);
  const bool installed = system_library(L"mfplat.dll") && system_library(L"mfmediaengine.dll");
  int64_t player = open_player(app, clip);
  if (!installed) {
    // native_video maps a null handle to None, reported as MissingDecoder by bind_video.
    CHECK(player == 0);
    puts("Media Foundation unavailable: MissingDecoder verified, skipped WARP video decode");
    return;
  }
  double out[8] = {};
  for (int pass = 0; pass < 3; ++pass) {
    CHECK(player);
    nb_video_control(player, 0, 0.0, 1.0);
    seek_to(player, 1, 1.0, out);
    CHECK(out[0] == 320 && out[1] == 180);
    uint32_t ref[2] = {};
    CHECK(nb_host_surface_create(app, 320, 180, NB_SURFACE_STORAGE_SHARED, ref));
    const int placed = nb_video_place(player, ref[0], ref[1]);
    if (!placed) diagnose(player);
    CHECK(placed);
    CHECK(video_pixels(app, ref));
    // A repeat seek can refer to the existing picture, but cannot spin forever.
    seek_to(player, 2, 1.0, out);
    seek_to(player, 3, 0.0, out);
    CHECK(nb_video_place(player, ref[0], ref[1]));
    // At 0 s the sky here is at least 30 green levels darker than the sun at 1 s.
    const int sky[][5] = {{130,94,247,208,169}};
    CHECK(check_video_pixels(app, ref, sky, 1));
    if (pass < 2) {
      if (pass == 1) nb_video_control(player, 1, 0.0, 1.0);
      CHECK(nb_host_app_simulate_device_lost(app));
      CHECK(nb_host_app_recover_device(app));
      nb_video_close(player);
      player = open_player(app, clip);
    } else {
      nb_video_close(player);
      nb_host_surface_destroy(app, ref[0], ref[1]);
    }
  }

  for (int i = 0; i < 20; ++i) {
    const int64_t next = open_player(app, clip);
    CHECK(next);
    nb_video_seek(next, 1, 1.0);
    nb_video_close(next);
  }
  const int64_t missing = open_player(app, L"apps/catalog/nonexistent-video.mp4");
  CHECK(missing);
  int error = 0;
  for (int i = 0; i < 1000 && !error; ++i) {
    error = nb_video_sample(missing, out);
    if (!error) Sleep(10);
  }
  if (error != 1 && error != 2) diagnose(missing);
  CHECK(error == 1 || error == 2);
  nb_video_close(missing);
  puts("WARP Media Engine: paused seek, surface colors, 20 reopen cycles and missing file passed");
}

static void pictures(int64_t app) {
  if (!system_library(L"mfplat.dll") || !system_library(L"mfmediaengine.dll")) return;
  wchar_t path[32768];
  const DWORD n = GetFullPathNameW(L"apps/catalog/sunrise.mp4", 32768, path, nullptr);
  double out[4]{};
  auto take = [&](int64_t h, double t) {
    int error = -1;
    const int first = stills(h)->player->request + 1;
    const ULONGLONG since = GetTickCount64();
    nb_stills_ask(h, t);
    LONGLONG pts = -1;
    for (int i = 0; i < 1000 && (error = nb_stills_poll(h, out)) < 0; ++i) {
      if (stills(h)->player->pts != pts) {
        pts = stills(h)->player->pts;
        fprintf(stderr, "  picture %.4f after %llu ms\n", double(pts) / 1e7, GetTickCount64() - since);
      }
      Sleep(10);
    }
    fprintf(stderr, "still at %.2f: error %d, %.0fx%.0f at %.4f of %.3f, %d seeks in %llu ms, last %.4f\n", t, error, out[0],
            out[1], out[2], out[3], stills(h)->player->request - first + 1, GetTickCount64() - since,
            stills(h)->ending ? stills(h)->ending->time : -2);
    if (error) diagnose(reinterpret_cast<int64_t>(stills(h)->player.get()));
    return error;
  };
  auto h = nb_stills_open(app, path, int32_t(n), 8192, 1);
  CHECK(h && !take(h, 3.25) && std::abs(out[2] - 3.25) < 0.05);
  CHECK(!take(h, 1) && out[0] == 320 && out[1] == 180 && std::abs(out[2] - 1) < 0.05 && std::abs(out[3] - 4) < 0.05);
  std::vector<uint8_t> bgra(320 * 180 * 4);
  nb_stills_copy(h, bgra.data());
  const auto *sun = &bgra[(94 * 320 + 130) * 4];
  CHECK(sun[0] > 180 && sun[1] > 230 && sun[2] > 240 && sun[3] == 255);
  CHECK(!take(h, 1.01) && !take(h, 99) && out[2] > 3.9);
  nb_stills_ask(h, 0);
  nb_stills_close(h);
  h = nb_stills_open(app, path, int32_t(n), 100, 0);
  CHECK(!take(h, 2) && out[0] == 100 && out[1] == 56);
  // A seek the engine refuses costs one answer.
  auto *player = stills(h)->player.get();
  player->request++;
  player->completed = player->request - 1;
  player->target = std::nan("");
  double sample[8]{};
  const int refused = nb_video_sample(reinterpret_cast<int64_t>(player), sample);
  CHECK(!refused || (player->completed == player->request && !player->in_flight));
  if (refused) CHECK(!take(h, 1));
  nb_stills_close(h);
  // The clip is on its side, has pixels twice as wide as high and only its last picture is red. Its
  // sound is a second longer.
  const DWORD m = GetFullPathNameW(L"tests/video/end.mp4", 32768, path, nullptr);
  for (int side = 1; side < 3; ++side) {
    h = nb_stills_open(app, path, int32_t(m), side, 0);
    CHECK(h && !take(h, 1.5) && !take(h, 99) && out[0] == 1 && out[1] == side);
    uint8_t dot[8]{};
    nb_stills_copy(h, dot);
    CHECK(dot[2] > 180 && dot[0] < 80 && dot[3] == 255 && std::abs(out[2] - 23. / 24) < 0.01);
    // Back and forth, also to a time between the last picture and the end of the file.
    for (int i = 0; i < 9; ++i) {
      CHECK(!take(h, i * 0.1) && std::abs(out[2] - i * 0.1) < 0.05);
      nb_stills_copy(h, dot);
      CHECK(dot[2] < 80);
      CHECK(!take(h, 1 + i * 0.1));
      nb_stills_copy(h, dot);
      CHECK(dot[2] > 180);
    }
    nb_stills_close(h);
  }
  h = nb_stills_open(app, path, int32_t(m), 8192, 0);
  CHECK(!take(h, 1.5) && std::abs(out[1] / out[0] - 128. / 36) < .01);
  nb_stills_close(h);
}

// A paused seek on a silent mono file must settle without any video ticks.
// Only the Windows host CI binary runs this test.
static void audio_seek(int64_t app) {
  if (!system_library(L"mfplat.dll") || !system_library(L"mfmediaengine.dll")) return;
  wchar_t dir[MAX_PATH]{}, file[MAX_PATH]{};
  CHECK(GetTempPathW(MAX_PATH, dir) && GetTempFileNameW(dir, L"nba", 0, file));
  const std::wstring path = std::wstring(file) + L".wav";
  CHECK(MoveFileW(file, path.c_str()));
  const HANDLE out = CreateFileW(path.c_str(), GENERIC_WRITE, 0, nullptr, TRUNCATE_EXISTING,
                                 FILE_ATTRIBUTE_NORMAL, nullptr);
  CHECK(out != INVALID_HANDLE_VALUE);
  const unsigned char silent[16044] = {
    'R','I','F','F', 0xa4,0x3e,0,0, 'W','A','V','E', 'f','m','t',' ',
    16,0,0,0, 1,0,1,0, 0x40,0x1f,0,0, 0x80,0x3e,0,0, 2,0,16,0,
    'd','a','t','a', 0x80,0x3e,0,0
  };
  DWORD written = 0;
  CHECK(WriteFile(out, silent, sizeof(silent), &written, nullptr) && written == sizeof(silent));
  CloseHandle(out);
  const auto player = nb_track_open(app, path.c_str(), static_cast<int32_t>(path.size()));
  CHECK(player && video(player)->audio);
  nb_video_control(player, 0, 0.0, 1.0);
  ticks = 0;
  nb_video_seek(player, 1, 0.25);
  double sample[8]{};
  int error = 0;
  for (int i = 0; i < 500 && sample[4] != 1 && !error; ++i) {
    if (!i || nb_video_changed(player, 16)) error = nb_video_sample(player, sample);
    Sleep(10);
  }
  // Hosted runners have no sound output, so there this checks the error an app gets instead.
  const bool silent_machine = waveOutGetNumDevs() == 0;
  const bool expected = silent_machine ? error == 6
      : !error && ticks == 0 && sample[4] == 1 && sample[5] == 0 && std::abs(sample[2] - 0.25) < 0.05;
  if (!expected) diagnose(player);
  CHECK(expected);
  nb_video_changed(player, 16);
  nb_video_close(player);
  Sleep(40);
  DeleteFileW(path.c_str());
  puts(silent_machine ? "Media Engine audio: no sound output reported as such"
                      : "Media Engine audio: paused seek without frame server passed");
}

static void external_frames(int64_t app) {
  auto gpu = nb_win_surface_device(app);
  D3D11_TEXTURE2D_DESC d{};
  d.Width = 320;
  d.Height = 180;
  d.MipLevels = d.ArraySize = d.SampleDesc.Count = 1;
  d.Format = DXGI_FORMAT_B8G8R8A8_UNORM;
  d.BindFlags = D3D11_BIND_RENDER_TARGET | D3D11_BIND_SHADER_RESOURCE;
  d.MiscFlags = D3D11_RESOURCE_MISC_SHARED_NTHANDLE | D3D11_RESOURCE_MISC_SHARED_KEYEDMUTEX;
  ComPtr<ID3D11Texture2D> src;
  ComPtr<IDXGIResource1> resource;
  ComPtr<IDXGIKeyedMutex> mutex;
  CHECK(SUCCEEDED(gpu->CreateTexture2D(&d, nullptr, &src)));
  CHECK(SUCCEEDED(src.As(&resource)) && SUCCEEDED(src.As(&mutex)));
  HANDLE handle = nullptr;
  CHECK(SUCCEEDED(resource->CreateSharedHandle(nullptr, DXGI_SHARED_RESOURCE_READ |
      DXGI_SHARED_RESOURCE_WRITE, nullptr, &handle)));
  int status = -1;
  auto done = [](void *ctx, int32_t result) { *static_cast<int *>(ctx) = result; };
  auto writer = nb_frames_new(app, 320, 180);
  ComPtr<ID3D10Multithread> protection;
  CHECK(writer && SUCCEEDED(gpu.As(&protection)) && protection->GetMultithreadProtected());
  CHECK(mutex->AcquireSync(0, 0) == S_OK);
  CHECK(nb_frames_offer(writer, 1, NB_FRAME_D3D, handle, done, &status) == NB_FRAME_BUSY);
  nb_frames_close(writer);
  CHECK(status == -1);
  std::vector<UINT> pixels(320 * 180, 0xff0000ffU);
  std::fill_n(pixels.begin(), 320 * 90, 0xffff0000U);
  ComPtr<ID3D11DeviceContext> context;
  gpu->GetImmediateContext(&context);
  context->UpdateSubresource(src.Get(), 0, nullptr, pixels.data(), 1280, 0);
  CHECK(mutex->ReleaseSync(1) == S_OK);
  writer = nb_frames_new(app, 319, 180);
  CHECK(nb_frames_offer(writer, 1, NB_FRAME_D3D, handle, done, &status) == NB_FRAME_SIZE);
  nb_frames_close(writer);
  writer = nb_frames_new(app, 320, 180);
  CHECK(nb_frames_offer(writer, 1, NB_FRAME_D3D, handle, done, &status) == NB_FRAME_OK);
  CHECK(nb_frames_offer(writer, 1, NB_FRAME_D3D, handle, done, &status) == NB_FRAME_LATE);
  uint32_t s[2];
  CHECK(nb_host_surface_create(app, 320, 180, NB_SURFACE_STORAGE_SHARED, s));
  CHECK(nb_frames_place(writer, s[0], s[1]) && status == NB_FRAME_OK);
  const int samples[][5] = {{10,10,255,0,0},{300,150,0,0,255}};
  CHECK(check_video_pixels(app, s, samples, 2));
  // While WARP submits the previous picture, a worker opens a shared handle.
  std::atomic<int> returned{0};
  std::thread producer([&] {
    auto signal = [](void *ctx, int32_t result) {
      CHECK(result == NB_FRAME_OK);
      ++*static_cast<std::atomic<int> *>(ctx);
    };
    for (int i=0; i<200; ++i) {
      while (returned.load() != i) Sleep(1);
      CHECK(mutex->AcquireSync(0, 5000) == S_OK);
      CHECK(mutex->ReleaseSync(1) == S_OK);
      CHECK(nb_frames_offer(writer, uint64_t(i)+2, NB_FRAME_D3D, handle, signal, &returned) == NB_FRAME_OK);
    }
  });
  ULONGLONG until = GetTickCount64()+30000;
  while (returned.load() < 200) {
    CHECK(GetTickCount64() < until);
    CHECK(check_video_pixels(app, s, samples, 2));
    if (nb_frames_poll(writer)) nb_frames_place(writer,s[0],s[1]);
  }
  producer.join();
  CHECK(mutex->AcquireSync(0, 1000) == S_OK);
  CHECK(mutex->ReleaseSync(1) == S_OK);
  CHECK(nb_frames_offer(writer, 202, NB_FRAME_D3D, handle, done, &status) == NB_FRAME_OK);
  CloseHandle(handle);
  nb_frames_close(writer);
  CHECK(status == NB_FRAME_DROPPED && mutex->AcquireSync(0, 1000) == S_OK);
  CHECK(mutex->ReleaseSync(0) == S_OK);
  std::reverse(pixels.begin(),pixels.end());
  std::vector<BYTE> bgra;
  CHECK(!unpack(reinterpret_cast<BYTE *>(pixels.data()), 8, 320, 180, -1280, bgra));
  CHECK(unpack(reinterpret_cast<BYTE *>(pixels.data()), 320*180*4, 320, 180, -1280, bgra));
  writer = nb_frames_new(app,320,180);
  CHECK(nb_win_camera_frame(writer, 1, bgra.data(), 320, 180));
  std::fill(bgra.begin(), bgra.end(), BYTE{0});
  CHECK(nb_frames_place(writer,s[0],s[1]));
  nb_frames_close(writer);
  CHECK(check_video_pixels(app,s,samples,2));
  puts("WIN_FAKE_CAMERA_PASS");
  nb_host_surface_destroy(app, s[0], s[1]);
}

int main() {
  CHECK(SUCCEEDED(CoInitializeEx(nullptr, COINIT_MULTITHREADED)));
  const int64_t app = nb_host_app_create_warp();
  CHECK(app && nb_host_app_is_warp(app));
  external_frames(app);
  decode(app);
  pictures(app);
  audio_seek(app);
  nb_host_app_destroy(app);
  CoUninitialize();
  puts("WIN_VIDEO_TEST_PASS");
}
