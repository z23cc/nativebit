// Only the hosted material capture orders a window on screen.
#import "platform/macos/native/nb_window_macos.m"
#import "platform/macos/native/nb_views_macos.m"
#include <assert.h>
#include <stdio.h>

#import "nb_view_fixture.m"

typedef struct {
  NbFrameHeader header;
  NbCmdWire commands[2];
  NbQuad quads[2];
} Frame;

static Frame packet(int64_t win) {
  int32_t wh[2];
  float s;
  assert(nb_host_window_get_metrics(win, wh, &s));
  Frame f = {.header = {.magic = NB_FRAME_MAGIC,
                        .version = NB_FRAME_VERSION,
                        .flags = 1,
                        .frame_id = 1,
                        .clear_rgba = 0xff0000ff,
                        .viewport_w_px = wh[0],
                        .viewport_h_px = wh[1],
                        .scale_factor = s,
                        .cmd_count = 2,
                        .quad_count = 2,
                        .cmd_offset = offsetof(Frame, commands),
                        .quad_offset = offsetof(Frame, quads),
                        .total_bytes = sizeof(Frame)},
             .commands = {{.tag = NB_CMD_DRAW_QUAD_RANGE, .w2 = 1},
                          {.tag = NB_CMD_DRAW_QUAD_RANGE, .w1 = 1, .w2 = 1}},
             .quads = {{.x = 8 * s,
                        .y = 8 * s,
                        .w = 80 * s,
                        .h = 36 * s,
                        .r_tl = 12 * s,
                        .r_tr = 12 * s,
                        .r_br = 12 * s,
                        .r_bl = 12 * s},
                       {.x = 58 * s, .y = 16 * s, .w = 36 * s, .h = 20 * s, .fill_rgba = 0xff00ff00}}};
  return f;
}

static void stage(int64_t win, Frame f, float opacity, BOOL inert) {
  float s = f.header.scale_factor;
  nb_views_begin(win, f.header.frame_id, nb_host_window_metrics_gen(win), s);
  float data[] = {8 * s,  8 * s,  80 * s, 36 * s, 8 * s,  8 * s,  80 * s, 36 * s, opacity, 1,
                  8 * s,  8 * s,  80 * s, 36 * s, 1,      8 * s,  8 * s,  80 * s, 36 * s,  12 * s,
                  12 * s, 12 * s, 12 * s, 58 * s, 16 * s, 36 * s, 20 * s, 0};
  assert(nb_views_place(win, 1, 77, 0, inert, data, sizeof(data) / sizeof(float)));
}

// The host asks for a frame again while the window server still holds all of its drawables.
static void show(int64_t win, const Frame *f) {
  int32_t result = NB_SUBMIT_RETRY;
  for (int i = 0; i < 10 && result == NB_SUBMIT_RETRY; i++)
    result = nb_host_window_submit(win, (const void *)f, sizeof(*f));
  assert(result == NB_SUBMIT_ACCEPTED);
}

static void check_pixels(int64_t app, int64_t win, Frame f, BOOL replay, int alpha) {
  NbNativePlane *plane = planeFor(win);
  int w = f.header.viewport_w_px, h = f.header.viewport_h_px;
  int64_t t = nb_host_offscreen_create(app, w, h);
  assert(t);
  NbOffscreenTarget *target = (__bridge NbOffscreenTarget *)(void *)(uintptr_t)t;
  NbPresentTracker *tracker = [NbPresentTracker new];
  tracker.holes = [plane prepare:(const void *)&f metrics:nb_host_window_metrics_gen(win) replay:replay];
  assert(tracker.holes);
  assert(nb_metal_submit_ext_to_texture(target.app, target.domain, target.colorTexture, nil, w, h,
                                        f.header.scale_factor, NO, (const void *)&f, sizeof(f), NULL, 0,
                                        target, tracker) == NB_SUBMIT_ACCEPTED);
  float s = f.header.scale_factor;
  int measured = nb_host_offscreen_read_pixel(t, 24 * s, 24 * s) >> 24;
  assert(abs(measured - alpha) <= 1);
  assert(nb_host_offscreen_read_pixel(t, 8 * s, 8 * s) == 0xff0000ff);
  assert(nb_host_offscreen_read_pixel(t, 64 * s, 22 * s) == 0xff00ff00);
  nb_host_offscreen_destroy(t);
}

