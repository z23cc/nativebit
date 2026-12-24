// Standalone macOS host F3 regression suite (`docs/phase2-batch2-spec.md` §2.1 & §5).
// Compiled and executed in `macos-host` CI with `-fobjc-arc -Wall -Wextra -Werror -O2`.
// Includes `nb_window_macos.m` directly so static `nb_key_base_chars` / `nb_truncate_unmod_u16`
// AND real `NbMetalView` `keyDown:` / `keyUp:` / `interpretKeyEvents:` paths are all verified
// without polluting production FFI exports or `packages/nativebit/platform/macos/moon.pkg`.

#import <Cocoa/Cocoa.h>
#include <assert.h>
#include <stdio.h>
#include <string.h>
#include "platform/macos/native/nb_host.h"
#include "platform/macos/native/nb_window_macos.m"

@interface NbFakeKeyEvent : NSEvent
@property(nonatomic, assign) NSEventType fakeType;
@property(nonatomic, assign) unsigned short fakeKeyCode;
@property(nonatomic, assign) NSEventModifierFlags fakeModFlags;
@property(nonatomic, assign) BOOL fakeRepeat;
@property(nonatomic, copy) NSString *fakeTranslated;
@property(nonatomic, copy) NSString *fakeIgnoring;
@property(nonatomic, assign) int applyCallCount;
@property(nonatomic, assign) NSEventModifierFlags lastApplyMask;
@end

@implementation NbFakeKeyEvent
- (NSWindow *)window { return nil; }
- (NSEventPhase)phase { return NSEventPhaseChanged; }
- (float)rotation { return -15; }
- (float)pressure { return 0.5f; }
- (NSInteger)stage { return 2; }
- (NSPoint)locationInWindow { return NSMakePoint(20, 20); }
- (CGFloat)deltaX { return 3; }
- (CGFloat)deltaY { return -2; }
- (NSEventType)type {
  return self.fakeType ? self.fakeType : NSEventTypeKeyDown;
}
- (unsigned short)keyCode {
  return self.fakeKeyCode;
}
- (NSEventModifierFlags)modifierFlags {
  return self.fakeModFlags;
}
- (BOOL)isARepeat {
  return self.fakeRepeat;
}
- (NSTimeInterval)timestamp {
  return 1.0;
}
- (NSString *)charactersIgnoringModifiers {
  return self.fakeIgnoring;
}
- (NSString *)charactersByApplyingModifiers:(NSEventModifierFlags)modifiers {
  self.applyCallCount += 1;
  self.lastApplyMask = modifiers;
  return self.fakeTranslated;
}
@end

@interface NbTestImeMetalView : NbMetalView
@property(nonatomic, weak) NSEvent *expectedOrigEvent;
@property(nonatomic, copy) NSString *injectInsertText;
@property(nonatomic, assign) SEL injectSelector;
@property(nonatomic, assign) NSUInteger observedBudgetAtInterpret;
@property(nonatomic, assign) int interpretCalls;
@end

@implementation NbTestImeMetalView
- (void)interpretKeyEvents:(NSArray<NSEvent *> *)eventArray {
  self.interpretCalls += 1;
  assert(eventArray.count == 1U);
  assert(eventArray[0] == self.expectedOrigEvent);
  self.observedBudgetAtInterpret = self.winCtx.imeCapturedBudgetRemaining;
  if (self.injectInsertText != nil) {
    [self insertText:self.injectInsertText replacementRange:NSMakeRange(NSNotFound, 0)];
  }
  if (self.injectSelector != NULL) {
    [self doCommandBySelector:self.injectSelector];
  }
}
@end

@interface NbFakeDraggingInfo : NSObject
@property(nonatomic) NSInteger draggingSequenceNumber;
@property(nonatomic, strong) NSPasteboard *draggingPasteboard;
@property(nonatomic, assign) NSDragOperation draggingSourceOperationMask;
@property(nonatomic, assign) NSPoint draggingLocation;
@end

@implementation NbFakeDraggingInfo
@end

static uint16_t read_u16_le(const uint8_t *p) {
  uint16_t v = 0;
  memcpy(&v, p, 2);
  return v;
}

static uint32_t read_u32_le(const uint8_t *p) {
  uint32_t v = 0;
  memcpy(&v, p, 4);
  return v;
}

static uint64_t read_u64_le(const uint8_t *p) {
  uint64_t v = 0;
  memcpy(&v, p, 8);
  return v;
}

static NbAppContext *make_test_app(void) {
  NbAppContext *app = [[NbAppContext alloc] init];
  app.dispatchLedger = [NSMutableData data];
  app.eventGroups = [NSMutableDictionary dictionary];
  app.hostCommands = [NSMutableDictionary dictionary];
  app.outstandingBarriers = [NSMutableDictionary dictionary];
  app.imeSpills = [NSMutableDictionary dictionary];
  app.windows = [NSMutableDictionary dictionary];
  app.displayLinks = [NSMutableDictionary dictionary];
  app.nextGroupHandle = 1ULL;
  app.nextHostCmdHandle = 1ULL;
  app.nextSpillId = 1ULL;
  app.nextWindowId = 1U;
  return app;
}

static void clear_test_app_queue(NbAppContext *app) {
  [app.dispatchLedger setLength:0];
  [app.eventGroups removeAllObjects];
  [app.hostCommands removeAllObjects];
  [app.outstandingBarriers removeAllObjects];
  app.barrierPendingSerial = 0ULL;
  app.barrierWindowId = 0U;
  app.pendingDeferredEvent = nil;
}

// `show()` commits the window immediately, so its exposure and key signals can reach the
// ledger on any later pump. Tests that assert an exact ledger wait for them first (bounded:
// a session without a visible display never exposes the window).
static void settle_shown_window(int64_t appH, NbAppContext *app, NSWindow *win) {
  for (int i = 0; i < 100 && (win.occlusionState & NSWindowOcclusionStateVisible) == 0; i++) {
    NbDispatchEntry entry;
    (void)nb_host_poll_dispatch(appH, 10, &entry, 1);
    clear_test_app_queue(app);
  }
  NbDispatchEntry entry;
  (void)nb_host_poll_dispatch(appH, 10, &entry, 1);
  clear_test_app_queue(app);
}

static int32_t drain_test_events(NbAppContext *app, uint8_t *buf, int32_t cap) {
  int64_t h = (int64_t)(uintptr_t)(__bridge void *)app;
  return nb_host_poll_events(h, 0, buf, cap);
}

static NbWindowContext *make_test_window_ctx(NbAppContext *app) {
  NbWindowContext *ctx = [[NbWindowContext alloc] init];
  ctx.app = app;
  ctx.windowId = 1U;
  ctx.imeMirrorText = [NSMutableString string];
  ctx.imeSelectedRange = NSMakeRange(0, 0);
  ctx.imeMarkedRange = NSMakeRange(NSNotFound, 0);
  ctx.imeCapturedInterps = [NSMutableArray array];
  ctx.pendingEditSeqs = [NSMutableArray array];
  return ctx;
}

static void assert_drop_refused(NbMetalView *view, id<NSDraggingInfo> drag) {
  assert([view draggingEntered:drag] == NSDragOperationNone);
  assert([view draggingUpdated:drag] == NSDragOperationNone);
  assert(![view prepareForDragOperation:drag]);
  assert(![view performDragOperation:drag]);
  assert(view.winCtx.app.hostCommands.count == 0U);
  assert(view.winCtx.app.dispatchLedger.length == 0U);
}

static void assert_file_drop(NbMetalView *view, id<NSDraggingInfo> drag,
                             NSArray<NSString *> *expectedPaths) {
  assert([view draggingEntered:drag] == NSDragOperationCopy);
  assert([view draggingUpdated:drag] == NSDragOperationCopy);
  assert([view prepareForDragOperation:drag]);
  assert([view performDragOperation:drag]);

  NbAppContext *app = view.winCtx.app;
  assert(app.hostCommands.count == 1U);
  assert(app.dispatchLedger.length == sizeof(NbDispatchEntry));
  NbDispatchEntry entry;
  memcpy(&entry, app.dispatchLedger.bytes, sizeof(entry));
  assert(entry.channel == NB_DISPATCH_CHAN_HOST_CMD);
  assert(entry.window_id == view.winCtx.windowId);
  assert(entry.barrier_serial != 0ULL);
  assert(app.barrierPendingSerial == entry.barrier_serial);
  NbHostCommandRecord *command = app.hostCommands[@(entry.payload_handle)];
  assert(command.kind == NB_HOST_CMD_FILES_DROPPED);
  assert(command.windowId == view.winCtx.windowId);
  assert([command.strings isEqualToArray:expectedPaths]);
  nb_host_ack_barrier((int64_t)(uintptr_t)(__bridge void *)app, entry.barrier_serial);
  assert(app.barrierPendingSerial == 0ULL);
  clear_test_app_queue(app);
}

static void assert_pointer_leave(const uint8_t *record) {
  assert(read_u16_le(record) == 1U && read_u16_le(record + 2) == 32U);
  assert(read_u32_le(record + 16) == 0U && record[20] == 1U && record[21] == 0U);
  float xy[2];
  memcpy(xy, record + 24, sizeof(xy));
  assert(xy[0] == -1.0f && xy[1] == -1.0f);
}

static void test_pointer_leave(void) {
  NbAppContext *app = make_test_app();
  NbWindowContext *ctx = make_test_window_ctx(app);
  NbMetalView *view = [[NbMetalView alloc] initWithFrame:NSMakeRect(0, 0, 200, 100)];
  view.winCtx = ctx;
  ctx.metalView = view;
  app.windows[@(ctx.windowId)] = ctx;
  NSEvent *move = [NSEvent mouseEventWithType:NSEventTypeMouseMoved location:NSMakePoint(20, 20)
                               modifierFlags:0 timestamp:1.0 windowNumber:0 context:nil
                                 eventNumber:1 clickCount:0 pressure:0.0];
  NSEvent *down = [NSEvent mouseEventWithType:NSEventTypeLeftMouseDown location:NSMakePoint(20, 20)
                               modifierFlags:0 timestamp:1.1 windowNumber:0 context:nil
                                 eventNumber:2 clickCount:1 pressure:1.0];
  NSEvent *up = [NSEvent mouseEventWithType:NSEventTypeLeftMouseUp location:NSMakePoint(230, 20)
                             modifierFlags:0 timestamp:1.2 windowNumber:0 context:nil
                               eventNumber:3 clickCount:1 pressure:0.0];
  uint8_t buf[128];
  [view mouseMoved:move];
  [view mouseExited:move];
  [view mouseExited:move];
  assert(drain_test_events(app, buf, sizeof(buf)) == 64);
  assert_pointer_leave(buf + 32);

  for (int earlyExit = 0; earlyExit <= 1; earlyExit++) {
    [view mouseDown:down];
    if (earlyExit) [view mouseExited:move];
    assert(drain_test_events(app, buf, sizeof(buf)) == 32);
    uint32_t seq = read_u32_le(buf + 16);
    assert(seq != 0U && buf[20] == 0U);
    [view mouseUp:up];
    [view mouseExited:move];
    assert(drain_test_events(app, buf, sizeof(buf)) == 64);
    assert(read_u32_le(buf + 16) == seq && buf[20] == 2U);
    assert_pointer_leave(buf + 32);
  }

  // A never-ordered window is occluded even on a headless runner.
  ctx.nsWindow = [[NSWindow alloc] initWithContentRect:view.bounds styleMask:NSWindowStyleMaskTitled
                                               backing:NSBackingStoreBuffered defer:NO];
  NbWindowDelegate *delegate = [[NbWindowDelegate alloc] init];
  delegate.winCtx = ctx;
  [view mouseMoved:move];
  [delegate windowDidChangeOcclusionState:[NSNotification notificationWithName:NSWindowDidChangeOcclusionStateNotification
                                                                       object:ctx.nsWindow]];
  assert(drain_test_events(app, buf, sizeof(buf)) == 96);
  assert_pointer_leave(buf + 32);
  assert(read_u16_le(buf + 64) == 4U && read_u32_le(buf + 80) == 2U);
}

// A pasteboard that another app writes to right after its text was read for the first time.
@interface NbBusyPasteboard : NSObject
@property(nonatomic, strong) NSPasteboard *board;
@property(nonatomic, copy) void (^interfere)(void);
@end

@implementation NbBusyPasteboard
- (NSInteger)changeCount {
  return self.board.changeCount;
}
- (NSArray<NSPasteboardItem *> *)pasteboardItems {
  return self.board.pasteboardItems;
}
- (NSString *)stringForType:(NSPasteboardType)type {
  NSString *text = [self.board stringForType:type];
  void (^interfere)(void) = self.interfere;
  self.interfere = nil;
  if (interfere != nil) interfere();
  return text;
}
@end

// The text and the HTML that one read gives, with " | " between them.
static NSString *rich_of(id pb, int32_t max_html) {
  uint8_t out[256];
  const int32_t size = nb_pasteboard_get_rich(pb, out, (int32_t)sizeof(out), max_html);
  assert(size >= 4 && size <= (int32_t)sizeof(out));
  uint32_t units = 0;
  memcpy(&units, out, 4);
  const size_t html = 4 + units * 2;
  return [NSString stringWithFormat:@"%@ | %@",
      [[NSString alloc] initWithBytes:out + 4 length:units * 2
                             encoding:NSUTF16LittleEndianStringEncoding],
      [[NSString alloc] initWithBytes:out + html length:(size_t)size - html
                             encoding:NSUTF8StringEncoding]];
}

static NSPasteboardItem *clip_item(NSString *text, NSString *html) {
  NSPasteboardItem *item = [[NSPasteboardItem alloc] init];
  if (text != nil) [item setString:text forType:NSPasteboardTypeString];
  if (html != nil) [item setString:html forType:NSPasteboardTypeHTML];
  return item;
}

// One read gives the text and the HTML of one version, and HTML only when it is all of that.
static void test_rich_pasteboard(void) {
  NSPasteboard *pb = [NSPasteboard pasteboardWithUniqueName];
  void (^put)(NSArray *) = ^(NSArray *items) {
    [pb clearContents];
    assert([pb writeObjects:items]);
  };
  put(@[ clip_item(@"中🚀", @"<b>中🚀</b>") ]);
  assert([rich_of(pb, 100) isEqualToString:@"中🚀 | <b>中🚀</b>"]);
  assert([rich_of(pb, 3) isEqualToString:@"中🚀 | "]);
  uint8_t few[32];
  memset(few, 0xAA, sizeof(few));
  assert(nb_pasteboard_get_rich(pb, NULL, 0, 100) == 24);
  assert(nb_pasteboard_get_rich(pb, few, 23, 100) == 24 && few[0] == 0xAA);
  assert(nb_pasteboard_get_rich(pb, few, 24, 100) == 24 && few[24] == 0xAA);
  put(@[ clip_item(@"first", nil), clip_item(@"second", @"<b>second</b>") ]);
  assert([rich_of(pb, 100) isEqualToString:@"first\nsecond | "]);
  put(@[ clip_item(nil, @"<b>a</b>") ]);
  assert([rich_of(pb, 100) isEqualToString:@" | <b>a</b>"]);

  put(@[ clip_item(@"old", @"<b>old</b>") ]);
  NbBusyPasteboard *busy = [[NbBusyPasteboard alloc] init];
  busy.board = pb;
  busy.interfere = ^{ put(@[ clip_item(@"new", nil) ]); };
  assert([rich_of(busy, 100) isEqualToString:@"new | "]);
  put(@[ clip_item(@"old", nil) ]);
  busy.interfere = ^{ put(@[ clip_item(@"new", @"<b>new</b>") ]); };
  assert([rich_of(busy, 100) isEqualToString:@"new | <b>new</b>"]);
  [pb releaseGlobally];
}

