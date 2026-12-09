#import "nb_internal.h"
#import <AppKit/AppKit.h>
#import <QuartzCore/CAMetalLayer.h>
#include <math.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>

// Binary event ring encoders strictly matching engine/events.mbt (Little-Endian, 4B aligned).
#define NB_WAKE_EVENT_SUBTYPE ((short)0x4E42)

// Main-thread process-wide re-entrancy guard preventing any AppContext from re-entering
// NSApp event pumping while a live-resize tick callback is executing.
static BOOL g_nb_in_live_resize_tick = NO;

static void nb_append_u16_le(NSMutableData *buf, uint16_t v) {
  uint8_t b[2] = {(uint8_t)(v & 0xFFU), (uint8_t)((v >> 8) & 0xFFU)};
  [buf appendBytes:b length:2];
}

static void nb_append_u32_le(NSMutableData *buf, uint32_t v) {
  uint8_t b[4] = {
      (uint8_t)(v & 0xFFU),
      (uint8_t)((v >> 8) & 0xFFU),
      (uint8_t)((v >> 16) & 0xFFU),
      (uint8_t)((v >> 24) & 0xFFU),
  };
  [buf appendBytes:b length:4];
}

static void nb_append_u64_le(NSMutableData *buf, uint64_t v) {
  nb_append_u32_le(buf, (uint32_t)(v & 0xFFFFFFFFULL));
  nb_append_u32_le(buf, (uint32_t)((v >> 32) & 0xFFFFFFFFULL));
}

static void nb_append_f32_le(NSMutableData *buf, float f) {
  uint32_t bits = 0;
  if (!isfinite(f)) {
    f = 0.0f;
  }
  memcpy(&bits, &f, sizeof(uint32_t));
  nb_append_u32_le(buf, bits);
}

static void nb_event_append_header(
    NbAppContext *app, uint16_t kind, uint16_t byte_len, uint32_t win_id, uint64_t now_ns) {
  NSMutableData *buf = app.eventBuffer;
  nb_append_u16_le(buf, kind);
  nb_append_u16_le(buf, byte_len);
  nb_append_u32_le(buf, win_id);
  nb_append_u64_le(buf, now_ns);
  // Run-loop callbacks (occlusion, appearance, timers) that append records during a blocking
  // nextEventMatchingMask: call do not wake it on their own; post one dummy wake event.
  if (app.pumpBlocking) {
    app.pumpBlocking = NO;
    NSEvent *wake = [NSEvent otherEventWithType:NSEventTypeApplicationDefined
                                       location:NSZeroPoint
                                  modifierFlags:0
                                      timestamp:0
                                   windowNumber:0
                                        context:nil
                                        subtype:NB_WAKE_EVENT_SUBTYPE
                                          data1:0
                                          data2:0];
    if (wake != nil) {
      [NSApp postEvent:wake atStart:NO];
    }
  }
}

static void nb_event_append_pointer(
    NbAppContext *app,
    uint32_t win_id,
    uint64_t now_ns,
    uint32_t seq_id,
    uint8_t phase,
    uint8_t button,
    uint16_t modifiers,
    float x_pt,
    float y_pt) {
  if (app == nil) return;
  NSMutableData *buf = app.eventBuffer;
  nb_event_append_header(app, 1U, 32U, win_id, now_ns);
  nb_append_u32_le(buf, seq_id);
  uint8_t pb[2] = {phase, button};
  [buf appendBytes:pb length:2];
  nb_append_u16_le(buf, modifiers);
  nb_append_f32_le(buf, x_pt);
  nb_append_f32_le(buf, y_pt);
}

static void nb_event_append_scroll(
    NbAppContext *app,
    uint32_t win_id,
    uint64_t now_ns,
    uint8_t scroll_phase,
    uint8_t momentum_phase,
    uint8_t precise,
    uint16_t modifiers,
    float x_pt,
    float y_pt,
    float dx_pt,
    float dy_pt) {
  if (app == nil) return;
  NSMutableData *buf = app.eventBuffer;
  nb_event_append_header(app, 2U, 40U, win_id, now_ns);
  uint8_t flags[4] = {scroll_phase, momentum_phase, precise ? 1U : 0U, 0U};
  [buf appendBytes:flags length:4];
  nb_append_u16_le(buf, modifiers);
  nb_append_u16_le(buf, 0U);
  nb_append_f32_le(buf, x_pt);
  nb_append_f32_le(buf, y_pt);
  nb_append_f32_le(buf, dx_pt);
  nb_append_f32_le(buf, dy_pt);
}