static void check_ax(int64_t win, NSView *root, NSView *child) {
  struct {
    NbAxHeader h;
    NbAxNodeRecord r;
  } packet = {.h = {.magic = NB_AX_MAGIC,
                    .version = NB_AX_VERSION_V7,
                    .hdr_bytes = NB_AX_HEADER_BYTES,
                    .frame_id = 1,
                    .focused_idx = -1,
                    .node_count = 1,
                    .str_pool_off = sizeof(packet),
                    .total_bytes = sizeof(packet),
                    .rev_flags = 1},
              .r = {.packed_id = 77,
                    .parent_idx = -1,
                    .role = 1,
                    .x = 8,
                    .y = 8,
                    .w = 80,
                    .h = 36,
                    .flags = NB_AX_NODE_FLAG_ENABLED,
                    .row_index = -1}};
  (void)root.accessibilityChildren;
  assert(nb_host_window_publish_ax_snapshot(win, (const void *)&packet, sizeof(packet)));
  assert(root.accessibilityChildren.count == 1);
  id group = root.accessibilityChildren.firstObject;
  // AppKit exposes the unignored control (an NSTextFieldCell on some systems).
  NSArray *exposed = NSAccessibilityUnignoredChildren(@[ child ]);
  assert(exposed.count == 1 && [[group accessibilityChildren] isEqual:exposed]);
  assert([child accessibilityParent] == group);
}

static NSEvent *key(NSWindow *window, NSString *chars, uint16_t code, NSEventModifierFlags mods) {
  return [NSEvent keyEventWithType:NSEventTypeKeyDown
                          location:NSZeroPoint
                     modifierFlags:mods
                         timestamp:1
                      windowNumber:window.windowNumber
                           context:nil
                        characters:chars
       charactersIgnoringModifiers:chars
                         isARepeat:NO
                           keyCode:code];
}

#import <objc/runtime.h>
#import <objc/message.h>

// Exercise NSApplication's real key routing without ordering the window on screen.
static NSWindow *testKeyWindow;
static BOOL active(__unused id s, __unused SEL c) { return YES; }
static id current(__unused id s, __unused SEL c) { return testKeyWindow; }
static int sendKey(NbAppContext *a, NSEvent *keyEvent) {
  a.barrierPendingSerial = 0;
  [a.outstandingBarriers removeAllObjects];
  [a.dispatchLedger setLength:0];
  [NSApp postEvent:keyEvent atStart:YES];
  NSEvent *event = [NSApp nextEventMatchingMask:NSEventMaskKeyDown
                                      untilDate:nil
                                         inMode:NSDefaultRunLoopMode
                                        dequeue:YES];
  assert(event);
  nb_dispatch_single_nsevent(a, event);
  return (int)(a.dispatchLedger.length / sizeof(NbDispatchEntry));
}

// Spy selectors ensure the tests never touch the user's pasteboard.
@interface NbEditSink : NSView
@property SEL received;
@end
@implementation NbEditSink
- (BOOL)acceptsFirstResponder {
  return YES;
}
- (void)copy:(id)sender {
  self.received = _cmd;
}
- (void)paste:(id)sender {
  self.received = _cmd;
}
- (void)cut:(id)sender {
  self.received = _cmd;
}
- (void)menuWins:(id)sender {
  self.received = _cmd;
}
@end

