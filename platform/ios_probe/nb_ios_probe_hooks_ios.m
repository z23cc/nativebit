// iOS implementations of the 4 Apple-shared platform hooks (`platform/apple/native/nb_apple_internal.h`,
// `docs/phase4-spec.md` §3.2): SF Symbols via `UIImage systemImageNamed:`; the probe owns no
// windows, so the teardown/surface-change hooks only count calls.

#import "platform/apple/native/nb_apple_internal.h"
#import <UIKit/UIKit.h>

static _Atomic int32_t g_nb_ios_cleanup_calls = 0;
static _Atomic int32_t g_nb_ios_surface_notifications = 0;

void nb_apple_cleanup_app_on_destroy(NbAppContext *app) {
  (void)app;
  atomic_fetch_add(&g_nb_ios_cleanup_calls, 1);
}

void nb_apple_notify_surface_changed(NbAppContext *app) {
  (void)app;
  atomic_fetch_add(&g_nb_ios_surface_notifications, 1);
}

static UIImageSymbolWeight nb_ios_symbol_weight(int32_t weight) {
  switch (weight) {
    case 1:
      return UIImageSymbolWeightMedium;
    case 2:
      return UIImageSymbolWeightSemibold;
    case 3:
      return UIImageSymbolWeightBold;
    default:
      return UIImageSymbolWeightRegular;
  }
}

static UIImage *nb_ios_sf_symbol_image(NSString *name, float point_size_pt, int32_t weight) {
  UIImageSymbolConfiguration *cfg =
      [UIImageSymbolConfiguration configurationWithPointSize:(CGFloat)point_size_pt
                                                      weight:nb_ios_symbol_weight(weight)];
  return [UIImage systemImageNamed:name withConfiguration:cfg];
}

BOOL nb_apple_measure_sf_symbol(
    NSString *name, float point_size_pt, int32_t weight, double *out_w_pt, double *out_h_pt) {
  UIImage *img = nb_ios_sf_symbol_image(name, point_size_pt, weight);
  if (img == nil) {
    return NO;
  }
  *out_w_pt = (double)img.size.width;
  *out_h_pt = (double)img.size.height;
  return YES;
}

BOOL nb_apple_rasterize_sf_symbol_rgba(
    NSString *name, float point_size_pt, int32_t weight, CGContextRef rgba_ctx, CGRect dst_rect) {
  UIImage *img = nb_ios_sf_symbol_image(name, point_size_pt, weight);
  if (img == nil || rgba_ctx == NULL) {
    return NO;
  }
  // UIKit draws top-left-origin; the atlas context is a plain CG bitmap (row 0 = top, y-up CTM),
  // so flip the CTM around dst_rect before handing the context to UIKit.
  CGContextSaveGState(rgba_ctx);
  CGContextTranslateCTM(rgba_ctx, 0.0, 2.0 * dst_rect.origin.y + dst_rect.size.height);
  CGContextScaleCTM(rgba_ctx, 1.0, -1.0);
  UIGraphicsPushContext(rgba_ctx);
  [img drawInRect:dst_rect blendMode:kCGBlendModeCopy alpha:1.0];
  UIGraphicsPopContext();
  CGContextRestoreGState(rgba_ctx);
  return YES;
}
