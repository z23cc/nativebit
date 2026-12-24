@import AppKit;
@import Network;
@import Carbon;
#import <IOKit/ps/IOPowerSources.h>
#import <IOKit/ps/IOPSKeys.h>
#import <IOKit/pwr_mgt/IOPMLib.h>
#import "nb_internal.h"

static int supply(void) {
  CFTypeRef info = IOPSCopyPowerSourcesInfo();
  if (!info) return 256 + 127;
  int percent = 127, flags = 256;
  CFStringRef type = IOPSGetProvidingPowerSourceType(info);
  if (type && CFEqual(type, CFSTR(kIOPSBatteryPowerValue))) flags |= 128;
  if (@available(macOS 12, *)) if (NSProcessInfo.processInfo.lowPowerModeEnabled) flags |= 512;
  for (id item in CFBridgingRelease(IOPSCopyPowerSourcesList(info))) {
    NSDictionary *s = (__bridge NSDictionary *)IOPSGetPowerSourceDescription(info, (__bridge CFTypeRef)item);
    int max = [s[@kIOPSMaxCapacityKey] intValue];
    if ([s[@kIOPSTypeKey] isEqual:@kIOPSInternalBatteryType] && max > 0)
      percent = (int)lround(100.0 * [s[@kIOPSCurrentCapacityKey] intValue] / max);
  }
  CFRelease(info);
  return flags | percent;
}

static NSString *layout(void) {
  TISInputSourceRef src = TISCopyCurrentKeyboardLayoutInputSource();
  if (!src) return nil;
  NSMutableString *text = [NSMutableString stringWithFormat:@"%@\n%@",
      (__bridge NSString *)TISGetInputSourceProperty(src, kTISPropertyInputSourceID),
      (__bridge NSString *)TISGetInputSourceProperty(src, kTISPropertyLocalizedName)];
  CFDataRef data = TISGetInputSourceProperty(src, kTISPropertyUnicodeKeyLayoutData);
  const UInt16 keys[] = {0,11,8,2,14,3,5,4,34,38,40,37,46,45,31,35,12,15,1,17,32,9,13,7,16,6,29,18,19,20,21,23,22,26,28,25};
  for (unsigned i = 0; i < 36; i++) {
    UniChar out[8]; UInt32 dead = 0; UniCharCount n = 0;
    [text appendString:@"\n"];
    if (data && UCKeyTranslate((const UCKeyboardLayout *)CFDataGetBytePtr(data), keys[i], kUCKeyActionDisplay,
        0, LMGetKbdType(), kUCKeyTranslateNoDeadKeysMask, &dead, 8, &n, out) == noErr)
      [text appendString:[NSString stringWithCharacters:out length:n]];
  }
  CFRelease(src);
  return text;
}

