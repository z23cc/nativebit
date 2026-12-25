#import <Cocoa/Cocoa.h>
#import <objc/runtime.h>
#include <assert.h>
#include <unistd.h>
#include "platform/macos/native/nb_host.h"
#include "platform/macos/native/nb_window_macos.m"

static AppleEvent events[8], replies[8];
static int count;
static int dispatchEvent(AEEventID eventID, BOOL reason) {
  NSAppleEventDescriptor *event = [NSAppleEventDescriptor
      appleEventWithEventClass:kCoreEventClass eventID:eventID
      targetDescriptor:[NSAppleEventDescriptor descriptorWithProcessIdentifier:getpid()]
      returnID:kAutoGenerateReturnID transactionID:kAnyTransactionID];
  if (reason) [event setParamDescriptor:[NSAppleEventDescriptor descriptorWithEnumCode:'logo']
                              forKeyword:'why?'];
  NSAppleEventDescriptor *reply = [NSAppleEventDescriptor
      appleEventWithEventClass:kCoreEventClass eventID:kAEAnswer
      targetDescriptor:[NSAppleEventDescriptor descriptorWithProcessIdentifier:getpid()]
      returnID:kAutoGenerateReturnID transactionID:kAnyTransactionID];
  int n = count++;
  assert(AEDuplicateDesc(reply.aeDesc, &replies[n]) == noErr);
  assert(AEDuplicateDesc(event.aeDesc, &events[n]) == noErr);
  OSErr err = [NSAppleEventManager.sharedAppleEventManager dispatchRawAppleEvent:&events[n]
      withRawReply:&replies[n] handlerRefCon:(SRefCon)&replies[n]];
  AppleEvent copy = {0};
  assert(AEDuplicateDesc(&replies[n], &copy) == noErr);
  reply = [[NSAppleEventDescriptor alloc] initWithAEDescNoCopy:&copy];
  return err ?: [reply paramDescriptorForKeyword:keyErrorNumber].int32Value;
}

// AppKit invalidates the reply descriptor when it resumes the event.
static int resumes, result;
@implementation NSAppleEventManager (TestQuit)
- (void)testResume:(NSAppleEventManagerSuspensionID)sid {
  NSAppleEventDescriptor *reply = [self replyAppleEventForSuspensionID:sid];
  assert(reply && reply.descriptorType != typeNull);
  result = [reply paramDescriptorForKeyword:keyErrorNumber].int32Value;
  ++resumes;
  [self testResume:sid];
}
@end

@interface ProbeWindow : NSWindow
@property(nonatomic) BOOL minimized;
@property(nonatomic) BOOL quiet;
@property(nonatomic) NSWindowSharingType lastSharingType;
@end
@implementation ProbeWindow
- (void)orderFront:(id)sender { (void)sender; self.quiet = YES; }
- (BOOL)isMiniaturized { return self.minimized; }
- (void)deminiaturize:(id)sender { (void)sender; self.minimized = NO; }
- (void)setSharingType:(NSWindowSharingType)type {
  self.lastSharingType = type;
  [super setSharingType:type];
}
- (void)orderWindow:(NSWindowOrderingMode)mode relativeTo:(NSInteger)other {
  if (mode == NSWindowOut) [super orderWindow:mode relativeTo:other];
}
@end

static void testReopen(void) {
  ProbeWindow *w = [[ProbeWindow alloc] initWithContentRect:NSMakeRect(-30000,-30000,100,100)
      styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskMiniaturizable
      backing:NSBackingStoreBuffered defer:NO];
  w.animationBehavior = NSWindowAnimationBehaviorNone;
  w.minimized = YES;
  assert(w.isMiniaturized && !w.isVisible);
  assert(dispatchEvent(kAEReopenApplication, NO) == 0);
  assert(!w.isMiniaturized && !w.isVisible);
}