static void test_file_drop(void) {
  NbAppContext *app = make_test_app();
  NbWindowContext *ctx = make_test_window_ctx(app);
  ctx.windowId = 17U;
  NbMetalView *view = [[NbMetalView alloc] initWithFrame:NSMakeRect(0, 0, 200, 100)];
  view.winCtx = ctx;
  ctx.metalView = view;
  int64_t windowHandle = (int64_t)(uintptr_t)(__bridge void *)ctx;

  NSPasteboard *pasteboard = [NSPasteboard pasteboardWithUniqueName];
  NbFakeDraggingInfo *info = [[NbFakeDraggingInfo alloc] init];
  info.draggingPasteboard = pasteboard;
  info.draggingSourceOperationMask = NSDragOperationCopy;
  info.draggingLocation = NSMakePoint(10, 20);
  id<NSDraggingInfo> drag = (id<NSDraggingInfo>)info;

  NSArray<NSString *> *paths = @[@"/tmp/資料-🙂.txt", @"/tmp/second file.txt"];
  NSArray<NSURL *> *urls = @[
    [NSURL fileURLWithPath:paths[0] isDirectory:NO],
    [NSURL fileURLWithPath:paths[1] isDirectory:NO]
  ];
  assert([pasteboard writeObjects:urls]);
  assert(view.registeredDraggedTypes.count == 0U);
  assert_drop_refused(view, drag);

  assert(nb_host_window_set_file_drop(windowHandle, 1) == 1);
  assert([view.registeredDraggedTypes containsObject:NSPasteboardTypeFileURL]);
  assert_file_drop(view, drag, paths);

  NSMutableArray<NSString *> *manyPaths = [NSMutableArray array];
  NSMutableArray<NSURL *> *manyURLs = [NSMutableArray array];
  for (unsigned i = 0; i < 20U; i++) {
    NSString *path = [NSString stringWithFormat:@"/tmp/large-drop-%u.txt", i];
    [manyPaths addObject:path];
    [manyURLs addObject:[NSURL fileURLWithPath:path isDirectory:NO]];
  }
  [pasteboard clearContents];
  assert([pasteboard writeObjects:manyURLs]);
  assert_file_drop(view, drag, [manyPaths subarrayWithRange:NSMakeRange(0, 9)]);

  [pasteboard clearContents];
  NSArray *nonFiles = @[[NSURL URLWithString:@"https://example.org/file"], @"/tmp/plain text"];
  assert([pasteboard writeObjects:nonFiles]);
  assert_drop_refused(view, drag);

  [pasteboard clearContents];
  assert([pasteboard writeObjects:manyURLs]);
  info.draggingSourceOperationMask = NSDragOperationMove;
  assert_drop_refused(view, drag);
  info.draggingSourceOperationMask = NSDragOperationCopy;
  assert(nb_host_window_set_file_drop(windowHandle, 0) == 1);
  assert(view.registeredDraggedTypes.count == 0U);
  assert_drop_refused(view, drag);

  ctx.isInspectorPanel = YES;
  assert(nb_host_window_set_file_drop(windowHandle, 1) == 0);
  assert(view.registeredDraggedTypes.count == 0U);
  assert_drop_refused(view, drag);
  assert(nb_host_window_set_file_drop(0, 1) == 0);
  [pasteboard releaseGlobally];
}

static dispatch_semaphore_t g_test27_gen2_entered = nil;
static dispatch_semaphore_t g_test27_gen2_release = nil;

static void nb_test27_resize_hook(uint64_t backing_gen) {
  if (backing_gen == 2ULL) {
    dispatch_semaphore_signal(g_test27_gen2_entered);
    dispatch_semaphore_wait(g_test27_gen2_release, DISPATCH_TIME_FOREVER);
  }
}

static void nb_build_surface_ext_packet(
    uint32_t frame_id,
    uint32_t surface_id,
    uint32_t surface_gen,
    NSMutableData *outBase,
    NSMutableData *outSidecar) {
  // Minimal valid NBFP v1 packet: 1 DrawQuadRange(0, 1) + 1 NbQuad (64 bytes)
  NbFrameHeader hdr;
  memset(&hdr, 0, sizeof(hdr));
  hdr.magic = NB_FRAME_MAGIC;
  hdr.version = NB_FRAME_VERSION;
  hdr.flags = 1U; // clear
  hdr.frame_id = frame_id;
  hdr.clear_rgba = 0xFF000000U;
  hdr.viewport_w_px = 16U;
  hdr.viewport_h_px = 16U;
  hdr.scale_factor = 1.0f;
  hdr.cmd_count = 1U;
  hdr.quad_count = 1U;
  hdr.cmd_offset = (uint32_t)sizeof(NbFrameHeader);
  hdr.quad_offset = hdr.cmd_offset + (uint32_t)sizeof(NbCmdWire);
  hdr.total_bytes = hdr.quad_offset + (uint32_t)sizeof(NbQuad);
  hdr.aux_offset = 0U;
  hdr.aux_bytes = 0U;

  NbCmdWire cmd;
  memset(&cmd, 0, sizeof(cmd));
  cmd.tag = NB_CMD_DRAW_QUAD_RANGE;
  cmd.w1 = 0U;
  cmd.w2 = 1U;

  NbQuad q;
  memset(&q, 0, sizeof(q));
  q.x = 0.0f;
  q.y = 0.0f;
  q.w = 8.0f;
  q.h = 8.0f;
  q.fill_rgba = 0x00000000U;

  [outBase appendBytes:&hdr length:sizeof(hdr)];
  [outBase appendBytes:&cmd length:sizeof(cmd)];
  [outBase appendBytes:&q length:sizeof(q)];

  NbSidecarHeader sh;
  memset(&sh, 0, sizeof(sh));
  sh.magic = NB_SIDECAR_MAGIC;
  sh.version = NB_SIDECAR_VERSION;
  sh.frame_id = frame_id;
  sh.required_caps = NB_CAP_OFFSCREEN_SURFACE;
  sh.icon_epoch = 0U;
  sh.entry_count = 1U;
  sh.total_bytes = (uint32_t)sizeof(NbSidecarHeader) + (uint32_t)sizeof(NbSidecarEntry);

  NbSidecarEntry ent;
  memset(&ent, 0, sizeof(ent));
  ent.cmd_ordinal = 0U;
  ent.kind = NB_EXT_SURFACE_QUAD;
  ent.p[0] = surface_id;
  ent.p[1] = surface_gen;
  ent.p[2] = 65535U;
  ent.p[3] = 1U; // TopLeft1to1, premul

  [outSidecar appendBytes:&sh length:sizeof(sh)];
  [outSidecar appendBytes:&ent length:sizeof(ent)];
}

static void test_native_close_request(void) {
  int64_t appH = nb_host_app_create();
  assert(appH != 0);
  int64_t winH = nb_host_window_create(appH, NULL, 0, 240, 160);
  assert(winH != 0);
  NbAppContext *app = (__bridge NbAppContext *)(void *)(uintptr_t)appH;
  NbWindowContext *ctx = (__bridge NbWindowContext *)(void *)(uintptr_t)winH;
  NSWindow *win = ctx.nsWindow;
  nb_host_window_show(winH);
  assert(win.isVisible);
  settle_shown_window(appH, app, win);

  for (int attempt = 0; attempt < 2; attempt++) {
    [[win standardWindowButton:NSWindowCloseButton] performClick:nil];
    assert(win.isVisible);
    NbDispatchEntry entry;
    assert(nb_host_poll_dispatch(appH, 0, &entry, 1) == 1);
    assert(entry.channel == NB_DISPATCH_CHAN_EVENT_RING);
    assert(entry.window_id == ctx.windowId);
    uint8_t bytes[32];
    int32_t required = 0;
    assert(nb_host_take_event_group(
        appH, entry.payload_handle, bytes, (int32_t)sizeof(bytes), &required) == 32);
    assert(read_u16_le(bytes) == 4U);  // Signal.
    assert(read_u32_le(bytes + 4) == ctx.windowId);
    assert(read_u32_le(bytes + 16) == 1U);  // CloseRequested.
    assert(app.dispatchLedger.length == 0U);
  }

  nb_host_window_destroy(winH);
  assert(!win.isVisible);
  nb_host_app_destroy(appH);
}

static NSData *nb_build_window_packet(NbWindowContext *ctx, uint32_t frame_id) {
  CAMetalLayer *layer = [ctx.metalView metalLayer];
  NbFrameHeader hdr;
  memset(&hdr, 0, sizeof(hdr));
  hdr.magic = NB_FRAME_MAGIC;
  hdr.version = NB_FRAME_VERSION;
  hdr.flags = 1U; // clear
  hdr.frame_id = frame_id;
  hdr.clear_rgba = 0xFF000000U;
  hdr.viewport_w_px = (uint32_t)llround(layer.drawableSize.width);
  hdr.viewport_h_px = (uint32_t)llround(layer.drawableSize.height);
  hdr.scale_factor = (float)layer.contentsScale;
  hdr.cmd_count = 1U;
  hdr.quad_count = 1U;
  hdr.cmd_offset = (uint32_t)sizeof(NbFrameHeader);
  hdr.quad_offset = hdr.cmd_offset + (uint32_t)sizeof(NbCmdWire);
  hdr.total_bytes = hdr.quad_offset + (uint32_t)sizeof(NbQuad);
  NbCmdWire cmd;
  memset(&cmd, 0, sizeof(cmd));
  cmd.tag = NB_CMD_DRAW_QUAD_RANGE;
  cmd.w2 = 1U;
  NbQuad q;
  memset(&q, 0, sizeof(q));
  q.w = 8.0f;
  q.h = 8.0f;
  q.fill_rgba = 0xFF0000FFU;
  NSMutableData *pkt = [NSMutableData data];
  [pkt appendBytes:&hdr length:sizeof(hdr)];
  [pkt appendBytes:&cmd length:sizeof(cmd)];
  [pkt appendBytes:&q length:sizeof(q)];
  return pkt;
}

// Completed command buffers on the window's domain; independent of whether the window server
// ever presents them, so the test does not depend on the window becoming visible.
static uint64_t wait_gpu_samples(int64_t domainH, uint64_t want) {
  uint64_t stats[7] = {0};
  for (int i = 0; i < 500; i++) {
    assert(nb_host_domain_gpu_stats(domainH, stats) == 1);
    if (stats[0] >= want) {
      break;
    }
    usleep(10000);
  }
  return stats[0];
}

static uint64_t gpu_samples_now(int64_t domainH) {
  uint64_t stats[7] = {0};
  assert(nb_host_domain_gpu_stats(domainH, stats) == 1);
  return stats[0];
}

// Drain the command queue so any frame that was mistakenly submitted completes before checking.
static void flush_gpu_queue(NbWindowContext *ctx) {
  id<MTLCommandQueue> queue = ctx.app.commandQueue;
  if (queue != nil) {
    id<MTLCommandBuffer> barrier = [queue commandBuffer];
    [barrier commit];
    [barrier waitUntilCompleted];
  }
  usleep(50000);
}

static int32_t submit_window_packet(int64_t winH, NSData *pkt) {
  return nb_host_window_submit(winH, (const uint8_t *)pkt.bytes, (int32_t)pkt.length);
}

// The windows are never shown, so no drawable can be presented behind the test's back; the
// presented state is driven through the tracker instead.
static void test_first_exposure_represent(void) {
  const char *prev_damage_env = getenv("NATIVEBIT_METAL_DAMAGE");
  char *saved_damage_env = (prev_damage_env != NULL) ? strdup(prev_damage_env) : NULL;
  unsetenv("NATIVEBIT_METAL_DAMAGE");

  int64_t appH = nb_host_app_create();
  assert(appH != 0);
  int64_t domainH = appH;

  // 1. The last Accepted packet is kept until the first exposure, then presented once more.
  int64_t winH = nb_host_window_create(appH, NULL, 0, 64, 48);
  assert(winH != 0);
  NbWindowContext *ctx = (__bridge NbWindowContext *)(void *)(uintptr_t)winH;
  assert(ctx.firstExposurePending && ctx.firstExposureBase == nil);
  nb_host_domain_gpu_stats_reset(domainH);
  NSData *first = nb_build_window_packet(ctx, 1U);
  NSData *second = nb_build_window_packet(ctx, 2U);
  assert(submit_window_packet(winH, first) == NB_SUBMIT_ACCEPTED);
  assert(submit_window_packet(winH, second) == NB_SUBMIT_ACCEPTED);
  assert(ctx.firstExposurePending);
  assert([ctx.firstExposureBase isEqualToData:second]);
  assert(ctx.firstExposureSidecar == nil);
  assert(wait_gpu_samples(domainH, 2ULL) == 2ULL);
  nb_window_present_first_exposure(ctx);
  assert(!ctx.firstExposurePending && ctx.firstExposureBase == nil);
  assert(wait_gpu_samples(domainH, 3ULL) == 3ULL);
  // One-shot: a later exposure or Accepted frame neither presents again nor keeps packets.
  nb_window_present_first_exposure(ctx);
  assert(submit_window_packet(winH, nb_build_window_packet(ctx, 3U)) == NB_SUBMIT_ACCEPTED);
  assert(ctx.firstExposureBase == nil);
  assert(wait_gpu_samples(domainH, 4ULL) == 4ULL);
  flush_gpu_queue(ctx);
  assert(gpu_samples_now(domainH) == 4ULL);
  nb_host_window_destroy(winH);

  // 2. A window whose drawable was already presented is not presented again on exposure.
  winH = nb_host_window_create(appH, NULL, 0, 64, 48);
  assert(winH != 0);
  ctx = (__bridge NbWindowContext *)(void *)(uintptr_t)winH;
  nb_host_domain_gpu_stats_reset(domainH);
  assert(submit_window_packet(winH, nb_build_window_packet(ctx, 1U)) == NB_SUBMIT_ACCEPTED);
  assert(ctx.firstExposureBase != nil);
  assert(wait_gpu_samples(domainH, 1ULL) == 1ULL);
  [ctx.presentTracker recordPresentedTime:1.0];
  nb_window_present_first_exposure(ctx);
  assert(!ctx.firstExposurePending && ctx.firstExposureBase == nil);
  flush_gpu_queue(ctx);
  assert(gpu_samples_now(domainH) == 1ULL);
  nb_host_window_destroy(winH);

  // 3. Once a frame has been presented, the next Accepted submit drops the kept packet. Both
  //    frames complete before the window goes, so no late completion reaches the next counts.
  winH = nb_host_window_create(appH, NULL, 0, 64, 48);
  assert(winH != 0);
  ctx = (__bridge NbWindowContext *)(void *)(uintptr_t)winH;
  nb_host_domain_gpu_stats_reset(domainH);
  assert(submit_window_packet(winH, nb_build_window_packet(ctx, 1U)) == NB_SUBMIT_ACCEPTED);
  assert(ctx.firstExposureBase != nil);
  [ctx.presentTracker recordPresentedTime:1.0];
  assert(submit_window_packet(winH, nb_build_window_packet(ctx, 2U)) == NB_SUBMIT_ACCEPTED);
  assert(!ctx.firstExposurePending && ctx.firstExposureBase == nil);
  assert(wait_gpu_samples(domainH, 2ULL) == 2ULL);
  nb_host_window_destroy(winH);

  // 4. A packet laid out for metrics that have since changed is not replayed; a newer Accepted
  //    packet for the current metrics replaces it and is.
  winH = nb_host_window_create(appH, NULL, 0, 64, 48);
  assert(winH != 0);
  ctx = (__bridge NbWindowContext *)(void *)(uintptr_t)winH;
  nb_host_domain_gpu_stats_reset(domainH);
  assert(submit_window_packet(winH, nb_build_window_packet(ctx, 1U)) == NB_SUBMIT_ACCEPTED);
  assert(wait_gpu_samples(domainH, 1ULL) == 1ULL);
  uint32_t gen = ctx.metricsGen;
  nb_host_window_set_unified_titlebar(winH, 1);
  assert(ctx.metricsGen != gen);
  assert(ctx.firstExposurePending && ctx.firstExposureBase != nil);
  nb_window_present_first_exposure(ctx);
  assert(!ctx.firstExposurePending && ctx.firstExposureBase == nil);
  flush_gpu_queue(ctx);
  assert(gpu_samples_now(domainH) == 1ULL);
  nb_host_window_destroy(winH);

  winH = nb_host_window_create(appH, NULL, 0, 64, 48);
  assert(winH != 0);
  ctx = (__bridge NbWindowContext *)(void *)(uintptr_t)winH;
  nb_host_domain_gpu_stats_reset(domainH);
  assert(submit_window_packet(winH, nb_build_window_packet(ctx, 1U)) == NB_SUBMIT_ACCEPTED);
  gen = ctx.metricsGen;
  nb_host_window_set_unified_titlebar(winH, 1);
  assert(ctx.metricsGen != gen);
  NSData *relaid = nb_build_window_packet(ctx, 2U);
  assert(submit_window_packet(winH, relaid) == NB_SUBMIT_ACCEPTED);
  assert([ctx.firstExposureBase isEqualToData:relaid]);
  assert(ctx.firstExposureMetricsGen == ctx.metricsGen);
  assert(wait_gpu_samples(domainH, 2ULL) == 2ULL);
  nb_window_present_first_exposure(ctx);
  assert(wait_gpu_samples(domainH, 3ULL) == 3ULL);
  nb_host_window_destroy(winH);
  nb_host_app_destroy(appH);
  if (saved_damage_env != NULL) {
    setenv("NATIVEBIT_METAL_DAMAGE", saved_damage_env, 1);
    free(saved_damage_env);
  } else {
    unsetenv("NATIVEBIT_METAL_DAMAGE");
  }
}

