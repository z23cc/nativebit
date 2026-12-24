// Owned by the window, without a second event ledger, text client or AX tree.
#ifndef NB_POPUP_FAIL
#define NB_POPUP_FAIL(step) 0
#endif

#ifndef NB_POPUP_TRACE
#define NB_POPUP_TRACE(path, event) ((void)0)
#endif

@interface NbPopupPanel : NSPanel
@property(nonatomic,weak) NbWindowContext *owner;
@property(nonatomic,strong) NbPresentTracker *tracker;
@property(nonatomic) uint64_t ticket;
@end

void nb_popup_finish(int64_t handle, int32_t count) {
  NbWindowContext *ctx = (__bridge NbWindowContext *)(void *)(uintptr_t)handle;
  ctx.popupShown = count;
  for (NSInteger i = (NSInteger)ctx.popupPanels.count - 1; i >= count; --i) {
    NbPopupPanel *p = ctx.popupPanels[i];
    p.ticket++;
    [p.parentWindow removeChildWindow:p];
    [p orderOut:nil];
    if (i >= count + 4) [ctx.popupPanels removeLastObject];
  }
  for (int i = 0; i < count; ++i) {
    NbPopupPanel *p = ctx.popupPanels[i];
    if (!p.parentWindow) [ctx.nsWindow addChildWindow:p ordered:NSWindowAbove];
    if (!p.visible) [p orderFront:nil];
  }
}

int32_t nb_popup_take_close(int64_t handle) {
  NbWindowContext *ctx = (__bridge NbWindowContext *)(void *)(uintptr_t)handle;
  int32_t closed = ctx.popupClose;
  ctx.popupClose = NO;
  return closed;
}

@implementation NbPopupPanel
- (BOOL)canBecomeKeyWindow { return NO; }
- (BOOL)canBecomeMainWindow { return NO; }
- (BOOL)isAccessibilityElement { return NO; }
- (NSArray *)accessibilityChildren { return @[]; }
- (id)accessibilityHitTest:(NSPoint)point { return [self.owner.metalView accessibilityHitTest:point]; }
- (id)accessibilityFocusedUIElement { return [self.owner.metalView accessibilityFocusedUIElement]; }

- (void)ownerChanged:(NSNotification *)note {
  NbWindowContext *ctx = self.owner;
  if (!ctx.popupShown) return;
  if ([note.name isEqual:NSWindowDidChangeOcclusionStateNotification] &&
      ctx.nsWindow.visible && ctx.nsWindow.onActiveSpace) return;
  ctx.popupClose = YES;
  nb_popup_finish((int64_t)(uintptr_t)(__bridge void *)ctx, 0);
  nb_post_wake_if_blocking(ctx.app);
}

- (void)observeOwner:(NbWindowContext *)ctx {
  self.owner = ctx;
  NSNotificationCenter *nc = NSNotificationCenter.defaultCenter;
  for (NSString *name in @[NSWindowWillMoveNotification, NSWindowDidMoveNotification,
        NSWindowWillMiniaturizeNotification, NSWindowDidMiniaturizeNotification,
        NSWindowDidChangeScreenNotification, NSWindowDidChangeBackingPropertiesNotification,
        NSWindowDidChangeOcclusionStateNotification, NSWindowDidResignKeyNotification,
        NSWindowWillEnterFullScreenNotification, NSWindowWillExitFullScreenNotification]) {
    [nc addObserver:self selector:@selector(ownerChanged:) name:name object:ctx.nsWindow];
  }
  for (NSString *name in @[NSApplicationWillHideNotification, NSApplicationDidHideNotification,
                            NSApplicationDidResignActiveNotification]) {
    [nc addObserver:self selector:@selector(ownerChanged:) name:name object:NSApp];
  }
  [NSWorkspace.sharedWorkspace.notificationCenter addObserver:self selector:@selector(ownerChanged:)
       name:NSWorkspaceActiveSpaceDidChangeNotification object:nil];
}

// Tracking areas can dispatch directly to the owner of an area in a non-key
// panel. Crossing its boundary can also arrive without a separate move.
- (void)mouseEntered:(NSEvent *)e {
  NB_POPUP_TRACE("entered", e);
  if (!self.visible || self.ignoresMouseEvents) return;
  [self.owner.metalView mouseEntered:e];
  [self.owner.metalView mouseMoved:e];
}
- (void)mouseMoved:(NSEvent *)e {
  NB_POPUP_TRACE("tracking", e);
  if (self.visible && !self.ignoresMouseEvents) [self.owner.metalView mouseMoved:e];
}
- (void)mouseExited:(NSEvent *)e { [self.owner.metalView mouseExited:e]; }
- (void)cursorUpdate:(NSEvent *)e { [self.owner.metalView cursorUpdate:e]; }