static void nb_event_append_key(
    NbAppContext *app,
    uint32_t win_id,
    uint64_t now_ns,
    uint32_t keycode,
    uint16_t modifiers,
    uint8_t key_phase,
    uint8_t composing_before,
    NSString *unmod_chars) {
  if (app == nil) return;
  NSUInteger ulen = (unmod_chars != nil) ? unmod_chars.length : 0;
  if (ulen > 1024U) {
    ulen = 1024U;
  }
  NSUInteger utf16_bytes = ulen * 2U;
  NSUInteger padded_bytes = (utf16_bytes + 3U) & ~(NSUInteger)3;
  uint16_t record_len = (uint16_t)(16U + 12U + padded_bytes);

  NSMutableData *buf = app.eventBuffer;
  nb_event_append_header(app, 3U, record_len, win_id, now_ns);
  nb_append_u32_le(buf, keycode);
  nb_append_u16_le(buf, modifiers);
  uint8_t kf[2] = {key_phase, composing_before ? 1U : 0U};
  [buf appendBytes:kf length:2];
  nb_append_u16_le(buf, (uint16_t)ulen);
  nb_append_u16_le(buf, 0U); // interp_count = 0 in M1.1 (frozen ABI envelope for M1.2 IME)
  if (ulen > 0) {
    uint16_t *u16 = (uint16_t *)malloc(utf16_bytes);
    if (u16 != NULL) {
      [unmod_chars getCharacters:u16 range:NSMakeRange(0, ulen)];
      for (NSUInteger i = 0; i < ulen; i++) {
        nb_append_u16_le(buf, u16[i]);
      }
      free(u16);
    } else {
      for (NSUInteger i = 0; i < ulen; i++) {
        nb_append_u16_le(buf, 0U);
      }
    }
  }
  if (padded_bytes > utf16_bytes) {
    uint8_t zeros[4] = {0};
    [buf appendBytes:zeros length:(padded_bytes - utf16_bytes)];
  }
}

static void nb_event_append_signal(
    NbAppContext *app,
    uint32_t win_id,
    uint64_t now_ns,
    uint32_t skind,
    uint32_t arg0,
    float arg1,
    float arg2) {
  if (app == nil) return;
  NSMutableData *buf = app.eventBuffer;
  nb_event_append_header(app, 4U, 32U, win_id, now_ns);
  nb_append_u32_le(buf, skind);
  nb_append_u32_le(buf, arg0);
  nb_append_f32_le(buf, arg1);
  nb_append_f32_le(buf, arg2);
}

static uint16_t nb_modifiers_from_ns(NSEventModifierFlags flags) {
  uint16_t m = 0;
  if (flags & NSEventModifierFlagShift) m |= 1U;
  if (flags & NSEventModifierFlagControl) m |= 2U;
  if (flags & NSEventModifierFlagOption) m |= 4U;
  if (flags & NSEventModifierFlagCommand) m |= 8U;
  return m;
}

static uint8_t nb_scroll_phase_from_ns(NSEventPhase phase) {
  switch (phase) {
    case NSEventPhaseBegan:
      return 1U;
    case NSEventPhaseChanged:
      return 2U;
    case NSEventPhaseEnded:
      return 3U;
    case NSEventPhaseCancelled:
      return 4U;
    default:
      return 0U;
  }
}

static uint8_t nb_momentum_phase_from_ns(NSEventPhase phase) {
  switch (phase) {
    case NSEventPhaseBegan:
      return 1U;
    case NSEventPhaseChanged:
      return 2U;
    case NSEventPhaseEnded:
    case NSEventPhaseCancelled:
      return 3U;
    default:
      return 0U;
  }
}

@class NbMetalView;
@class NbWindowDelegate;

@interface NbWindowContext : NSObject
@property(nonatomic, strong) NbAppContext *app;
@property(nonatomic, assign) uint32_t windowId;
@property(nonatomic, strong) NSWindow *nsWindow;
@property(nonatomic, strong) NbMetalView *metalView;
@property(nonatomic, strong) NbWindowDelegate *delegate;
// Independent active capture seq_id per physical buttonNumber (0, 1, 2, 3, ...)
// so chording any combination of mouse buttons (including Aux button 2 & 3) never clobbers seqs.
@property(nonatomic, strong) NSMutableDictionary<NSNumber *, NSNumber *> *activePointerSeqs;
@property(nonatomic, assign) int32_t widthPx;
@property(nonatomic, assign) int32_t heightPx;
@property(nonatomic, assign) float scaleFactor;
@property(nonatomic, assign) BOOL inLiveResize;
@property(nonatomic, assign) BOOL liveResizeDirty;
@property(nonatomic, assign) int32_t liveResizeLastSubmit;
@end

@interface NbMetalView : NSView
@property(nonatomic, weak) NbWindowContext *winCtx;
- (CAMetalLayer *)metalLayer;
- (void)syncDrawableMetricsAndEmit:(BOOL)emitSignal;
@end

@interface NbWindowDelegate : NSObject <NSWindowDelegate>
@property(nonatomic, weak) NbWindowContext *winCtx;
@end

@implementation NbWindowContext
- (instancetype)init {
  self = [super init];
  if (self) {
    _activePointerSeqs = [NSMutableDictionary dictionary];
  }
  return self;
}
@end

static uint8_t nb_wire_button_from_number(NSInteger buttonNumber) {
  if (buttonNumber <= 0) return 0U; // Primary
  if (buttonNumber == 1) return 1U; // Secondary
  return 2U;                        // Aux (middle, back, forward, ...)
}

@implementation NbMetalView

- (BOOL)isFlipped {
  return YES;
}