// A frame Accepted on a visible window before its first exposure was handled stays kept until a
// drawable is really presented: hidden before the GPU finished, the window replays it on the next
// exposure. Only the kept packet, its release and the exact GPU sample counts are checked here;
// whether the replay reaches the screen depends on the window server and is covered by the
// windowed startup gate (taskdesk verify_b4_startup.mjs). Without a visible display the window
// never exposes, so there is nothing to check.
static void pump_test_app(int64_t appH, NbAppContext *app) {
  NbDispatchEntry entry;
  (void)nb_host_poll_dispatch(appH, 10, &entry, 1);
  clear_test_app_queue(app);
}

static void test_first_exposure_kept_until_presented(void) {
  const char *prev_damage_env = getenv("NATIVEBIT_METAL_DAMAGE");
  char *saved_damage_env = (prev_damage_env != NULL) ? strdup(prev_damage_env) : NULL;
  unsetenv("NATIVEBIT_METAL_DAMAGE");

  int64_t appH = nb_host_app_create();
  assert(appH != 0);
  int64_t domainH = appH;
  int64_t winH = nb_host_window_create(appH, NULL, 0, 64, 48);
  assert(winH != 0);
  NbWindowContext *ctx = (__bridge NbWindowContext *)(void *)(uintptr_t)winH;
  nb_host_window_show(winH);
  settle_shown_window(appH, ctx.app, ctx.nsWindow);
  if ((ctx.nsWindow.occlusionState & NSWindowOcclusionStateVisible) != 0) {
    // The exposure was handled while settling; re-arm it as if its notification were still queued.
    ctx.firstExposurePending = YES;
    id<MTLSharedEvent> fence = [ctx.app.device newSharedEvent];
    id<MTLCommandBuffer> blocker = [ctx.app.commandQueue commandBuffer];
    [blocker encodeWaitForEvent:fence value:1ULL];
    [blocker commit];
    nb_host_domain_gpu_stats_reset(domainH);
    assert(submit_window_packet(winH, nb_build_window_packet(ctx, 1U)) == NB_SUBMIT_ACCEPTED);
    assert(ctx.presentTracker.presentCount == 0ULL);
    assert(ctx.firstExposurePending && ctx.firstExposureBase != nil);

    [ctx.nsWindow orderOut:nil];
    [CATransaction flush];
    for (int i = 0; i < 200 && (ctx.nsWindow.occlusionState & NSWindowOcclusionStateVisible) != 0; i++) {
      pump_test_app(appH, ctx.app);
    }
    assert((ctx.nsWindow.occlusionState & NSWindowOcclusionStateVisible) == 0);
    fence.signaledValue = 1ULL;
    assert(wait_gpu_samples(domainH, 1ULL) == 1ULL);
    assert(ctx.firstExposurePending && ctx.firstExposureBase != nil);

    // Replay once the window is on screen, as reviewer A's late.py does: a drawable presented from
    // inside the exposure notification of a just-reordered window can be skipped by the server.
    NSData *keptBase = ctx.firstExposureBase;
    NSData *keptSidecar = ctx.firstExposureSidecar;
    ctx.firstExposurePending = NO;
    nb_host_window_show(winH);
    for (int i = 0; i < 200 && (ctx.nsWindow.occlusionState & NSWindowOcclusionStateVisible) == 0; i++) {
      pump_test_app(appH, ctx.app);
    }
    for (int i = 0; i < 5; i++) {
      pump_test_app(appH, ctx.app);
    }
    ctx.firstExposurePending = YES;
    ctx.firstExposureBase = keptBase;
    ctx.firstExposureSidecar = keptSidecar;
    nb_window_present_first_exposure(ctx);
    [CATransaction flush];
    assert(!ctx.firstExposurePending && ctx.firstExposureBase == nil);
    assert(wait_gpu_samples(domainH, 2ULL) == 2ULL);
  } else {
    fprintf(stderr, "first exposure on a visible window: no visible display, not checked\n");
  }
  nb_host_window_destroy(winH);
  nb_host_app_destroy(appH);
  if (saved_damage_env != NULL) {
    setenv("NATIVEBIT_METAL_DAMAGE", saved_damage_env, 1);
    free(saved_damage_env);
  }
}

// A first window that fails on the pipelines must leave the process unclaimed: no foreground
// pump, application delegate or menu, so another context can still open its windows.
static void test_failed_first_window_claims_nothing(void) {
  assert(g_nb_foreground_app == nil);
  int64_t appA = nb_host_app_create();
  assert(appA != 0);
  NbAppContext *a = (__bridge NbAppContext *)(void *)(uintptr_t)appA;
  a.pipelinesAttempted = YES;
  a.corePipelinesReady = NO;
  assert(nb_host_window_create(appA, NULL, 0, 64, 48) == 0);
  assert(!a.appBootstrapped && !a.ownsForegroundPump);
  assert(g_nb_foreground_app == nil);

  int64_t appB = nb_host_app_create();
  assert(appB != 0);
  NbAppContext *b = (__bridge NbAppContext *)(void *)(uintptr_t)appB;
  assert(nb_host_prepare_pump(appB) && b.appBootstrapped && b.windows.count == 0);
  assert(nb_host_prepare_pump(appB) && !nb_host_prepare_pump(appA));
  int64_t winB = nb_host_window_create(appB, NULL, 0, 64, 48);
  assert(winB != 0);
  assert(b.appBootstrapped && b.ownsForegroundPump && g_nb_foreground_app == b);
  assert(nb_host_window_create(appA, NULL, 0, 64, 48) == 0);
  nb_host_window_destroy(winB);
  nb_host_app_destroy(appB);
  nb_host_app_destroy(appA);
  assert(g_nb_foreground_app == nil);
}

static void assert_toolbar_action(int64_t appH, uint32_t windowId, uint32_t index) {
  NbDispatchEntry entries[2];
  assert(nb_host_peek_dispatch(appH, 0, entries, 2) == 1);
  NbDispatchEntry entry = entries[0];
  assert(entry.channel == NB_DISPATCH_CHAN_HOST_CMD);
  assert(entry.window_id == windowId);
  uint32_t meta[4];
  uint64_t arg;
  float xy[2];
  assert(nb_host_take_host_command(appH, entry.payload_handle, meta, &arg, xy, NULL, 0, NULL) == 1);
  assert(meta[0] == NB_HOST_CMD_TOOLBAR_ACTION);
  assert(meta[1] == windowId);
  assert(meta[2] == index);
  nb_host_consume_dispatch_entry(appH, entry.channel, entry.payload_handle);
  nb_host_ack_barrier(appH, entry.barrier_serial);
}

static void test_grouped_toolbar(int64_t appH, NbAppContext *app) {
  int64_t winH = nb_host_window_create(appH, NULL, 0, 360, 240);
  assert(winH != 0);
  NSWindow *win = ((__bridge NbWindowContext *)(void *)(uintptr_t)winH).nsWindow;
  uint32_t windowId = nb_host_window_id(winH);
  const uint8_t json[] =
      "[[\"Back\",\"chevron.left\",1],[\"Add\",\"plus\",0],[\"Remove\",\"minus\",2]]";
  assert(nb_host_window_install_toolbar(winH, json, (int32_t)(sizeof(json) - 1U), 5U, 0) == 1);
  nb_host_window_show(winH);
  settle_shown_window(appH, app, win);

  NSArray<NSToolbarItem *> *items = win.toolbar.items;
  assert(items.count == 4U);
  NSToolbarItem *back = items[0];
  NSToolbarItem *add = items[1];
  NSToolbarItem *remove = items[3];
  assert([items[2].itemIdentifier isEqualToString:NSToolbarSpaceItemIdentifier]);
  assert([back.label isEqualToString:@"Back"] && back.enabled);
  assert([add.label isEqualToString:@"Add"] && !add.enabled);
  assert([remove.label isEqualToString:@"Remove"] && remove.enabled);
  if (@available(macOS 11.0, *)) {
    assert(back.isNavigational);
    assert(!add.isNavigational && !remove.isNavigational);
  }

  assert([NSApp sendAction:add.action to:add.target from:add]);
  assert(app.hostCommands.count == 0U && app.dispatchLedger.length == 0U);
  assert([NSApp sendAction:back.action to:back.target from:back]);
  assert_toolbar_action(appH, windowId, 0U);
  assert([NSApp sendAction:remove.action to:remove.target from:remove]);
  assert_toolbar_action(appH, windowId, 2U);

  nb_host_window_toolbar_enable(winH, 2U);
  assert(!back.enabled && add.enabled && !remove.enabled);
  assert([NSApp sendAction:remove.action to:remove.target from:remove]);
  assert(app.hostCommands.count == 0U && app.dispatchLedger.length == 0U);
  assert([NSApp sendAction:add.action to:add.target from:add]);
  assert_toolbar_action(appH, windowId, 1U);
  nb_host_window_destroy(winH);
}

static void test_native_toolbar(void) {
  int64_t appH = nb_host_app_create();
  assert(appH != 0);
  int64_t winH = nb_host_window_create(appH, NULL, 0, 360, 240);
  assert(winH != 0);
  NbAppContext *app = (__bridge NbAppContext *)(void *)(uintptr_t)appH;
  NSWindow *win = ((__bridge NbWindowContext *)(void *)(uintptr_t)winH).nsWindow;
  uint32_t windowId = nb_host_window_id(winH);
  assert(win.toolbar == nil);
  assert(!win.isVisible);

  const uint8_t json[] = "[[\"Add\",\"plus\"],[\"Remove\",\"minus\"]]";
  assert(nb_host_window_install_toolbar(winH, json, (int32_t)(sizeof(json) - 1U), 1U, 0) == 1);
  assert(win.toolbar != nil);
  nb_host_window_show(winH);
  assert(win.isVisible);
  settle_shown_window(appH, app, win);

  NSToolbar *toolbar = win.toolbar;
  assert(toolbar.items.count == 2U);
  NSToolbarItem *add = toolbar.items[0];
  NSToolbarItem *remove = toolbar.items[1];
  assert([add.label isEqualToString:@"Add"] && add.enabled);
  assert([remove.label isEqualToString:@"Remove"] && !remove.enabled);

  assert(add.target != nil && add.action != NULL);
  assert(remove.target != nil && remove.action != NULL);
  // Send directly through AppKit so the host action itself must reject disabled items.
  assert([NSApp sendAction:remove.action to:remove.target from:remove]);
  assert(app.hostCommands.count == 0U);
  assert(app.dispatchLedger.length == 0U);
  assert([NSApp sendAction:add.action to:add.target from:add]);
  assert_toolbar_action(appH, windowId, 0U);

  nb_host_window_toolbar_enable(winH, 2U);
  assert(!add.enabled && remove.enabled);
  assert([NSApp sendAction:add.action to:add.target from:add]);
  assert(app.hostCommands.count == 0U);
  assert(app.dispatchLedger.length == 0U);
  assert([NSApp sendAction:remove.action to:remove.target from:remove]);
  assert_toolbar_action(appH, windowId, 1U);

  id target = remove.target;
  SEL action = remove.action;
  assert([NSApp sendAction:action to:target from:remove]);
  assert(app.hostCommands.count == 1U);
  nb_host_window_destroy(winH);
  assert(!win.isVisible && win.toolbar == nil);
  assert(app.hostCommands.count == 0U);
  // A retained native target must not enqueue for the destroyed window.
  (void)[NSApp sendAction:action to:target from:remove];
  assert(app.hostCommands.count == 0U);
  NbDispatchEntry entry;
  assert(nb_host_peek_dispatch(appH, 0, &entry, 1) == 0);
  test_grouped_toolbar(appH, app);
  nb_host_app_destroy(appH);
}

// A change of the display options wakes every window of an app that asked for the transparency since
// the last one, and no other app.
static void test_display_options_wake(void) {
  int64_t appH = nb_host_app_create();
  int64_t wins[2] = {nb_host_window_create(appH, NULL, 0, 360, 240),
                     nb_host_window_create(appH, NULL, 0, 360, 240)};
  assert(appH != 0 && wins[0] != 0 && wins[1] != 0);
  NbAppContext *app = (__bridge NbAppContext *)(void *)(uintptr_t)appH;
  uint8_t buf[256];
  for (int pass = 0; pass < 4; pass++) {
    clear_test_app_queue(app);
    if (pass == 1) (void)nb_host_prefers_reduced_transparency();
    if (pass == 3) (void)nb_host_prefers_reduced_motion();
    [NSWorkspace.sharedWorkspace.notificationCenter
        postNotificationName:NSWorkspaceAccessibilityDisplayOptionsDidChangeNotification
                      object:nil];
    assert(drain_test_events(app, buf, (int32_t)sizeof(buf)) == (pass == 1 || pass == 3 ? 64 : 0));
  }
  nb_host_window_destroy(wins[0]);
  nb_host_window_destroy(wins[1]);
  nb_host_app_destroy(appH);
}

static void test_metal_view_perform_key_equivalent(void) {
  NbAppContext *app = make_test_app();
  NbWindowContext *ctx = make_test_window_ctx(app);
  NSWindow *win = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 200, 100)
                                              styleMask:NSWindowStyleMaskTitled
                                                backing:NSBackingStoreBuffered
                                                  defer:NO];
  win.releasedWhenClosed = NO;
  NbMetalView *view = [[NbMetalView alloc] initWithFrame:NSMakeRect(0, 0, 200, 100)];
  view.winCtx = ctx;
  [win setContentView:view];
  [win makeFirstResponder:view];
  clear_test_app_queue(app);
  uint8_t evBuf[8192];

  // Unclaimed Cmd+A / Cmd+V reach keyDown: via performKeyEquivalent: when view is firstResponder.
  NSEvent *cmdA = [NSEvent keyEventWithType:NSEventTypeKeyDown
                                   location:NSMakePoint(10, 10)
                              modifierFlags:NSEventModifierFlagCommand
                                  timestamp:1.0
                               windowNumber:win.windowNumber
                                    context:nil
                                 characters:@"a"
                charactersIgnoringModifiers:@"a"
                                  isARepeat:NO
                                    keyCode:0];
  assert([view performKeyEquivalent:cmdA] == YES);
  int32_t n = drain_test_events(app, evBuf, (int32_t)sizeof(evBuf));
  assert(n == 44);
  assert(read_u16_le(evBuf + 0) == 3U);
  assert(read_u16_le(evBuf + 20) == 8U);
  assert(read_u16_le(evBuf + 40) == (uint16_t)'a');

  NSEvent *cmdV = [NSEvent keyEventWithType:NSEventTypeKeyDown
                                   location:NSMakePoint(10, 10)
                              modifierFlags:NSEventModifierFlagCommand
                                  timestamp:1.1
                               windowNumber:win.windowNumber
                                    context:nil
                                 characters:@"v"
                charactersIgnoringModifiers:@"v"
                                  isARepeat:NO
                                    keyCode:9];
  assert([view performKeyEquivalent:cmdV] == YES);
  n = drain_test_events(app, evBuf, (int32_t)sizeof(evBuf));
  assert(n == 44);
  assert(read_u16_le(evBuf + 0) == 3U);
  assert(read_u16_le(evBuf + 20) == 8U);
  assert(read_u16_le(evBuf + 40) == (uint16_t)'v');

  // Non-Command keys are not swallowed by performKeyEquivalent:.
  NSEvent *plainA = [NSEvent keyEventWithType:NSEventTypeKeyDown
                                     location:NSMakePoint(10, 10)
                                modifierFlags:0
                                    timestamp:1.2
                                 windowNumber:win.windowNumber
                                      context:nil
                                   characters:@"a"
                  charactersIgnoringModifiers:@"a"
                                    isARepeat:NO
                                      keyCode:0];
  assert([view performKeyEquivalent:plainA] == NO);
  assert(drain_test_events(app, evBuf, (int32_t)sizeof(evBuf)) == 0);

  // Inspector panels and views that are not firstResponder refuse performKeyEquivalent:.
  ctx.isInspectorPanel = YES;
  assert([view performKeyEquivalent:cmdA] == NO);
  assert(drain_test_events(app, evBuf, (int32_t)sizeof(evBuf)) == 0);
  ctx.isInspectorPanel = NO;

  [win makeFirstResponder:nil];
  assert([view performKeyEquivalent:cmdA] == NO);
  assert(drain_test_events(app, evBuf, (int32_t)sizeof(evBuf)) == 0);
  [win close];
}

