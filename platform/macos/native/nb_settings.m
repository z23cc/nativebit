#import <AppKit/AppKit.h>
#import "nb_internal.h"

int32_t nb_settings_read(uint16_t *buf, int32_t cap) {
  @autoreleasepool {
    NSLocale *locale = NSLocale.currentLocale;
    NSArray *languages = NSLocale.preferredLanguages;
    NSString *region = [locale objectForKey:NSLocaleCountryCode] ?: @"";
    NSString *hours = [NSDateFormatter dateFormatFromTemplate:@"j" options:0 locale:locale];
    BOOL hour24 = [hours rangeOfCharacterFromSet:
        [NSCharacterSet characterSetWithCharactersInString:@"Hk"]].location != NSNotFound;
    NSInteger day = (NSCalendar.currentCalendar.firstWeekday + 5) % 7 + 1;
    NSWorkspace *workspace = NSWorkspace.sharedWorkspace;
    long scale = 100;
    if (@available(macOS 11.0, *)) {
      NSFont *font = [NSFont preferredFontForTextStyle:NSFontTextStyleBody options:@{}];
      if (font.pointSize > 0) scale = lround(100 * font.pointSize / NSFont.systemFontSize);
    }
    NSString *text = [NSString stringWithFormat:@"%@\n%@\n%ld\n%d\n%ld\n%d\n%d",
      [languages componentsJoinedByString:@","], region, (long)day, hour24, scale,
      workspace.accessibilityDisplayShouldReduceMotion, workspace.accessibilityDisplayShouldIncreaseContrast];
    if ((NSInteger)text.length > cap) return 0;
    [text getCharacters:buf range:NSMakeRange(0, text.length)];
    return (int32_t)text.length;
  }
}

// The measure (1 metric, 2 US, 3 UK) plus 16 times the temperature (1 Celsius,
// 2 Fahrenheit). The formatter is the public way to the user's temperature unit.
int32_t nb_settings_units(void) {
  @autoreleasepool {
    NSString *system = [NSLocale.currentLocale objectForKey:NSLocaleMeasurementSystem];
    int measure = [system isEqual:@"U.S."] ? 2 : [system isEqual:@"U.K."] ? 3 : system ? 1 : 0;
    NSMeasurementFormatter *f = [NSMeasurementFormatter new];
    f.numberFormatter.locale = [NSLocale localeWithLocaleIdentifier:@"en_US_POSIX"];
    NSString *boiling = [f stringFromMeasurement:
        [[NSMeasurement alloc] initWithDoubleValue:100 unit:NSUnitTemperature.celsius]];
    return measure + ([boiling containsString:@"212"] ? 32 : 16);
  }
}

int32_t nb_settings_clock(uint16_t *buf, int32_t cap) {
  @autoreleasepool {
    NSDateFormatter *f = [NSDateFormatter new];
    f.locale = NSLocale.currentLocale;
    f.dateStyle = NSDateFormatterShortStyle;
    f.timeStyle = NSDateFormatterNoStyle;
    NSString *value = [NSString stringWithFormat:@"%@\n%@", NSTimeZone.systemTimeZone.name ?: @"", f.dateFormat ?: @""];
    if ((NSInteger)value.length > cap) return 0;
    [value getCharacters:buf range:NSMakeRange(0, value.length)];
    return (int32_t)value.length;
  }
}

@interface NbSettings : NSObject
@property(nonatomic, weak) NbAppContext *app;
@property(nonatomic) BOOL dirty, adjusted;
@end
@implementation NbSettings
- (void)observeValueForKeyPath:(NSString *)key ofObject:(id)obj change:(NSDictionary *)change context:(void *)ctx {
  (void)key; (void)obj; (void)change; (void)ctx;
  [self changed:nil];
}
- (void)changed:(NSNotification *)note {

  if (!NSThread.isMainThread) {
    [self performSelectorOnMainThread:@selector(changed:) withObject:note waitUntilDone:NO];
    return;
  }
  if ([note.name isEqualToString:NSSystemClockDidChangeNotification] ||
      [note.name isEqualToString:NSSystemTimeZoneDidChangeNotification] ||
      [note.name isEqualToString:NSApplicationDidBecomeActiveNotification]) self.adjusted = YES;
  NbAppContext *app = self.app;
  if (app && !self.dirty) {
    self.dirty = YES;
    nb_apple_notify_surface_changed(app);
  }
}
@end

int64_t nb_settings_start(int64_t handle) {
  @autoreleasepool {
    NbSettings *s = [NbSettings new];
    s.app = (__bridge NbAppContext *)(void *)(uintptr_t)handle;
    s.dirty = YES;
    [NSWorkspace.sharedWorkspace addObserver:s forKeyPath:@"voiceOverEnabled" options:0 context:NULL];
    for (NSString *name in @[NSSystemClockDidChangeNotification, NSSystemTimeZoneDidChangeNotification,
                            NSCurrentLocaleDidChangeNotification, NSApplicationDidBecomeActiveNotification,
                            NSUserDefaultsDidChangeNotification, NSPreferredScrollerStyleDidChangeNotification]) {
      [NSNotificationCenter.defaultCenter addObserver:s selector:@selector(changed:) name:name object:nil];
    }
    [NSWorkspace.sharedWorkspace.notificationCenter addObserver:s selector:@selector(changed:)
       name:NSWorkspaceAccessibilityDisplayOptionsDidChangeNotification object:nil];
    return (int64_t)(uintptr_t)(__bridge_retained void *)s;
  }
}

int32_t nb_settings_reader(int64_t handle) {
  return handle ? NSWorkspace.sharedWorkspace.isVoiceOverEnabled : -1;
}

int32_t nb_settings_scrollbars(int64_t handle) {
  return handle ? NSScroller.preferredScrollerStyle == NSScrollerStyleOverlay : -1;
}

int32_t nb_settings_take(int64_t handle) {
  NbSettings *s = (__bridge NbSettings *)(void *)(uintptr_t)handle;
  int dirty = s.adjusted ? 2 : s.dirty;
  s.adjusted = NO;
  s.dirty = NO;
  return dirty;
}

void nb_settings_stop(int64_t handle) {
  @autoreleasepool {
    NbSettings *s = (__bridge_transfer NbSettings *)(void *)(uintptr_t)handle;
    [NSWorkspace.sharedWorkspace removeObserver:s forKeyPath:@"voiceOverEnabled"];
    s.app = nil;
    [NSNotificationCenter.defaultCenter removeObserver:s];
    [NSWorkspace.sharedWorkspace.notificationCenter removeObserver:s];
  }
}