- (BOOL)acceptsFirstResponder {
  return YES;
}

- (CALayer *)makeBackingLayer {
  CAMetalLayer *layer = [CAMetalLayer layer];
  NbWindowContext *ctx = self.winCtx;
  if (ctx != nil && ctx.app != nil && ctx.app.device != nil) {
    layer.device = ctx.app.device;
  }
  layer.pixelFormat = MTLPixelFormatBGRA8Unorm_sRGB;
  layer.framebufferOnly = YES;
  layer.maximumDrawableCount = NB_UPLOAD_RING_SLOTS;
  layer.presentsWithTransaction = NO;
  layer.contentsGravity = kCAGravityTopLeft;
  return layer;
}

- (CAMetalLayer *)metalLayer {
  return (CAMetalLayer *)self.layer;
}

- (void)syncDrawableMetricsAndEmit:(BOOL)emitSignal {
  NbWindowContext *ctx = self.winCtx;
  if (ctx == nil) return;
  CGFloat scale = (self.window != nil && self.window.backingScaleFactor > 0.0)
                      ? self.window.backingScaleFactor
                      : 1.0;
  NSRect bounds = self.bounds;
  int32_t w_px = (int32_t)llround(bounds.size.width * scale);
  int32_t h_px = (int32_t)llround(bounds.size.height * scale);
  if (w_px < 1) w_px = 1;
  if (h_px < 1) h_px = 1;

  CAMetalLayer *layer = [self metalLayer];
  if (layer != nil) {
    if (layer.device == nil && ctx.app != nil) {
      layer.device = ctx.app.device;
    }
    layer.contentsScale = scale;
    layer.drawableSize = CGSizeMake((CGFloat)w_px, (CGFloat)h_px);
  }

  BOOL changed = (ctx.widthPx != w_px || ctx.heightPx != h_px ||
                  fabsf(ctx.scaleFactor - (float)scale) > 1e-4f);
  ctx.widthPx = w_px;
  ctx.heightPx = h_px;
  ctx.scaleFactor = (float)scale;

  if (changed && ctx.inLiveResize) {
    ctx.liveResizeDirty = YES;
  }

  if (emitSignal && changed && ctx.app != nil) {
    // engine/events.mbt ViewportChanged decodes arg0=u32 width_px, arg1=f32 height_px, arg2=f32 scale
    nb_event_append_signal(
        ctx.app, ctx.windowId, nb_host_now_ns(), 4U, (uint32_t)w_px, (float)h_px, (float)scale);
  }
}

- (void)setFrameSize:(NSSize)newSize {
  [super setFrameSize:newSize];
  [self syncDrawableMetricsAndEmit:YES];
}

- (void)viewDidChangeBackingProperties {
  [super viewDidChangeBackingProperties];
  [self syncDrawableMetricsAndEmit:YES];
}

- (void)viewDidChangeEffectiveAppearance {
  [super viewDidChangeEffectiveAppearance];
  NbWindowContext *ctx = self.winCtx;
  if (ctx == nil || ctx.app == nil) return;
  NSAppearanceName match = [self.effectiveAppearance
      bestMatchFromAppearancesWithNames:@[NSAppearanceNameAqua, NSAppearanceNameDarkAqua]];
  uint32_t is_dark = [match isEqualToString:NSAppearanceNameDarkAqua] ? 1U : 0U;
  nb_event_append_signal(ctx.app, ctx.windowId, nb_host_now_ns(), 0U, is_dark, 0.0f, 0.0f);
}

- (void)enqueuePointerFromEvent:(NSEvent *)event
                          phase:(uint8_t)phase
                   buttonNumber:(NSInteger)buttonNumber
                   useActiveSeq:(BOOL)useActiveSeq {
  NbWindowContext *ctx = self.winCtx;
  if (ctx == nil || ctx.app == nil) return;
  NSPoint pt = [self convertPoint:event.locationInWindow fromView:nil];
  uint16_t mods = nb_modifiers_from_ns(event.modifierFlags);
  uint8_t wire_btn = nb_wire_button_from_number(buttonNumber);
  NSNumber *key = @(buttonNumber);
  uint32_t seq_id = 0U;
  if (phase == 0U) { // Down
    seq_id = ctx.app.nextPointerSeqId++;
    if (seq_id == 0U) seq_id = ctx.app.nextPointerSeqId++;
    ctx.activePointerSeqs[key] = @(seq_id);
  } else if (phase == 1U) { // Move / Drag
    seq_id = useActiveSeq ? ctx.activePointerSeqs[key].unsignedIntValue : 0U;
  } else if (phase == 2U) { // Up
    seq_id = ctx.activePointerSeqs[key].unsignedIntValue;
    [ctx.activePointerSeqs removeObjectForKey:key];
  }
  nb_event_append_pointer(
      ctx.app, ctx.windowId, nb_host_now_ns(), seq_id, phase, wire_btn, mods,
      (float)pt.x, (float)pt.y);
}

- (void)mouseDown:(NSEvent *)event {
  [self enqueuePointerFromEvent:event phase:0U buttonNumber:0 useActiveSeq:YES];
}