@interface NbMachine : NSObject
@property(nonatomic,weak) NbAppContext *app;
@property NSMutableArray<NSNumber *> *queue;
@property NSArray<NSString *> *edges;
@property nw_path_monitor_t monitor;
@property CFRunLoopSourceRef power;
@end
@implementation NbMachine
- (void)push:(int)code {
  if (!self.app) return;
  if (self.queue.count < 256) [self.queue addObject:@(code)];
  else if (self.queue.count == 256) [self.queue addObject:@10];
  nb_apple_notify_surface_changed(self.app);
}
- (void)changed:(NSNotification *)n {
  if (!NSThread.isMainThread) { [self performSelectorOnMainThread:_cmd withObject:n waitUntilDone:NO]; return; }
  NSUInteger i = [self.edges indexOfObject:n.name];
  [self push:i != NSNotFound ? (int)i + 1 : [n.name isEqual:(__bridge NSString *)kTISNotifySelectedKeyboardInputSourceChanged] ? 9 : 7];
}
@end
static void power(void *ctx) { [(__bridge NbMachine *)ctx push:7]; }
int64_t nb_machine_start(int64_t app) {
  NbMachine *s = [NbMachine new];
  s.app = (__bridge NbAppContext *)(void *)app;
  NSDictionary *session = CFBridgingRelease(CGSessionCopyCurrentDictionary());
  s.queue = [@[@7,@9] mutableCopy];
  if (CGDisplayIsAsleep(CGMainDisplayID())) [s.queue addObject:@3];
  if (session && ![session[(__bridge NSString *)kCGSessionOnConsoleKey] boolValue]) [s.queue addObject:@5];
  s.edges = @[NSWorkspaceWillSleepNotification, NSWorkspaceDidWakeNotification, NSWorkspaceScreensDidSleepNotification,
      NSWorkspaceScreensDidWakeNotification, NSWorkspaceSessionDidResignActiveNotification, NSWorkspaceSessionDidBecomeActiveNotification];
  for (NSString *name in s.edges) [NSWorkspace.sharedWorkspace.notificationCenter addObserver:s selector:@selector(changed:) name:name object:nil];
  [NSDistributedNotificationCenter.defaultCenter addObserver:s selector:@selector(changed:)
      name:(__bridge NSString *)kTISNotifySelectedKeyboardInputSourceChanged object:nil];
  if (@available(macOS 12, *)) [NSNotificationCenter.defaultCenter addObserver:s selector:@selector(changed:)
      name:NSProcessInfoPowerStateDidChangeNotification object:nil];
  s.power = IOPSNotificationCreateRunLoopSource(power, (__bridge void *)s);
  if (s.power) CFRunLoopAddSource(CFRunLoopGetMain(), s.power, kCFRunLoopCommonModes);
  s.monitor = nw_path_monitor_create();
  nw_path_monitor_set_queue(s.monitor, dispatch_get_main_queue());
  __weak NbMachine *weak = s;
  nw_path_monitor_set_update_handler(s.monitor, ^(nw_path_t p) {
    int flags = 24 | (nw_path_get_status(p) == nw_path_status_satisfied) | (nw_path_is_expensive(p) << 1);
    if (@available(macOS 10.15, *)) flags |= nw_path_is_constrained(p) << 2;
    [weak push:flags];
  });
  nw_path_monitor_start(s.monitor);
  return (int64_t)(__bridge_retained void *)s;
}
int32_t nb_machine_next(int64_t h, uint16_t *buf, int32_t cap) {
  NbMachine *s = (__bridge NbMachine *)(void *)h;
  int code = s.queue.firstObject.intValue;
  if (code) [s.queue removeObjectAtIndex:0];
  if (code == 7) return supply();
  if (code != 9) return code;
  NSString *text = layout();
  if (!text.length || (NSInteger)text.length > cap) return 10;
  [text getCharacters:buf range:NSMakeRange(0, text.length)];
  return -(int32_t)text.length;
}
void nb_machine_stop(int64_t h) {
  NbMachine *s = (__bridge_transfer NbMachine *)(void *)h;
  s.app = nil;
  nw_path_monitor_cancel(s.monitor);
  if (s.power) { CFRunLoopSourceInvalidate(s.power); CFRelease(s.power); }
  [NSWorkspace.sharedWorkspace.notificationCenter removeObserver:s];
  [NSDistributedNotificationCenter.defaultCenter removeObserver:s];
  [NSNotificationCenter.defaultCenter removeObserver:s];
}
int64_t nb_machine_hold(int display, const uint16_t *s, int n) {
  IOPMAssertionID handle = 0;
  NSString *reason = [NSString stringWithCharacters:s length:n];
  IOReturn result = IOPMAssertionCreateWithName(display ? kIOPMAssertionTypePreventUserIdleDisplaySleep :
      kIOPMAssertionTypePreventUserIdleSystemSleep, kIOPMAssertionLevelOn, (__bridge CFStringRef)reason, &handle);
  return result == kIOReturnSuccess ? handle : 0;
}
void nb_machine_release(int64_t h) { IOPMAssertionRelease((IOPMAssertionID)h); }