int main(void) {
  @autoreleasepool {
    [NSApplication sharedApplication];
    [NSApp setActivationPolicy:NSApplicationActivationPolicyAccessory];
    int64_t h = nb_host_app_create();
    NbAppContext *app = (__bridge NbAppContext *)(void *)(uintptr_t)h;
    NbAppDelegate *delegate = [NbAppDelegate new];
    delegate.app = app;
    app.appDelegate = delegate;
    NSApp.delegate = delegate;
    [NSApp finishLaunching];
    testReopen();
    // Validate the system menu roles without installing the menu.
    const uint32_t rows[] = {NB_MENU_WIRE_MAGIC, NB_MENU_WIRE_VERSION, 0, 1, 0, 5,
        1, 0, 0x111, 0, 2, 1, 0x119, 0, 3, 0, 0x112, 0, 4, 3, 0x11C, 0, 5, 1, 0x110, 0};
    uint64_t revision = 0;
    NbMainMenu *menu = (NbMainMenu *)nb_validate_and_build_menu(
        app, 1, YES, (const uint8_t *)rows, sizeof(rows), &revision, nil);
    assert(revision == 1 && menu.services && menu.windows);
    NSMenuItem *copy = [menu itemAtIndex:0].submenu.itemArray.firstObject;
    assert(copy.action == @selector(copy:) && copy.keyEquivalent.length == 0);
    assert(menu.windows.itemArray.firstObject.action == @selector(performMiniaturize:));
    assert(!nb_validate_and_build_menu(app, 1, NO, (const uint8_t *)rows, sizeof(rows), &revision, nil));
    // A tray or Dock menu: a checked item and a standard one, both at the top.
    const uint32_t tray[] = {NB_MENU_WIRE_MAGIC, NB_MENU_WIRE_VERSION, 0, 1, 0, 2,
        42, 0, 0x300, 0, 43, 0, 0x115, 0};
    NSMenu *service = nb_service_menu(app, delegate, (const uint8_t *)tray, sizeof(tray));
    assert(service.numberOfItems == 2 && [service itemAtIndex:0].state == NSControlStateValueOn);
    assert([service itemAtIndex:0].tag == 42 && [service itemAtIndex:1].target == delegate);
    assert([[service itemAtIndex:1].representedObject isEqual:@"unhideAllApplications:"]);
    NbWindowContext *probe = [NbWindowContext new];
    probe.nsWindow = [[ProbeWindow alloc] initWithContentRect:NSMakeRect(0, 0, 320, 180)
        styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskResizable
        backing:NSBackingStoreBuffered defer:NO];
    probe.presentTracker = [NbPresentTracker new];
    probe.metalView = [NbMetalView new];
    probe.metalView.wantsLayer = YES;
    probe.metalView.metalLayer.device = MTLCreateSystemDefaultDevice();
    app.windows[@1] = probe;
    double v[14] = {0};
    for (int b = 0; b <= 4; b++) assert(nb_wire_button_from_number(b) == b);
    assert(nb_host_window_op(h, 0, 32, v, NULL, 0));
    assert(v[0] == ((NSEvent.modifierFlags & NSEventModifierFlagCapsLock) != 0));
    assert(nb_host_window_op(h, 1, 30, v, NULL, 0) && v[0] < 0);
    assert(nb_host_window_op(h, 1, 31, v, NULL, 0));
    nb_host_window_show((int64_t)(uintptr_t)(__bridge void *)probe);
    assert(((ProbeWindow *)probe.nsWindow).quiet && !probe.quietShow);
    assert(nb_host_window_op(h, 0, 0, v, NULL, 0) && v[9] > 0 && v[10]);
    memset(v, 0, sizeof(v));
    v[4] = 16.0 / 9;
    assert(nb_host_window_op(h, 1, 6, v, NULL, 0));
    const uint16_t title[] = {'A', 0x00E9};
    assert(nb_host_window_op(h, 1, 2, v, title, 2));
    assert([probe.nsWindow.title isEqualToString:@"Aé"]);
    assert(nb_host_window_op(h, 1, 1, v, NULL, 0) && fabs(v[8] - 16.0 / 9) < .001);
    v[0] = 1;
    assert(nb_host_window_op(h, 1, 13, v, NULL, 0) && !probe.nsWindow.opaque);
    assert(probe.presentTracker.alphaPSO && !probe.metalView.metalLayer.opaque);
    assert(nb_host_window_op(h, 1, 11, v, NULL, 0) && probe.nsWindow.level == NSFloatingWindowLevel);
    assert(nb_host_window_op(h, 1, 12, v, NULL, 0) &&
        (probe.nsWindow.collectionBehavior & NSWindowCollectionBehaviorCanJoinAllSpaces));
    ProbeWindow *pw = (ProbeWindow *)probe.nsWindow;
    assert(pw.sharingType == NSWindowSharingReadOnly);
    assert(nb_host_window_op(h, 1, 16, v, NULL, 0) &&
        pw.sharingType == NSWindowSharingNone &&
        pw.lastSharingType == NSWindowSharingNone);
    v[0] = 0;
    assert(nb_host_window_op(h, 1, 16, v, NULL, 0) &&
        pw.lastSharingType == NSWindowSharingReadOnly);
    v[0] = 420; v[1] = 260;
    assert(nb_host_window_op(h, 1, 17, v, NULL, 0));
    NSRect cr = [pw contentRectForFrameRect:pw.frame];
    assert(fabs(cr.size.width - 420.0) < 1.0 && fabs(cr.size.height - 260.0) < 1.0);
    // Pointer hides while typing in an active text field and returns on first mouse move.
    NbMetalView *view = [[NbMetalView alloc] initWithFrame:NSMakeRect(0, 0, 200, 100)];
    view.winCtx = probe;
    probe.app = app;
    probe.imeMirrorText = [NSMutableString string];
    probe.imeMarkedRange = NSMakeRange(NSNotFound, 0);
    probe.imeActive = NO;
    [view insertText:@"x" replacementRange:NSMakeRange(NSNotFound, 0)];
    assert(!probe.cursorHiddenWhileTyping);
    probe.imeActive = YES;
    [view insertText:@"a" replacementRange:NSMakeRange(NSNotFound, 0)];
    assert(probe.cursorHiddenWhileTyping);
    NSEvent *mv = [NSEvent mouseEventWithType:NSEventTypeMouseMoved
        location:NSMakePoint(10, 10) modifierFlags:0 timestamp:0
        windowNumber:pw.windowNumber context:nil eventNumber:0 clickCount:0 pressure:0];
    [view mouseMoved:mv];
    assert(!probe.cursorHiddenWhileTyping);
    // Traffic light position (op 18): set, keep across documentEdited/title, update safeLeft, restore on clear.
    probe.nsWindow.contentView = view;
    probe.metalView = view;
    NSWindowButton tlBtns[3] = {NSWindowCloseButton, NSWindowMiniaturizeButton, NSWindowZoomButton};
    NSRect origFrames[3];
    for (int i = 0; i < 3; i++) origFrames[i] = [pw standardWindowButton:tlBtns[i]].frame;
    CGFloat origDx1 = origFrames[1].origin.x - origFrames[0].origin.x;
    CGFloat origDx2 = origFrames[2].origin.x - origFrames[0].origin.x;
    float origSafeLeft = probe.safeLeft;
    v[0] = 1; v[1] = 20; v[2] = 14;
    assert(nb_host_window_op(h, 1, 18, v, NULL, 0));
    NSButton *closeBtn = [pw standardWindowButton:NSWindowCloseButton];
    NSButton *minBtn = [pw standardWindowButton:NSWindowMiniaturizeButton];
    NSButton *zoomBtn = [pw standardWindowButton:NSWindowZoomButton];
    assert(closeBtn != nil && fabs(closeBtn.frame.origin.x - 20.0) < 0.5);
    assert(fabs((minBtn.frame.origin.x - closeBtn.frame.origin.x) - origDx1) < 0.5);
    assert(fabs((zoomBtn.frame.origin.x - closeBtn.frame.origin.x) - origDx2) < 0.5);
    assert(fabsf(probe.safeLeft - origSafeLeft) > 0.5f);
    // documentEdited on/off (op 3) and title change (op 2) keep custom position and system spacing.
    v[0] = 1; assert(nb_host_window_op(h, 1, 3, v, NULL, 0));
    assert(fabs(closeBtn.frame.origin.x - 20.0) < 0.5);
    v[0] = 0; assert(nb_host_window_op(h, 1, 3, v, NULL, 0));
    assert(fabs(closeBtn.frame.origin.x - 20.0) < 0.5);
    const uint16_t title2[] = {'B', 'C'};
    assert(nb_host_window_op(h, 1, 2, v, title2, 2));
    assert(fabs(closeBtn.frame.origin.x - 20.0) < 0.5);
    assert(fabs((minBtn.frame.origin.x - closeBtn.frame.origin.x) - origDx1) < 0.5);
    // Where the system puts the close button last, the position counts from the right edge.
    NSArray<NSValue *> *savedLights = probe.savedTrafficLights;
    CGFloat barWidth = NSWidth(closeBtn.superview.bounds);
    probe.savedTrafficLights = @[@(NSMakePoint(170, 0)), @(NSMakePoint(147, 0)), @(NSMakePoint(124, 0))];
    v[0] = 1; v[1] = 20; v[2] = 14;
    assert(nb_host_window_op(h, 1, 18, v, NULL, 0));
    assert(fabs(NSMaxX(closeBtn.frame) - (barWidth - 20.0)) < 0.5);
    assert(fabs(closeBtn.frame.origin.x - minBtn.frame.origin.x - 23.0) < 0.5);
    probe.savedTrafficLights = savedLights;
    v[0] = 0;
    assert(nb_host_window_op(h, 1, 18, v, NULL, 0) && !probe.hasTrafficLightOrigin);
    for (int i = 0; i < 3; i++) {
      NSRect now = [pw standardWindowButton:tlBtns[i]].frame;
      assert(fabs(now.origin.x - origFrames[i].origin.x) < 0.5 &&
             fabs(now.origin.y - origFrames[i].origin.y) < 0.5);
    }
    memset(v, 0, sizeof(v));
    assert(nb_host_window_op(h, 1, 6, v, NULL, 0));
    probe.metricsGen = 1;
    // view is flipped; window-coord (10, 10) is near bottom-left of view (y = height - 10).
    const float rr[5] = {0, (float)(NSHeight(view.bounds) - 40.0), 40, 40, 17};
    nb_host_window_set_resize_rects((int64_t)(uintptr_t)(__bridge void *)probe, probe.metricsGen, rr, 1);
    NSRect before = pw.frame;
    NSEvent *dn = [NSEvent mouseEventWithType:NSEventTypeLeftMouseDown
        location:NSMakePoint(10, 10) modifierFlags:0 timestamp:0
        windowNumber:pw.windowNumber context:nil eventNumber:0 clickCount:1 pressure:1];
    NSEvent *dg = [NSEvent mouseEventWithType:NSEventTypeLeftMouseDragged
        location:NSMakePoint(40, -10) modifierFlags:0 timestamp:0
        windowNumber:pw.windowNumber context:nil eventNumber:0 clickCount:1 pressure:1];
    NSEvent *up = [NSEvent mouseEventWithType:NSEventTypeLeftMouseUp
        location:NSMakePoint(40, -10) modifierFlags:0 timestamp:0
        windowNumber:pw.windowNumber context:nil eventNumber:0 clickCount:1 pressure:0];
    [view mouseDown:dn];
    [view mouseDragged:dg];
    [view mouseUp:up];
    assert(fabs(pw.frame.size.width - (before.size.width + 30.0)) < 1.0);
    assert(fabs(pw.frame.size.height - (before.size.height + 20.0)) < 1.0);
    // Max size clamp on drag resize (also proves op 6 cleared the earlier 16:9 ratio).
    [pw setFrameOrigin:NSMakePoint(100, 400)];
    memset(v, 0, sizeof(v));
    v[0] = 100; v[1] = 100; v[2] = 400; v[3] = 300;
    assert(nb_host_window_op(h, 1, 6, v, NULL, 0));
    v[0] = 200; v[1] = 150;
    assert(nb_host_window_op(h, 1, 17, v, NULL, 0));
    const float rr2[5] = {0, 0, 200, 150, 17};
    nb_host_window_set_resize_rects((int64_t)(uintptr_t)(__bridge void *)probe, probe.metricsGen, rr2, 1);
    NSEvent *dn2 = [NSEvent mouseEventWithType:NSEventTypeLeftMouseDown
        location:NSMakePoint(10, 10) modifierFlags:0 timestamp:0
        windowNumber:pw.windowNumber context:nil eventNumber:0 clickCount:1 pressure:1];
    NSEvent *dg2 = [NSEvent mouseEventWithType:NSEventTypeLeftMouseDragged
        location:NSMakePoint(510, -490) modifierFlags:0 timestamp:0
        windowNumber:pw.windowNumber context:nil eventNumber:0 clickCount:1 pressure:1];
    NSEvent *up2 = [NSEvent mouseEventWithType:NSEventTypeLeftMouseUp
        location:NSMakePoint(510, -490) modifierFlags:0 timestamp:0
        windowNumber:pw.windowNumber context:nil eventNumber:0 clickCount:1 pressure:0];
    [view mouseDown:dn2];
    [view mouseDragged:dg2];
    [view mouseUp:up2];
    NSRect maxCr = [pw contentRectForFrameRect:pw.frame];
    assert(fabs(maxCr.size.width - 400.0) < 1.0 && fabs(maxCr.size.height - 300.0) < 1.0);
    // Aspect ratio 2.0 on BottomRight (width leads) and Bottom (height leads).
    memset(v, 0, sizeof(v));
    v[0] = 100; v[1] = 50; v[2] = 600; v[3] = 400; v[4] = 2.0;
    assert(nb_host_window_op(h, 1, 6, v, NULL, 0));
    v[0] = 200; v[1] = 100;
    assert(nb_host_window_op(h, 1, 17, v, NULL, 0));
    const float rrBR[5] = {0, 0, 200, 100, 17};
    nb_host_window_set_resize_rects((int64_t)(uintptr_t)(__bridge void *)probe, probe.metricsGen, rrBR, 1);
    [view mouseDown:[NSEvent mouseEventWithType:NSEventTypeLeftMouseDown location:NSMakePoint(10, 10)
        modifierFlags:0 timestamp:0 windowNumber:pw.windowNumber context:nil eventNumber:0 clickCount:1 pressure:1]];
    [view mouseDragged:[NSEvent mouseEventWithType:NSEventTypeLeftMouseDragged location:NSMakePoint(110, -10)
        modifierFlags:0 timestamp:0 windowNumber:pw.windowNumber context:nil eventNumber:0 clickCount:1 pressure:1]];
    [view mouseUp:[NSEvent mouseEventWithType:NSEventTypeLeftMouseUp location:NSMakePoint(110, -10)
        modifierFlags:0 timestamp:0 windowNumber:pw.windowNumber context:nil eventNumber:0 clickCount:1 pressure:0]];
    NSRect ar1 = [pw contentRectForFrameRect:pw.frame];
    assert(fabs(ar1.size.width - 300.0) < 1.0 && fabs(ar1.size.height - 150.0) < 1.0);
    const float rrBot[5] = {0, 0, 300, 150, 15};
    nb_host_window_set_resize_rects((int64_t)(uintptr_t)(__bridge void *)probe, probe.metricsGen, rrBot, 1);
    [view mouseDown:[NSEvent mouseEventWithType:NSEventTypeLeftMouseDown location:NSMakePoint(10, 10)
        modifierFlags:0 timestamp:0 windowNumber:pw.windowNumber context:nil eventNumber:0 clickCount:1 pressure:1]];
    [view mouseDragged:[NSEvent mouseEventWithType:NSEventTypeLeftMouseDragged location:NSMakePoint(10, -40)
        modifierFlags:0 timestamp:0 windowNumber:pw.windowNumber context:nil eventNumber:0 clickCount:1 pressure:1]];
    [view mouseUp:[NSEvent mouseEventWithType:NSEventTypeLeftMouseUp location:NSMakePoint(10, -40)
        modifierFlags:0 timestamp:0 windowNumber:pw.windowNumber context:nil eventNumber:0 clickCount:1 pressure:0]];
    NSRect ar2 = [pw contentRectForFrameRect:pw.frame];
    assert(fabs(ar2.size.width - 400.0) < 1.0 && fabs(ar2.size.height - 200.0) < 1.0);
    // Traffic light observers are removed when the window closes.
    v[0] = 1; v[1] = 20; v[2] = 14;
    assert(nb_host_window_op(h, 1, 18, v, NULL, 0));
    assert(probe.trafficLightObservers.count > 0);
    NSView *tbSuper = closeBtn.superview;
    pw.releasedWhenClosed = NO;
    nb_host_window_destroy((int64_t)(uintptr_t)CFBridgingRetain(probe));
    assert(probe.trafficLightObservers.count == 0);
    [closeBtn setFrameOrigin:NSMakePoint(5, 5)];
    [NSNotificationCenter.defaultCenter postNotificationName:NSViewFrameDidChangeNotification object:tbSuper];
    assert(fabs(closeBtn.frame.origin.x - 5.0) < 0.5);
    [app.windows removeObjectForKey:@1];
    app.testSuppressTerminateCall = YES;
    Class cls = NSAppleEventManager.class;
    method_exchangeImplementations(class_getInstanceMethod(cls, @selector(testResume:)),
        class_getInstanceMethod(cls, @selector(resumeWithSuspensionID:)));
    assert([delegate applicationShouldTerminate:NSApp] == NSTerminateCancel);
    assert(nb_host_app_cancel_quit(h, app.pendingQuitToken) && resumes == 0);
    for (int i = 0; i < 4; ++i) {
      uint64_t direct = 0;
      if (i == 1 || i == 2) {
        assert([delegate applicationShouldTerminate:NSApp] == NSTerminateCancel);
        direct = app.pendingQuitToken;
        assert(direct != 0);
      }
      assert(dispatchEvent(kAEQuitApplication, i != 1) == 0);
      assert(app.pendingQuitToken != 0);
      assert(!direct || app.pendingQuitToken == direct);
      assert(app.quitReason == (i != 1));
      assert(resumes == i);
      uint64_t token = app.pendingQuitToken;
      if (i == 0) {
        assert(dispatchEvent(kAEQuitApplication, NO) == userCanceledErr);
        assert(!nb_host_app_cancel_quit(h, token + 1));
        assert(nb_host_app_confirm_quit(h, token));
        assert([delegate applicationShouldTerminate:NSApp] == NSTerminateNow);
      } else if (i == 1) {
        assert(nb_host_app_accept_quit(h, token));
      } else if (i == 2) {
        assert(nb_host_app_cancel_quit(h, token));
      } else {
        nb_host_app_destroy(h);
      }
      assert(resumes == i + 1 && result == (i < 2 ? 0 : userCanceledErr));
    }
    for (int i = 0; i < count; ++i) {
      AEDisposeDesc(&events[i]);
      AEDisposeDesc(&replies[i]);
    }
  }
  return 0;
}