- (void)mouseDragged:(NSEvent *)event {
  [self enqueuePointerFromEvent:event phase:1U buttonNumber:0 useActiveSeq:YES];
}

- (void)mouseUp:(NSEvent *)event {
  [self enqueuePointerFromEvent:event phase:2U buttonNumber:0 useActiveSeq:YES];
}

- (void)rightMouseDown:(NSEvent *)event {
  [self enqueuePointerFromEvent:event phase:0U buttonNumber:1 useActiveSeq:YES];
}

- (void)rightMouseDragged:(NSEvent *)event {
  [self enqueuePointerFromEvent:event phase:1U buttonNumber:1 useActiveSeq:YES];
}

- (void)rightMouseUp:(NSEvent *)event {
  [self enqueuePointerFromEvent:event phase:2U buttonNumber:1 useActiveSeq:YES];
}

- (void)otherMouseDown:(NSEvent *)event {
  NSInteger bn = (event.buttonNumber >= 2) ? event.buttonNumber : 2;
  [self enqueuePointerFromEvent:event phase:0U buttonNumber:bn useActiveSeq:YES];
}

- (void)otherMouseDragged:(NSEvent *)event {
  NSInteger bn = (event.buttonNumber >= 2) ? event.buttonNumber : 2;
  [self enqueuePointerFromEvent:event phase:1U buttonNumber:bn useActiveSeq:YES];
}

- (void)otherMouseUp:(NSEvent *)event {
  NSInteger bn = (event.buttonNumber >= 2) ? event.buttonNumber : 2;
  [self enqueuePointerFromEvent:event phase:2U buttonNumber:bn useActiveSeq:YES];
}

- (void)mouseMoved:(NSEvent *)event {
  [self enqueuePointerFromEvent:event phase:1U buttonNumber:0 useActiveSeq:NO];
}

- (void)scrollWheel:(NSEvent *)event {
  NbWindowContext *ctx = self.winCtx;
  if (ctx == nil || ctx.app == nil) return;
  NSPoint pt = [self convertPoint:event.locationInWindow fromView:nil];
  uint8_t sp = nb_scroll_phase_from_ns(event.phase);
  uint8_t mp = nb_momentum_phase_from_ns(event.momentumPhase);
  uint8_t precise = event.hasPreciseScrollingDeltas ? 1U : 0U;
  uint16_t mods = nb_modifiers_from_ns(event.modifierFlags);
  // macOS scrollingDeltaY < 0 moves content upward (increasing scroll_y in Y-down UI).
  float mult = precise ? 1.0f : 32.0f;
  float dx_pt = (float)(-event.scrollingDeltaX) * mult;
  float dy_pt = (float)(-event.scrollingDeltaY) * mult;
  nb_event_append_scroll(
      ctx.app, ctx.windowId, nb_host_now_ns(), sp, mp, precise, mods,
      (float)pt.x, (float)pt.y, dx_pt, dy_pt);
}

- (void)keyDown:(NSEvent *)event {
  NbWindowContext *ctx = self.winCtx;
  if (ctx == nil || ctx.app == nil) return;
  uint16_t mods = nb_modifiers_from_ns(event.modifierFlags);
  // Cmd+Q (pure Command modifier) routes cleanly through CloseRequested so MoonBit owns teardown.
  // Match layout 'q' for ASCII/Latin layouts (preserving Dvorak/Colemak), and fall back to
  // ANSI physical keyCode 12 ('Q') for non-Latin layouts (Cyrillic/Greek/Arabic/etc.).
  NSString *unmod = event.charactersIgnoringModifiers;
  unichar first_ch = (unmod != nil && unmod.length > 0) ? [unmod characterAtIndex:0] : 0;
  BOOL is_quit_key = (unmod != nil && [unmod.lowercaseString isEqualToString:@"q"]) ||
                     (first_ch >= 0x80 && event.keyCode == 12);
  if ((mods & 8U) != 0U && (mods & ~8U) == 0U && is_quit_key) {
    nb_event_append_signal(ctx.app, ctx.windowId, nb_host_now_ns(), 1U, 0U, 0.0f, 0.0f);
    return;
  }
  uint8_t kphase = event.isARepeat ? 2U : 0U;
  nb_event_append_key(
      ctx.app, ctx.windowId, nb_host_now_ns(), (uint32_t)event.keyCode, mods,
      kphase, 0U, event.charactersIgnoringModifiers);
}

- (void)keyUp:(NSEvent *)event {
  NbWindowContext *ctx = self.winCtx;
  if (ctx == nil || ctx.app == nil) return;
  uint16_t mods = nb_modifiers_from_ns(event.modifierFlags);
  nb_event_append_key(
      ctx.app, ctx.windowId, nb_host_now_ns(), (uint32_t)event.keyCode, mods,
      1U, 0U, event.charactersIgnoringModifiers);
}

@end

