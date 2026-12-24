#import "nb_internal.h"
#import "nb_views_macos.h"
#import <QuartzCore/QuartzCore.h>

@interface NbViewSlot : NSView
@property uint64_t packed, instance;
@property(weak) id group;
@property BOOL retired, inert;
@property(weak) NSView *last;
@property NSRange selection;
@end
@implementation NbViewSlot
- (BOOL)isAccessibilityElement {
  return NO;
}
- (id)accessibilityParent {
  return self.group;
}
- (BOOL)isFlipped {
  return YES;
}
@end

@interface NbPlacement : NSObject
@property NbViewSlot *slot;
@property uint32_t command;
@property CGFloat opacity, zoom;
@property NSRect boundsPx, scissor;
@property NSData *regions;
@property BOOL inert;
@end
@implementation NbPlacement
@end

@interface NbNativeFrame : NSObject
@property uint32_t frame, metrics;
@property CGFloat scale;
@property NSMutableArray<NbPlacement *> *rows;
@end
@implementation NbNativeFrame
@end

@interface NbNativePlane : NSView <NbHostPlane> {
  NbMetalHoles _holes;
}
@property id<MTLRenderPipelineState> pipeline, correction;
@property NSMutableDictionary<NSNumber *, NbViewSlot *> *slots;
@property NbNativeFrame *pending, *shown, *candidate;
@property NSMutableData *commands;
@property(weak) NSView *metal;
@property id monitor;
@property(weak) NbViewSlot *desired;
@property BOOL yielding;
@property NSMutableArray<NSValue *> *presses;
@property NSMutableSet<NSString *> *shortcuts;
- (void)monitorKeys;
@end

static NSView *edge(NSView *v, BOOL reverse) {
  if (v.hidden || ([v isKindOfClass:NSControl.class] && !((NSControl *)v).enabled)) return nil;
  if (v.acceptsFirstResponder) return v;
  NSArray *children = v.subviews;
  for (NSView *child in reverse ? children.reverseObjectEnumerator : children.objectEnumerator) {
    NSView *stop = edge(child, reverse);
    if (stop) return stop;
  }
  return nil;
}

// Each region is a scissor followed by a count and that many rounded rectangles.
// The first admits a point. Later interactive shapes subtract from it.
static BOOL contains(NSData *regions, NSPoint pt) {
  const float *p = regions.bytes;
  NSUInteger left = regions.length / sizeof(float);
  BOOL admitted = NO;
  while (left) {
    if (left < 5 || !(p[4] >= 0 && p[4] <= 9)) return NO;
    int count = (int)p[4];
    BOOL hit = NSPointInRect(pt, NSMakeRect(p[0], p[1], p[2], p[3]));
    p += 5;
    left -= 5;
    for (int i = 0; i < count; i++) {
      if (left < 8) return NO;
      double x = pt.x - p[0] - p[2] / 2, y = pt.y - p[1] - p[3] / 2;
      double r = p[y < 0 ? (x < 0 ? 4 : 5) : (x < 0 ? 7 : 6)];
      double dx = fmax(0, fabs(x) + r - p[2] / 2), dy = fmax(0, fabs(y) + r - p[3] / 2);
      if (fabs(x) > p[2] / 2 || fabs(y) > p[3] / 2 || dx * dx + dy * dy > r * r) hit = NO;
      p += 8;
      left -= 8;
    }
    if (hit == admitted) return NO;
    admitted = YES;
  }
  return admitted;
}

@implementation NbNativePlane
- (BOOL)isFlipped {
  return YES;
}

- (NSView *)nativeHit:(NSPoint)p {
  if (nb_window_owns_point(self.metal, p)) return nil;
  NSPoint px = NSMakePoint(p.x * self.shown.scale, p.y * self.shown.scale);
  for (NbPlacement *r in self.shown.rows) {
    if (!r.inert && !r.slot.retired && contains(r.regions, px)) {
      return [r.slot hitTest:p];
    }
  }
  return nil;
}

