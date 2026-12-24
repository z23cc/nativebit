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
