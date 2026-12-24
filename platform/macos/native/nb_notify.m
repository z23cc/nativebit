@import UserNotifications;
#import <AppKit/AppKit.h>
#include "../../common/nb_services.h"

extern void nb_launch_notification(NSArray<NSString *> *);
@interface NbNotifications : NSObject <UNUserNotificationCenterDelegate>
@end
static NbNotifications *owner;
static NSMutableDictionary<NSString *, UNNotificationCategory *> *categories;
static UNUserNotificationCenter *center;

@implementation NbNotifications
- (void)userNotificationCenter:(UNUserNotificationCenter *)sender
       willPresentNotification:(UNNotification *)note
         withCompletionHandler:(void (^)(UNNotificationPresentationOptions))finish {
  (void)sender; (void)note;
  if (@available(macOS 11.0, *)) finish(UNNotificationPresentationOptionBanner);
  else finish(UNNotificationPresentationOptionNone);
}
- (void)userNotificationCenter:(UNUserNotificationCenter *)sender
didReceiveNotificationResponse:(UNNotificationResponse *)response
         withCompletionHandler:(void (^)(void))finish {
  (void)sender;
  dispatch_async(dispatch_get_main_queue(), ^{
    NSString *key = response.actionIdentifier;
    if (owner == self && ![key isEqual:UNNotificationDismissActionIdentifier]) {
      NSMutableArray *fields = [NSMutableArray arrayWithObject:response.notification.request.identifier];
      if (![key isEqual:UNNotificationDefaultActionIdentifier]) [fields addObject:key];
      if ([response isKindOfClass:UNTextInputNotificationResponse.class])
        [fields addObject:((UNTextInputNotificationResponse *)response).userText];
      nb_launch_notification(fields);
    }
    finish();
  });
}
@end

int nb_notify_init(const uint16_t *config, int n) {
  (void)config; (void)n;
  NSBundle *bundle = NSBundle.mainBundle;
  if (!bundle.bundleIdentifier.length || ![bundle.bundlePath.pathExtension isEqual:@"app"]) return 0;
  if (owner) return -1;
  center = UNUserNotificationCenter.currentNotificationCenter;
  if (center.delegate) { center = nil; return -1; }
  categories = [NSMutableDictionary dictionary];
  owner = [NbNotifications new];
  center.delegate = owner;
  return 2;
}

static void withdraw(NSArray *ids) {
  [center removePendingNotificationRequestsWithIdentifiers:ids];
  [center removeDeliveredNotificationsWithIdentifiers:ids];
  [categories removeObjectsForKeys:ids];
  [center setNotificationCategories:[NSSet setWithArray:categories.allValues]];
}

void nb_notify_close(void) {
  withdraw(categories.allKeys);
  center.delegate = nil;
  categories = nil;
  owner = nil;
  center = nil;
}

static void show(NSArray<NSString *> *parts, void (^done)(int)) {
  NSString *key = parts[0];
  NSMutableArray *buttons = [NSMutableArray array];
  for (NSUInteger i = 3; i < parts.count; i += 3) {
    NSString *action = parts[i+1], *label = parts[i+2];
    [buttons addObject:[parts[i] isEqual:@"r"]
      ? [UNTextInputNotificationAction actionWithIdentifier:action title:label
          options:UNNotificationActionOptionForeground textInputButtonTitle:label textInputPlaceholder:@""]
      : [UNNotificationAction actionWithIdentifier:action title:label options:UNNotificationActionOptionForeground]];
  }
  UNNotificationCategory *prior = categories[key];
  categories[key] = [UNNotificationCategory categoryWithIdentifier:key actions:buttons intentIdentifiers:@[] options:0];
  [center setNotificationCategories:[NSSet setWithArray:categories.allValues]];
  UNMutableNotificationContent *content = [UNMutableNotificationContent new];
  content.title = parts[1];
  content.body = parts[2];
  content.categoryIdentifier = key;
  UNNotificationRequest *request = [UNNotificationRequest requestWithIdentifier:key content:content trigger:nil];
  NbNotifications *generation = owner;
  __weak UNUserNotificationCenter *target = center;
  [center addNotificationRequest:request withCompletionHandler:^(NSError *err) {
    dispatch_async(dispatch_get_main_queue(), ^{
      if (generation != owner && !categories[key]) {
        [target removePendingNotificationRequestsWithIdentifiers:@[key]];
        [target removeDeliveredNotificationsWithIdentifiers:@[key]];
      } else if (err && generation == owner) categories[key] = prior;
      done(err ? -(int)(err.code ?: 1) : 1);
    });
  }];
}

void nb_notify_send(int64_t q, int ticket, int op, const uint16_t *s, int n) {
  nb_services_hold(q);
  void (^done)(int) = ^(int code){ nb_services_done(q, ticket, code); };
  NSString *value = [[NSString alloc] initWithCharacters:s length:n];
  if (op >= 3) { withdraw(op == 3 ? @[value] : categories.allKeys); return done(1); }
  if (op == 1) {
    [center requestAuthorizationWithOptions:(UNAuthorizationOptionAlert | UNAuthorizationOptionBadge) completionHandler:^(BOOL granted, NSError *err) {
      done(err ? -(int)(err.code ?: 1) : granted ? 1 : 2);
    }];
    return;
  }
  NbNotifications *generation = owner;
  [center getNotificationSettingsWithCompletionHandler:^(UNNotificationSettings *settings) {
    dispatch_async(dispatch_get_main_queue(), ^{
      UNAuthorizationStatus a = settings.authorizationStatus;
      if (generation != owner) return done(-1);
      if (a == UNAuthorizationStatusNotDetermined) return done(0);
      if (a == UNAuthorizationStatusDenied) return done(2);
      if (op == 0) return done(1);
      show([value componentsSeparatedByString:@"\0"], done);
    });
  }];
}