static void check_keys(int64_t win, NbAppContext *a, Frame f) {
  NbNativePlane *plane = planeFor(win);
  NSWindow *w = testKeyWindow = plane.window;
  class_replaceMethod(NSWindow.class, @selector(isKeyWindow), (IMP)active, "c@:");
  class_replaceMethod(NSWindow.class, @selector(isMainWindow), (IMP)active, "c@:");
  class_replaceMethod(NSApplication.class, @selector(keyWindow), (IMP)current, "@@:");
  class_replaceMethod(NSApplication.class, @selector(isActive), (IMP)active, "c@:");
  class_replaceMethod(NSWindow.class, @selector(isVisible), (IMP)active, "c@:");
  class_replaceMethod(NSWindow.class, @selector(canBecomeKeyWindow), (IMP)active, "c@:");
  class_replaceMethod(NSWindow.class, NSSelectorFromString(@"_isKeyWindow"), (IMP)active, "c@:");
  class_replaceMethod(NSApplication.class, NSSelectorFromString(@"_keyWindow"), (IMP)current, "@@:");
  [w becomeKeyWindow];
  if ([NSApp respondsToSelector:NSSelectorFromString(@"_setKeyWindow:")])
    ((void (*)(id, SEL, id))objc_msgSend)(NSApp, NSSelectorFromString(@"_setKeyWindow:"), w);
  NSView *box = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 80, 36)];
  NSTextField *first = [[NSTextField alloc] initWithFrame:NSMakeRect(0, 18, 80, 18)];
  NSTextField *last = [[NSTextField alloc] initWithFrame:NSMakeRect(0, 0, 80, 18)];
  [box addSubview:first];
  [box addSubview:last];
  first.stringValue = @"hello world";
  assert(nb_views_add(win, 1, 77, box));
  f.header.frame_id++;
  stage(win, f, 1, NO);
  show(win, &f);
  nb_views_action(win, 1, 4);
  assert(plane.nativeFocus == first);
  NSTextView *editor = (id)w.firstResponder;
  editor.selectedRange = NSMakeRange(5, 0);
  sendKey(a, key(w, @"z", 6, 0));
  assert([editor.string isEqual:@"helloz world"]);
  assert(!sendKey(a, key(w, @"z", 6, NSEventModifierFlagCommand)));
  assert([editor.string isEqual:@"hello world"]);
  assert(!sendKey(a, key(w, @"Z", 6, NSEventModifierFlagCommand | NSEventModifierFlagShift)));
  assert([editor.string isEqual:@"helloz world"]);
  assert(sendKey(a, key(w, @".", 47, NSEventModifierFlagCommand)) == 1);
  assert(sendKey(a, key(w, @"з", 35, NSEventModifierFlagCommand)) == 1);
  assert(!sendKey(a, key(w, @"a", 0, NSEventModifierFlagCommand)));
  assert(editor.selectedRange.length == 12);
  assert(!sendKey(a, key(w, @"\t", 48, 0)) && plane.nativeFocus == last);
  assert(sendKey(a, key(w, @"\t", 48, 0)) == 1);
  last.stringValue = @"testing";
  [(NSTextView *)w.firstResponder setSelectedRange:NSMakeRange(3, 0)];
  assert(!plane.metal.acceptsFirstResponder);
  f.header.frame_id++;
  stage(win, f, 1, YES);
  show(win, &f);
  assert(w.firstResponder == plane.metal);
  f.header.frame_id++;
  stage(win, f, 1, NO);
  show(win, &f);
  nb_views_action(win, 1, 7);
  assert(plane.nativeFocus == last);
  assert(NSEqualRanges([(NSTextView *)w.firstResponder selectedRange], NSMakeRange(3, 0)));
  assert(!sendKey(a, key(w, @"\031", 48, NSEventModifierFlagShift)) && plane.nativeFocus == first);
  assert(sendKey(a, key(w, @"\031", 48, NSEventModifierFlagShift)) == 1);
  f.header.frame_id++;
  nb_views_begin(win, f.header.frame_id, nb_host_window_metrics_gen(win), f.header.scale_factor);
  show(win, &f);
  assert(w.firstResponder == plane.metal);
  assert(sendKey(a, key(w, @"\t", 48, 0)) == 1);
  nb_views_action(win, 1, 0);
  NSScrollView *scroll = [[NSScrollView alloc] initWithFrame:box.frame];
  scroll.documentView = [[NSTextView alloc] initWithFrame:box.frame];
  assert(nb_views_add(win, 1, 77, scroll));
  f.header.frame_id++;
  stage(win, f, 1, NO);
  show(win, &f);
  [w makeFirstResponder:scroll.documentView];
  assert(sendKey(a, key(w, @"\031", 48, NSEventModifierFlagShift)) == 1);
  nb_views_action(win, 1, 1);
  assert(w.firstResponder == plane.metal);
  nb_views_action(win, 1, 0);
  NbEditSink *sink = [[NbEditSink alloc] initWithFrame:box.frame];
  assert(nb_views_add(win, 1, 77, sink));
  f.header.frame_id++;
  stage(win, f, 1, NO);
  show(win, &f);
  nb_views_action(win, 1, 4);
  assert(w.firstResponder == sink);
  assert([plane routeKey:key(w, @"c", 8, NSEventModifierFlagCommand)] &&
         sink.received == @selector(copy:));
  assert([plane routeKey:key(w, @"v", 9, NSEventModifierFlagCommand)] &&
         sink.received == @selector(paste:));
  assert([plane routeKey:key(w, @"x", 7, NSEventModifierFlagCommand)] &&
         sink.received == @selector(cut:));
  NSMenuItem *item = [NSApp.mainMenu addItemWithTitle:@"Test" action:nil keyEquivalent:@""];
  item.submenu = [[NSMenu alloc] initWithTitle:@"Test"];
  [item.submenu addItemWithTitle:@"Command" action:@selector(menuWins:) keyEquivalent:@"c"].target =
      sink;
  assert([plane routeKey:key(w, @"c", 8, NSEventModifierFlagCommand)] &&
         sink.received == @selector(menuWins:));
  [NSApp.mainMenu removeItem:item];
  nb_views_action(win, 1, 0);
  testKeyWindow = nil;
}