- (NSView *)hitTest:(NSPoint)p {
  NSPoint local = [self convertPoint:p fromView:self.superview];
  return [self nativeHit:local] ?: [self.metal hitTest:local];
}

- (NSView *)nativeFocus {
  if (self.yielding) return nil;
  id responder = self.window.firstResponder;
  if ([responder isKindOfClass:NSTextView.class] && [responder isFieldEditor]) {
    responder = [responder delegate];
  }
  if (![responder isKindOfClass:NSView.class] || responder == self.metal) return nil;
  for (NbPlacement *r in self.shown.rows) {
    if (!r.slot.retired && !r.inert && [responder isDescendantOf:r.slot]) return responder;
  }
  return nil;
}

- (void)yieldSlot:(NbViewSlot *)slot {
  NSView *owner = self.nativeFocus;
  if (self.desired == slot) self.desired = nil;
  if (!owner || ![owner isDescendantOf:slot]) return;
  slot.last = owner;
  NSTextView *text = (id)self.window.firstResponder;
  slot.selection = [text isKindOfClass:NSTextView.class] ? text.selectedRange : NSMakeRange(NSNotFound,0);
  [text.inputContext discardMarkedText];
  self.yielding = YES;
  [self.window makeFirstResponder:self.metal];
  self.yielding = NO;
}

- (void)reconcile:(NbViewSlot *)slot action:(int)action {
  if (!slot || slot.hidden || slot.retired || slot.inert || !slot.superview) slot = nil;
  NSView *owner = self.nativeFocus;
  self.desired = slot;
  if (slot && action == 7 && [owner isDescendantOf:slot]) return;
  if (owner && ![owner isDescendantOf:slot]) {
    while (owner && owner.superview != self) owner = owner.superview;
    if (owner) [self yieldSlot:(NbViewSlot *)owner];
  }
  NSView *stop = action == 7 ? slot.last : nil;
  if (![stop isDescendantOf:slot] || stop.hiddenOrHasHiddenAncestor || !stop.acceptsFirstResponder)
    stop = edge(slot.subviews.firstObject, action == 5);
  if (stop && [self.window makeFirstResponder:stop]) {
    NSTextView *text = (id)self.window.firstResponder;
    if (action == 7 && stop == slot.last && [text isKindOfClass:NSTextView.class] &&
        slot.selection.location != NSNotFound && NSMaxRange(slot.selection) <= text.string.length)
      text.selectedRange = slot.selection;
  } else if (self.window.firstResponder != self.metal) {
    [self.window makeFirstResponder:self.metal];
  }
}

- (NSView *)accessibleView:(uint64_t)packed parent:(id)parent {
  for (NbPlacement *r in self.shown.rows) {
    if (r.slot.packed == packed && !r.slot.retired && !r.inert) {
      r.slot.group = parent;
      return r.slot.subviews.firstObject;
    }
  }
  return nil;
}

- (BOOL)isAccessibilityElement {
  return NO;
}
- (NSArray *)accessibilityChildren {
  return self.metal.accessibilityChildren;
}
- (id)accessibilityFocusedUIElement {
  return [self.metal accessibilityFocusedUIElement];
}
- (id)accessibilityHitTest:(NSPoint)p {
  return [self.metal accessibilityHitTest:p];
}

