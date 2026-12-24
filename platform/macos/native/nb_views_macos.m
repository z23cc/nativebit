#import "nb_internal.h"
#import "nb_views_macos.h"
#import <QuartzCore/QuartzCore.h>

@interface NbViewSlot : NSView
@property uint64_t packed, instance;
@property(weak) id group;
@property BOOL retired;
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
@property id<MTLRenderPipelineState> pipeline;
@property NSMutableDictionary<NSNumber *, NbViewSlot *> *slots;
@property NbNativeFrame *pending, *shown, *candidate;
@property NSMutableData *commands;
@property(weak) NSView *metal;
@property id monitor;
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
    if (focus != edge(slot.subviews.firstObject, !(mods & NSEventModifierFlagShift))) return NO;
  } else if (!(mods & NSEventModifierFlagCommand) ||
             ![self.shortcuts containsObject:e.charactersIgnoringModifiers.lowercaseString]) {
    return NO;
  }
  [self.metal keyDown:e];
  return YES;
}

- (void)monitorKeys {
  __weak NbNativePlane *weak = self;
  self.monitor = [NSEvent addLocalMonitorForEventsMatchingMask:NSEventMaskKeyDown
                                                       handler:^NSEvent *(NSEvent *e) {
                                                         return [weak routeKey:e] ? nil : e;
                                                       }];
}

- (void)closeViews {
  if (self.monitor) [NSEvent removeMonitor:self.monitor];
  self.monitor = nil;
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
  if (event.type == NSEventTypeKeyDown && event.keyCode == 53)
    [self.metal keyDown:event];
  else
    [super cancelOperation:sender];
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
    list[n++] = (NbHole){p.command, (uint8_t)lround(p.opacity * 255)};
  }
  list[n].command = UINT32_MAX;
  _holes = (NbMetalHoles){list, self.pipeline};
  return &_holes;
}

static NSRect points(NSRect px, CGFloat s) {
  return NSMakeRect(px.origin.x / s, px.origin.y / s, px.size.width / s, px.size.height / s);
}

- (void)publish {
  NbNativeFrame *frame = self.candidate;
  self.candidate = nil;
  if (frame == self.pending) self.pending = nil;
  NSMutableSet *visible = [NSMutableSet set];
  for (NbPlacement *p in frame.rows) {
    NbViewSlot *slot = p.slot;
    if (slot.retired) continue;
    NSView *view = slot.subviews.firstObject;
    NSRect full = points(p.boundsPx, frame.scale);
    NSRect clip = points(p.scissor, frame.scale);
    if (p.inert) slot.group = nil;
    slot.frame = clip;
    view.frame = NSOffsetRect(full, -clip.origin.x, -clip.origin.y);
    view.boundsSize = NSMakeSize(full.size.width / p.zoom, full.size.height / p.zoom);
    if (!slot.superview)
      [self addSubview:slot positioned:NSWindowBelow relativeTo:self.subviews.lastObject];
    slot.hidden = NO;
    [visible addObject:slot];
  }
  for (NbPlacement *old in self.shown.rows) {
    if (![visible containsObject:old.slot]) {
      old.slot.group = nil;
      old.slot.hidden = YES;
    }
  }
  self.shown = frame;
}
@end

int32_t nb_views_enable(int64_t handle) {
  NSView *metal = nb_window_metal_view(handle);
  if (!metal || nb_window_plane(handle)) return 0;
  NbNativePlane *plane = [NbNativePlane new];
  plane.pipeline = nb_metal_hole_pipeline(((CAMetalLayer *)metal.layer).device);
  plane.slots = [NSMutableDictionary dictionary];
  plane.metal = metal;
  plane.shortcuts = [NSMutableSet set];
  if (!plane.pipeline || !nb_window_install_plane(handle, plane)) return 0;
  [plane monitorKeys];
  return 1;
}

static NbNativePlane *planeFor(int64_t handle) { return (NbNativePlane *)nb_window_plane(handle); }

static BOOL nb_views_add(int64_t handle, uint64_t instance, uint64_t packed, NSView *view) {
  NbNativePlane *plane = planeFor(handle);
  if (![view isKindOfClass:NSView.class] || view.superview || !plane || plane.slots[@(instance)])
    return NO;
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
  return 1;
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

void nb_views_action(int64_t handle, uint64_t instance, int32_t action) {
  NbNativePlane *plane = planeFor(handle);
  NbViewSlot *slot = plane.slots[@(instance)];
  if (!slot) return;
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
    NSView *stop = edge(view, action == 5);
    if (stop && !slot.hidden && !slot.retired) [plane.window makeFirstResponder:stop];
  } else if (action == 6) {
    NSResponder *owner = plane.window.firstResponder;
    if ([owner isKindOfClass:NSTextView.class] && [(NSTextView *)owner isFieldEditor])
      owner = (id)[(NSTextView *)owner delegate];
    if ([owner isKindOfClass:NSView.class] && [(NSView *)owner isDescendantOf:slot]) {
      [[(NSView *)plane.window.firstResponder inputContext] discardMarkedText];
      [plane.window makeFirstResponder:plane.metal];
    }
  }
}