static double lin(double s) { return s <= 0.04045 ? s / 12.92 : pow((s + 0.055) / 1.055, 2.4); }
static double enc(double l) { return l <= 0.0031308 ? l * 12.92 : 1.055 * pow(l, 1 / 2.4) - 0.055; }
static void check_colors(void) {
  BOOL good = YES;
  id<MTLDevice> dev = MTLCreateSystemDefaultDevice();
  id<MTLCommandQueue> q = [dev newCommandQueue];
  // name, scene colour under/over, native view colour, top-layer linear premultiplied rgba, what one
  // linear blend would give
  struct {
    const char *n;
    double view;
    double r, a;
    double want;
  } c[] = {
      {"40% black scrim over a white native view", 1.0, 0.0, 0.4, enc(0.6 * lin(1.0))},
      {"native view 0.2 grey at 90% opacity on a white scene", 0.2, 0.1, 0.1, enc(0.1 + 0.9 * lin(0.2))},
      {"native view 0.5 grey at 50% opacity on a white scene", 0.5, 0.5, 0.5, enc(0.5 + 0.5 * lin(0.5))},
      {"control: opaque scene white", 0.5, 1.0, 1.0, 1.0},
      {"control: full hole, view 0.5", 0.5, 0.0, 0.0, 0.5},
  };
  id<MTLRenderPipelineState> correction = nb_metal_plane_pipeline(dev);
  assert(correction);
  for (int i = 0; i < 5; i++) {
    CGColorSpaceRef cs = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    MTLTextureDescriptor *d =
        [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatBGRA8Unorm
                                                           width:32
                                                          height:32
                                                       mipmapped:NO];
    d.usage = MTLTextureUsageRenderTarget | MTLTextureUsageShaderRead;
    d.storageMode = MTLStorageModeShared;
    id<MTLTexture> t = [dev newTextureWithDescriptor:d];
    CARenderer *R = [CARenderer rendererWithMTLTexture:t
                                               options:@{
                                                 kCARendererColorSpace : (__bridge id)cs,
                                                 kCARendererMetalCommandQueue : q
                                               }];
    CALayer *root = [CALayer layer];
    root.frame = CGRectMake(0, 0, 32, 32);
    CGFloat v[4] = {c[i].view, c[i].view, c[i].view, 1};
    CGColorRef col = CGColorCreate(cs, v);
    root.backgroundColor = col;
    CAMetalLayer *m = [CAMetalLayer layer];
    m.device = dev;
    m.pixelFormat = MTLPixelFormatBGRA8Unorm_sRGB;
    m.opaque = NO;
    m.frame = root.frame;
    m.drawableSize = CGSizeMake(32, 32);
    m.presentsWithTransaction = YES;
    [root addSublayer:m];
    R.layer = root;
    R.bounds = root.frame;
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    id<CAMetalDrawable> dr = [m nextDrawable];
    MTLRenderPassDescriptor *rp = [MTLRenderPassDescriptor renderPassDescriptor];
    rp.colorAttachments[0].texture = dr.texture;
    rp.colorAttachments[0].loadAction = MTLLoadActionClear;
    rp.colorAttachments[0].storeAction = MTLStoreActionStore;
    rp.colorAttachments[0].clearColor = MTLClearColorMake(c[i].r, c[i].r, c[i].r, c[i].a);
    id<MTLCommandBuffer> cb = [q commandBuffer];
    id<MTLRenderCommandEncoder> encoder = [cb renderCommandEncoderWithDescriptor:rp];
    NbHole hole[] = {{.scissor = root.frame}, {.command = UINT32_MAX}};
    NbMetalHoles holes = {hole, nil, correction};
    nb_metal_correct_holes(encoder, &holes, root.frame);
    [encoder endEncoding];
    [cb commit];
    [cb waitUntilCompleted];
    [dr present];
    [CATransaction commit];
    [CATransaction flush];
    uint8_t px[4] = {0};
    double deadline = CACurrentMediaTime() + 30;
    do {
      [R beginFrameAtTime:CACurrentMediaTime() timeStamp:NULL];
      [R addUpdateRect:R.bounds];
      [R render];
      [R endFrame];
      id<MTLCommandBuffer> w = [q commandBuffer];
      [w commit];
      [w waitUntilCompleted];
      [t getBytes:px bytesPerRow:128 fromRegion:MTLRegionMake2D(16, 16, 1, 1) mipmapLevel:0];
      if (px[3] == 255 && abs(px[1] - (int)lround(c[i].view * 255)) > 1) break;
      if (i == 4 && px[3] == 255) break;
      usleep(10000);
    } while (CACurrentMediaTime() < deadline);
    good &= px[3] == 255 && abs(px[1] - (int)lround(c[i].want * 255)) <= ((i == 1 || i == 2) ? 25 : 4);
    CGColorRelease(col);
    CGColorSpaceRelease(cs);
    printf("%-55s composited=%d  one linear blend=%d\n", c[i].n, px[1], (int)lround(c[i].want * 255));
  }
  assert(good);
}