- (void)sendEvent:(NSEvent *)e {
  NB_POPUP_TRACE("panel", e);
  NbMetalView *v = self.owner.metalView;
  uint8_t phase;
  switch (e.type) {
    case NSEventTypeLeftMouseDown: case NSEventTypeRightMouseDown: case NSEventTypeOtherMouseDown:
      phase = 0; break;
    case NSEventTypeMouseMoved: [self mouseMoved:e]; return;
    case NSEventTypeLeftMouseDragged: case NSEventTypeRightMouseDragged: case NSEventTypeOtherMouseDragged:
      phase = 1; break;
    case NSEventTypeLeftMouseUp: case NSEventTypeRightMouseUp: case NSEventTypeOtherMouseUp:
      phase = 2; break;
    case NSEventTypeScrollWheel: [v scrollWheel:e]; return;
    default: [super sendEvent:e]; return;
  }
  if (self.visible && !self.ignoresMouseEvents)
    [v enqueuePointerFromEvent:e phase:phase buttonNumber:e.buttonNumber useActiveSeq:YES];
}
@end

static void nb_popup_owner_down(NSWindow *window, NSPoint point) {
  if (![window.delegate isKindOfClass:NbWindowDelegate.class]) return;
  NbWindowContext *ctx = ((NbWindowDelegate *)window.delegate).winCtx;
  if (ctx.popupShown && point.y >= NSMaxY(window.contentLayoutRect))
    [ctx.popupPanels.firstObject ownerChanged:nil];
}

// AppKit expresses the entire desktop in points, even across Retina boundaries.
void nb_popup_screen(int64_t handle, float x, float y, float *out) {
  NbWindowContext *ctx = (__bridge NbWindowContext *)(void *)(uintptr_t)handle;
  NbMetalView *v = ctx.metalView;
  NSPoint a = [v.window convertPointToScreen:[v convertPoint:NSMakePoint(x,y) toView:nil]];
  double nearest = INFINITY;
  for (NSScreen *screen in NSScreen.screens) {
    NSRect r = screen.frame;
    double dx = MAX(0, MAX(NSMinX(r)-a.x, a.x-NSMaxX(r)));
    double dy = MAX(0, MAX(NSMinY(r)-a.y, a.y-NSMaxY(r)));
    double distance = dx*dx + dy*dy;
    if (distance >= nearest && !NSPointInRect(a,r)) continue;
    nearest = distance;
    r = [v convertRect:[v.window convertRectFromScreen:screen.visibleFrame] fromView:nil];
    out[0] = r.origin.x;
    out[1] = r.origin.y;
    out[2] = r.size.width;
    out[3] = r.size.height;
    out[4] = screen.backingScaleFactor;
    if (NSPointInRect(NSMakePoint(x,y), r)) break;
  }
}