static void nb_live_resize_begin(NbWindowContext *ctx) {
  if (ctx == nil || ctx.app == nil || ctx.inLiveResize) {
    return;
  }
  ctx.inLiveResize = YES;
  ctx.liveResizeDirty = YES;
  ctx.liveResizeLastSubmit = -1;
  CAMetalLayer *layer = [ctx.metalView metalLayer];
  if (layer != nil) {
    layer.presentsWithTransaction = YES;
  }
  NbAppContext *app = ctx.app;
  app.liveResizeActiveCount += 1;
  if (app.liveResizeObserver == NULL) {
    __weak NbAppContext *weakApp = app;
    CFRunLoopObserverRef obs = CFRunLoopObserverCreateWithHandler(
        kCFAllocatorDefault,
        kCFRunLoopBeforeWaiting,
        true,
        0, // Execute before CoreAnimation's CA::Transaction::commit (order 2000000)
        ^(CFRunLoopObserverRef observer, CFRunLoopActivity activity) {
          (void)observer;
          (void)activity;
          NbAppContext *strongApp = weakApp;
          if (strongApp == nil || g_nb_in_live_resize_tick ||
              strongApp.liveResizeCallback == NULL) {
            return;
          }
          NSMutableArray<NbWindowContext *> *dirtyWins = [NSMutableArray array];
          for (NbWindowContext *w in strongApp.windows.allValues) {
            if (w.inLiveResize && w.liveResizeDirty) {
              w.liveResizeLastSubmit = -1;
              [dirtyWins addObject:w];
            }
          }
          if (dirtyWins.count == 0) {
            return;
          }
          NSUInteger before_ev_len = strongApp.eventBuffer.length;
          int64_t app_handle = (int64_t)(uintptr_t)(__bridge void *)strongApp;
          g_nb_in_live_resize_tick = YES;
          strongApp.liveResizeCallback(app_handle);
          g_nb_in_live_resize_tick = NO;
          NSUInteger after_ev_len = strongApp.eventBuffer.length;
          BOOL has_more_events = (after_ev_len > 0 && after_ev_len < before_ev_len);

          BOOL needRetryTimer = NO;
          for (NbWindowContext *w in dirtyWins) {
            if (!w.inLiveResize) {
              continue;
            }
            if (w.liveResizeLastSubmit == NB_SUBMIT_ACCEPTED) {
              if (has_more_events) {
                needRetryTimer = YES;
              } else {
                w.liveResizeDirty = NO;
              }
            } else if (w.liveResizeLastSubmit == NB_SUBMIT_RETRY ||
                       w.liveResizeLastSubmit == NB_SUBMIT_NEED_FULL ||
                       w.liveResizeLastSubmit == NB_SUBMIT_NEED_RESHAPE) {
              // Keep liveResizeDirty=YES and wake NSEventTrackingRunLoopMode after 8ms so a
              // transient upload-ring stall never drops the final resize frame while holding border.
              needRetryTimer = YES;
            } else if (has_more_events) {
              // Caller partially drained a large event burst; schedule follow-up tick so a
              // trailing ViewportChanged behind mouseMoved is never stranded.
              needRetryTimer = YES;
            } else {
              // MoonBit skipped submission (e.g. occluded / no dirty flags): do not busy-loop.
              w.liveResizeDirty = NO;
            }
          }
          if (needRetryTimer && strongApp.liveResizeRetryTimer == nil &&
              strongApp.liveResizeActiveCount > 0) {
            NSTimer *t = [NSTimer timerWithTimeInterval:0.008
                                                repeats:NO
                                                  block:^(NSTimer *timer) {
                                                    (void)timer;
                                                    NbAppContext *a = weakApp;
                                                    if (a != nil) {
                                                      a.liveResizeRetryTimer = nil;
                                                    }
                                                  }];
            strongApp.liveResizeRetryTimer = t;
            [[NSRunLoop mainRunLoop] addTimer:t forMode:NSEventTrackingRunLoopMode];
          }
        });
    if (obs != NULL) {
      app.liveResizeObserver = obs;
      CFRunLoopAddObserver(
          CFRunLoopGetMain(), obs, (__bridge CFStringRef)NSEventTrackingRunLoopMode);
    }
  }
}

static void nb_live_resize_end(NbWindowContext *ctx) {
  if (ctx == nil || !ctx.inLiveResize) {
    return;
  }
  ctx.inLiveResize = NO;
  ctx.liveResizeDirty = NO;
  ctx.liveResizeLastSubmit = -1;
  CAMetalLayer *layer = [ctx.metalView metalLayer];
  if (layer != nil) {
    layer.presentsWithTransaction = NO;
  }
  NbAppContext *app = ctx.app;
  if (app != nil) {
    if (app.liveResizeActiveCount > 0) {
      app.liveResizeActiveCount -= 1;
    }
    if (app.liveResizeActiveCount == 0) {
      if (app.liveResizeRetryTimer != nil) {
        [app.liveResizeRetryTimer invalidate];
        app.liveResizeRetryTimer = nil;
      }
      if (app.liveResizeObserver != NULL) {
        CFRunLoopObserverInvalidate(app.liveResizeObserver);
        CFRelease(app.liveResizeObserver);
        app.liveResizeObserver = NULL;
      }
    }
  }
}

@implementation NbWindowDelegate