- (BOOL)routeKey:(NSEvent *)e {
  if (e.window != self.window) return NO;
  NSView *focus = self.nativeFocus;
  if (!focus) return NO;
  id responder = e.window.firstResponder;
  if ([responder respondsToSelector:@selector(hasMarkedText)] && [responder hasMarkedText]) return NO;
  NSEventModifierFlags mods = e.modifierFlags;
  if (e.keyCode == 48 &&
      !(mods & (NSEventModifierFlagCommand | NSEventModifierFlagControl | NSEventModifierFlagOption))) {
    NSView *slot = focus;
    while (slot && slot.superview != self) slot = slot.superview;
    if (![focus isDescendantOf:edge(slot.subviews.firstObject, !(mods & NSEventModifierFlagShift))]) return NO;
  } else {
    if (!(mods & NSEventModifierFlagCommand)) return NO;
    NSString *base = nb_key_base_chars(e, 8, NULL).lowercaseString;
    if (![self.shortcuts containsObject:base]) {
      if (mods & (NSEventModifierFlagControl | NSEventModifierFlagOption)) return NO;
      BOOL shift = (mods & NSEventModifierFlagShift) != 0;
      NSString *name = shift ? ([base isEqual:@"z"] ? @"redo:" : nil)
          : @{@"a":@"selectAll:",@"c":@"copy:",@"v":@"paste:",@"x":@"cut:",@"z":@"undo:"}[base];
      if (!name) return NO;
      if ([NSApp.mainMenu performKeyEquivalent:e]) return YES;
      return [NSApp sendAction:NSSelectorFromString(name) to:nil from:self];
    }
  }
  [self.metal keyDown:e];
  return YES;
}

- (void)monitorKeys {
  __weak NbNativePlane *weak = self;
  self.presses = [NSMutableArray array];
  self.monitor = [NSEvent addLocalMonitorForEventsMatchingMask:NSEventMaskKeyDown | NSEventMaskLeftMouseDown
      handler:^NSEvent *(NSEvent *e) {
        if (e.type == NSEventTypeKeyDown) return [weak routeKey:e] ? nil : e;
        NbNativePlane *plane = weak;
        if (e.window == plane.window) {
          NSPoint point = [plane convertPoint:e.locationInWindow fromView:nil];
          if ([plane nativeHit:point]) [plane.presses addObject:[NSValue valueWithPoint:point]];
        }
        return e;
      }];
}

- (void)closeViews {
  if (self.monitor) [NSEvent removeMonitor:self.monitor];
  self.monitor = nil;
  [self reconcile:nil action:7];
  NSArray *slots = self.slots.allValues;
  [self.slots removeAllObjects];
  for (NbViewSlot *slot in slots) {
    NSView<NbHostedView> *v = (id)slot.subviews.firstObject;
    [slot removeFromSuperview];
    if ([v respondsToSelector:@selector(nbInvalidate)]) [v nbInvalidate];
  }
  self.candidate = self.pending = self.shown = nil;
}

- (void)dealloc {
  if (_monitor) [NSEvent removeMonitor:_monitor];
}

// Unconsumed responder-chain events only. Never replay an event already handled by a native child.
- (void)scrollWheel:(NSEvent *)e {
  [self.metal scrollWheel:e];
}
- (void)cancelOperation:(id)sender {
  NSEvent *event = NSApp.currentEvent;
  if (event.type == NSEventTypeKeyDown) [self.metal keyDown:event];
}

- (const NbMetalHoles *)prepare:(const uint8_t *)bytes metrics:(uint32_t)metrics replay:(BOOL)replay {
  NbFrameHeader h;
  memcpy(&h, bytes, sizeof(h));
  NbNativeFrame *frame = replay ? self.shown : self.pending;
  if (frame && (frame.frame != h.frame_id || frame.metrics != metrics ||
                fabs(frame.scale - h.scale_factor) > 1e-4))
    return NULL;
  self.candidate = frame;
  self.commands = [NSMutableData dataWithLength:(frame.rows.count + 1) * sizeof(NbHole)];
  NbHole *list = self.commands.mutableBytes;
  NSUInteger n = 0;
  for (NbPlacement *p in frame.rows) {
    if (p.slot.retired) continue;
    if (p.command >= h.cmd_count || (n && p.command <= list[n - 1].command)) return NULL;
    NbCmdWire cmd;
    memcpy(&cmd, bytes + h.cmd_offset + p.command * sizeof(cmd), sizeof(cmd));
    if (cmd.tag != NB_CMD_DRAW_QUAD_RANGE || cmd.w2 != 1 || cmd.w1 >= h.quad_count) return NULL;
    NbQuad q;
    memcpy(&q, bytes + h.quad_offset + cmd.w1 * sizeof(q), sizeof(q));
    if (!NSEqualRects(p.boundsPx, NSMakeRect(q.x, q.y, q.w, q.h))) return NULL;
    list[n++] = (NbHole){p.command, (uint8_t)lround(p.opacity * 255), p.scissor};
  }
  list[n].command = UINT32_MAX;
  _holes = (NbMetalHoles){list, self.pipeline, self.correction};
  return &_holes;
}

