#import "../nb_search.m"
#include <assert.h>

static bool apply(int op, NSArray *items) {
  NSString *json = [[NSString alloc] initWithData:[NSJSONSerialization dataWithJSONObject:items options:0 error:nil]
                                         encoding:NSUTF8StringEncoding];
  NSData *data = [json dataUsingEncoding:NSUTF16LittleEndianStringEncoding];
  int64_t bus = nb_services_new(0);
  int code = -1;
  nb_search_submit(bus, 1, op, data.bytes, (int)json.length);
  NSDate *deadline = [NSDate dateWithTimeIntervalSinceNow:15];
  while (deadline.timeIntervalSinceNow > 0 && !nb_services_take(bus,&code))
    [NSRunLoop.currentRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.05]];
  nb_services_close(bus);
  NSLog(@"Spotlight operation %d result %d",op,code);
  return code == 0;
}

// Core Spotlight can deliver work to the main queue even for a command-line process.
static bool pumpUntilDone(dispatch_semaphore_t done) {
  NSDate *deadline = [NSDate dateWithTimeIntervalSinceNow:15];
  while (dispatch_semaphore_wait(done,DISPATCH_TIME_NOW)) {
    if (deadline.timeIntervalSinceNow <= 0) return false;
    [NSRunLoop.currentRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.02]];
  }
  return true;
}

static bool waitFor(NSString *key, bool present) API_AVAILABLE(macos(13.0)) {
  NSString *query = [NSString stringWithFormat:@"title == \"%@\"cd",key];
  for (int i=0;i<20;i++) {
    CSSearchQuery *q = [[CSSearchQuery alloc] initWithQueryString:query queryContext:nil];
    dispatch_semaphore_t done = dispatch_semaphore_create(0);
    __block bool found = false, success = false;
    q.foundItemsHandler = ^(NSArray<CSSearchableItem *> *items) {
      for (CSSearchableItem *it in items) if ([it.uniqueIdentifier isEqual:key]) found = true;
    };
    q.completionHandler = ^(NSError *e) {
      if (e) NSLog(@"Search: %@",e);
      success = !e;
      dispatch_semaphore_signal(done);
    };
    [q start];
    if (!pumpUntilDone(done)) {
      [q cancel];
      return false;
    }
    if (success && found == present) return true;
    [NSThread sleepForTimeInterval:0.5];
  }
  return false;
}

int main(void) {
  @autoreleasepool {
    NSString *key = NSUUID.UUID.UUIDString;
    NSDictionary *item = @{@"id":key,@"group":key,@"title":key,@"text":@"body",
      @"keywords":@[@"alpha"],@"thumbnail":@"AQI=",@"expires":@([NSDate.date timeIntervalSince1970]+300)};
    CSSearchableItem *mapped = entry(item);
    assert([mapped.domainIdentifier isEqual:key] && [mapped.uniqueIdentifier isEqual:key]);
    assert([mapped.attributeSet.title isEqual:key] && [mapped.attributeSet.textContent isEqual:@"body"]);
    assert(mapped.attributeSet.thumbnailData.length == 2 && mapped.expirationDate.timeIntervalSinceNow > 0);
    assert([mapped.attributeSet.keywords isEqual:@[@"alpha"]]);
    dispatch_semaphore_t signal = dispatch_semaphore_create(0);
    dispatch_async(dispatch_get_main_queue(), ^{ dispatch_semaphore_signal(signal); });
    assert(pumpUntilDone(signal));
    puts("SEARCH_MAPPING_PASS");
    NSDictionary *env = NSProcessInfo.processInfo.environment;
    if (![env[@"GITHUB_ACTIONS"] isEqual:@"true"] || ![env[@"RUNNER_ENVIRONMENT"] isEqual:@"github-hosted"]) return 0;
    if (@available(macOS 13.0,*)) {
      assert([NSBundle.mainBundle.bundleIdentifier isEqual:@"dev.nativebit.searchfixture"]);
      if (!nb_search_available()) { puts("SEARCH_UNSUPPORTED"); return 0; }
      bool indexed = false, found = false, removed = false;
      @try {
        NSMutableDictionary *row = item.mutableCopy;
        [row removeObjectForKey:@"thumbnail"];
        indexed = apply(0,@[row]);
        found = indexed && waitFor(key,true);
      } @finally {
        bool deleted = apply(1,@[key]);
        bool cleaned = apply(2,@[key]);
        removed = deleted && cleaned;
        found = found && waitFor(key,false);
      }
      assert(indexed && removed);
      puts(found ? "SEARCH_ROUNDTRIP_PASS" : "SEARCH_DAEMON_SILENT");
    }
  }
}
