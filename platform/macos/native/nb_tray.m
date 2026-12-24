#import <AppKit/AppKit.h>
#import "nb_internal.h"

@interface NbTray : NSObject
@property(nonatomic, weak) NbAppContext *app;
@property NSStatusItem *item;
@property NSMenu *menu;
@property NSMutableArray<NSArray<NSNumber *> *> *events;
@end
static __weak NbTray *current;
@implementation NbTray
- (void)emit:(NSArray *)event {
  if (self.events.count < 256) [self.events addObject:event];
  nb_apple_notify_surface_changed(self.app);
}
- (void)onMenuItem:(NSMenuItem *)item {
  [self emit:@[@3, @(item.tag)]];
  if (item.representedObject)
    [NSApp sendAction:NSSelectorFromString(item.representedObject) to:nil from:item];
}
- (void)press:(NSStatusBarButton *)button {
  NSEvent *e = NSApp.currentEvent;
  BOOL right = e.type == NSEventTypeRightMouseUp || (e.modifierFlags & NSEventModifierFlagControl);
  NSRect r = [button.window convertRectToScreen:[button convertRect:button.bounds toView:nil]];
  [self emit:@[right ? @2 : @1, @(r.origin.x), @(NSMaxY(NSScreen.screens.firstObject.frame) - NSMaxY(r)),
               @(r.size.width), @(r.size.height)]];
  NSMenu *menu = self.menu;
  if (right && menu.numberOfItems)
    [menu popUpMenuPositioningItem:nil atLocation:NSMakePoint(NSMinX(r), NSMinY(r)) inView:nil];
}
@end

int nb_tray_accessory(int64_t app) {
  return nb_bootstrap_nsapp_if_needed((__bridge NbAppContext *)(void *)app) &&
      [NSApp setActivationPolicy:NSApplicationActivationPolicyAccessory];
}
int64_t nb_tray_put(int64_t app, int64_t old, const uint8_t *pixels, int size, int stride, int mask,
                    const unichar *tip, int n, const unichar *title, int len, const uint8_t *rows, int count) {
  NbTray *s = (__bridge NbTray *)(void *)old;
  NbAppContext *ctx = (__bridge NbAppContext *)(void *)app;
  if (s != current || !nb_bootstrap_nsapp_if_needed(ctx)) return 0;
  if (!s) s = [NbTray new];
  NSMenu *menu = nb_service_menu(ctx, s, rows, count);
  if (!menu) return 0;
  NSBitmapImageRep *rep = [[NSBitmapImageRep alloc] initWithBitmapDataPlanes:NULL pixelsWide:size
      pixelsHigh:size bitsPerSample:8 samplesPerPixel:4 hasAlpha:YES isPlanar:NO colorSpaceName:NSDeviceRGBColorSpace
      bitmapFormat:NSBitmapFormatAlphaFirst | NSBitmapFormatThirtyTwoBitLittleEndian bytesPerRow:size*4 bitsPerPixel:32];
  if (!rep.bitmapData) return 0;
  for (int y=0; y<size; y++) memcpy(rep.bitmapData + y*size*4, pixels + y*stride, size*4);
  NSImage *image = [[NSImage alloc] initWithSize:NSMakeSize(18,18)];
  [image addRepresentation:rep];
  image.template = mask;
  if (!old) {
    s.item = [NSStatusBar.systemStatusBar statusItemWithLength:NSVariableStatusItemLength];
    if (!s.item) return 0;
    s.app = ctx;
    s.events = [NSMutableArray new];
    s.item.button.target = s;
    s.item.button.action = @selector(press:);
    [s.item.button sendActionOn:NSEventMaskLeftMouseUp | NSEventMaskRightMouseUp];
    current = s;
  }
  s.menu = menu;
  NSStatusBarButton *b = s.item.button;
  b.image = image;
  b.imagePosition = len ? NSImageLeft : NSImageOnly;
  b.title = [NSString stringWithCharacters:title length:len];
  b.toolTip = [NSString stringWithCharacters:tip length:n];
  b.accessibilityLabel = b.toolTip;
  return old ?: (int64_t)(__bridge_retained void *)s;
}
int nb_tray_take(int64_t h, double *v) {
  NbTray *s = (__bridge NbTray *)(void *)h;
  NSArray<NSNumber *> *event = s.events.firstObject;
  if (!event) return 0;
  [s.events removeObjectAtIndex:0];
  for (NSUInteger i=1; i<event.count; i++) v[i-1] = event[i].doubleValue;
  return event[0].intValue;
}
void nb_tray_drop(int64_t h) {
  NbTray *s = (__bridge_transfer NbTray *)(void *)h;
  current = nil;
  [s.menu cancelTracking];
  [NSStatusBar.systemStatusBar removeStatusItem:s.item];
}