int32_t nb_popup_stage(int64_t handle, int32_t idx, float x, float y, int32_t passive,
                       const uint8_t *bytes, int32_t n, const uint8_t *extra, int32_t m) {
  @autoreleasepool {
    NbWindowContext *ctx = (__bridge NbWindowContext *)(void *)(uintptr_t)handle;
    if (!ctx.nsWindow || ctx.popupClose || NB_POPUP_FAIL(1) || n < (int32_t)sizeof(NbFrameHeader)) return 0;
    // A popup has no backdrop. Reject unexpected readback packets before nextDrawable.
    if (m >= (int32_t)sizeof(NbSidecarHeader)) {
      NbSidecarHeader sc;
      memcpy(&sc, extra, sizeof(sc));
      if (sc.required_caps & NB_CAP_BACKDROP_BLUR) return 0;
    }
    NbFrameHeader h;
    memcpy(&h, bytes, sizeof(h));
    if (h.viewport_w_px <= 0 || h.viewport_h_px <= 0 || !(h.scale_factor > 0)) return 0;
    NSRect frame = NSMakeRect(x, y, h.viewport_w_px/h.scale_factor, h.viewport_h_px/h.scale_factor);
    frame = [ctx.nsWindow convertRectToScreen:[ctx.metalView convertRect:frame toView:nil]];
    if (!ctx.popupPanels) ctx.popupPanels = [NSMutableArray array];
    if (idx == (int)ctx.popupPanels.count) {
      NbPopupPanel *p = [[NbPopupPanel alloc] initWithContentRect:frame
        styleMask:NSWindowStyleMaskBorderless | NSWindowStyleMaskNonactivatingPanel
        backing:NSBackingStoreBuffered defer:NO];
      if (!p) return 0;
      p.releasedWhenClosed = NO;
      p.opaque = NO;
      p.backgroundColor = NSColor.clearColor;
      p.hasShadow = NO;
      p.floatingPanel = NO;
      p.hidesOnDeactivate = NO;
      p.acceptsMouseMovedEvents = YES;
      [p.contentView addTrackingArea:[[NSTrackingArea alloc] initWithRect:NSZeroRect
        options:NSTrackingActiveInActiveApp | NSTrackingInVisibleRect | NSTrackingMouseMoved |
                NSTrackingMouseEnteredAndExited | NSTrackingCursorUpdate
        owner:p userInfo:nil]];
      p.collectionBehavior = NSWindowCollectionBehaviorFullScreenAuxiliary | NSWindowCollectionBehaviorTransient;
      CAMetalLayer *layer = [CAMetalLayer layer];
      layer.device = ctx.app.device;
      layer.pixelFormat = MTLPixelFormatBGRA8Unorm_sRGB;
      layer.opaque = NO;
      layer.presentsWithTransaction = YES;
      p.contentView.layer = layer;
      p.contentView.wantsLayer = YES;
      p.tracker = [NbPresentTracker new];
      [p observeOwner:ctx];
      [ctx.popupPanels addObject:p];
    }
    NbPopupPanel *p = ctx.popupPanels[idx];
    if (!p.visible) [p.tracker reset];
    p.ignoresMouseEvents = passive;
    [p setFrame:frame display:NO];
    CAMetalLayer *layer = (CAMetalLayer *)p.contentView.layer;
    layer.contentsScale = h.scale_factor;
    layer.drawableSize = CGSizeMake(h.viewport_w_px, h.viewport_h_px);
    id<CAMetalDrawable> drawable = NB_POPUP_FAIL(2) ? nil : [layer nextDrawable];
    if (!drawable || NB_POPUP_FAIL(3)) return 0;
    // WindowServer can discard the first drawables while attaching a new
    // image queue. Replay only the newest frame of this particular opening.
    uint64_t ticket = ++p.ticket;
    os_unfair_lock_lock(&p.tracker->_lock);
    BOOL opening = !p.tracker.presentCount;
    os_unfair_lock_unlock(&p.tracker->_lock);
    if (opening) {
      NSData *base = [NSData dataWithBytes:bytes length:n];
      NSData *side = [NSData dataWithBytes:extra length:m];
      __weak NbPopupPanel *weak = p;
      [drawable addPresentedHandler:^(id<MTLDrawable> d) {
        if (d.presentedTime > 0) return;
        dispatch_async(dispatch_get_main_queue(), ^{
          NbPopupPanel *panel = weak;
          NbWindowContext *owner = panel.owner;
          if (!owner.windowInitialized || !panel.visible || panel.ticket != ticket) return;
          os_unfair_lock_lock(&panel.tracker->_lock);
          BOOL retry = panel.tracker.skippedCount < 8;
          os_unfair_lock_unlock(&panel.tracker->_lock);
          // Virtual displays can omit every hardware timestamp. Absence
          // alone is not evidence that the last accepted picture failed.
          if (!retry || nb_popup_stage(handle,idx,x,y,passive,base.bytes,n,side.bytes,m)) return;
          owner.popupClose = 2;
          nb_popup_finish(handle,0);
          nb_post_wake_if_blocking(owner.app);
        });
      }];
    }
    return nb_metal_submit_ext_to_texture(ctx.app, ctx.domain, drawable.texture, drawable,
        h.viewport_w_px, h.viewport_h_px, h.scale_factor, YES, bytes, n, extra, m, nil, p.tracker)
        == NB_SUBMIT_ACCEPTED;
  }
}

int32_t nb_popup_stage_plane(int64_t handle, int32_t idx, float x, float y, float ox, float oy,
    int32_t passive, const uint8_t *bytes, int32_t n, const uint8_t *extra, int32_t m) {
  (void)ox; (void)oy;
  return nb_popup_stage(handle,idx,x,y,passive,bytes,n,extra,m);
}