- (void)windowWillStartLiveResize:(NSNotification *)notification {
  (void)notification;
  nb_live_resize_begin(self.winCtx);
}

- (void)windowDidEndLiveResize:(NSNotification *)notification {
  (void)notification;
  nb_live_resize_end(self.winCtx);
}

- (BOOL)windowShouldClose:(NSWindow *)sender {
  (void)sender;
  NbWindowContext *ctx = self.winCtx;
  if (ctx != nil && ctx.app != nil) {
    nb_event_append_signal(ctx.app, ctx.windowId, nb_host_now_ns(), 1U, 0U, 0.0f, 0.0f);
  }
  // Never destroy NSWindow behind MoonBit's back; MoonBit handles CloseRequested cleanly.
  return NO;
}

- (void)windowDidResize:(NSNotification *)notification {
  (void)notification;
  NbWindowContext *ctx = self.winCtx;
  if (ctx != nil && ctx.metalView != nil) {
    [ctx.metalView syncDrawableMetricsAndEmit:YES];
  }
}

- (void)windowDidChangeBackingProperties:(NSNotification *)notification {
  (void)notification;
  NbWindowContext *ctx = self.winCtx;
  if (ctx != nil && ctx.metalView != nil) {
    [ctx.metalView syncDrawableMetricsAndEmit:YES];
  }
}

- (void)windowDidChangeOcclusionState:(NSNotification *)notification {
  (void)notification;
  NbWindowContext *ctx = self.winCtx;
  if (ctx == nil || ctx.app == nil || ctx.nsWindow == nil) return;
  BOOL visible = (ctx.nsWindow.occlusionState & NSWindowOcclusionStateVisible) != 0;
  uint32_t skind = visible ? 3U : 2U; // 3=WindowExposed, 2=WindowOccluded
  nb_event_append_signal(ctx.app, ctx.windowId, nb_host_now_ns(), skind, 0U, 0.0f, 0.0f);
}

- (void)windowDidResignKey:(NSNotification *)notification {
  (void)notification;
  NbWindowContext *ctx = self.winCtx;
  if (ctx == nil || ctx.app == nil || ctx.activePointerSeqs.count == 0) return;
  NSArray<NSNumber *> *keys =
      [ctx.activePointerSeqs.allKeys sortedArrayUsingSelector:@selector(compare:)];
  for (NSNumber *k in keys) {
    uint32_t seq = ctx.activePointerSeqs[k].unsignedIntValue;
    if (seq != 0U) {
      uint8_t wire_btn = nb_wire_button_from_number(k.integerValue);
      nb_event_append_pointer(
          ctx.app, ctx.windowId, nb_host_now_ns(), seq, 3U, wire_btn, 0U, 0.0f, 0.0f);
    }
  }
  [ctx.activePointerSeqs removeAllObjects];
}

@end

static void nb_bootstrap_nsapp_if_needed(NbAppContext *app) {
  if (app == nil || app.appBootstrapped) {
    return;
  }
  NSApplication *nsapp = [NSApplication sharedApplication];
  [nsapp setActivationPolicy:NSApplicationActivationPolicyRegular];
  [nsapp finishLaunching];
  app.appBootstrapped = YES;
}

uint64_t nb_host_now_ns(void) {
  return clock_gettime_nsec_np(CLOCK_UPTIME_RAW);
}

int64_t nb_host_window_create(
    int64_t app_handle,
    const uint8_t *title_utf8,
    int32_t title_len,
    int32_t width_pt,
    int32_t height_pt) {
  if (app_handle == 0 || width_pt <= 0 || height_pt <= 0) {
    return 0;
  }
  @autoreleasepool {
    NbAppContext *app = (__bridge NbAppContext *)(void *)(uintptr_t)app_handle;
    os_unfair_lock_lock(&app->_lock);
    BOOL ok = [app ensurePipelinesReady];
    os_unfair_lock_unlock(&app->_lock);
    if (!ok) {
      return 0;
    }

    nb_bootstrap_nsapp_if_needed(app);

    NSString *title = @"NativeBit";
    if (title_utf8 != NULL && title_len > 0) {
      NSString *decoded = [[NSString alloc] initWithBytes:title_utf8
                                                   length:(NSUInteger)title_len
                                                 encoding:NSUTF8StringEncoding];
      if (decoded != nil) {
        title = decoded;
      }
    }

    NSWindowStyleMask style = NSWindowStyleMaskTitled |
                              NSWindowStyleMaskClosable |
                              NSWindowStyleMaskMiniaturizable |
                              NSWindowStyleMaskResizable;
    NSRect frame = NSMakeRect(0, 0, (CGFloat)width_pt, (CGFloat)height_pt);
    NSWindow *nsWin = [[NSWindow alloc] initWithContentRect:frame
                                                  styleMask:style
                                                    backing:NSBackingStoreBuffered
                                                      defer:NO];
    if (nsWin == nil) {
      return 0;
    }
    [nsWin setReleasedWhenClosed:NO];
    [nsWin setTitle:title];
    [nsWin setAcceptsMouseMovedEvents:YES];
    [nsWin center];

    uint32_t wid = app.nextWindowId++;
    if (wid == 0U) {
      wid = app.nextWindowId++;
    }

    NbWindowContext *ctx = [[NbWindowContext alloc] init];
    ctx.app = app;
    ctx.windowId = wid;
    ctx.nsWindow = nsWin;

    NbMetalView *view = [[NbMetalView alloc] initWithFrame:frame];
    view.winCtx = ctx;
    view.layerContentsPlacement = NSViewLayerContentsPlacementTopLeft;
    view.wantsLayer = YES;
    ctx.metalView = view;

    NbWindowDelegate *del = [[NbWindowDelegate alloc] init];
    del.winCtx = ctx;
    ctx.delegate = del;

    [nsWin setDelegate:del];
    [nsWin setContentView:view];
    [nsWin makeFirstResponder:view];
    [view syncDrawableMetricsAndEmit:NO];

    app.windows[@(wid)] = ctx;
    return (int64_t)(uintptr_t)CFBridgingRetain(ctx);
  }
}

