#import "nb_internal.h"
#import <AppKit/AppKit.h>

// macOS implementations of the Apple-shared SF Symbol hooks and Group 2 shell capabilities
// (`docs/phase4-spec.md` §1.3 & §3.2).

static NSFontWeight nb_font_weight_for_index(int32_t weight) {
  switch (weight) {
    case 1:
      return NSFontWeightMedium;
    case 2:
      return NSFontWeightSemibold;
    case 3:
      return NSFontWeightBold;
    default:
      return NSFontWeightRegular;
  }
}

static NSImage *nb_sf_symbol_image(NSString *name, float point_size_pt, int32_t weight) {
  NSImage *baseImg = [NSImage imageWithSystemSymbolName:name accessibilityDescription:nil];
  if (baseImg == nil) {
    return nil;
  }
  NSImageSymbolConfiguration *cfg = [NSImageSymbolConfiguration
      configurationWithPointSize:(CGFloat)point_size_pt
                          weight:nb_font_weight_for_index(weight)];
  NSImage *img = (cfg != nil) ? [baseImg imageWithSymbolConfiguration:cfg] : baseImg;
  return (img != nil) ? img : baseImg;
}

BOOL nb_apple_measure_sf_symbol(
    NSString *name, float point_size_pt, int32_t weight, double *out_w_pt, double *out_h_pt) {
  NSImage *img = nb_sf_symbol_image(name, point_size_pt, weight);
  if (img == nil) {
    return NO;
  }
  NSSize sz = img.size;
  *out_w_pt = (double)sz.width;
  *out_h_pt = (double)sz.height;
  return YES;
}

BOOL nb_apple_rasterize_sf_symbol_rgba(
    NSString *name, float point_size_pt, int32_t weight, CGContextRef rgba_ctx, CGRect dst_rect) {
  NSImage *img = nb_sf_symbol_image(name, point_size_pt, weight);
  if (img == nil || rgba_ctx == NULL) {
    return NO;
  }
  NSGraphicsContext *ngc = [NSGraphicsContext graphicsContextWithCGContext:rgba_ctx flipped:NO];
  [NSGraphicsContext saveGraphicsState];
  [NSGraphicsContext setCurrentContext:ngc];
  [img drawInRect:NSRectFromCGRect(dst_rect)
         fromRect:NSZeroRect
        operation:NSCompositingOperationCopy
         fraction:1.0];
  [NSGraphicsContext restoreGraphicsState];
  return YES;
}

uint32_t nb_host_shell_caps(int64_t app_handle) {
  (void)app_handle;
  return NB_SHELLCAP_MULTI_WINDOW |
         NB_SHELLCAP_NATIVE_MENUBAR |
         NB_SHELLCAP_AUX_PANEL |
         NB_SHELLCAP_SYSTEM_FILE_DIALOG |
         NB_SHELLCAP_HOVER_POINTER |
         NB_SHELLCAP_SF_SYMBOLS |
         NB_SHELLCAP_SYNC_CLIPBOARD |
         NB_SHELLCAP_RELIABLE_AX_DETECTION |
         NB_SHELLCAP_NBAX_V2 |
         NB_SHELLCAP_NBAX_V3 |
         NB_SHELLCAP_NBAX_V4 |
         NB_SHELLCAP_NBAX_V5 |
         NB_SHELLCAP_NBAX_V6;
}

uint32_t nb_host_primary_mod(int64_t app_handle) {
  (void)app_handle;
  return NB_MOD_META;
}
