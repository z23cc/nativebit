// CI only. This test orders real windows on screen.
#import <ScreenCaptureKit/ScreenCaptureKit.h>
#include <assert.h>
#include <stdio.h>
static int failAt;
static int tracing;
#define NB_POPUP_TRACE(path, event) do { \
  if (tracing) printf("POPUP_RAW %s type=%ld window=%ld at=%.1f,%.1f\n",path, \
    (long)(event).type,(long)(event).windowNumber,(event).locationInWindow.x,(event).locationInWindow.y); \
} while (0)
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
    {
      if (event.type == NSEventTypeMouseMoved) NB_POPUP_TRACE("pump",event);
      [NSApp sendEvent:event];
    }
  [NSRunLoop.currentRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.005]];
}

// Some virtual displays never report a hardware scanout time. Capture only
// this process's window. A different solid patch for each opening rejects a
// stale image of the pooled panel, titlebar controls and transparent frames.
static BOOL hasPatch(CGImageRef image, unsigned channel) {
  if (!image) return NO;
  uint8_t rgb[120 * 80 * 4] = {0};
  CGColorSpaceRef space = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
  CGContextRef dst = CGBitmapContextCreate(rgb, 120, 80, 8, 120 * 4, space,
      kCGImageAlphaPremultipliedLast | kCGBitmapByteOrder32Big);
  CGColorSpaceRelease(space);
  assert(dst);
  CGContextDrawImage(dst, CGRectMake(0,0,120,80), image);
  CGContextRelease(dst);
  int count = 0;
  for (int i = 0; i < 120 * 80; i++) {
    uint8_t *p = rgb + 4*i;
    if (p[3] > 200 && p[channel] > 190 && p[(channel+1)%3] < 110 && p[(channel+2)%3] < 110)
      count++;
  }
  return count > 120;
}

typedef struct { double hardware, server; } Sample;

static Sample firstFrame(NSWindow *window, NbPresentTracker *tracker, double start,
                         unsigned channel, void (^retry)(void)) {
  __block double seen = 0;
  const CGWindowID number = (CGWindowID)window.windowNumber;
  uint64_t count = 0;
  double hardware = 0;
  double deadline = start + 8;
  do {
    tick();
    dispatch_semaphore_t done = dispatch_semaphore_create(0);
    if (@available(macOS 14.4, *)) {
      [SCShareableContent getCurrentProcessShareableContentWithCompletionHandler:
        ^(SCShareableContent *content, NSError *error) {
          for (SCWindow *item in content.windows) {
            if (item.windowID != number || !item.isOnScreen) continue;
            SCContentFilter *filter = [[SCContentFilter alloc] initWithDesktopIndependentWindow:item];
            SCStreamConfiguration *cfg = [SCStreamConfiguration new];
            cfg.width = 240;
            cfg.height = 160;
            cfg.showsCursor = NO;
            cfg.ignoreShadowsSingleWindow = YES;
            [SCScreenshotManager captureImageWithFilter:filter configuration:cfg
              completionHandler:^(CGImageRef image, NSError *failure) {
                double t = CACurrentMediaTime();
                if (hasPatch(image,channel)) seen = t;
                if (failure) NSLog(@"Popup window capture: %@",failure);
                dispatch_semaphore_signal(done);
              }];
            return;
          }
          if (error) NSLog(@"Popup window lookup: %@",error);
          dispatch_semaphore_signal(done);
        }];
    } else {
      dispatch_semaphore_signal(done);
    }
    while (dispatch_semaphore_wait(done, DISPATCH_TIME_NOW) != 0) {
      if (CACurrentMediaTime() >= deadline) return (Sample){hardware,0};
      tick();
    }
    os_unfair_lock_lock(&tracker->_lock);
    double time = tracker.firstPresentNs / 1e9;
    uint64_t skipped = tracker.skippedCount;
    os_unfair_lock_unlock(&tracker->_lock);
    if (time > start) hardware = (time - start) * 1000;
    if (seen > start) return (Sample){hardware, (seen - start) * 1000};
    if (hardware > 0 && CACurrentMediaTime() > start + 0.5) break;
    if (retry && skipped > count) { count = skipped; retry(); }
  } while (CACurrentMediaTime() < deadline);
  return (Sample){hardware, 0};
}