@interface NbSpy : NSView <NbHostedView>

@end
static int invalidated, deallocated;
static int64_t gWin;

@implementation NbSpy
+ (NSView *)newViewForWindow:(uint32_t)window packed:(uint64_t)packed instance:(uint64_t)instance {
  return [[self alloc] initWithFrame:NSMakeRect(0, 0, 80, 36)];
}
- (BOOL)acceptsFirstResponder {
  return YES;
}
- (void)nbInvalidate {
  invalidated++;
}
- (BOOL)becomeFirstResponder {
  if (gWin) {
    int64_t w = gWin;
    gWin = 0;
    nb_host_window_destroy(w);
  }
  return YES;
}
- (void)dealloc {
  deallocated++;
}
@end

static void check_lifetime(int64_t app) {
  for (int reentrant = 0; reentrant <= 1; reentrant++) {
    @autoreleasepool {
      int64_t win = nb_host_window_create(app, NULL, 0, 160, 88);
      assert(win && nb_views_enable(win));
      assert(nb_views_create(win, 1, 77, (const uint8_t *)"NbSpy", 5) == 1);
      assert(nb_views_create(win, 1, 77, (const uint8_t *)"NbSpy", 5) == -1);
      assert(invalidated == 1);
      Frame f = packet(win);
      stage(win, f, 1, NO);
      show(win, &f);
      if (reentrant) gWin = win;
      nb_views_action(win, 1, 4);
      if (!reentrant) nb_host_window_destroy(win);
    }
    assert(!gWin && invalidated == 2 && deallocated == 2);
    invalidated = deallocated = 0;
  }
}

