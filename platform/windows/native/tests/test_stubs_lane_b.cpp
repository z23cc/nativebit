// Lane B headless test stubs for the Lane A (D3D11 / DirectWrite) surface used by
// nb_win_window.cpp / nb_win_ledger.cpp. Follows the frozen cross-lane contract:
// app_create sets ui_thread_id + nb_win_ledger_init; app_destroy runs
// nb_win_window_cleanup_all_on_app_destroy then nb_win_ledger_shutdown; submit_ext returns
// NB_SUBMIT_ACCEPTED and fires the TSF/UIA accepted hooks outside every lock.

#ifndef _CRT_SECURE_NO_WARNINGS
#define _CRT_SECURE_NO_WARNINGS
#endif
#ifndef _WIN32_WINNT
#define _WIN32_WINNT 0x0A00
#endif

#include "../nb_win_internal.h"

int32_t g_nb_test_stub_resize_calls = 0;
int32_t g_nb_test_stub_submit_calls = 0;

extern "C" {

int64_t nb_host_app_create(void) {
  NbWinAppContext *app = new NbWinAppContext();
  app->ui_thread_id = GetCurrentThreadId();
  nb_win_ledger_init(app);
  return static_cast<int64_t>(reinterpret_cast<uintptr_t>(app));
}

int64_t nb_host_app_create_warp(void) {
  const int64_t h = nb_host_app_create();
  reinterpret_cast<NbWinAppContext *>(static_cast<uintptr_t>(h))->force_warp = true;
  return h;
}

void nb_host_app_destroy(int64_t app_handle) {
  NbWinAppContext *app = reinterpret_cast<NbWinAppContext *>(static_cast<uintptr_t>(app_handle));
  if (app == nullptr) return;
  nb_win_window_cleanup_all_on_app_destroy(app);
  nb_win_ledger_shutdown(app);
  delete app;
}

}  // extern "C"

void nb_win_fonts_changed() {}

bool nb_win_d3d11_window_attach(NbWinWindowContext *win) { return win != nullptr; }

void nb_win_d3d11_window_detach(NbWinWindowContext *win) { (void)win; }

void nb_win_d3d11_window_on_resize(NbWinWindowContext *win, int32_t width_px, int32_t height_px) {
  (void)win;
  (void)width_px;
  (void)height_px;
  g_nb_test_stub_resize_calls += 1;
}

int32_t nb_win_d3d11_window_submit_ext(
    NbWinWindowContext *win,
    const uint8_t *base_bytes,
    int32_t base_len,
    const uint8_t *sidecar_bytes,
    int32_t sidecar_len) {
  (void)base_bytes;
  (void)base_len;
  (void)sidecar_bytes;
  (void)sidecar_len;
  if (win == nullptr) return NB_SUBMIT_RETRY;
  g_nb_test_stub_submit_calls += 1;
  nb_win_tsf_on_frame_accepted(win);
  nb_win_uia_on_frame_accepted(win);
  return NB_SUBMIT_ACCEPTED;
}
