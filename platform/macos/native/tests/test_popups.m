// CI only. This test orders real windows on screen.
#include <assert.h>
#include <stdio.h>
static int failAt;
#define NB_POPUP_FAIL(step) (failAt == (step))
#import "platform/macos/native/nb_window_macos.m"

typedef struct {
  NbFrameHeader header;
  NbCmdWire cmd;
  NbQuad quad;
} MenuFrame;

static MenuFrame menuFrame(int w, int h, float scale) {
  return (MenuFrame){
    .header = {.magic = NB_FRAME_MAGIC, .version = NB_FRAME_VERSION, .flags = 1, .frame_id = 1,
               .viewport_w_px = w, .viewport_h_px = h, .scale_factor = scale,
               .cmd_count = 1, .quad_count = 1, .cmd_offset = offsetof(MenuFrame, cmd),
               .quad_offset = offsetof(MenuFrame, quad), .total_bytes = sizeof(MenuFrame)},
    .cmd = {.tag = NB_CMD_DRAW_QUAD_RANGE, .w2 = 1},
    .quad = {.w = 80 * scale, .h = 30 * scale, .fill_rgba = 0xff00ff00}
  };
}

static void tick(void) {
  [CATransaction flush];
  NSEvent *event;
  while ((event = [NSApp nextEventMatchingMask:NSEventMaskAny untilDate:NSDate.distantPast inMode:NSDefaultRunLoopMode dequeue:YES]))
    [NSApp sendEvent:event];
  [NSRunLoop.currentRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.005]];
}

static double firstFrame(NbPresentTracker *tracker, double start, void (^retry)(void)) {
  uint64_t count = 0;
  for (int i = 0; i < 600; ++i) {
    tick();
    os_unfair_lock_lock(&tracker->_lock);
    double time = tracker.firstPresentNs / 1e9;
    uint64_t skipped = tracker.skippedCount;
    os_unfair_lock_unlock(&tracker->_lock);
    if (time == 0 && retry && skipped > count) { count = skipped; retry(); }
    if (time > start) return (time - start) * 1000;
  }
  fprintf(stderr,"No Metal presentation timestamp for popup test\n");
  return -1;
}

static void checkHit(int64_t win, NbWindowContext *ctx, NbPopupPanel *panel, float x) {
  struct { NbAxHeader h; NbAxNodeRecord r; } snapshot = {
    .h = {.magic = NB_AX_MAGIC, .version = NB_AX_VERSION_V7, .hdr_bytes = NB_AX_HEADER_BYTES,
          .frame_id = 1, .focused_idx = 0, .node_count = 1, .str_pool_off = sizeof(snapshot),
          .total_bytes = sizeof(snapshot), .rev_flags = 1},
    .r = {.packed_id = 77, .parent_idx = -1, .role = 2, .x = x, .y = 12,
          .w = 80, .h = 30, .flags = NB_AX_NODE_FLAG_ENABLED | NB_AX_NODE_FLAG_PRESS | NB_AX_NODE_FLAG_FOCUSED, .row_index = -1}
  };
  (void)ctx.metalView.accessibilityChildren;
  assert(nb_host_window_publish_ax_snapshot(win, (const void *)&snapshot, sizeof(snapshot)));
  NSPoint pt = NSMakePoint(NSMidX(panel.frame), NSMidY(panel.frame));
  assert(!NSPointInRect(pt,ctx.nsWindow.frame));
  id hit = [panel accessibilityHitTest:pt];
  assert(hit && hit == ctx.axElementsById[@77]);
  assert(hit == [ctx.metalView accessibilityHitTest:pt]);
  assert([ctx.metalView accessibilityChildren].count == 1);
  assert([ctx.metalView accessibilityFocusedUIElement] == hit);
  ctx.imeGeometryValid = YES;
  ctx.imeGeometrySessionId = ctx.imeSessionId;
  ctx.imeCaretUtf16 = 0;
  ctx.imeCaretRectPt = NSMakeRect(x+39, 21, 2, 12);
  NSRect ime = [ctx.metalView firstRectForCharacterRange:NSMakeRange(0,0) actualRange:NULL];
  assert(fabs(NSMidX(ime)-pt.x) <= 0.51 && fabs(NSMidY(ime)-pt.y) <= 0.51);
  assert([panel accessibilityFocusedUIElement] == hit);
  printf("POPUP_AX outside owner -> %s packed_id=77\n", [[hit accessibilityRole] UTF8String]);
  NSPoint local = [panel convertPointFromScreen:pt];
  for (NSNumber *type in @[@(NSEventTypeLeftMouseDown), @(NSEventTypeLeftMouseUp)]) {
    NSEvent *event = [NSEvent mouseEventWithType:type.integerValue location:local modifierFlags:0
      timestamp:0 windowNumber:panel.windowNumber context:nil eventNumber:1 clickCount:1 pressure:1];
    NSPoint scene = nb_event_point(ctx.metalView, event);
    assert(fabs(scene.x-x-40) <= 0.51 && fabs(scene.y-27) <= 0.51);
    [panel sendEvent:event];
    assert(ctx.activePointerSeqs.count == (event.type == NSEventTypeLeftMouseDown ? 1 : 0));
  }
  assert(!panel.keyWindow && !panel.canBecomeKeyWindow && !panel.canBecomeMainWindow);
  assert(ctx.nsWindow.firstResponder == ctx.metalView);
}

