// The same native plane and draw commands as a live window, never ordered on screen.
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
  assert((nb_host_offscreen_read_pixel(t, 24 * s, 24 * s) >> 24) == (uint32_t)alpha);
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

int main(void) {
  @autoreleasepool {
    int64_t app = nb_host_app_create();
    assert(app);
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
    assert(nb_host_window_submit(win, (const void *)&f, sizeof(f)) == NB_SUBMIT_ACCEPTED);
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
    assert(![plane routeKey:key(w, @"c", 8, NSEventModifierFlagCommand)]);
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
    check_pixels(app, win, f, NO, 127);
    assert(nb_host_window_submit(win, (const void *)&f, sizeof(f)) == NB_SUBMIT_ACCEPTED);
    assert(![plane nativeHit:NSMakePoint(24, 24)] && ![plane accessibleView:77 parent:nil]);
    nb_views_action(win, 1, 1);
    check_pixels(app, win, f, YES, 255);
    nb_views_action(win, 1, 0);
    assert(!editor.window && releases == 1);
    assert(nb_views_create(win, 2, 77, name, sizeof(name) - 1) == 1);
    nb_host_window_destroy(win);
    assert(releases == 2 && !plane.monitor);
    nb_host_app_destroy(app);
    puts("macOS views PASS: Metal alpha, menu, replay, hit, focus and AX");
  }
}