// An application frame has no pool of its own, so the calls must not leave a closed view to one.
static void check_closed(int64_t win) {
  NSHashTable *views = [NSHashTable weakObjectsHashTable];
  const uint8_t name[] = "NbTestEditor";
  for (int i = 0; i < 5; i++) {
    assert(nb_views_create(win, 9, 77, name, sizeof(name) - 1) == 1);
    @autoreleasepool {
      NbViewSlot *slot = planeFor(win).slots[@9];
      [views addObject:slot.subviews.firstObject];
    }
    nb_views_action(win, 9, 1);
    nb_views_action(win, 9, 0);
  }
  releases -= 5;
  NSUInteger alive;
  @autoreleasepool {
    alive = views.allObjects.count;
  }
  if (alive) printf("%lu of 5 closed views are still allocated\n", (unsigned long)alive);
  assert(!alive);
}

#include "../../../common/nb_services.h"
static void test_spelling(void) {
  if (!getenv("RUNNER_ENVIRONMENT") || strcmp(getenv("RUNNER_ENVIRONMENT"), "github-hosted")) return;
  const uint16_t text[] = {'t','h','e',' ','m','i','s','p','e','l','l','e','d'};
  const uint16_t lang[] = {'e','n','-','U','S'};
  int64_t h = nb_spell_start(0, text, 13, lang, 5);
  uint16_t buf[2048] = {};
  for (int i = 0; i < 500 && nb_spell_poll(h, buf) < 0; ++i)
    [NSRunLoop.currentRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.02]];
  assert(nb_spell_poll(h, buf) >= 4 && buf[0] == 4 && buf[1] == 13);
  nb_spell_drop(h);
}

static NSColor *sample_center(NSWindow *w) {
  NSPoint pt = [w convertPointToScreen:NSMakePoint(100, 100)];
  NSString *area = [NSString stringWithFormat:@"-R%d,%d,4,4",(int)pt.x,(int)(NSMaxY(NSScreen.screens.firstObject.frame)-pt.y)];
  NSString *path = [NSTemporaryDirectory() stringByAppendingPathComponent:[NSUUID.UUID.UUIDString stringByAppendingString:@".png"]];
  NSTask *task = [NSTask new];
  task.executableURL = [NSURL fileURLWithPath:@"/usr/sbin/screencapture"];
  task.arguments = @[@"-x",area,path];
  if (![task launchAndReturnError:NULL]) return nil;
  [task waitUntilExit];
  NSData *bytes = [NSData dataWithContentsOfFile:path];
  [NSFileManager.defaultManager removeItemAtPath:path error:NULL];
  if (!bytes.length) return nil;
  NSBitmapImageRep *bmp = [NSBitmapImageRep imageRepWithData:bytes];
  return [[bmp colorAtX:1 y:1] colorUsingColorSpace:NSColorSpace.sRGBColorSpace];
}