int main(void) {
  @autoreleasepool {
    setbuf(stdout, NULL);
    int64_t app = nb_host_app_create();
    assert(app);
    int64_t win = nb_host_window_create(app, NULL, 0, 240, 140);
    assert(win);
    NbWindowContext *ctx = (__bridge NbWindowContext *)(void *)(uintptr_t)win;
    nb_host_window_show(win);
    for (int i=0; i<20; ++i) tick();
    int32_t wh[2]; float scale;
    assert(nb_host_window_get_metrics(win,wh,&scale));
    float x = wh[0]/scale + 10;
    float screen[5];
    nb_popup_screen(win,x,12,screen);
    assert(screen[2] > 0 && screen[3] > 0 && screen[4] > 0);
    MenuFrame popup = menuFrame(lround(80*screen[4]),lround(30*screen[4]),screen[4]);
    MenuFrame owner = menuFrame(wh[0],wh[1],scale);
    [ctx.presentTracker reset];
    double start = CACurrentMediaTime();
    assert(nb_host_window_submit(win,(const void *)&owner,sizeof(owner)) == NB_SUBMIT_ACCEPTED);
    double inlineMs = firstFrame(ctx.presentTracker,start, ^{
      nb_host_window_submit(win,(const void *)&owner,sizeof(owner));
    });
    NbPopupPanel *first = nil;
    for (int i=0; i<2; ++i) {
      start = CACurrentMediaTime();
      assert(nb_popup_stage(win,0,x,12,0,(const void *)&popup,sizeof(popup),NULL,0));
      nb_popup_finish(win,1);
      NbPopupPanel *panel = ctx.popupPanels.firstObject;
      assert(panel && panel.parentWindow == ctx.nsWindow && panel.visible);
      if (i) assert(panel == first);
      first = panel;
      double ms = firstFrame(panel.tracker,start,nil);
      printf("POPUP_TIME %s %.3f ms vs inline %.3f ms\n", i ? "warm" : "cold", ms, inlineMs);
      assert(ms > 0 && inlineMs > 0);
      if (!i) checkHit(win,ctx,panel,x);
      nb_popup_finish(win,0);
      assert(!panel.visible);
    }
    for (failAt=1; failAt<=3; ++failAt) {
      assert(!nb_popup_stage(win,0,x,12,0,(const void *)&popup,sizeof(popup),NULL,0));
      nb_popup_finish(win,0);
      assert(!first.visible);
      owner.header.frame_id++;
      owner.quad.fill_rgba += 1;
      assert(nb_host_window_submit(win,(const void *)&owner,sizeof(owner)) == NB_SUBMIT_ACCEPTED);
      for (int i=0;i<10;i++) tick();
    }
    failAt = 0;
    NSArray *notices = @[NSWindowDidMoveNotification, NSWindowDidMiniaturizeNotification,
      NSWindowDidResignKeyNotification, NSWindowDidChangeScreenNotification,
      NSWindowWillEnterFullScreenNotification, NSWindowWillExitFullScreenNotification,
      NSApplicationDidHideNotification, NSWorkspaceActiveSpaceDidChangeNotification];
    for (NSString *name in notices) {
      assert(nb_popup_stage(win,0,x,12,1,(const void *)&popup,sizeof(popup),NULL,0));
      nb_popup_finish(win,1);
      assert(first.visible && first.ignoresMouseEvents);
      BOOL space = [name isEqual:NSWorkspaceActiveSpaceDidChangeNotification];
      NSNotificationCenter *center = space ? NSWorkspace.sharedWorkspace.notificationCenter : NSNotificationCenter.defaultCenter;
      [center postNotificationName:name object:space ? nil : [name isEqual:NSApplicationDidHideNotification] ? (id)NSApp : ctx.nsWindow];
      assert(!first.visible && nb_popup_take_close(win) && !nb_popup_take_close(win));
      for (int i=0;i<12;i++) tick();
    }
    assert(nb_popup_stage(win,0,x,12,0,(const void *)&popup,sizeof(popup),NULL,0));
    nb_popup_finish(win,1);
    nb_host_window_destroy(win);
    assert(!first.visible && !first.parentWindow);
    nb_host_app_destroy(app);
    puts("POPUP_MAC_PASS");
  }
  return 0;
}
