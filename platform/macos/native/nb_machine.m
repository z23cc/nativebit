@import AppKit;
@import Network;
@import ServiceManagement;
#import "nb_login.h"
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

static NSString *baseCharacter(CFDataRef data, UInt16 key) {
  UniChar out[8]; UInt32 dead = 0; UniCharCount n = 0;
  if (data && UCKeyTranslate((const UCKeyboardLayout *)CFDataGetBytePtr(data), key, kUCKeyActionDisplay,
      0, LMGetKbdType(), kUCKeyTranslateNoDeadKeysMask, &dead, 8, &n, out) == noErr)
    return [NSString stringWithCharacters:out length:n];
  return @"";
}
static NSString *layout(void) {
  TISInputSourceRef src = TISCopyCurrentKeyboardLayoutInputSource();
  if (!src) return nil;
  NSMutableString *text = [NSMutableString stringWithFormat:@"%@\n%@",
      (__bridge NSString *)TISGetInputSourceProperty(src, kTISPropertyInputSourceID),
      (__bridge NSString *)TISGetInputSourceProperty(src, kTISPropertyLocalizedName)];
  CFDataRef data = TISGetInputSourceProperty(src, kTISPropertyUnicodeKeyLayoutData);
  const UInt16 keys[] = {0,11,8,2,14,3,5,4,34,38,40,37,46,45,31,35,12,15,1,17,32,9,13,7,16,6,29,18,19,20,21,23,22,26,28,25};
  for (unsigned i = 0; i < 36; i++) [text appendFormat:@"\n%@", baseCharacter(data, keys[i])];
  CFRelease(src);
  return text;
}