static NSRect points(NSRect px, CGFloat s) {
  return NSMakeRect(px.origin.x / s, px.origin.y / s, px.size.width / s, px.size.height / s);
}

- (void)publish {
  NbNativeFrame *frame = self.candidate;
  self.candidate = nil;
  if (frame == self.pending) self.pending = nil;
  BOOL recalculate = NO;
  NSMutableSet *visible = [NSMutableSet set];
  for (NbPlacement *p in frame.rows) {
    NbViewSlot *slot = p.slot;
    if (slot.retired) continue;
    NSView *view = slot.subviews.firstObject;
    NSRect full = points(p.boundsPx, frame.scale);
    NSRect clip = points(p.scissor, frame.scale);
    slot.inert = p.inert;
    if (p.inert) {
      [self yieldSlot:slot];
      slot.group = nil;
    }
    slot.frame = clip;
    view.frame = NSOffsetRect(full, -clip.origin.x, -clip.origin.y);
    view.boundsSize = NSMakeSize(full.size.width / p.zoom, full.size.height / p.zoom);
    recalculate |= !slot.superview || slot.hidden;
    if (!slot.superview)
      [self addSubview:slot positioned:NSWindowBelow relativeTo:self.subviews.lastObject];
    slot.hidden = NO;
    [visible addObject:slot];
  }
  for (NbPlacement *old in self.shown.rows) {
    if (![visible containsObject:old.slot]) {
      [self yieldSlot:old.slot];
      old.slot.group = nil;
      old.slot.hidden = YES;
    }
  }
  self.shown = frame;
  if (recalculate) [self.window recalculateKeyViewLoop];
  [self reconcile:self.desired action:7];
}
@end

int32_t nb_views_enable(int64_t handle) {
  NSView *metal = nb_window_metal_view(handle);
  if (!metal || nb_window_plane(handle)) return 0;
  NbNativePlane *plane = [NbNativePlane new];
  plane.pipeline = nb_metal_hole_pipeline(((CAMetalLayer *)metal.layer).device);
  plane.correction = nb_metal_plane_pipeline(((CAMetalLayer *)metal.layer).device);
  plane.slots = [NSMutableDictionary dictionary];
  plane.metal = metal;
  plane.shortcuts = [NSMutableSet set];
  if (!plane.pipeline || !plane.correction || !nb_window_install_plane(handle, plane)) return 0;
  [plane monitorKeys];
  return 1;
}

static NbNativePlane *planeFor(int64_t handle) { return (NbNativePlane *)nb_window_plane(handle); }
NSView *nb_views_content(int64_t handle, uint64_t instance) {
  return planeFor(handle).slots[@(instance)].subviews.firstObject;
}

static BOOL nb_views_add(int64_t handle, uint64_t instance, uint64_t packed, NSView *view) {
  NbNativePlane *plane = planeFor(handle);
  if (![view isKindOfClass:NSView.class] || view.superview || !plane || plane.slots[@(instance)]) {
    if ([view respondsToSelector:@selector(nbInvalidate)]) [(id<NbHostedView>)view nbInvalidate];
    return NO;
  }
  NbViewSlot *slot = [NbViewSlot new];
  slot.wantsLayer = YES;
  slot.layer.masksToBounds = YES;
  slot.packed = packed;
  slot.instance = instance;
  [slot addSubview:view];
  plane.slots[@(instance)] = slot;
  return YES;
}

void nb_views_begin(int64_t handle, uint32_t frame, uint32_t metrics, float scale) {
  if (!frame && scale == 0) {
    planeFor(handle).pending = nil;
    return;
  }
  NbNativeFrame *next = [NbNativeFrame new];
  next.frame = frame;
  next.metrics = metrics;
  next.scale = scale;
  next.rows = [NSMutableArray array];
  planeFor(handle).pending = next;
}