// Run inside the hosted desktop only. The owner must receive both moves
// through WindowServer while the non-key panel owns the tracking rectangle.
static void checkHover(int64_t win, NbWindowContext *ctx, NbPopupPanel *panel, float x) {
  NSPoint pt = NSMakePoint(NSMidX(panel.frame), NSMidY(panel.frame));
  assert(!NSPointInRect(pt,ctx.nsWindow.frame));
  // The runner image decides this permission, and asking for it would open a dialog.
  if (!CGPreflightPostEventAccess()) {
    puts("::warning::POPUP_HOVER did not run: this Mac does not let the test post pointer events");
    return;
  }
  tracing = 1;
  printf("POPUP_START active=%d key=%ld owner=%ld panel=%ld visible=%d ignores=%d moved=%d "
         "tracking=%lu bounds=%s center=%.1f,%.1f hit=%ld\n",NSApp.active,(long)NSApp.keyWindow.windowNumber,
         (long)ctx.nsWindow.windowNumber,(long)panel.windowNumber,panel.visible,panel.ignoresMouseEvents,
         panel.acceptsMouseMovedEvents,(unsigned long)panel.contentView.trackingAreas.count,
         NSStringFromRect(panel.contentView.visibleRect).UTF8String,pt.x,pt.y,
         (long)[NSWindow windowNumberAtPoint:pt belowWindowWithWindowNumber:0]);
  BOOL (^probe)(NSPoint,int) = ^BOOL(NSPoint target,int offset) {
    uint64_t first = ctx.app.nextGroupHandle;
    CGPoint loc = CGPointMake(target.x, NSMaxY(NSScreen.screens.firstObject.frame) - target.y);
    CGEventRef move = CGEventCreateMouseEvent(NULL,kCGEventMouseMoved,loc,kCGMouseButtonLeft);
    CGEventPost(kCGHIDEventTap,move);
    CFRelease(move);
    BOOL found = NO;
    for (int i = 0; i < 100; ++i) {
      tick();
      for (; first < ctx.app.nextGroupHandle; ++first) {
        NbEventGroup *group = ctx.app.eventGroups[@(first)];
        NSData *data = group.wireBytes;
        const uint8_t *p = data.bytes;
        if (!data.length) continue;
        printf("POPUP_RECORD owner=%u bytes=%lu kind=%u",group.windowId,(unsigned long)data.length,p[0]);
        if (data.length >= 32 && p[0] == 1) {
          float xy[2];
          memcpy(xy,p+24,sizeof(xy));
          printf(" phase=%u pos=%.1f,%.1f",p[20],xy[0],xy[1]);
          if (group.windowId == ctx.windowId && p[20] == 1 && fabs(xy[0]-x-40-offset) <= 1 &&
              fabs(xy[1]-27) <= 1) found = YES;
        }
        puts("");
      }
      if ((found || offset == 0) && i >= 4) break;
    }
    NSPoint now = NSEvent.mouseLocation;
    printf("POPUP_PROBE target=%.1f,%.1f actual=%.1f,%.1f active=%d key=%ld panelKey=%d "
           "inside=%d visible=%d found=%d\n",target.x,target.y,now.x,now.y,NSApp.active,
           (long)NSApp.keyWindow.windowNumber,panel.keyWindow,ctx.pointerInside,panel.visible,found);
    return found && ctx.pointerInside && !panel.keyWindow;
  };
  // Preserve the original single jump in the log, then exercise entry from
  // the active owner and a second move entirely inside the panel.
  probe(NSMakePoint(pt.x-15,pt.y),-15);
  [ctx.nsWindow makeKeyAndOrderFront:nil];
  [NSApp activateIgnoringOtherApps:YES];
  for (int i=0; i<100 && (!NSApp.active || !ctx.nsWindow.keyWindow); ++i) tick();
  probe(NSMakePoint(NSMidX(ctx.nsWindow.frame),NSMidY(ctx.nsWindow.frame)),0);
  BOOL entered = probe(NSMakePoint(pt.x-15,pt.y),-15);
  BOOL moved = probe(NSMakePoint(pt.x+15,pt.y),15);
  nb_host_window_set_cursor(win,1);
  tick();
  BOOL beam = NSCursor.currentCursor == NSCursor.IBeamCursor;
  printf("POPUP_CURSOR beam=%d entered=%d moved=%d\n",beam,entered,moved);
  tracing = 0;
  assert(entered && moved && beam && ctx.nsWindow.keyWindow);
  puts("POPUP_HOVER outside owner -> text cursor");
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
    // WindowMoved (signal 6) reports the content origin in screen points,
    // exactly once per move, matching the view's own screen conversion.
    [ctx.nsWindow setFrameOrigin:NSMakePoint(300, 200)];
    for (int i=0; i<20; ++i) tick();
    {
      NSRect content = [ctx.nsWindow contentRectForFrameRect:ctx.nsWindow.frame];
      CGFloat primaryH = NSMaxY(NSScreen.screens.firstObject.frame);
      float wantX = (float)content.origin.x;
      float wantY = (float)(primaryH - NSMaxY(content));
      int found = 0;
      float gotX = 0, gotY = 0;
      for (NSNumber *k in [ctx.app.eventGroups.allKeys
               sortedArrayUsingSelector:@selector(compare:)]) {
        NSData *data = ctx.app.eventGroups[k].wireBytes;
        const uint8_t *p = data.bytes;
        if (data.length < 32 || p[0] != 4) continue;
        uint32_t skind = 0;
        memcpy(&skind, p + 16, 4);
        if (skind != 6) continue;
        uint32_t bits = 0;
        memcpy(&bits, p + 20, 4);
        memcpy(&gotY, p + 24, 4);
        memcpy(&gotX, &bits, 4);
        found++;
      }
      printf("POPUP_ORIGIN want=%.1f,%.1f got=%.1f,%.1f found=%d\n",
             wantX, wantY, gotX, gotY, found);
      assert(found >= 1 && fabsf(gotX - wantX) < 0.51f && fabsf(gotY - wantY) < 0.51f);
    }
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
    Sample sample[3];
    sample[0] = firstFrame(ctx.nsWindow,ctx.presentTracker,start,1, ^{
      nb_host_window_submit(win,(const void *)&owner,sizeof(owner));
    });
    NbPopupPanel *first = nil;
    for (int i=0; i<2; ++i) {
      popup.quad.fill_rgba = i ? 0xffff0000U : 0xff0000ffU;
      start = CACurrentMediaTime();
      assert(nb_popup_stage(win,0,x,12,0,(const void *)&popup,sizeof(popup),NULL,0));
      nb_popup_finish(win,1);
      NbPopupPanel *panel = ctx.popupPanels.firstObject;
      assert(panel && panel.parentWindow == ctx.nsWindow && panel.visible);
      if (i) assert(panel == first);
      first = panel;
      sample[i+1] = firstFrame(panel,panel.tracker,start,i ? 2 : 0,nil);
      if (!i) checkHit(win,ctx,panel,x);
      else {
        nb_popup_owner_down(ctx.nsWindow,NSMakePoint(120,70));
        assert(panel.visible);
        nb_popup_owner_down(ctx.nsWindow,NSMakePoint(120, NSMaxY(ctx.nsWindow.contentLayoutRect)+1));
        assert(!panel.visible && nb_popup_take_close(win));
      }
      nb_popup_finish(win,0);
      assert(!panel.visible);
    }
    BOOL hardware = sample[0].hardware && sample[1].hardware && sample[2].hardware;
    const char *source = hardware ? "MTLDrawable.presentedTime" : "WindowServer-verified-pixels";
    const char *kind[] = {"inline","cold","warm"};
    double elapsed[3];
    for (int i=0;i<3;i++) {
      elapsed[i] = hardware ? sample[i].hardware : sample[i].server;
      printf("POPUP_TIME %s %.3f ms source=%s\n", kind[i],elapsed[i],source);
    }
    NbSidecarHeader blur = {.required_caps = NB_CAP_BACKDROP_BLUR};
    assert(!nb_popup_stage(win,0,x,12,0,(const void *)&popup,sizeof(popup),(const void *)&blur,sizeof(blur)));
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
    // Moving the global pointer belongs only on the hosted test desktop.
    if (getenv("GITHUB_ACTIONS")) {
      for (int i=0;i<10;i++) tick();
      checkHover(win,ctx,first,x);
    } else {
      puts("POPUP_HOVER requires a hosted desktop");
    }
    nb_host_window_destroy(win);
    assert(!first.visible && !first.parentWindow);
    nb_host_app_destroy(app);
    assert(elapsed[0] > 0 && elapsed[1] > 0 && elapsed[2] > 0);
    if (!hardware) {
      // Allow three ordinary capture intervals for queue attachment, a discarded
      // first drawable and its replacement. Capture overhead is in all timings.
      double limit = 3 * elapsed[0];
      printf("POPUP_BOUND %.3f ms source=3x-inline-WindowServer\n",limit);
      assert(elapsed[1] <= limit && elapsed[2] <= limit);
    }
    puts("POPUP_MAC_PASS");
  }
  return 0;
}