void nb_host_window_show(int64_t window_handle) {
  if (window_handle == 0) {
    return;
  }
  @autoreleasepool {
    NbWindowContext *ctx = (__bridge NbWindowContext *)(void *)(uintptr_t)window_handle;
    if (ctx.nsWindow != nil) {
      [ctx.nsWindow makeKeyAndOrderFront:nil];
      [NSApp activateIgnoringOtherApps:YES];
      if (ctx.metalView != nil) {
        [ctx.metalView syncDrawableMetricsAndEmit:NO];
      }
    }
  }
}

void nb_host_window_destroy(int64_t window_handle) {
  if (window_handle == 0) {
    return;
  }
  @autoreleasepool {
    NbWindowContext *ctx = (__bridge NbWindowContext *)(void *)(uintptr_t)window_handle;
    nb_live_resize_end(ctx);
    if (ctx.app != nil) {
      [ctx.app.windows removeObjectForKey:@(ctx.windowId)];
    }
    if (ctx.nsWindow != nil) {
      [ctx.nsWindow setDelegate:nil];
      [ctx.nsWindow orderOut:nil];
      [ctx.nsWindow close];
      ctx.nsWindow = nil;
    }
    if (ctx.metalView != nil) {
      ctx.metalView.winCtx = nil;
      ctx.metalView = nil;
    }
    ctx.delegate = nil;
    CFTypeRef ref = (CFTypeRef)(uintptr_t)window_handle;
    CFRelease(ref);
  }
}

uint32_t nb_host_window_id(int64_t window_handle) {
  if (window_handle == 0) {
    return 0U;
  }
  @autoreleasepool {
    NbWindowContext *ctx = (__bridge NbWindowContext *)(void *)(uintptr_t)window_handle;
    return ctx.windowId;
  }
}

int32_t nb_host_window_get_metrics(
    int64_t window_handle, int32_t *out_px_wh, float *out_scale) {
  if (window_handle == 0 || out_px_wh == NULL || out_scale == NULL) {
    return 0;
  }
  @autoreleasepool {
    NbWindowContext *ctx = (__bridge NbWindowContext *)(void *)(uintptr_t)window_handle;
    if (ctx.metalView != nil) {
      [ctx.metalView syncDrawableMetricsAndEmit:NO];
    }
    out_px_wh[0] = ctx.widthPx;
    out_px_wh[1] = ctx.heightPx;
    out_scale[0] = (ctx.scaleFactor > 0.0f) ? ctx.scaleFactor : 1.0f;
    return 1;
  }
}

int32_t nb_host_window_submit(
    int64_t window_handle, const uint8_t *packet_bytes, int32_t packet_len) {
  if (window_handle == 0) {
    return NB_SUBMIT_RETRY;
  }
  @autoreleasepool {
    NbWindowContext *ctx = (__bridge NbWindowContext *)(void *)(uintptr_t)window_handle;
    if (ctx.app == nil || ctx.metalView == nil) {
      return NB_SUBMIT_RETRY;
    }
    CAMetalLayer *layer = [ctx.metalView metalLayer];
    if (layer == nil) {
      return NB_SUBMIT_RETRY;
    }
    int32_t expected_w = (int32_t)llround(layer.drawableSize.width);
    int32_t expected_h = (int32_t)llround(layer.drawableSize.height);
    if (expected_w <= 0) expected_w = ctx.widthPx;
    if (expected_h <= 0) expected_h = ctx.heightPx;
    float expected_scale = (float)layer.contentsScale;
    if (!(expected_scale > 0.0f)) {
      expected_scale = (ctx.scaleFactor > 0.0f) ? ctx.scaleFactor : 1.0f;
    }
    // Validate packet dimensions, backing scale, and FULL_CLEAR before acquiring a drawable.
    int32_t precheck = nb_metal_precheck_window_packet(
        packet_bytes, packet_len, expected_w, expected_h, expected_scale);
    if (precheck != NB_SUBMIT_ACCEPTED) {
      ctx.liveResizeLastSubmit = precheck;
      return precheck;
    }
    id<CAMetalDrawable> drawable = [layer nextDrawable];
    if (drawable == nil || drawable.texture == nil) {
      ctx.liveResizeLastSubmit = NB_SUBMIT_RETRY;
      return NB_SUBMIT_RETRY;
    }
    int32_t dw = (int32_t)drawable.texture.width;
    int32_t dh = (int32_t)drawable.texture.height;
    BOOL present_with_tx = ctx.inLiveResize && layer.presentsWithTransaction;
    int32_t res = nb_metal_submit_to_texture(
        ctx.app, drawable.texture, drawable, dw, dh, expected_scale,
        present_with_tx, packet_bytes, packet_len, nil);
    ctx.liveResizeLastSubmit = res;
    return res;
  }
}