// Device-pixel box, scissor, opacity, zoom, followed by the interaction regions.
int32_t nb_views_place(int64_t handle, uint64_t instance, uint64_t packed, uint32_t command,
                       int32_t inert, const float *v, int32_t len) {
  NbNativePlane *plane = planeFor(handle);
  NbViewSlot *slot = plane.slots[@(instance)];
  if (!slot || slot.packed != packed || !plane.pending || len < 10 ||
      !(v[8] > 0 && v[8] <= 1 && v[9] > 0))
    return 0;
  NbPlacement *p = [NbPlacement new];
  p.slot = slot;
  p.command = command;
  p.boundsPx = NSMakeRect(v[0], v[1], v[2], v[3]);
  p.scissor = NSMakeRect(v[4], v[5], v[6], v[7]);
  p.opacity = v[8];
  p.zoom = v[9];
  p.inert = inert != 0;
  p.regions = [NSData dataWithBytes:v + 10 length:(len - 10) * sizeof(float)];
  [plane.pending.rows addObject:p];
  return edge(slot.subviews.firstObject,NO) ? 2 : 1;
}

int32_t nb_views_create(int64_t handle, uint64_t instance, uint64_t packed, const uint8_t *name,
                        int32_t len) {
  @autoreleasepool {
    NSString *key = [[NSString alloc] initWithBytes:name length:len encoding:NSUTF8StringEncoding];
    Class cls = key ? NSClassFromString(key) : Nil;
    if (![cls conformsToProtocol:@protocol(NbHostedView)]) return -1;
    NSView *view = [cls newViewForWindow:nb_host_window_id(handle) packed:packed instance:instance];
    if (!nb_views_add(handle, instance, packed, view)) return -1;
    return edge(view, NO) != nil;
  }
}

void nb_views_reserve(int64_t handle, const uint8_t *name, int32_t len) {
  NSString *key = [[NSString alloc] initWithBytes:name length:len encoding:NSUTF8StringEncoding];
  if (key.length && ![key.lowercaseString isEqualToString:@"q"]) {
    [planeFor(handle).shortcuts addObject:key.lowercaseString];
  }
}

uint64_t nb_views_focused(int64_t handle) {
  NSView *focus = planeFor(handle).nativeFocus;
  while (focus && ![focus isKindOfClass:NbViewSlot.class]) focus = focus.superview;
  return ((NbViewSlot *)focus).instance;
}

int32_t nb_views_press(int64_t handle, float *xy) {
  NSMutableArray<NSValue *> *presses = planeFor(handle).presses;
  if (!presses.count) return 0;
  NSPoint pt = presses.firstObject.pointValue;
  [presses removeObjectAtIndex:0];
  xy[0] = pt.x;
  xy[1] = pt.y;
  return 1;
}

void nb_views_action(int64_t handle, uint64_t instance, int32_t action) {
  @autoreleasepool {
    NbNativePlane *plane = planeFor(handle);
    NbViewSlot *slot = plane.slots[@(instance)];
    if (action == 7) {
      [plane reconcile:slot action:action];
      return;
    }
    if (!slot) return;
    if (action == 0 || action == 1 || action == 6) [plane yieldSlot:slot];
    NSView<NbHostedView> *view = (id)slot.subviews.firstObject;
    if (action == 0) {
      [plane.slots removeObjectForKey:@(instance)];
      [slot removeFromSuperview];
      if ([view respondsToSelector:@selector(nbInvalidate)]) [view nbInvalidate];
    } else if (action == 1) {
      slot.retired = YES;
      slot.group = nil;
    } else if (action == 2 || action == 3) {
      if ([view respondsToSelector:@selector(nbSetSuspended:)]) [view nbSetSuspended:action == 2];
    } else if (action == 4 || action == 5) {
      [plane reconcile:slot action:action];
    }
  }
}