static void materials(int64_t app) {
  int64_t win = nb_host_window_create(app, NULL, 0, 320, 240);
  assert(win);
  NbWindowContext *ctx = (__bridge NbWindowContext *)(void *)(uintptr_t)win;
  double v[14] = {1,2,0,0xfffcfaf8,10,10,210,180};
  uint32_t wid = nb_host_window_id(win);
  assert(nb_host_window_op(app,wid,22,v,NULL,0));
  assert(ctx.effects[@0].superview == ctx.metalView.superview && !ctx.nsWindow.opaque);
  assert(NSEqualRects([ctx.metalView convertRect:ctx.effects[@0].frame fromView:ctx.effects[@0].superview],NSMakeRect(10,10,210,180)));
  assert(!nb_host_window_op(app,wid,13,v,NULL,0) && !nb_views_enable(win));
  Frame f = packet(win);
  show(win,&f);
  assert(ctx.presentTracker.material.clear == f.header.clear_rgba);
  if (getenv("RUNNER_ENVIRONMENT") && !strcmp(getenv("RUNNER_ENVIRONMENT"),"github-hosted")) {
    BOOL capture = CGPreflightScreenCaptureAccess();
    printf("MAC_MATERIAL_REDUCED %d\n", nb_host_prefers_reduced_transparency());
    [ctx.nsWindow center];
    int64_t peer = nb_host_window_create(app, NULL, 0, 180, 100);
    NbWindowContext *source = (__bridge NbWindowContext *)(void *)(uintptr_t)peer;
    [source.nsWindow setFrameOrigin:NSMakePoint(30,40)];
    nb_host_window_show(peer);
    nb_host_window_show(win);
    [ctx.nsWindow orderFrontRegardless];
    [NSRunLoop.currentRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.1]];
    NSPoint screen = [ctx.nsWindow convertPointToScreen:[ctx.metalView convertPoint:NSMakePoint(80,60) toView:nil]];
    NSPoint p = [source.metalView convertPoint:[source.nsWindow convertPointFromScreen:screen] fromView:nil];
    uint32_t found = 0;
    float xy[2];
    assert(nb_host_peer_point(peer,0,(float)p.x,(float)p.y,&found,xy)==0 && found==wid);
    assert(fabsf(xy[0]-80)<1 && fabsf(xy[1]-60)<1);
    nb_host_window_destroy(peer);
    NSWindow *bg = [[NSWindow alloc] initWithContentRect:NSInsetRect(ctx.nsWindow.frame,-50,-50)
        styleMask:NSWindowStyleMaskBorderless backing:NSBackingStoreBuffered defer:NO];
    bg.releasedWhenClosed = NO;
    [bg orderFront:nil];
    nb_host_window_show(win);
    for (int i=1;i<=7;++i) for (int dark=0;dark<=1;++dark) {
      v[0] = i; v[2] = dark; v[3] = dark ? 0xff2a170f : 0xfffcfaf8;
      assert(nb_host_window_op(app,wid,22,v,NULL,0));
      assert(ctx.effects[@0] && ctx.effects[@0].kind == i);
      for (int white=0;white<=1 && capture;++white) {
        bg.backgroundColor = white ? NSColor.whiteColor : NSColor.blackColor;
        for (int raw=1;raw>=0;--raw) {
          float tint = ctx.effects[@0].tint;
          if (raw) ctx.effects[@0].tint = 0;
          [ctx.metalView syncDrawableMetricsAndEmit:NO];
          f.header.frame_id++;
          show(win,&f);
          ctx.effects[@0].tint = tint;
          [NSRunLoop.currentRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.35]];
          NSColor *p = sample_center(ctx.nsWindow);
          if (!p) { capture = NO; break; }
          printf("MAC_MATERIAL %d %d %d %d %.0f %.0f %.0f\n",i,dark,white,raw,p.redComponent*255,p.greenComponent*255,p.blueComponent*255);
        }
      }
    }
    if (!capture) puts("MAC_MATERIAL_CAPTURE_REFUSED");
    [bg close];
  }
  v[0] = v[3] = 0;
  assert(nb_host_window_op(app,wid,22,v,NULL,0));
  assert(!ctx.effects[@0] && ctx.nsWindow.opaque && !ctx.presentTracker.alphaPSO);
  double region[14] = {1,2,0,0xfffcfaf8,-10,0,120,60,0,0,110,60,40,0};
  for (int i=0; i<=8; ++i) {
    region[13] = i;
    assert(nb_host_window_op(app,wid,25,region,NULL,0) == (i<8));
  }
  assert(ctx.effects.count == 8 && ctx.presentTracker.material.count == 8);
  assert(ctx.effects[@0].effect.layer.cornerRadius == 30);
  assert(NSWidth(ctx.effects[@0].frame)==110 && NSMinX(ctx.effects[@0].effect.frame)==-10);
  f.header.frame_id++;
  show(win,&f);
  region[0] = 0;
  for (int i=0; i<8; ++i) {
    region[13] = i;
    assert(nb_host_window_op(app,wid,25,region,NULL,0));
    assert(ctx.nsWindow.opaque == (i==7));
  }
  nb_host_window_destroy(win);
}