int main(void) {
  @autoreleasepool {
    [NSApplication sharedApplication];

    {
      NbAppContext *app = make_test_app();
      NbWindowContext *ctx = make_test_window_ctx(app);
      app.windows[@(ctx.windowId)] = ctx;
      NbMetalView *view = [[NbMetalView alloc] initWithFrame:NSMakeRect(0, 0, 200, 100)];
      view.winCtx = ctx;
      NbFakeKeyEvent *event = [NbFakeKeyEvent new];
      [view rotateWithEvent:event];
      [view pressureChangeWithEvent:event];
      [view quickLookWithEvent:event];
      uint8_t buf[128];
      assert(drain_test_events(app, buf, sizeof(buf)) == 120);
      assert(read_u16_le(buf + 100) == 0x0800);
      assert(buf[16] == 2 && read_u16_le(buf + 20) == 0x2000 && read_u32_le(buf + 36) == 0xc1700000);
      assert(read_u16_le(buf + 60) == 0x1000 && read_u32_le(buf + 72) == 0x40000000 &&
             read_u32_le(buf + 76) == 0x3f000000);
    }
    // 1. Command+q translated (Russian ignoring='й') -> 1 call, Command mask, translatedCommandQ=YES
    {
      NbFakeKeyEvent *ev = [[NbFakeKeyEvent alloc] init];
      ev.fakeKeyCode = 12;
      ev.fakeTranslated = @"q";
      ev.fakeIgnoring = @"\u0439";
      BOOL isCmdQ = NO;
      NSString *w = nb_key_base_chars(ev, 8U, &isCmdQ);
      assert(ev.applyCallCount == 1);
      assert(ev.lastApplyMask == NSEventModifierFlagCommand);
      assert([w isEqualToString:@"q"]);
      assert(isCmdQ == YES);
    }

    // 2. Non-command (mods=0) -> mask 0, translatedCommandQ=NO even when char is 'q'
    {
      NbFakeKeyEvent *ev = [[NbFakeKeyEvent alloc] init];
      ev.fakeKeyCode = 12;
      ev.fakeTranslated = @"q";
      ev.fakeIgnoring = @"q";
      BOOL isCmdQ = YES;
      NSString *w = nb_key_base_chars(ev, 0U, &isCmdQ);
      assert(ev.applyCallCount == 1);
      assert(ev.lastApplyMask == 0);
      assert([w isEqualToString:@"q"]);
      assert(isCmdQ == NO);
    }

    // 3. nil / empty translation -> fallback to charactersIgnoringModifiers, NEVER authorizes Cmd+Q
    {
      NbFakeKeyEvent *evNil = [[NbFakeKeyEvent alloc] init];
      evNil.fakeKeyCode = 12;
      evNil.fakeTranslated = nil;
      evNil.fakeIgnoring = @"q";
      BOOL isCmdQ = YES;
      NSString *w = nb_key_base_chars(evNil, 8U, &isCmdQ);
      assert(evNil.applyCallCount == 1);
      assert([w isEqualToString:@"q"]);
      assert(isCmdQ == NO);

      NbFakeKeyEvent *evEmpty = [[NbFakeKeyEvent alloc] init];
      evEmpty.fakeKeyCode = 12;
      evEmpty.fakeTranslated = @"";
      evEmpty.fakeIgnoring = @"q";
      isCmdQ = YES;
      w = nb_key_base_chars(evEmpty, 8U, &isCmdQ);
      assert(evEmpty.applyCallCount == 1);
      assert([w isEqualToString:@"q"]);
      assert(isCmdQ == NO);
    }

    // 4. Multi-char translated starting with 'q' -> NEVER authorizes Cmd+Q
    {
      NbFakeKeyEvent *ev = [[NbFakeKeyEvent alloc] init];
      ev.fakeKeyCode = 12;
      ev.fakeTranslated = @"qx";
      ev.fakeIgnoring = @"q";
      BOOL isCmdQ = YES;
      NSString *w = nb_key_base_chars(ev, 8U, &isCmdQ);
      assert(ev.applyCallCount == 1);
      assert([w isEqualToString:@"qx"]);
      assert(isCmdQ == NO);
    }

    // 5. Both nil -> empty string @""
    {
      NbFakeKeyEvent *ev = [[NbFakeKeyEvent alloc] init];
      ev.fakeKeyCode = 47;
      ev.fakeTranslated = nil;
      ev.fakeIgnoring = nil;
      BOOL isCmdQ = YES;
      NSString *w = nb_key_base_chars(ev, 8U, &isCmdQ);
      assert([w isEqualToString:@""]);
      assert(isCmdQ == NO);
    }

    // 6. Surrogate-pair-safe 1024 UTF-16 truncation (1023 'a' + U+1F600 -> 1023 units)
    {
      NSMutableString *big = [NSMutableString stringWithCapacity:1026];
      for (int i = 0; i < 1023; i++) [big appendString:@"a"];
      [big appendString:@"\U0001F600"];
      assert(big.length == 1025U);
      NbFakeKeyEvent *ev = [[NbFakeKeyEvent alloc] init];
      ev.fakeKeyCode = 0;
      ev.fakeTranslated = big;
      BOOL isCmdQ = YES;
      NSString *w = nb_key_base_chars(ev, 0U, &isCmdQ);
      assert(w.length == 1023U);
      assert(isCmdQ == NO);
    }

    // 7. Real NbMetalView keyDown:/keyUp:: P3.1 Cmd+Q no longer emits window-local CloseRequested
    //    (routed exclusively via mainMenu -> terminate: -> AppQuitRequested), plus Cmd+Shift+Q,
    //    fallback, Ctrl+Repeat, KeyUp.
    {
      NbAppContext *app = make_test_app();
      NbWindowContext *ctx = make_test_window_ctx(app);
      NbMetalView *view = [[NbMetalView alloc] initWithFrame:NSMakeRect(0, 0, 200, 100)];
      view.winCtx = ctx;
      uint8_t evBuf[8192];

      // 7a. P3.1: Direct view keyDown Cmd+Q MUST emit Key (kind=3), NOT CloseRequested (kind=4)!
      NbFakeKeyEvent *qDown = [[NbFakeKeyEvent alloc] init];
      qDown.fakeKeyCode = 12;
      qDown.fakeModFlags = NSEventModifierFlagCommand;
      qDown.fakeRepeat = NO;
      qDown.fakeTranslated = @"q";
      qDown.fakeIgnoring = @"\u0439";
      [view keyDown:qDown];
      assert(qDown.applyCallCount == 1);
      int32_t n = drain_test_events(app, evBuf, (int32_t)sizeof(evBuf));
      assert(n == 44);
      const uint8_t *b = evBuf;
      assert(read_u16_le(b + 0) == 3U);
      assert(read_u16_le(b + 20) == 8U);
      assert(b[22] == 0U);
      assert(read_u16_le(b + 24) == 1U);
      assert(read_u16_le(b + 40) == (uint16_t)'q');

      // 7b. P3.1: applicationShouldTerminate: returns NSTerminateCancel + queues AppQuitRequested(token)
      //     (non-modal one-shot quit-token handshake, zero NSTerminateLater modal deadlock).
      {
        NbAppDelegate *del = [[NbAppDelegate alloc] init];
        del.app = app;
        app.testSuppressTerminateCall = YES;
        NSApplicationTerminateReply r1 = [del applicationShouldTerminate:NSApp];
        assert(r1 == NSTerminateCancel);
        assert(app.pendingQuitToken != 0ULL);
        uint64_t tok1 = app.pendingQuitToken;
        // Repeated request while pending does NOT allocate a duplicate token
        NSApplicationTerminateReply r1dup = [del applicationShouldTerminate:NSApp];
        assert(r1dup == NSTerminateCancel);
        assert(app.pendingQuitToken == tok1);

        NbDispatchEntry entries[4];
        int64_t appH = (int64_t)(uintptr_t)(__bridge void *)app;
        int32_t dn = nb_host_poll_dispatch(appH, 0, entries, 4);
        assert(dn == 1);
        assert(entries[0].channel == NB_DISPATCH_CHAN_HOST_CMD);
        assert(entries[0].barrier_serial != 0ULL);
        uint32_t meta4[4] = {0};
        uint64_t u64v = 0ULL;
        float xy2[2] = {0};
        uint8_t sbuf[64];
        int32_t strBytes = 0;
        int32_t ok = nb_host_take_host_command(
            appH, entries[0].payload_handle, meta4, &u64v, xy2, sbuf,
            (int32_t)sizeof(sbuf), &strBytes);
        assert(ok == 1 && strBytes == 0);
        assert(meta4[0] == NB_HOST_CMD_APP_QUIT_REQUESTED);
        assert(u64v == tok1);
        nb_host_ack_barrier(appH, entries[0].barrier_serial);
        assert(app.barrierPendingSerial == 0ULL);

        // Cancel quit clears pending token; stale confirm is rejected.
        assert(nb_host_app_cancel_quit(appH, tok1 + 1ULL) == 0);
        assert(nb_host_app_cancel_quit(appH, tok1) == 1);
        assert(nb_host_app_confirm_quit(appH, tok1) == 0);

        // Re-request quit, then confirm -> authorized second applicationShouldTerminate: returns NSTerminateNow.
        assert([del applicationShouldTerminate:NSApp] == NSTerminateCancel);
        uint64_t tok2 = app.pendingQuitToken;
        assert(tok2 != 0ULL && tok2 != tok1);
        assert(nb_host_app_confirm_quit(appH, tok2) == 1);
        NSApplicationTerminateReply r2 = [del applicationShouldTerminate:NSApp];
        assert(r2 == NSTerminateNow);
        assert(app.pendingQuitToken == 0ULL && app.authorizedQuitToken == 0ULL);
        clear_test_app_queue(app);
      }

      // 7c. Fallback nil with ignoring='q' and vk=12 -> MUST emit Key (kind=3), NOT CloseRequested!
      clear_test_app_queue(app);
      NbFakeKeyEvent *qFallback = [[NbFakeKeyEvent alloc] init];
      qFallback.fakeKeyCode = 12;
      qFallback.fakeModFlags = NSEventModifierFlagCommand;
      qFallback.fakeRepeat = NO;
      qFallback.fakeTranslated = nil;
      qFallback.fakeIgnoring = @"q";
      [view keyDown:qFallback];
      assert(qFallback.applyCallCount == 1);
      n = drain_test_events(app, evBuf, (int32_t)sizeof(evBuf));
      assert(n == 44);
      b = evBuf;
      assert(read_u16_le(b + 0) == 3U);
      assert(read_u16_le(b + 20) == 8U);
      assert(read_u16_le(b + 24) == 1U);
      assert(read_u16_le(b + 40) == (uint16_t)'q');

      // 7d. Cmd+Shift+Q -> Key(mods=9, unmod='Q'), NOT CloseRequested
      clear_test_app_queue(app);
      NbFakeKeyEvent *qShift = [[NbFakeKeyEvent alloc] init];
      qShift.fakeKeyCode = 12;
      qShift.fakeModFlags = NSEventModifierFlagCommand | NSEventModifierFlagShift;
      qShift.fakeRepeat = NO;
      qShift.fakeTranslated = @"Q";
      qShift.fakeIgnoring = @"Q";
      [view keyDown:qShift];
      assert(qShift.applyCallCount == 1);
      n = drain_test_events(app, evBuf, (int32_t)sizeof(evBuf));
      assert(n == 44);
      b = evBuf;
      assert(read_u16_le(b + 0) == 3U);
      assert(read_u16_le(b + 20) == 9U);
      assert(b[22] == 0U);
      assert(read_u16_le(b + 24) == 1U);
      assert(read_u16_le(b + 40) == (uint16_t)'Q');

      // 7e. Cmd+Shift+. fallback '>' -> Key(mods=9, unmod='>')
      clear_test_app_queue(app);
      NbFakeKeyEvent *cmdShiftDot = [[NbFakeKeyEvent alloc] init];
      cmdShiftDot.fakeKeyCode = 47;
      cmdShiftDot.fakeModFlags = NSEventModifierFlagCommand | NSEventModifierFlagShift;
      cmdShiftDot.fakeRepeat = NO;
      cmdShiftDot.fakeTranslated = nil;
      cmdShiftDot.fakeIgnoring = @">";
      [view keyDown:cmdShiftDot];
      assert(cmdShiftDot.applyCallCount == 1);
      n = drain_test_events(app, evBuf, (int32_t)sizeof(evBuf));
      assert(n == 44);
      b = evBuf;
      assert(read_u16_le(b + 0) == 3U);
      assert(read_u16_le(b + 20) == 9U);
      assert(read_u16_le(b + 40) == (uint16_t)'>');

      // 7f. Ctrl+N repeat -> Key(mods=2, phase=2 Repeat, unmod='n')
      clear_test_app_queue(app);
      NbFakeKeyEvent *ctrlNRep = [[NbFakeKeyEvent alloc] init];
      ctrlNRep.fakeKeyCode = 45;
      ctrlNRep.fakeModFlags = NSEventModifierFlagControl;
      ctrlNRep.fakeRepeat = YES;
      ctrlNRep.fakeTranslated = @"n";
      ctrlNRep.fakeIgnoring = @"n";
      [view keyDown:ctrlNRep];
      assert(ctrlNRep.applyCallCount == 1);
      assert(ctrlNRep.lastApplyMask == 0);
      n = drain_test_events(app, evBuf, (int32_t)sizeof(evBuf));
      assert(n == 44);
      b = evBuf;
      assert(read_u16_le(b + 0) == 3U);
      assert(read_u16_le(b + 20) == 2U);
      assert(b[22] == 2U); // Repeat
      assert(read_u16_le(b + 40) == (uint16_t)'n');

      // 7g. keyUp with 1025-unit string -> Key(phase=1 Up, unmodLen=1023)
      clear_test_app_queue(app);
      NSMutableString *big = [NSMutableString stringWithCapacity:1026];
      for (int i = 0; i < 1023; i++) [big appendString:@"b"];
      [big appendString:@"\U0001F600"];
      NbFakeKeyEvent *kUp = [[NbFakeKeyEvent alloc] init];
      kUp.fakeType = NSEventTypeKeyUp;
      kUp.fakeKeyCode = 11;
      kUp.fakeModFlags = 0;
      kUp.fakeTranslated = big;
      [view keyUp:kUp];
      assert(kUp.applyCallCount == 1);
      n = drain_test_events(app, evBuf, (int32_t)sizeof(evBuf));
      assert(n > 40);
      b = evBuf;
      assert(read_u16_le(b + 0) == 3U);
      assert(b[22] == 1U); // Up
      assert(read_u16_le(b + 24) == 1023U);
    }

    // 8. Active IME keyDown: passes original NSEvent to interpretKeyEvents:, computes exact
    //    truncated unmod budget, and emits single Key with SpillRef for 34k insertText.
    {
      NbAppContext *app = make_test_app();
      NbWindowContext *ctx = make_test_window_ctx(app);
      ctx.imeActive = YES;
      ctx.imeSessionId = 7U;
      NbTestImeMetalView *view =
          [[NbTestImeMetalView alloc] initWithFrame:NSMakeRect(0, 0, 200, 100)];
      view.winCtx = ctx;
      uint8_t evBuf[8192];

      NSMutableString *wireBig = [NSMutableString stringWithCapacity:1026];
      for (int i = 0; i < 1023; i++) [wireBig appendString:@"a"];
      [wireBig appendString:@"\U0001F600"];

      NSMutableString *insert34k = [NSMutableString stringWithCapacity:34000];
      for (int i = 0; i < 34000; i++) [insert34k appendString:@"z"];

      NbFakeKeyEvent *ev = [[NbFakeKeyEvent alloc] init];
      ev.fakeKeyCode = 6;
      ev.fakeModFlags = 0;
      ev.fakeTranslated = wireBig;
      ev.fakeIgnoring = @"z";
      view.expectedOrigEvent = ev;
      view.injectInsertText = insert34k;

      [view keyDown:ev];
      assert(ev.applyCallCount == 1);
      assert(view.interpretCalls == 1);
      NSUInteger expectedPadded = ((1023U * 2U) + 3U) & ~(NSUInteger)3;
      NSUInteger expectedBudget = NB_MAX_EVENT_RECORD_BYTES - (16U + 24U + expectedPadded);
      assert(view.observedBudgetAtInterpret == expectedBudget);

      int32_t n = drain_test_events(app, evBuf, (int32_t)sizeof(evBuf));
      const uint8_t *b = evBuf;
      assert(read_u16_le(b + 0) == 3U);
      assert(read_u16_le(b + 24) == 1023U); // unmodLen
      assert(read_u16_le(b + 26) == 1U);    // interpCount
      assert(read_u32_le(b + 28) == 7U);    // sessionId
      assert(read_u64_le(b + 32) == 1ULL);  // editSeq

      // Locate single SpillRef sub-record right after padded unmod_chars
      NSUInteger subOff = 40U + expectedPadded;
      assert(subOff + 12U == (NSUInteger)n);
      assert(read_u16_le(b + subOff + 0) == 4U);  // SpillRef tag
      assert(read_u16_le(b + subOff + 2) == 12U); // sub_len
      uint64_t handle = read_u64_le(b + subOff + 4);
      assert(handle != 0ULL);
      NbImeSpillPayload *spill = app.imeSpills[@(handle)];
      assert(spill != nil);
      assert(spill.text.length == 34000U);
      assert(ctx.imeMirrorText.length == 34000U);

      // Synthetic IME-only outside keyDown keeps unmodLen == 0 and synthetic flag set
      clear_test_app_queue(app);
      [view insertText:@"ok" replacementRange:NSMakeRange(NSNotFound, 0)];
      n = drain_test_events(app, evBuf, (int32_t)sizeof(evBuf));
      assert(n >= 40);
      b = evBuf;
      assert(read_u16_le(b + 0) == 3U);
      assert(read_u32_le(b + 16) == NB_KEY_CODE_SYNTHETIC_IME);
      assert((b[23] & NB_KEY_FLAG_SYNTHETIC_IME_ONLY) != 0U);
      assert(read_u16_le(b + 24) == 0U);
    }

    // Cocoa's Ctrl+N Selector keeps the same unmodified key payload as the raw path.
    {
      NbAppContext *app = make_test_app();
      NbWindowContext *ctx = make_test_window_ctx(app);
      NbTestImeMetalView *view =
          [[NbTestImeMetalView alloc] initWithFrame:NSMakeRect(0, 0, 200, 100)];
      view.winCtx = ctx;
      NbFakeKeyEvent *ev = [[NbFakeKeyEvent alloc] init];
      ev.fakeKeyCode = 45;
      ev.fakeModFlags = NSEventModifierFlagControl;
      ev.fakeTranslated = @"n";
      ev.fakeIgnoring = @"n";
      view.expectedOrigEvent = ev;
      view.injectSelector = @selector(moveDown:);
      uint8_t raw[128], withSelector[128];
      [view keyDown:ev];
      assert(drain_test_events(app, raw, (int32_t)sizeof(raw)) == 44);
      ctx.imeActive = YES;
      [view keyDown:ev];
      assert(drain_test_events(app, withSelector, (int32_t)sizeof(withSelector)) == 52);
      assert(view.interpretCalls == 1);
      assert(read_u32_le(raw + 16) == 45U);
      assert(read_u16_le(raw + 20) == 2U);
      assert(memcmp(raw + 16, withSelector + 16, 10U) == 0);
      assert(read_u16_le(withSelector + 24) == 1U);
      assert(read_u16_le(withSelector + 26) == 1U);
      assert(read_u16_le(raw + 40) == 'n' && read_u16_le(withSelector + 40) == 'n');
      assert(read_u16_le(withSelector + 44) == 1U);
      assert(read_u32_le(withSelector + 48) == 4U);
    }

    // 9. Smoke real NSEvent constructed via AppKit keyEventWithType: (zero crash on headless runner)
    {
      NSEvent *realEv = [NSEvent keyEventWithType:NSEventTypeKeyDown
                                         location:NSZeroPoint
                                    modifierFlags:NSEventModifierFlagCommand
                                        timestamp:1.0
                                     windowNumber:0
                                          context:nil
                                       characters:@"k"
                      charactersIgnoringModifiers:@"k"
                                        isARepeat:NO
                                          keyCode:40];
      assert(realEv != nil);
      BOOL isCmdQ = YES;
      NSString *w = nb_key_base_chars(realEv, 8U, &isCmdQ);
      assert(w != nil);
      assert(isCmdQ == NO);
    }

    // 10. P3.1: 64-bit dispatchSerial crossing 2^32 (no 32-bit truncation / rollover)
    {
      NbAppContext *app = make_test_app();
      app.dispatchSerial = 0xFFFFFFFFULL;
      nb_event_append_pointer(app, 1U, 100ULL, 1U, 0U, 0U, 0U, 10.0f, 20.0f); // barrier!
      assert(app.dispatchSerial == 0x100000000ULL);
      assert(app.barrierPendingSerial == 0x100000000ULL);
      int64_t appH = (int64_t)(uintptr_t)(__bridge void *)app;
      NbDispatchEntry entries[2];
      int32_t dn = nb_host_poll_dispatch(appH, 0, entries, 2);
      assert(dn == 1);
      assert(entries[0].barrier_serial == 0x100000000ULL);
      // A truncated 32-bit ack (0 or low word) MUST NOT clear the 64-bit barrier!
      nb_host_ack_barrier(appH, 0xFFFFFFFFULL);
      assert(app.barrierPendingSerial == 0x100000000ULL);
      nb_host_ack_barrier(appH, 0x100000000ULL);
      assert(app.barrierPendingSerial == 0ULL);
    }

    // 11. P3.1: Stale IME group A purged with pending key B intact (zero positional handle shift)
    {
      NbAppContext *app = make_test_app();
      NbWindowContext *ctx = make_test_window_ctx(app);
      app.windows[@(ctx.windowId)] = ctx;
      ctx.imeActive = YES;
      ctx.imeSessionId = 3U;

      // Group A: stale session 3 IME key with interp
      NSData *subA = nb_encode_interp_insert_text(-1, 0, @"A");
      uint64_t ghA = nb_event_append_key_with_interps(
          app, ctx.windowId, 10ULL, 0U, 0U, 0U, 0U, 3U, 1ULL, @"a", @[subA]);
      assert(ghA != 0ULL);
      // Group B: non-IME plain key 'b' immediately following A
      nb_event_append_key(app, ctx.windowId, 20ULL, 11U, 0U, 0U, 0U, @"b");

      // Advance session 3 -> 4 -> purges A, leaves B's handle & payload intact!
      int64_t winH = (int64_t)(uintptr_t)(__bridge void *)ctx;
      nb_host_window_sync_ime_model(winH, 1, 4U, 1ULL, NULL, 0, 0, 0, -1, 0);

      int64_t appH = (int64_t)(uintptr_t)(__bridge void *)app;
      NbDispatchEntry entries[4];
      int32_t dn = nb_host_poll_dispatch(appH, 0, entries, 4);
      assert(dn == 1);
      assert(entries[0].channel == NB_DISPATCH_CHAN_EVENT_RING);
      assert(entries[0].payload_handle != ghA);
      uint8_t buf[256];
      int32_t req = 0;
      int32_t n = nb_host_take_event_group(
          appH, entries[0].payload_handle, buf, (int32_t)sizeof(buf), &req);
      assert(n == 44 && req == 44);
      assert(read_u16_le(buf + 0) == 3U);
      assert(read_u32_le(buf + 16) == 11U);
      assert(read_u16_le(buf + 40) == (uint16_t)'b');
    }

    // 12. P3.1: Deferred NSEvent replay after barrier ack (no lost keystroke!)
    {
      NbAppContext *app = make_test_app();
      NbWindowContext *ctx = make_test_window_ctx(app);
      app.windows[@(ctx.windowId)] = ctx;
      NSWindow *win = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 200, 100)
                                                  styleMask:NSWindowStyleMaskTitled
                                                    backing:NSBackingStoreBuffered
                                                      defer:NO];
      win.releasedWhenClosed = NO;
      NbMetalView *view = [[NbMetalView alloc] initWithFrame:NSMakeRect(0, 0, 200, 100)];
      view.winCtx = ctx;
      ctx.nsWindow = win;
      ctx.metalView = view;
      [NSApp setActivationPolicy:NSApplicationActivationPolicyAccessory];
      win.contentView = view;
      [win makeFirstResponder:view];
      [win makeKeyAndOrderFront:nil];
      [NSApp activateIgnoringOtherApps:YES];
      for (int k = 0; k < 3; k++) {
        NSEvent *pe = [NSApp nextEventMatchingMask:NSEventMaskAny
                                         untilDate:[NSDate dateWithTimeIntervalSinceNow:0.005]
                                            inMode:NSDefaultRunLoopMode
                                           dequeue:YES];
        if (pe) [NSApp sendEvent:pe];
      }
      if (getenv("GITHUB_ACTIONS")) {
        for (int i = 0; i < 100 && (!NSApp.active || !win.keyWindow); ++i) {
          NSEvent *e = [NSApp nextEventMatchingMask:NSEventMaskAny
              untilDate:[NSDate dateWithTimeIntervalSinceNow:0.01] inMode:NSDefaultRunLoopMode dequeue:YES];
          if (e) [NSApp sendEvent:e];
        }
        clear_test_app_queue(app);
        assert(nb_lock(ctx, 42, YES));
        [view mouseMoved:[NbFakeKeyEvent new]];
        [NSWorkspace.sharedWorkspace.notificationCenter
            postNotificationName:NSWorkspaceActiveSpaceDidChangeNotification object:nil];
        assert(!nbLocked);
        uint8_t buf[128];
        assert(drain_test_events(app, buf, sizeof(buf)) == 96);
        assert(buf[20] == 0 && buf[52] == 1 && buf[84] == 3);
        assert(read_u32_le(buf + 48) == 42 && read_u32_le(buf + 56) == 0x40400000);
        puts("MAC_POINTER_LOCK_PASS");
      }
      clear_test_app_queue(app);
      app.appBootstrapped = YES;

      NSEvent *keyB = [NSEvent keyEventWithType:NSEventTypeKeyDown
                                       location:NSMakePoint(10, 10)
                                  modifierFlags:0
                                      timestamp:2.0
                                   windowNumber:win.windowNumber
                                        context:nil
                                     characters:@"b"
                    charactersIgnoringModifiers:@"b"
                                      isARepeat:NO
                                        keyCode:11];
      // Simulate post-wait barrier arming while keyB was already dequeued:
      app.outstandingBarriers[@(77ULL)] = @(ctx.windowId);
      nb_recompute_barrier_from_outstanding(app);
      app.pendingDeferredEvent = keyB;

      int64_t appH = (int64_t)(uintptr_t)(__bridge void *)app;
      NbDispatchEntry entries[4];
      // While barrier is unacknowledged, keyB MUST NOT be dispatched!
      assert(nb_host_poll_dispatch(appH, 0, entries, 4) == 0);
      assert(app.pendingDeferredEvent == keyB);

      // Acknowledge barrier -> next poll replays keyB verbatim!
      nb_host_ack_barrier(appH, 77ULL);
      int32_t dn = nb_host_poll_dispatch(appH, 0, entries, 4);
      assert(dn >= 1);
      assert(app.pendingDeferredEvent == nil);
      BOOL sawKeyB = NO;
      uint8_t buf[256];
      for (int32_t i = 0; i < dn; i++) {
        if (entries[i].channel == NB_DISPATCH_CHAN_EVENT_RING) {
          int32_t req = 0;
          int32_t bn = nb_host_take_event_group(
              appH, entries[i].payload_handle, buf, (int32_t)sizeof(buf), &req);
          if (bn == 44 && read_u16_le(buf + 0) == 3U && read_u32_le(buf + 16) == 11U) {
            sawKeyB = YES;
          }
        }
      }
      assert(sawKeyB);
      [win close];
    }

    // 13. P3.1: Lock-unified display wake (zero missed-wake race) + multi-window liveResize disable
    {
      NbAppContext *app = make_test_app();
      app.appBootstrapped = YES;
      // DisplayLink firing while pumpBlocking == YES must clear pumpBlocking & advance serial
      NbDisplayLinkEntry *dl = [[NbDisplayLinkEntry alloc] init];
      dl.app = app;
      dl.displayId = 99U;
      dl.generation = 1ULL;
      app.displayLinks[@(99U)] = dl;
      app.pumpBlocking = YES;
      [dl onDisplayLink:nil];
      assert(app.pendingDisplaySerial == 1ULL);
      assert(app.pumpBlocking == NO);
      // Stale generation displayLink tick MUST be ignored!
      NbDisplayLinkEntry *staleDl = [[NbDisplayLinkEntry alloc] init];
      staleDl.app = app;
      staleDl.displayId = 99U;
      staleDl.generation = 0ULL;
      [staleDl onDisplayLink:nil];
      assert(app.pendingDisplaySerial == 1ULL);

      // Multi-window liveResize trampoline governance: >= 2 windows disables trampoline
      NbWindowContext *w1 = make_test_window_ctx(app);
      w1.windowId = 1U;
      NbWindowContext *w2 = make_test_window_ctx(app);
      w2.windowId = 2U;
      app.windows[@(1U)] = w1;
      app.windows[@(2U)] = w2;
      nb_live_resize_begin(w1);
      assert(w1.inLiveResize == YES);
      assert(w1.liveResizeTrampolineActive == NO);
      assert(app.liveResizeObserver == NULL);
      nb_live_resize_end(w1);
      assert(w1.inLiveResize == NO);
    }

    // 14. P3.1: Monotonic non-wrapping window_id exhaustion & single foreground coordinator guard
    {
      NbAppContext *app1 = make_test_app();
      app1.nextWindowId = UINT32_MAX;
      app1.windowIdExhausted = YES;
      int64_t h1 = (int64_t)(uintptr_t)(__bridge void *)app1;
      assert(nb_host_window_create_ex(
                 h1, NB_WINDOW_ROLE_PEER, NB_DOMAIN_MAIN_SHARED, 0U,
                 (const uint8_t *)"X", 1, 200, 100) == 0);
      // Single foreground coordinator guard: once app1 claims foreground pump, app2 is rejected
      NbAppContext *app2 = make_test_app();
      g_nb_foreground_app = app1;
      app1.ownsForegroundPump = YES;
      assert(nb_bootstrap_nsapp_if_needed(app2) == NO);
      nb_apple_cleanup_app_on_destroy(app1);
      assert(g_nb_foreground_app == nil);
    }

    // 15. P3.1 review fixes: dispatched barriers & payloads survive ledger pop through destroy/purge
    {
      // 15a: A resigns key (serial 1), B becomes key (serial 2), both drained, B destroyed before ack
      //      -> A's unacknowledged serial 1 MUST remain pending until ack(1)!
      NbAppContext *app = make_test_app();
      NbWindowContext *winA = make_test_window_ctx(app);
      winA.windowId = 1U;
      NbWindowContext *winB = make_test_window_ctx(app);
      winB.windowId = 2U;
      app.windows[@(1U)] = winA;
      app.windows[@(2U)] = winB;

      nb_event_append_signal_ex(app, 1U, 100ULL, 5U, 0U, 0.0f, 0.0f, YES); // serial 1 (A)
      nb_event_append_signal_ex(app, 2U, 110ULL, 5U, 1U, 0.0f, 0.0f, YES); // serial 2 (B)
      int64_t appH = (int64_t)(uintptr_t)(__bridge void *)app;
      NbDispatchEntry entries[4];
      int32_t dn = nb_host_poll_dispatch(appH, 0, entries, 4);
      assert(dn == 2);
      assert(entries[0].barrier_serial == 1ULL && entries[1].barrier_serial == 2ULL);
      assert(app.barrierPendingSerial == 2ULL);

      // Destroy B before ack: B's serial 2 is cancelled, A's serial 1 MUST stay armed!
      int64_t winBH = (int64_t)(uintptr_t)CFBridgingRetain(winB);
      nb_host_window_destroy(winBH);
      assert(app.barrierPendingSerial == 1ULL);
      assert(app.barrierWindowId == 1U);
      nb_host_ack_barrier(appH, 1ULL);
      assert(app.barrierPendingSerial == 0ULL);

      // 15b: Poll an IME group (with a SpillRef), then advance session BEFORE take_event_group
      //      -> take_event_group MUST return 0 (no dangling SpillRef bytes!).
      winA.imeActive = YES;
      winA.imeSessionId = 3U;
      uint64_t sid = nb_store_ime_spill(app, 0, 1U, 3U, -1, 0, 0, 0, @"big", nil);
      NSData *subSpill = nb_encode_interp_spill_ref(sid);
      uint64_t gh = nb_event_append_key_with_interps(
          app, 1U, 200ULL, 0U, 0U, 0U, 0U, 3U, 1ULL, @"a", @[subSpill]);
      assert(gh != 0ULL);
      dn = nb_host_poll_dispatch(appH, 0, entries, 4);
      assert(dn == 1 && entries[0].payload_handle == gh);
      // Advance session 3 -> 4 BEFORE caller calls nb_host_take_event_group!
      int64_t winAH = (int64_t)(uintptr_t)(__bridge void *)winA;
      nb_host_window_sync_ime_model(winAH, 1, 4U, 1ULL, NULL, 0, 0, 0, -1, 0);
      assert(app.imeSpills[@(sid)] == nil);
      uint8_t buf[256];
      int32_t req = 0;
      assert(nb_host_take_event_group(appH, gh, buf, (int32_t)sizeof(buf), &req) == 0);
    }

    // 16. P3.1: Legacy nb_host_poll_events returns NB_POLL_COMMAND_PENDING (-3) on Quit (no wedge),
    //     and nb_host_poll_dispatch recovers both Quit and the following key in exact arrival order.
    {
      NbAppContext *app = make_test_app();
      int64_t appH = (int64_t)(uintptr_t)(__bridge void *)app;
      NbAppDelegate *del = [[NbAppDelegate alloc] init];
      del.app = app;
      assert([del applicationShouldTerminate:NSApp] == NSTerminateCancel);
      nb_event_append_key(app, 1U, 300ULL, 0U, 0U, 0U, 0U, @"a");

      uint8_t evBuf[256];
      assert(nb_host_poll_events(appH, 0, evBuf, (int32_t)sizeof(evBuf)) ==
             NB_POLL_COMMAND_PENDING);

      NbDispatchEntry entries[4];
      int32_t dn = nb_host_poll_dispatch(appH, 0, entries, 4);
      assert(dn == 2);
      assert(entries[0].channel == NB_DISPATCH_CHAN_HOST_CMD);
      assert(entries[1].channel == NB_DISPATCH_CHAN_EVENT_RING);
      uint32_t meta4[4] = {0};
      uint64_t u64v = 0ULL;
      float xy2[2] = {0};
      uint8_t sbuf[32];
      int32_t sbytes = 0;
      assert(nb_host_take_host_command(
                 appH, entries[0].payload_handle, meta4, &u64v, xy2, sbuf, 32, &sbytes) == 1);
      assert(meta4[0] == NB_HOST_CMD_APP_QUIT_REQUESTED);
      int32_t req = 0;
      assert(nb_host_take_event_group(appH, entries[1].payload_handle, evBuf, 256, &req) == 44);
      nb_host_ack_barrier(appH, entries[0].barrier_serial);
      assert(app.barrierPendingSerial == 0ULL);
    }

    // 17. P3.1: End-to-end NbMainMenu -> Cmd+Q -> terminate: -> applicationShouldTerminate:
    {
      NbAppContext *app = make_test_app();
      NbAppDelegate *del = [[NbAppDelegate alloc] init];
      del.app = app;
      id<NSApplicationDelegate> prevDel = NSApp.delegate;
      NSMenu *prevMenu = NSApp.mainMenu;
      NSApp.delegate = del;

      NbMainMenu *menu = [[NbMainMenu alloc] initWithTitle:@"MainMenu"];
      NSMenuItem *appItem = [[NSMenuItem alloc] initWithTitle:@"NativeBit" action:nil keyEquivalent:@""];
      NSMenu *appSub = [[NSMenu alloc] initWithTitle:@"NativeBit"];
      NSMenuItem *quitItem = [[NSMenuItem alloc] initWithTitle:@"Quit"
                                                        action:@selector(terminate:)
                                                 keyEquivalent:@"q"];
      quitItem.keyEquivalentModifierMask = NSEventModifierFlagCommand;
      [appSub addItem:quitItem];
      appItem.submenu = appSub;
      [menu addItem:appItem];
      NSApp.mainMenu = menu;

      NSEvent *cmdQ = [NSEvent keyEventWithType:NSEventTypeKeyDown
                                       location:NSMakePoint(10, 10)
                                  modifierFlags:NSEventModifierFlagCommand
                                      timestamp:3.0
                                   windowNumber:0
                                        context:nil
                                     characters:@"q"
                    charactersIgnoringModifiers:@"q"
                                      isARepeat:NO
                                        keyCode:12];
      BOOL handled = [menu performKeyEquivalent:cmdQ];
      assert(handled == YES);
      assert(app.pendingQuitToken != 0ULL);
      NSApp.mainMenu = prevMenu;
      NSApp.delegate = prevDel;
    }

    // 18. P3.1: Per-screen displayTickSerial isolation + menu tracking & liveResize create guard
    {
      NbAppContext *app = make_test_app();
      int64_t appH = (int64_t)(uintptr_t)(__bridge void *)app;
      assert(nb_host_app_active_display_links(appH) == 0);
      NbDisplayLinkEntry *dlA = [[NbDisplayLinkEntry alloc] init];
      dlA.app = app;
      dlA.displayId = 101U;
      dlA.generation = 1ULL;
      NbDisplayLinkEntry *dlB = [[NbDisplayLinkEntry alloc] init];
      dlB.app = app;
      dlB.displayId = 202U;
      dlB.generation = 2ULL;
      app.displayLinks[@(101U)] = dlA;
      app.displayLinks[@(202U)] = dlB;
      assert(nb_host_app_active_display_links(appH) == 2);
      [dlA onDisplayLink:nil];
      assert(dlA.displayTickSerial == 1ULL && dlB.displayTickSerial == 0ULL);

      // Menu tracking disables even 1-window liveResize trampoline
      NbWindowContext *w1 = make_test_window_ctx(app);
      app.windows[@(1U)] = w1;
      app.inMenuTracking = YES;
      nb_live_resize_begin(w1);
      assert(w1.inLiveResize == YES && w1.liveResizeTrampolineActive == NO);
      nb_live_resize_end(w1);
      app.inMenuTracking = NO;

      // Window creation forbidden while g_nb_in_live_resize_tick == YES
      g_nb_in_live_resize_tick = YES;
      assert(nb_host_window_create_ex(
                 appH, NB_WINDOW_ROLE_PEER, NB_DOMAIN_MAIN_SHARED, 0U,
                 (const uint8_t *)"No", 2, 200, 100) == 0);
      g_nb_in_live_resize_tick = NO;
    }

    // 19. P3.1: Legacy nb_host_poll_events retires ONLY the barriers it consumed (never an earlier
    //     unacknowledged barrier owned by a separate poll_dispatch consumer).
    {
      NbAppContext *app = make_test_app();
      int64_t appH = (int64_t)(uintptr_t)(__bridge void *)app;
      nb_event_append_pointer(app, 1U, 100ULL, 1U, 0U, 0U, 0U, 5.0f, 5.0f); // barrier 1 (A)
      NbDispatchEntry entries[2];
      int32_t dn = nb_host_poll_dispatch(appH, 0, entries, 2);
      assert(dn == 1 && entries[0].barrier_serial == 1ULL);
      assert(app.barrierPendingSerial == 1ULL);

      // Enqueue B (barrier 2) and drain B via legacy poll_events: MUST keep A's barrier 1 armed!
      nb_event_append_pointer(app, 2U, 110ULL, 2U, 0U, 0U, 0U, 6.0f, 6.0f); // barrier 2 (B)
      uint8_t evBuf[256];
      assert(nb_host_poll_events(appH, 0, evBuf, (int32_t)sizeof(evBuf)) == 32);
      assert(app.barrierPendingSerial == 1ULL);
      assert(app.outstandingBarriers[@(1ULL)] != nil);
      assert(app.outstandingBarriers[@(2ULL)] == nil);
      nb_host_ack_barrier(appH, 1ULL);
      assert(app.barrierPendingSerial == 0ULL);
    }

    // 20. P3.1: Oversized HostCommand (4,096 file paths > 128 KiB) + Quit via peek/consume
    //     reports exact out_str_bytes on -2, retries losslessly, and never drops trailing Quit.
    {
      NbAppContext *app = make_test_app();
      int64_t appH = (int64_t)(uintptr_t)(__bridge void *)app;
      NSMutableArray<NSString *> *paths = [NSMutableArray arrayWithCapacity:4096];
      for (int i = 0; i < 4096; i++) {
        [paths addObject:[NSString stringWithFormat:@"/tmp/nativebit/long_directory_name/file_%04d.txt", i]];
      }
      uint64_t hDrop = nb_ledger_push_host_command(
          app, NB_HOST_CMD_FILES_DROPPED, 1U, 0ULL, 0U, 10.0f, 20.0f, 4096U, paths, YES);
      assert(hDrop != 0ULL);
      NbAppDelegate *del = [[NbAppDelegate alloc] init];
      del.app = app;
      assert([del applicationShouldTerminate:NSApp] == NSTerminateCancel);
      uint64_t qTok = app.pendingQuitToken;
      assert(qTok != 0ULL);

      NbDispatchEntry peeked[4];
      int32_t pn = nb_host_peek_dispatch(appH, 0, peeked, 4);
      assert(pn == 2);
      // Probe with small 64B buffer -> returns -2 AND exact required byte count > 128 KiB, keeping entry intact!
      uint32_t meta4[4] = {0};
      uint64_t u64v = 0ULL;
      float xy2[2] = {0};
      uint8_t tiny[64];
      int32_t needed = 0;
      assert(nb_host_take_host_command(
                 appH, peeked[0].payload_handle, meta4, &u64v, xy2, tiny, 64, &needed) ==
             NB_POLL_BUFFER_TOO_SMALL);
      assert(needed > 131072);
      // Ledger still holds both entries until explicitly consumed!
      assert(nb_host_peek_dispatch(appH, 0, peeked, 4) == 2);

      // Exact-size retry succeeds and advances past FilesDropped, leaving Quit intact!
      uint8_t *exact = (uint8_t *)malloc((size_t)needed);
      assert(exact != NULL);
      int32_t gotBytes = 0;
      assert(nb_host_take_host_command(
                 appH, peeked[0].payload_handle, meta4, &u64v, xy2, exact, needed, &gotBytes) == 1);
      assert(gotBytes == needed && meta4[0] == NB_HOST_CMD_FILES_DROPPED && meta4[3] == 4096U);
      free(exact);
      nb_host_consume_dispatch_entry(appH, peeked[0].channel, peeked[0].payload_handle);

      // Next peek returns the trailing Quit intact with its exact token!
      assert(nb_host_peek_dispatch(appH, 0, peeked, 4) == 1);
      assert(nb_host_take_host_command(
                 appH, peeked[0].payload_handle, meta4, &u64v, xy2, tiny, 64, &gotBytes) == 1);
      assert(meta4[0] == NB_HOST_CMD_APP_QUIT_REQUESTED && u64v == qTok);
      nb_host_consume_dispatch_entry(appH, peeked[0].channel, peeked[0].payload_handle);
      nb_host_ack_barrier(appH, peeked[0].barrier_serial);
      assert(app.barrierPendingSerial == 0ULL);
    }

    // 21. P3.1: Consume by immutable (channel, payload_handle) after stale-session purge NEVER
    //     consumes a live following entry B or drops B's focus barrier!
    {
      NbAppContext *app = make_test_app();
      NbWindowContext *winA = make_test_window_ctx(app);
      winA.windowId = 1U;
      winA.imeActive = YES;
      winA.imeSessionId = 3U;
      NbWindowContext *winB = make_test_window_ctx(app);
      winB.windowId = 2U;
      app.windows[@(1U)] = winA;
      app.windows[@(2U)] = winB;
      int64_t appH = (int64_t)(uintptr_t)(__bridge void *)app;

      // Enqueue stale-purgeable IME group A (win 1), followed by win B focus barrier!
      NSData *subA = nb_encode_interp_insert_text(-1, 0, @"A");
      uint64_t ghA = nb_event_append_key_with_interps(
          app, 1U, 100ULL, 0U, 0U, 0U, 0U, 3U, 1ULL, @"a", @[subA]);
      assert(ghA != 0ULL);
      nb_event_append_signal_ex(app, 2U, 110ULL, 5U, 1U, 0.0f, 0.0f, YES); // win B barrier 1

      // Peek ONLY entry 0 (A) while B sits behind it in dispatchLedger.
      NbDispatchEntry peek1[1];
      assert(nb_host_peek_dispatch(appH, 0, peek1, 1) == 1);
      assert(peek1[0].payload_handle == ghA);

      // Advance win A session 3 -> 4 (tombstones A in dispatchLedger), then take A (returns 0),
      // then consume A by immutable (channel, ghA): MUST NOT consume B!
      int64_t winAH = (int64_t)(uintptr_t)(__bridge void *)winA;
      nb_host_window_sync_ime_model(winAH, 1, 4U, 1ULL, NULL, 0, 0, 0, -1, 0);
      uint8_t buf[256];
      int32_t req = 0;
      assert(nb_host_take_event_group(appH, ghA, buf, 256, &req) == 0);
      nb_host_consume_dispatch_entry(appH, peek1[0].channel, peek1[0].payload_handle);

      // Next peek MUST still return win B's focus event and its barrier!
      NbDispatchEntry peekB[2];
      assert(nb_host_peek_dispatch(appH, 0, peekB, 2) == 1);
      assert(peekB[0].window_id == 2U && peekB[0].barrier_serial != 0ULL);
      assert(nb_host_take_event_group(appH, peekB[0].payload_handle, buf, 256, &req) == 32);
      nb_host_consume_dispatch_entry(appH, peekB[0].channel, peekB[0].payload_handle);
      nb_host_ack_barrier(appH, peekB[0].barrier_serial);
      assert(app.barrierPendingSerial == 0ULL);
    }

    // 22. P3.1: nb_host_retire_barrier retires ONLY the exact irrecoverable barrier without
    //     affecting an earlier unacknowledged barrier (nor stranding the pump).
    {
      NbAppContext *app = make_test_app();
      int64_t appH = (int64_t)(uintptr_t)(__bridge void *)app;
      nb_event_append_pointer(app, 1U, 100ULL, 1U, 0U, 0U, 0U, 1.0f, 1.0f); // barrier 1
      nb_event_append_key(app, 1U, 110ULL, 48U, 0U, 0U, 0U, @"\t");         // barrier 2
      assert(app.barrierPendingSerial == 2ULL);
      // Retiring exact barrier 2 MUST leave barrier 1 armed!
      nb_host_retire_barrier(appH, 2ULL);
      assert(app.barrierPendingSerial == 1ULL);
      assert(app.outstandingBarriers[@(1ULL)] != nil);
      assert(app.outstandingBarriers[@(2ULL)] == nil);
      // Retiring exact barrier 1 clears pump cleanly!
      nb_host_retire_barrier(appH, 1ULL);
      assert(app.barrierPendingSerial == 0ULL);
    }

    // 23. P3.2: NSMenu binary validation (retain old on error), H2 single-owner / Cmd+M dedup,
    //     IME hasMarkedText guard, single MenuCommand delivery, and tracking-time freeze.
    {
      NbAppContext *app = make_test_app();
      app.ownsForegroundPump = YES;
      NbWindowContext *ctx = make_test_window_ctx(app);
      ctx.windowId = 1U;
      ctx.nsWindow = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 300, 200)
                                                 styleMask:NSWindowStyleMaskTitled
                                                   backing:NSBackingStoreBuffered
                                                     defer:NO];
      ctx.nsWindow.releasedWhenClosed = NO;
      app.windows[@(1U)] = ctx;
      int64_t appH = (int64_t)(uintptr_t)(__bridge void *)app;
      int64_t winH = (int64_t)(uintptr_t)(__bridge void *)ctx;

      // Helper builder for valid NBMN v1 menu bar
      NSMutableData *good = [NSMutableData data];
      nb_append_u32_le(good, NB_MENU_WIRE_MAGIC);
      nb_append_u32_le(good, NB_MENU_WIRE_VERSION);
      nb_append_u32_le(good, 0U);
      nb_append_u64_le(good, 10ULL); // revision = 10
      nb_append_u32_le(good, 7U);    // 7 rows
      // Row 0: Submenu 1 "NativeBit"
      nb_append_u32_le(good, 1U); nb_append_u32_le(good, 0U);
      { uint8_t kf[2] = {1U, 1U}; [good appendBytes:kf length:2]; }
      nb_append_u16_le(good, 0U); nb_append_u16_le(good, 9U); nb_append_u16_le(good, 0U);
      [good appendBytes:"NativeBit" length:9];
      // Row 1: Action 2 "Quit" (role=AppQuit(1<<4), enabled=1, has_sc=4, sys=8 => 0x1D), Cmd+q
      nb_append_u32_le(good, 2U); nb_append_u32_le(good, 1U);
      { uint8_t kf[2] = {0U, 0x1DU}; [good appendBytes:kf length:2]; }
      nb_append_u16_le(good, 8U); nb_append_u16_le(good, 4U); nb_append_u16_le(good, 1U);
      [good appendBytes:"Quit" length:4]; [good appendBytes:"q" length:1];
      // Row 2: Submenu 10 "File"
      nb_append_u32_le(good, 10U); nb_append_u32_le(good, 0U);
      { uint8_t kf[2] = {1U, 1U}; [good appendBytes:kf length:2]; }
      nb_append_u16_le(good, 0U); nb_append_u16_le(good, 4U); nb_append_u16_le(good, 0U);
      [good appendBytes:"File" length:4];
      // Row 3: Action 11 "Open" (enabled=1, has_sc=4, sys=8 => 0x0D), Cmd+o
      nb_append_u32_le(good, 11U); nb_append_u32_le(good, 10U);
      { uint8_t kf[2] = {0U, 0x0DU}; [good appendBytes:kf length:2]; }
      nb_append_u16_le(good, 8U); nb_append_u16_le(good, 4U); nb_append_u16_le(good, 1U);
      [good appendBytes:"Open" length:4]; [good appendBytes:"o" length:1];
      // Row 4: Separator under 10
      nb_append_u32_le(good, 0U); nb_append_u32_le(good, 10U);
      { uint8_t kf[2] = {2U, 0U}; [good appendBytes:kf length:2]; }
      nb_append_u16_le(good, 0U); nb_append_u16_le(good, 0U); nb_append_u16_le(good, 0U);
      // Row 5: Action 12 "Toggle Menu" (Runtime shortcut: enabled=1, has_sc=4, sys=0 => 0x05, empty key)
      nb_append_u32_le(good, 12U); nb_append_u32_le(good, 10U);
      { uint8_t kf[2] = {0U, 0x05U}; [good appendBytes:kf length:2]; }
      nb_append_u16_le(good, 0U); nb_append_u16_le(good, 11U); nb_append_u16_le(good, 0U);
      [good appendBytes:"Toggle Menu" length:11];
      // Row 6: Action 13 "Disabled" (enabled=0, checked=2 => 0x02)
      nb_append_u32_le(good, 13U); nb_append_u32_le(good, 10U);
      { uint8_t kf[2] = {0U, 0x02U}; [good appendBytes:kf length:2]; }
      nb_append_u16_le(good, 0U); nb_append_u16_le(good, 8U); nb_append_u16_le(good, 0U);
      [good appendBytes:"Disabled" length:8];

      assert(nb_host_menu_set(winH, (const uint8_t *)good.bytes, (int32_t)good.length) == 1);
      NSMenu *installed = ctx.cachedMainMenu;
      assert(installed != nil && [installed isKindOfClass:[NbMainMenu class]]);
      assert(ctx.cachedMenuRevision == 10ULL);
      assert(installed.autoenablesItems == NO);
      assert(installed.itemArray.count == 2);
      NSMenu *fileSub = installed.itemArray[1].submenu;
      assert(fileSub != nil && fileSub.autoenablesItems == NO && fileSub.itemArray.count == 4);
      NSMenuItem *openItem = fileSub.itemArray[0];
      assert([openItem.keyEquivalent isEqualToString:@"o"]);
      assert(openItem.keyEquivalentModifierMask == NSEventModifierFlagCommand);
      assert(fileSub.itemArray[1].isSeparatorItem);
      NSMenuItem *rtItem = fileSub.itemArray[2];
      assert([rtItem.keyEquivalent isEqualToString:@""] && rtItem.keyEquivalentModifierMask == 0);
      NSMenuItem *disItem = fileSub.itemArray[3];
      assert(disItem.enabled == NO && disItem.state == NSControlStateValueOn);

      // Corrupt bytes (trailing byte) MUST fail and retain previous valid menu untouched!
      NSMutableData *bad = [good mutableCopy];
      uint8_t zero = 0;
      [bad appendBytes:&zero length:1];
      assert(nb_host_menu_set(winH, (const uint8_t *)bad.bytes, (int32_t)bad.length) == 0);
      assert(ctx.cachedMainMenu == installed && ctx.cachedMenuRevision == 10ULL);

      // Invoke Open item target -> enqueues SINGLE MenuCommand(win=1, rev=10, item=11) with barrier!
      [(NbMenuTarget *)app.menuTarget onMenuItem:openItem];
      NbDispatchEntry entries[4];
      assert(nb_host_peek_dispatch(appH, 0, entries, 4) == 1);
      assert(entries[0].channel == NB_DISPATCH_CHAN_HOST_CMD && entries[0].barrier_serial != 0ULL);
      uint32_t m4[4] = {0}; uint64_t u64v = 0ULL; float xy2[2] = {0}; uint8_t sb[64]; int32_t sbl = 0;
      assert(nb_host_take_host_command(appH, entries[0].payload_handle, m4, &u64v, xy2, sb, 64, &sbl) == 1);
      assert(m4[0] == NB_HOST_CMD_MENU_COMMAND && m4[1] == 1U && m4[2] == 11U && u64v == 10ULL);
      nb_host_consume_dispatch_entry(appH, entries[0].channel, entries[0].payload_handle);
      nb_host_ack_barrier(appH, entries[0].barrier_serial);

      // Tracking-time freeze: while inMenuTracking==YES, new revision 11 stages into pendingMainMenu!
      NSMutableData *rev11 = [good mutableCopy];
      uint64_t r11 = 11ULL;
      [rev11 replaceBytesInRange:NSMakeRange(12, 8) withBytes:&r11];
      app.inMenuTracking = YES;
      app.menuTrackingDepth = 1;
      assert(nb_host_menu_set(winH, (const uint8_t *)rev11.bytes, (int32_t)rev11.length) == 1);
      assert(ctx.cachedMenuRevision == 10ULL && ctx.pendingMenuRevision == 11ULL);
      app.menuTrackingDepth = 0;
      app.inMenuTracking = NO;
      nb_flush_pending_menus_after_tracking(app);
      assert(ctx.cachedMenuRevision == 11ULL && ctx.pendingMainMenu == nil);
      ctx.nsWindow = nil;
    }

    // 24. P3.2: Context menu activePointerSeqs clear + strict (window, Secondary, trigger_seq_id)
    //     late-Up suppression never swallows the next right-click or left-click.
    {
      NbAppContext *app = make_test_app();
      NbWindowContext *ctx = make_test_window_ctx(app);
      ctx.windowId = 1U;
      NbMetalView *view = [[NbMetalView alloc] initWithFrame:NSMakeRect(0, 0, 200, 100)];
      view.winCtx = ctx;
      ctx.metalView = view;
      app.windows[@(1U)] = ctx;

      // Hold left mouse (seq=1), press right mouse (seq=2)
      NSEvent *ld = [NSEvent mouseEventWithType:NSEventTypeLeftMouseDown
                                       location:NSMakePoint(10, 10)
                                  modifierFlags:0 timestamp:1.0 windowNumber:0 context:nil
                                    eventNumber:1 clickCount:1 pressure:1.0];
      NSEvent *rd = [NSEvent mouseEventWithType:NSEventTypeRightMouseDown
                                       location:NSMakePoint(20, 20)
                                  modifierFlags:0 timestamp:1.1 windowNumber:0 context:nil
                                    eventNumber:2 clickCount:1 pressure:1.0];
      NSEvent *rdrag = [NSEvent mouseEventWithType:NSEventTypeRightMouseDragged
                                          location:NSMakePoint(22, 22)
                                     modifierFlags:0 timestamp:1.2 windowNumber:0 context:nil
                                       eventNumber:3 clickCount:1 pressure:1.0];
      NSEvent *ru = [NSEvent mouseEventWithType:NSEventTypeRightMouseUp
                                       location:NSMakePoint(22, 22)
                                  modifierFlags:0 timestamp:1.3 windowNumber:0 context:nil
                                    eventNumber:4 clickCount:1 pressure:0.0];
      [view enqueuePointerFromEvent:ld phase:0U buttonNumber:0 useActiveSeq:YES];
      [view enqueuePointerFromEvent:rd phase:0U buttonNumber:1 useActiveSeq:YES];
      uint32_t secSeq = ctx.activePointerSeqs[@(1)].unsignedIntValue;
      assert(ctx.activePointerSeqs.count == 2 && secSeq != 0U);

      // Simulate outer Runtime::cancel_pointer_capture() followed by native popup preparation
      nb_prepare_context_menu_popup_state(ctx, secSeq);
      assert(ctx.activePointerSeqs.count == 0);
      assert(ctx.suppressedSecondarySeqId == secSeq);

      NSUInteger ledgerBefore = app.dispatchLedger.length;
      // Late Secondary Drag + Up MUST be suppressed!
      [view enqueuePointerFromEvent:rdrag phase:1U buttonNumber:1 useActiveSeq:YES];
      [view enqueuePointerFromEvent:ru phase:2U buttonNumber:1 useActiveSeq:YES];
      assert(app.dispatchLedger.length == ledgerBefore);
      assert(ctx.suppressedSecondarySeqId == 0U);

      // Next fresh right-click Down + Up MUST NOT be swallowed!
      [view enqueuePointerFromEvent:rd phase:0U buttonNumber:1 useActiveSeq:YES];
      [view enqueuePointerFromEvent:ru phase:2U buttonNumber:1 useActiveSeq:YES];
      assert(app.dispatchLedger.length == ledgerBefore + 2U * sizeof(NbDispatchEntry));

      // Case B: AppKit swallowed the old rightMouseUp internally -> fresh rightMouseDown clears
      // suppression and delivers BOTH the new Down and its matching Up!
      ctx.suppressedSecondarySeqId = 99U;
      NSUInteger ledgerB = app.dispatchLedger.length;
      [view enqueuePointerFromEvent:rd phase:0U buttonNumber:1 useActiveSeq:YES];
      assert(ctx.suppressedSecondarySeqId == 0U);
      [view enqueuePointerFromEvent:ru phase:2U buttonNumber:1 useActiveSeq:YES];
      assert(app.dispatchLedger.length == ledgerB + 2U * sizeof(NbDispatchEntry));
    }

    // 25. P3.2: Non-blocking file dialogs — single active sheet/window, reserved terminal slot,
    //     window destroy cancels ONLY Pending (preserves finalized Selected!), stale callback ignored,
    //     and nb_host_dialog_read (-2 exact retry) + nb_host_dialog_release lifecycle.
    {
      NbAppContext *app = make_test_app();
      app.testSuppressSheetPresentation = YES;
      int64_t appH = (int64_t)(uintptr_t)(__bridge void *)app;

      NbWindowContext *winA = make_test_window_ctx(app);
      winA.windowId = 1U;
      winA.nsWindow = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 200, 120)
                                                  styleMask:NSWindowStyleMaskTitled
                                                    backing:NSBackingStoreBuffered
                                                      defer:NO];
      winA.nsWindow.releasedWhenClosed = NO;
      app.windows[@(1U)] = winA;

      NbWindowContext *winB = make_test_window_ctx(app);
      winB.windowId = 2U;
      winB.nsWindow = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 200, 120)
                                                  styleMask:NSWindowStyleMaskTitled
                                                    backing:NSBackingStoreBuffered
                                                      defer:NO];
      winB.nsWindow.releasedWhenClosed = NO;
      app.windows[@(2U)] = winB;

      // Build valid NBDG v1 spec
      NSMutableData *spec = [NSMutableData data];
      nb_append_u32_le(spec, NB_DIALOG_SPEC_MAGIC);
      nb_append_u32_le(spec, NB_DIALOG_SPEC_VERSION);
      nb_append_u32_le(spec, 0U); // flags
      nb_append_u32_le(spec, 1U); // 1 ext
      nb_append_u32_le(spec, 4U); [spec appendBytes:"Open" length:4];
      nb_append_u32_le(spec, 0U);
      nb_append_u32_le(spec, 0U);
      nb_append_u32_le(spec, 0U);
      nb_append_u32_le(spec, 3U); [spec appendBytes:"mbt" length:3];

      int64_t winAH = (int64_t)(uintptr_t)CFBridgingRetain(winA);
      int64_t winBH = (int64_t)(uintptr_t)CFBridgingRetain(winB);

      uint64_t req1 = nb_host_dialog_begin(
          appH, winAH, NB_DIALOG_KIND_OPEN_ONE, (const uint8_t *)spec.bytes, (int32_t)spec.length);
      assert(req1 == 1ULL && app.reservedDialogSlots == 1U);
      // Second concurrent sheet on same window MUST be rejected!
      assert(nb_host_dialog_begin(
                 appH, winAH, NB_DIALOG_KIND_SAVE, (const uint8_t *)spec.bytes, (int32_t)spec.length) == 0ULL);
      // Independent window B succeeds with monotonic req2
      uint64_t req2 = nb_host_dialog_begin(
          appH, winBH, NB_DIALOG_KIND_SAVE, (const uint8_t *)spec.bytes, (int32_t)spec.length);
      assert(req2 == 2ULL && app.reservedDialogSlots == 2U);

      // Finalize req1 as Selected with UTF-8 paths, THEN destroy winA -> MUST preserve Selected!
      NbDialogRecord *rec1 = (NbDialogRecord *)app.dialogs[@(req1)];
      assert(rec1 != nil);
      assert(nb_dialog_finalize_internal(
                 app, rec1, NB_DIALOG_STATUS_SELECTED, @[@"/tmp/hello.mbt", @"/tmp/世界.md"], NO));
      assert(app.reservedDialogSlots == 1U);
      assert(nb_host_dialog_cancel(appH, req1) == 0); // cannot cancel finalized!

      nb_host_window_destroy(winAH);
      // Destroy winB while req2 is STILL Pending -> cancels Pending and consumes its reserved slot!
      nb_host_window_destroy(winBH);
      assert(app.reservedDialogSlots == 0U);
      // Stale completion on req2 after cancel MUST be ignored!
      NbDialogRecord *rec2 = (NbDialogRecord *)app.dialogs[@(req2)];
      assert(rec2 != nil && rec2.status == NB_DIALOG_STATUS_CANCELLED);
      assert(!nb_dialog_finalize_internal(app, rec2, NB_DIALOG_STATUS_SELECTED, @[@"/tmp/stale"], NO));

      // Both DialogCompleted entries MUST survive window destruction in dispatchLedger!
      NbDispatchEntry dentries[4];
      assert(nb_host_peek_dispatch(appH, 0, dentries, 4) == 2);
      uint32_t m4[4] = {0}; uint64_t u64v = 0ULL; float xy2[2] = {0}; uint8_t sb[64]; int32_t sbl = 0;
      assert(nb_host_take_host_command(appH, dentries[0].payload_handle, m4, &u64v, xy2, sb, 64, &sbl) == 1);
      assert(m4[0] == NB_HOST_CMD_DIALOG_COMPLETED && u64v == req1);
      nb_host_consume_dispatch_entry(appH, dentries[0].channel, dentries[0].payload_handle);

      // nb_host_dialog_read exact-size retry (-2 -> exact) + release
      uint32_t dStat = 0U, dCnt = 0U;
      uint8_t tinyD[4];
      int32_t dNeed = 0;
      assert(nb_host_dialog_read(appH, req1, &dStat, &dCnt, tinyD, 4, &dNeed) == NB_POLL_BUFFER_TOO_SMALL);
      assert(dStat == NB_DIALOG_STATUS_SELECTED && dCnt == 2U && dNeed > 20);
      uint8_t *dBuf = (uint8_t *)malloc((size_t)dNeed);
      int32_t dGot = 0;
      assert(nb_host_dialog_read(appH, req1, &dStat, &dCnt, dBuf, dNeed, &dGot) == 1);
      assert(dGot == dNeed && dStat == NB_DIALOG_STATUS_SELECTED && dCnt == 2U);
      free(dBuf);
      nb_host_dialog_release(appH, req1);
      assert(app.dialogs[@(req1)] == nil);

      // Read & release req2 (Cancelled)
      assert(nb_host_take_host_command(appH, dentries[1].payload_handle, m4, &u64v, xy2, sb, 64, &sbl) == 1);
      assert(m4[0] == NB_HOST_CMD_DIALOG_COMPLETED && u64v == req2);
      nb_host_consume_dispatch_entry(appH, dentries[1].channel, dentries[1].payload_handle);
      assert(nb_host_dialog_read(appH, req2, &dStat, &dCnt, tinyD, 4, &dGot) == 1);
      assert(dStat == NB_DIALOG_STATUS_CANCELLED && dCnt == 0U && dGot == 0);
      nb_host_dialog_release(appH, req2);
      assert(app.dialogs[@(req2)] == nil);
      nb_host_ack_barrier(appH, dentries[1].barrier_serial);
      assert(app.barrierPendingSerial == 0ULL);
    }

    // 26. P3.2 Review fixes:
    //     (a) Native NBMN validator rejects System Cmd+M and non-ASCII shortcuts (1:1 H2 parity);
    //     (b) Peer B (no custom menu) becoming key during tracking installs defaultMainMenu on end;
    //     (c) Dialog request_id exhaustion fails cleanly without wrapping to 1.
    {
      NbAppContext *app = make_test_app();
      app.ownsForegroundPump = YES;
      NbMainMenu *defMenu = [[NbMainMenu alloc] initWithTitle:@"Default"];
      app.defaultMainMenu = defMenu;
      [NSApplication sharedApplication].mainMenu = defMenu;

      NbWindowContext *winA = make_test_window_ctx(app);
      winA.windowId = 1U;
      winA.nsWindow = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 200, 120)
                                                  styleMask:NSWindowStyleMaskTitled
                                                    backing:NSBackingStoreBuffered
                                                      defer:NO];
      winA.nsWindow.releasedWhenClosed = NO;
      NbWindowDelegate *delA = [[NbWindowDelegate alloc] init];
      delA.winCtx = winA;
      winA.delegate = delA;
      app.windows[@(1U)] = winA;

      NbWindowContext *winB = make_test_window_ctx(app);
      winB.windowId = 2U;
      winB.nsWindow = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 200, 120)
                                                  styleMask:NSWindowStyleMaskTitled
                                                    backing:NSBackingStoreBuffered
                                                      defer:NO];
      winB.nsWindow.releasedWhenClosed = NO;
      NbWindowDelegate *delB = [[NbWindowDelegate alloc] init];
      delB.winCtx = winB;
      winB.delegate = delB;
      app.windows[@(2U)] = winB;

      int64_t appH = (int64_t)(uintptr_t)(__bridge void *)app;
      int64_t winAH = (int64_t)(uintptr_t)(__bridge void *)winA;

      // (a) Reject System Cmd+M
      NSMutableData *badM = [NSMutableData data];
      nb_append_u32_le(badM, NB_MENU_WIRE_MAGIC);
      nb_append_u32_le(badM, NB_MENU_WIRE_VERSION);
      nb_append_u32_le(badM, 0U);
      nb_append_u64_le(badM, 1ULL);
      nb_append_u32_le(badM, 2U);
      nb_append_u32_le(badM, 1U); nb_append_u32_le(badM, 0U);
      { uint8_t kf[2] = {1U, 1U}; [badM appendBytes:kf length:2]; }
      nb_append_u16_le(badM, 0U); nb_append_u16_le(badM, 3U); nb_append_u16_le(badM, 0U);
      [badM appendBytes:"Win" length:3];
      nb_append_u32_le(badM, 2U); nb_append_u32_le(badM, 1U);
      { uint8_t kf[2] = {0U, 0x0DU}; [badM appendBytes:kf length:2]; }
      nb_append_u16_le(badM, 8U); nb_append_u16_le(badM, 3U); nb_append_u16_le(badM, 1U);
      [badM appendBytes:"Min" length:3]; [badM appendBytes:"m" length:1];
      assert(nb_host_menu_set(winAH, (const uint8_t *)badM.bytes, (int32_t)badM.length) == 0);

      // (b) Install custom menu on Peer A, switch key to Peer B (no cached menu) during tracking ->
      //     when tracking ends, NSApp.mainMenu MUST switch to defaultMainMenu (not stay on A!).
      NSMutableData *goodA = [NSMutableData data];
      nb_append_u32_le(goodA, NB_MENU_WIRE_MAGIC);
      nb_append_u32_le(goodA, NB_MENU_WIRE_VERSION);
      nb_append_u32_le(goodA, 0U);
      nb_append_u64_le(goodA, 2ULL);
      nb_append_u32_le(goodA, 2U);
      nb_append_u32_le(goodA, 1U); nb_append_u32_le(goodA, 0U);
      { uint8_t kf[2] = {1U, 1U}; [goodA appendBytes:kf length:2]; }
      nb_append_u16_le(goodA, 0U); nb_append_u16_le(goodA, 4U); nb_append_u16_le(goodA, 0U);
      [goodA appendBytes:"File" length:4];
      nb_append_u32_le(goodA, 2U); nb_append_u32_le(goodA, 1U);
      { uint8_t kf[2] = {0U, 0x0DU}; [goodA appendBytes:kf length:2]; }
      nb_append_u16_le(goodA, 8U); nb_append_u16_le(goodA, 4U); nb_append_u16_le(goodA, 1U);
      [goodA appendBytes:"Save" length:4]; [goodA appendBytes:"s" length:1];
      assert(nb_host_menu_set(winAH, (const uint8_t *)goodA.bytes, (int32_t)goodA.length) == 1);
      [delA windowDidBecomeKey:[NSNotification notificationWithName:NSWindowDidBecomeKeyNotification object:winA.nsWindow]];
      assert([NSApplication sharedApplication].mainMenu == winA.cachedMainMenu);

      app.menuTrackingDepth = 1;
      app.inMenuTracking = YES;
      [delB windowDidBecomeKey:[NSNotification notificationWithName:NSWindowDidBecomeKeyNotification object:winB.nsWindow]];
      // Still frozen during tracking!
      assert([NSApplication sharedApplication].mainMenu == winA.cachedMainMenu);
      app.menuTrackingDepth = 0;
      app.inMenuTracking = NO;
      nb_flush_pending_menus_after_tracking(app);
      assert([NSApplication sharedApplication].mainMenu == defMenu);

      // (c) Dialog request_id exhaustion fails cleanly instead of wrapping to 1!
      app.testSuppressSheetPresentation = YES;
      app.nextDialogReqId = UINT64_MAX;
      NSMutableData *spec = [NSMutableData data];
      nb_append_u32_le(spec, NB_DIALOG_SPEC_MAGIC);
      nb_append_u32_le(spec, NB_DIALOG_SPEC_VERSION);
      nb_append_u32_le(spec, 0U);
      nb_append_u32_le(spec, 0U);
      nb_append_u32_le(spec, 0U); nb_append_u32_le(spec, 0U);
      nb_append_u32_le(spec, 0U); nb_append_u32_le(spec, 0U);
      assert(nb_host_dialog_begin(
                 appH, winAH, NB_DIALOG_KIND_OPEN_ONE, (const uint8_t *)spec.bytes, (int32_t)spec.length) == 0ULL);
      assert(app.dialogReqIdExhausted == YES);
      winA.nsWindow = nil;
      winB.nsWindow = nil;
    }

    // 27. P3.4 native surface concurrency, ID exhaustion, GPU-fenced in-flight pinning, and post-pin abort
    {
      int64_t appH = nb_host_app_create();
      assert(appH != 0);
      NbAppContext *app = (__bridge NbAppContext *)(void *)(uintptr_t)appH;
      assert(app != nil && app.device != nil && app.commandQueue != nil);

      // (27a) Concurrent resize generation monotonicity: pause gen-2 (8x8), let gen-3 (16x16) install,
      // then resume gen-2 -> gen-2 MUST be rejected (return 0) and gen-3 (16x16) remains installed!
      uint32_t sref[2] = {0U, 0U};
      assert(nb_host_surface_create(appH, 4, 4, NB_SURFACE_STORAGE_SHARED, sref) == 1);
      uint32_t sref_id = sref[0];
      uint32_t sref_gen = sref[1];
      g_test27_gen2_entered = dispatch_semaphore_create(0);
      g_test27_gen2_release = dispatch_semaphore_create(0);
      g_nb_test_surface_resize_alloc_hook = nb_test27_resize_hook;

      __block int32_t res_gen2 = -1;
      dispatch_semaphore_t gen2_done = dispatch_semaphore_create(0);
      dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        res_gen2 = nb_host_surface_resize(appH, sref_id, sref_gen, 8, 8);
        dispatch_semaphore_signal(gen2_done);
      });
      // Wait until gen-2 finished allocation and is paused before re-acquiring surf->_lock
      dispatch_semaphore_wait(g_test27_gen2_entered, DISPATCH_TIME_FOREVER);
      // Perform gen-3 (16x16) resize concurrently -> installs immediately
      assert(nb_host_surface_resize(appH, sref[0], sref[1], 16, 16) == 1);
      // Resume gen-2 -> MUST return 0 and NOT roll backing back to 8x8 / gen-2!
      dispatch_semaphore_signal(g_test27_gen2_release);
      dispatch_semaphore_wait(gen2_done, DISPATCH_TIME_FOREVER);
      g_nb_test_surface_resize_alloc_hook = NULL;
      assert(res_gen2 == 0);
      int32_t wh[2] = {0, 0};
      assert(nb_host_surface_size_px(appH, sref[0], sref[1], wh) == 1);
      assert(wh[0] == 16 && wh[1] == 16);
      int32_t dbg[6] = {0};
      assert(nb_host_surface_debug_state(appH, sref[0], sref[1], dbg) == 1);
      assert(dbg[5] == 3); // backingGen stayed at 3!

      // (27b) Monotonic surface ID exhaustion refuses wraparound instead of colliding with destroyed (1,1)
      uint32_t first_id = sref[0];
      uint32_t first_gen = sref[1];
      nb_host_surface_destroy(appH, first_id, first_gen);
      assert(nb_host_surface_is_alive(appH, first_id, first_gen) == 0);
      os_unfair_lock_lock(&app->_lock);
      uint32_t saved_id = app.nextSurfaceId;
      uint32_t saved_gen = app.nextSurfaceGen;
      app.nextSurfaceId = UINT32_MAX;
      app.nextSurfaceGen = UINT32_MAX;
      os_unfair_lock_unlock(&app->_lock);
      uint32_t max_ref[2] = {0U, 0U};
      assert(nb_host_surface_create(appH, 4, 4, NB_SURFACE_STORAGE_SHARED, max_ref) == 1);
      assert(max_ref[0] == UINT32_MAX && max_ref[1] == UINT32_MAX);
      uint32_t exhausted_ref[2] = {0U, 0U};
      assert(nb_host_surface_create(appH, 4, 4, NB_SURFACE_STORAGE_SHARED, exhausted_ref) == 0);
      assert(nb_host_surface_is_alive(appH, first_id, first_gen) == 0);
      nb_host_surface_destroy(appH, max_ref[0], max_ref[1]);
      os_unfair_lock_lock(&app->_lock);
      app.nextSurfaceId = saved_id;
      app.nextSurfaceGen = saved_gen;
      os_unfair_lock_unlock(&app->_lock);

      // (27c) Deterministic GPU-fenced in-flight pin + free-slot upload + completion unpin
      int64_t targetH = nb_host_offscreen_create(appH, 16, 16);
      assert(targetH != 0);
      uint32_t pin_ref[2] = {0U, 0U};
      assert(nb_host_surface_create(appH, 8, 8, NB_SURFACE_STORAGE_SHARED, pin_ref) == 1);
      uint8_t px8[8 * 8 * 4];
      memset(px8, 0xFF, sizeof(px8));
      assert(nb_host_surface_upload_bgra8(appH, pin_ref[0], pin_ref[1], px8, (int32_t)sizeof(px8), 8, 8, 32) == 1);
      assert(nb_host_surface_debug_state(appH, pin_ref[0], pin_ref[1], dbg) == 1);
      int32_t first_pub = dbg[0];
      assert(first_pub >= 0 && first_pub < 3);

      NSMutableData *basePkt = [NSMutableData data];
      NSMutableData *scPkt = [NSMutableData data];
      nb_build_surface_ext_packet(1U, pin_ref[0], pin_ref[1], basePkt, scPkt);

      id<MTLSharedEvent> fence = [app.device newSharedEvent];
      assert(fence != nil);
      id<MTLCommandBuffer> blocker = [app.commandQueue commandBuffer];
      assert(blocker != nil);
      [blocker encodeWaitForEvent:fence value:1ULL];
      [blocker commit];

      // Submit while blocker stalls app.commandQueue -> inFlight[first_pub] MUST be observably 1!
      int32_t sub_res = nb_host_offscreen_submit_ext(
          targetH,
          (const uint8_t *)basePkt.bytes,
          (int32_t)basePkt.length,
          (const uint8_t *)scPkt.bytes,
          (int32_t)scPkt.length);
      assert(sub_res == NB_SUBMIT_ACCEPTED);
      assert(nb_host_surface_debug_state(appH, pin_ref[0], pin_ref[1], dbg) == 1);
      assert(dbg[2 + first_pub] == 1); // actively pinned on GPU!

      // Upload a new frame while first_pub is pinned -> MUST choose a different slot and keep first_pub pinned!
      assert(nb_host_surface_upload_bgra8(appH, pin_ref[0], pin_ref[1], px8, (int32_t)sizeof(px8), 8, 8, 32) == 1);
      assert(nb_host_surface_debug_state(appH, pin_ref[0], pin_ref[1], dbg) == 1);
      assert(dbg[0] != first_pub);
      assert(dbg[2 + first_pub] == 1);

      // Signal fence and wait for completion via read_pixel -> ALL 3 inFlight counts drop to 0!
      fence.signaledValue = 1ULL;
      (void)nb_host_offscreen_read_pixel(targetH, 2, 2);
      // Spin briefly until async completion handler executes
      for (int spin = 0; spin < 200; spin++) {
        assert(nb_host_surface_debug_state(appH, pin_ref[0], pin_ref[1], dbg) == 1);
        if (dbg[2] == 0 && dbg[3] == 0 && dbg[4] == 0) {
          break;
        }
        usleep(1000);
      }
      assert(dbg[2] == 0 && dbg[3] == 0 && dbg[4] == 0);

      // (27d) Post-pin Phase-A abort: force Retry right AFTER Phase A1c pins the slot -> 0 pin leak!
      g_nb_test_force_post_pin_retry = YES;
      int32_t abort_res = nb_host_offscreen_submit_ext(
          targetH,
          (const uint8_t *)basePkt.bytes,
          (int32_t)basePkt.length,
          (const uint8_t *)scPkt.bytes,
          (int32_t)scPkt.length);
      g_nb_test_force_post_pin_retry = NO;
      assert(abort_res == NB_SUBMIT_RETRY);
      assert(nb_host_surface_debug_state(appH, pin_ref[0], pin_ref[1], dbg) == 1);
      assert(dbg[2] == 0 && dbg[3] == 0 && dbg[4] == 0);

      nb_host_surface_destroy(appH, pin_ref[0], pin_ref[1]);
      nb_host_offscreen_destroy(targetH);
      nb_host_app_destroy(appH);
    }

    test_metal_view_perform_key_equivalent();
    test_pointer_leave();
    {
      int64_t app = nb_host_app_create();
      int64_t window = nb_host_window_create(app, NULL, 0, 900, 600);
      nb_host_window_set_unified_titlebar(window, 1);
      float insets[3] = {};
      assert(nb_host_window_get_titlebar_insets(window, insets));
      BOOL rtl = NSApp.userInterfaceLayoutDirection == NSUserInterfaceLayoutDirectionRightToLeft;
      assert(insets[rtl ? 1 : 2] == 0 && insets[rtl ? 2 : 1] > 0 && insets[rtl ? 2 : 1] < 150);
      nb_host_window_destroy(window);
      nb_host_app_destroy(app);
    }
    test_file_drop();
    test_rich_pasteboard();
    test_native_close_request();
    test_native_toolbar();
    test_display_options_wake();
    test_first_exposure_represent();
    test_first_exposure_kept_until_presented();
    test_failed_first_window_claims_nothing();
    printf("F3_AND_P32_HOST_TEST_PASS (35/35)\n");
    return 0;
  }
}