void nb_host_set_live_resize_callback(int64_t app_handle, NbLiveResizeCallback cb) {
  if (app_handle == 0) {
    return;
  }
  @autoreleasepool {
    NbAppContext *app = (__bridge NbAppContext *)(void *)(uintptr_t)app_handle;
    app.liveResizeCallback = cb;
  }
}

void nb_host_clear_live_resize_callback(int64_t app_handle) {
  nb_host_set_live_resize_callback(app_handle, NULL);
}

int32_t nb_host_poll_events(
    int64_t app_handle, int32_t wait_ms, uint8_t *out_buf, int32_t out_cap) {
  if (app_handle == 0 || out_buf == NULL || out_cap < 0) {
    return NB_POLL_ERROR;
  }
  @autoreleasepool {
    NbAppContext *app = (__bridge NbAppContext *)(void *)(uintptr_t)app_handle;
    if (app.appBootstrapped && !g_nb_in_live_resize_tick) {
      if (app.eventBuffer.length == 0 && wait_ms != 0) {
        NSDate *until = (wait_ms < 0)
                            ? [NSDate distantFuture]
                            : [NSDate dateWithTimeIntervalSinceNow:((double)wait_ms / 1000.0)];
        app.pumpBlocking = YES;
        NSEvent *ev = [NSApp nextEventMatchingMask:NSEventMaskAny
                                         untilDate:until
                                            inMode:NSDefaultRunLoopMode
                                           dequeue:YES];
        app.pumpBlocking = NO;
        if (ev != nil &&
            !(ev.type == NSEventTypeApplicationDefined && ev.subtype == NB_WAKE_EVENT_SUBTYPE)) {
          [NSApp sendEvent:ev];
        }
      }
      // Drain all remaining queued AppKit events non-blockingly
      for (;;) {
        NSEvent *ev = [NSApp nextEventMatchingMask:NSEventMaskAny
                                         untilDate:nil
                                            inMode:NSDefaultRunLoopMode
                                           dequeue:YES];
        if (ev == nil) {
          break;
        }
        if (ev.type == NSEventTypeApplicationDefined && ev.subtype == NB_WAKE_EVENT_SUBTYPE) {
          continue;
        }
        [NSApp sendEvent:ev];
      }
      [NSApp updateWindows];
    }

    NSUInteger avail = app.eventBuffer.length;
    if (avail == 0) {
      return 0;
    }
    const uint8_t *src = (const uint8_t *)app.eventBuffer.bytes;
    NSUInteger copied = 0;
    while (copied + sizeof(NbEventHeader) <= avail) {
      uint16_t rec_len = (uint16_t)src[copied + 2] | ((uint16_t)src[copied + 3] << 8);
      if (rec_len < sizeof(NbEventHeader) || (rec_len % 4U) != 0U ||
          copied + (NSUInteger)rec_len > avail) {
        // Corrupted internal queue safety guard: drop remainder
        [app.eventBuffer setLength:0];
        return NB_POLL_ERROR;
      }
      if (copied + (NSUInteger)rec_len > (NSUInteger)out_cap) {
        if (copied == 0) {
          return NB_POLL_BUFFER_TOO_SMALL;
        }
        break;
      }
      copied += (NSUInteger)rec_len;
    }
    if (copied > 0) {
      memcpy(out_buf, src, copied);
      [app.eventBuffer replaceBytesInRange:NSMakeRange(0, copied) withBytes:NULL length:0];
    }
    return (int32_t)copied;
  }
}

int32_t nb_host_test_enqueue_sample_events(int64_t app_handle, uint32_t window_id) {
  if (app_handle == 0) {
    return 0;
  }
  @autoreleasepool {
    NbAppContext *app = (__bridge NbAppContext *)(void *)(uintptr_t)app_handle;
    uint64_t t = nb_host_now_ns();
    nb_event_append_pointer(app, window_id, t, 1U, 0U, 0U, 1U, 120.5f, 44.25f);
    nb_event_append_scroll(app, window_id, t + 1000ULL, 2U, 0U, 1U, 0U, 120.5f, 44.25f, 0.0f, 28.0f);
    nb_event_append_key(app, window_id, t + 2000ULL, 48U, 8U, 0U, 0U, @"🚀");
    nb_event_append_signal(app, window_id, t + 3000ULL, 4U, 1600U, 1200.0f, 2.0f);
    return 4;
  }
}