#include "../../common/nb_double_tap.h"
@interface NbMachine : NSObject {
@public
  NbTap taps;
  CFMachPortRef tap;
  CFRunLoopSourceRef tapSource;
}
@property(nonatomic,weak) NbAppContext *app;
@property NSMutableArray<NSNumber *> *queue;
@property NSArray<NSString *> *edges;
@property nw_path_monitor_t monitor;
@property dispatch_source_t pressure;
@property CFRunLoopSourceRef power;
@property NSMutableDictionary<NSNumber *, NSValue *> *hotkeys;
@property EventHandlerRef handler;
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
  if ([n.name isEqual:NSWorkspaceActiveSpaceDidChangeNotification]) { [self push:14]; return; }
  if ([n.name isEqual:NSSystemColorsDidChangeNotification]) { [self push:15]; return; }
  NSUInteger i = [self.edges indexOfObject:n.name];
  [self push:i != NSNotFound ? (int)i + 1 : [n.name isEqual:(__bridge NSString *)kTISNotifySelectedKeyboardInputSourceChanged] ? 9 : 7];
}
@end
static void power(void *ctx) { [(__bridge NbMachine *)ctx push:7]; }
int64_t nb_machine_start(int64_t app) {
  NbMachine *s = [NbMachine new];
  s.app = (__bridge NbAppContext *)(void *)app;
  NSDictionary *session = CFBridgingRelease(CGSessionCopyCurrentDictionary());
  s.queue = [@[@7,@9,@15] mutableCopy];
  if (CGDisplayIsAsleep(CGMainDisplayID())) [s.queue addObject:@3];
  if (session && ![session[(__bridge NSString *)kCGSessionOnConsoleKey] boolValue]) [s.queue addObject:@5];
  s.edges = @[NSWorkspaceWillSleepNotification, NSWorkspaceDidWakeNotification, NSWorkspaceScreensDidSleepNotification,
      NSWorkspaceScreensDidWakeNotification, NSWorkspaceSessionDidResignActiveNotification, NSWorkspaceSessionDidBecomeActiveNotification];
  for (NSString *name in s.edges) [NSWorkspace.sharedWorkspace.notificationCenter addObserver:s selector:@selector(changed:) name:name object:nil];
  [NSDistributedNotificationCenter.defaultCenter addObserver:s selector:@selector(changed:)
      name:(__bridge NSString *)kTISNotifySelectedKeyboardInputSourceChanged object:nil];
  if (@available(macOS 12, *)) [NSNotificationCenter.defaultCenter addObserver:s selector:@selector(changed:)
      name:NSProcessInfoPowerStateDidChangeNotification object:nil];
  [NSNotificationCenter.defaultCenter addObserver:s selector:@selector(changed:) name:NSSystemColorsDidChangeNotification object:nil];
  [NSWorkspace.sharedWorkspace.notificationCenter addObserver:s selector:@selector(changed:)
      name:NSWorkspaceActiveSpaceDidChangeNotification object:nil];
  s.power = IOPSNotificationCreateRunLoopSource(power, (__bridge void *)s);
  if (s.power) CFRunLoopAddSource(CFRunLoopGetMain(), s.power, kCFRunLoopCommonModes);
  s.monitor = nw_path_monitor_create();
  nw_path_monitor_set_queue(s.monitor, dispatch_get_main_queue());
  __weak NbMachine *weak = s;
  s.pressure = dispatch_source_create(DISPATCH_SOURCE_TYPE_MEMORYPRESSURE, 0,
      DISPATCH_MEMORYPRESSURE_WARN | DISPATCH_MEMORYPRESSURE_CRITICAL, dispatch_get_main_queue());
  dispatch_source_set_event_handler(s.pressure, ^{
    NbMachine *target = weak;
    if (target) [target push:(dispatch_source_get_data(target.pressure) & DISPATCH_MEMORYPRESSURE_CRITICAL) ? 12 : 11];
  });
  dispatch_resume(s.pressure);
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
  if (code == 15) {
    NSColor *c = [NSColor.controlAccentColor colorUsingColorSpace:NSColorSpace.sRGBColorSpace];
    return c ? 0x1000000 | (int)lround(c.redComponent*255)<<16 | (int)lround(c.greenComponent*255)<<8 |
        (int)lround(c.blueComponent*255) : 13;
  }
  if (code == 7) return supply();
  if (code != 9) return code;
  NSString *text = layout();
  if (!text.length || (NSInteger)text.length > cap) return 10;
  [text getCharacters:buf range:NSMakeRange(0, text.length)];
  return -(int32_t)text.length;
}
static CGEventRef observeTap(CGEventTapProxy proxy, CGEventType type, CGEventRef event, void *ctx) {
  (void)proxy;
  NbMachine *s = (__bridge NbMachine *)ctx;
  if (type == kCGEventTapDisabledByTimeout || type == kCGEventTapDisabledByUserInput) {
    s->taps.edges = 0;
    if (type == kCGEventTapDisabledByTimeout) CGEventTapEnable(s->tap, true);
    return event;
  }
  int mod = 0;
  BOOL down = NO;
  if (type == kCGEventFlagsChanged) {
    CGEventFlags flags = CGEventGetFlags(event);
    CGEventFlags mask = kCGEventFlagMaskShift | kCGEventFlagMaskControl |
                        kCGEventFlagMaskAlternate | kCGEventFlagMaskCommand;
    switch (CGEventGetIntegerValueField(event,kCGKeyboardEventKeycode)) {
      case kVK_Shift: case kVK_RightShift: mod=1; break;
      case kVK_Control: case kVK_RightControl: mod=2; break;
      case kVK_Option: case kVK_RightOption: mod=3; break;
      case kVK_Command: case kVK_RightCommand: mod=4; break;
    }
    CGEventFlags bits[] = {0,kCGEventFlagMaskShift,kCGEventFlagMaskControl,
                           kCGEventFlagMaskAlternate,kCGEventFlagMaskCommand};
    if ((flags & mask & ~bits[mod]) != 0) mod=0;
    down = (flags & bits[mod]) != 0;
  }
  int ticket = nb_tap_step(&s->taps, mod, down, (uint32_t)(CGEventGetTimestamp(event)/1000000),
                           (uint32_t)(NSEvent.doubleClickInterval*1000));
  if (ticket) [s push:1024+ticket];
  return event;
}
static void stopTap(NbMachine *s) {
  if (!s->tap) return;
  CFRunLoopSourceInvalidate(s->tapSource);
  CFRelease(s->tapSource);
  CFMachPortInvalidate(s->tap);
  CFRelease(s->tap);
  s->tap = NULL;
}
static int bindTap(NbMachine *s, int mod, int ticket) {
  if (s->taps.tickets[mod]) return 1;
  if (!s->tap) {
    if (!CGPreflightListenEventAccess()) return 2;
    CGEventMask mask = CGEventMaskBit(kCGEventFlagsChanged) | CGEventMaskBit(kCGEventKeyDown) |
      CGEventMaskBit(kCGEventKeyUp) | CGEventMaskBit(kCGEventLeftMouseDown) |
      CGEventMaskBit(kCGEventRightMouseDown) | CGEventMaskBit(kCGEventOtherMouseDown);
    s->tap = CGEventTapCreate(kCGSessionEventTap, kCGTailAppendEventTap,
      kCGEventTapOptionListenOnly, mask, observeTap, (__bridge void *)s);
    if (!s->tap) return 2;
    s->tapSource = CFMachPortCreateRunLoopSource(NULL, s->tap, 0);
    CFRunLoopAddSource(CFRunLoopGetMain(), s->tapSource, kCFRunLoopCommonModes);
  }
  s->taps.tickets[mod]=ticket;
  return 0;
}
void nb_machine_stop(int64_t h) {
  NbMachine *s = (__bridge_transfer NbMachine *)(void *)h;
  stopTap(s);
  s.app = nil;
  for (NSValue *v in s.hotkeys.allValues) UnregisterEventHotKey(v.pointerValue);
  if (s.handler) RemoveEventHandler(s.handler);
  dispatch_source_cancel(s.pressure);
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

static OSStatus pressed(EventHandlerCallRef next, EventRef event, void *ctx) {
  (void)next;
  EventHotKeyID key;
  if (GetEventParameter(event, kEventParamDirectObject, typeEventHotKeyID, NULL,
      sizeof(key), NULL, &key) != noErr || key.signature != 0x4e424954) return eventNotHandledErr;
  [(__bridge NbMachine *)ctx push:(GetEventKind(event) == kEventHotKeyReleased ? 65536 : 1024) + (int)key.id];
  return noErr;
}
int nb_machine_bind(int64_t h, int ticket, uint32_t chord) {
  NbMachine *s = (__bridge NbMachine *)(void *)h;
  int mod = nb_tap_modifier(chord);
  if (mod) return bindTap(s,mod,ticket);
  if (!chord && nb_tap_remove(&s->taps,ticket)) {
    if (!nb_tap_any(&s->taps)) stopTap(s);
    return 0;
  }
  if (!chord) {
    EventHotKeyRef ref = s.hotkeys[@(ticket)].pointerValue;
    [s.hotkeys removeObjectForKey:@(ticket)];
    return ref ? UnregisterEventHotKey(ref) : noErr;
  }
  UInt32 code = chord >> 8;
  if ((chord & 240) == 16) {
    TISInputSourceRef src = TISCopyCurrentKeyboardLayoutInputSource();
    if (!src) return paramErr;
    CFDataRef data = TISGetInputSourceProperty(src, kTISPropertyUnicodeKeyLayoutData);
    for (code = 0; code < 128; code++) {
      NSString *ch = baseCharacter(data, (UInt16)code).lowercaseString;
      if (ch.length == 1 && [ch characterAtIndex:0] == chord >> 8) break;
    }
    CFRelease(src);
    if (code == 128) return paramErr;
  }
  if (!s.handler) {
    EventTypeSpec types[] = {{kEventClassKeyboard, kEventHotKeyPressed}, {kEventClassKeyboard, kEventHotKeyReleased}};
    EventHandlerRef handler;
    OSStatus err = InstallApplicationEventHandler(pressed, 2, types, (void *)h, &handler);
    if (err) return err;
    s.handler = handler;
    s.hotkeys = [NSMutableDictionary new];
  }
  UInt32 mods = (chord & NB_MOD_SHIFT ? shiftKey : 0) | (chord & NB_MOD_CTRL ? controlKey : 0) |
      (chord & NB_MOD_ALT ? optionKey : 0) | (chord & NB_MOD_META ? cmdKey : 0);
  EventHotKeyRef ref;
  EventHotKeyID key = {0x4e424954, (UInt32)ticket};
  OSStatus err = RegisterEventHotKey(code, mods, key, GetApplicationEventTarget(), kEventHotKeyExclusive, &ref);
  if (err == eventHotKeyExistsErr) return 1;
  if (!err) s.hotkeys[@(ticket)] = [NSValue valueWithPointer:ref];
  return err;
}
int nb_machine_login(int op) {
  if (@available(macOS 13, *)) {
    NSBundle *bundle = NSBundle.mainBundle;
    if (!bundle.bundleIdentifier || ![bundle.bundlePath.pathExtension isEqual:@"app"]) return 3;
    SMAppService *service = SMAppService.mainAppService;
    SMAppServiceStatus state = nb_login_state(service.status);
    if (op == 3) [SMAppService openSystemSettingsLoginItems];
    NSError *error = nil;
    if (op == 2 && state == SMAppServiceStatusNotRegistered) [service registerAndReturnError:&error];
    if (op == 1 && (state == SMAppServiceStatusEnabled || state == SMAppServiceStatusRequiresApproval))
      [service unregisterAndReturnError:&error];
    if (error && service.status != SMAppServiceStatusRequiresApproval) return -abs((int)error.code);
    return (int)nb_login_state(service.status);
  }
  return 3;
}

int nb_machine_reason(int64_t app) {
  return ((__bridge NbAppContext *)(void *)app).quitReason;
}

int nb_machine_shell(int op, const uint16_t *src, int n, uint16_t *buf) {
  if (op == 3 || op == 4) {
    NSString *path = NSBundle.mainBundle.executablePath;
    if (op == 4) return path && [NSFileManager.defaultManager isExecutableFileAtPath:path];
    NSTask *task = [NSTask new];
    task.executableURL = NSBundle.mainBundle.executableURL;
    return task.executableURL && [task launchAndReturnError:nil];
  }
  if (op == 2) {
    if (!NSApp) return -2;
    [NSApp orderFrontCharacterPalette:nil];
    return 1;
  }
  NSPasteboard *board = [NSPasteboard pasteboardWithName:NSPasteboardNameFind];
  if (op == 1) {
    [board clearContents];
    return [board setString:[NSString stringWithCharacters:src length:n] forType:NSPasteboardTypeString];
  }
  NSString *text = [board stringForType:NSPasteboardTypeString];
  if (text.length > 65536) return -2;
  [text getCharacters:buf range:NSMakeRange(0,text.length)];
  return (int)text.length;
}