int main(int argc, char **argv) {
  setvbuf(stdout, NULL, _IONBF, 0);
  @autoreleasepool {
    int64_t app = nb_host_app_create();
    assert(app);
    materials(app);
    if (argc == 2 && strcmp(argv[1],"--materials-only") == 0) { nb_host_app_destroy(app); return 0; }
    int64_t win = nb_host_window_create(app, NULL, 0, 160, 88);
    assert(win);
    NbWindowContext *ctx = (__bridge NbWindowContext *)(void *)(uintptr_t)win;
    NSView *top = nb_window_metal_view(win);
    assert(top.window.contentView == top && !((CAMetalLayer *)top.layer).presentsWithTransaction);
    assert(nb_views_enable(win) && !nb_views_enable(win));
    NbNativePlane *plane = planeFor(win);
    assert(!top.layer.opaque && ((CAMetalLayer *)top.layer).presentsWithTransaction);
    const uint8_t name[] = "NbTestEditor";
    assert(nb_views_create(win, 1, 77, name, sizeof(name) - 1) == 1);
    Frame f = packet(win);
    stage(win, f, 1, NO);
    check_pixels(app, win, f, NO, 0);
    show(win, &f);
    NbViewSlot *slot = plane.slots[@1];
    NSView *editor = slot.subviews.firstObject;
    assert(!slot.hidden && plane.subviews.lastObject == top && slot.window == top.window);
    assert([plane nativeHit:NSMakePoint(24, 24)] == editor);
    assert(![plane nativeHit:NSMakePoint(8, 8)] && ![plane nativeHit:NSMakePoint(64, 22)]);
    check_ax(win, plane, editor);
    nb_views_action(win, 1, 4);
    assert(nb_views_focused(win) == 1);
    assert(plane.accessibilityFocusedUIElement != top);
    NSWindow *w = top.window;
    nb_views_reserve(win, (const uint8_t *)"p", 1);
    assert([plane routeKey:key(w, @"p", 35, NSEventModifierFlagCommand)]);
    assert([plane routeKey:key(w, @"\t", 48, 0)]);
    assert([plane routeKey:key(w, @"\t", 48, NSEventModifierFlagShift)]);
    id<NSTextInputClient> fieldEditor = (id)w.firstResponder;
    [fieldEditor setMarkedText:@"中"
                 selectedRange:NSMakeRange(1, 0)
              replacementRange:NSMakeRange(NSNotFound, 0)];
    assert(fieldEditor.hasMarkedText);
    assert(![plane routeKey:key(w, @"\t", 48, 0)]);
    assert(![plane routeKey:key(w, @"p", 35, NSEventModifierFlagCommand)]);
    nb_views_action(win, 1, 6);
    assert(top.window.firstResponder == top);
    nb_views_action(win, 1, 2);
    assert(suspends == 1);
    nb_views_action(win, 1, 3);
    assert(!suspends);
    // A refused candidate never replaces the accepted plane on re-exposure.
    f.header.frame_id++;
    stage(win, f, 0.5, YES);
    Frame old = f;
    old.header.frame_id--;
    assert(nb_host_window_submit(win, (const void *)&old, sizeof(old)) == NB_SUBMIT_NEED_FULL);
    assert(plane.shown.frame == 1 && [plane nativeHit:NSMakePoint(24, 24)] == editor);
    check_pixels(app, win, old, YES, 0);
    assert(ctx.firstExposurePending && ctx.firstExposureBase);
    nb_window_present_first_exposure(ctx);
    assert(!ctx.firstExposurePending && ctx.liveResizeLastSubmit == NB_SUBMIT_ACCEPTED);
    assert(plane.shown.frame == 1 && plane.pending.frame == 2);
    check_pixels(app, win, f, NO, 92);
    show(win, &f);
    assert(![plane nativeHit:NSMakePoint(24, 24)] && ![plane accessibleView:77 parent:nil]);
    nb_views_action(win, 1, 1);
    check_pixels(app, win, f, YES, 255);
    nb_views_action(win, 1, 0);
    assert(!editor.window && releases == 1);
    test_spelling();
    check_lifetime(app);
    check_closed(win);
    check_keys(win, ctx.app, f);
    check_colors();
    assert(nb_views_create(win, 2, 77, name, sizeof(name) - 1) == 1);
    nb_host_window_destroy(win);
    assert(releases == 2 && !plane.monitor);
    nb_host_app_destroy(app);
    puts("macOS views PASS: Metal alpha, menu, replay, hit, focus and AX");
  }
}
