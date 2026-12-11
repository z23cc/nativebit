// Minimal platform-hook stubs so the Apple-shared layer links standalone (macOS + iOS simulator)
// for `test_apple_shared_smoke` (`docs/phase4-spec.md` §3.2). No UI-toolkit framework allowed.

#import "platform/apple/native/nb_apple_internal.h"

int32_t g_nb_test_stub_surface_notifications = 0;
int32_t g_nb_test_stub_cleanup_calls = 0;

void nb_apple_cleanup_app_on_destroy(NbAppContext *app) {
  (void)app;
  g_nb_test_stub_cleanup_calls += 1;
}

void nb_apple_notify_surface_changed(NbAppContext *app) {
  (void)app;
  g_nb_test_stub_surface_notifications += 1;
}

BOOL nb_apple_measure_sf_symbol(
    NSString *name, float point_size_pt, int32_t weight, double *out_w_pt, double *out_h_pt) {
  (void)name;
  (void)point_size_pt;
  (void)weight;
  (void)out_w_pt;
  (void)out_h_pt;
  return NO;
}

BOOL nb_apple_rasterize_sf_symbol_rgba(
    NSString *name, float point_size_pt, int32_t weight, CGContextRef rgba_ctx, CGRect dst_rect) {
  (void)name;
  (void)point_size_pt;
  (void)weight;
  (void)rgba_ctx;
  (void)dst_rect;
  return NO;
}
