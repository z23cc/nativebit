#include "../nb_notify.m"
#include <assert.h>

static int result, pending, cleared;
void nb_services_hold(int64_t h) { assert(h == 1 && !pending); pending++; }
void nb_services_done(int64_t h, int ticket, int code) {
  assert(h == 1 && ticket == 2 && pending == 1);
  pending--;
  result = code;
}
void nb_launch_notification(NSArray<NSString *> *parts) { (void)parts; abort(); }

@interface FakeCenter : NSObject
@property NSArray *items;
@property(nonatomic,weak) id delegate;
@end

@implementation FakeCenter
- (void)getDeliveredNotificationsWithCompletionHandler:(void (^)(NSArray *))done { done(self.items); }
- (void)removeAllDeliveredNotifications { self.items = @[]; cleared++; }
- (void)removeAllPendingNotificationRequests { cleared++; }
- (void)setNotificationCategories:(NSSet *)set { assert(!set.count); }
- (void)removePendingNotificationRequestsWithIdentifiers:(NSArray *)ids { assert(!ids.count); }
- (void)removeDeliveredNotificationsWithIdentifiers:(NSArray *)ids { assert(!ids.count); }
@end

@interface FakeItem : NSObject
@property UNNotificationRequest *request;
@end
@implementation FakeItem
@end

static void sendOp(int op) {
  const uint16_t empty[] = {0};
  nb_notify_send(1,2,op,empty,0);
  NSDate *deadline = [NSDate dateWithTimeIntervalSinceNow:2];
  while (pending && deadline.timeIntervalSinceNow > 0)
    [NSRunLoop.currentRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.01]];
  assert(!pending);
}

int main(void) {
  @autoreleasepool {
    FakeCenter *fake = [FakeCenter new];
    center = (id)fake;
    owner = [NbNotifications new];
    categories = [NSMutableDictionary new];
    UNMutableNotificationContent *c = [UNMutableNotificationContent new];
    c.categoryIdentifier = @"previous";
    FakeItem *item = [FakeItem new];
    item.request = [UNNotificationRequest requestWithIdentifier:@"previous" content:c trigger:nil];
    fake.items = @[item];
    sendOp(4);
    sendOp(9);
    uint16_t buf[64];
    assert(result == 1 && nb_notify_ids(buf,64) == 8);
    assert([[NSString stringWithCharacters:buf length:8] isEqual:@"previous"]);
    sendOp(7);
    assert(cleared == 2);
    sendOp(9);
    assert(result == 1 && !nb_notify_ids(buf,64));
    sendOp(8);
    assert(result == 3);
    nb_notify_close();
    puts("MAC_NOTIFY_FAKE_PASS");
  }
  return 0;
}
