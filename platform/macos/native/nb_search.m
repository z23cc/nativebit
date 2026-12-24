@import CoreSpotlight;
@import UniformTypeIdentifiers;
#include "../../common/nb_services.h"

int nb_search_available(void) {
  return NSBundle.mainBundle.bundleIdentifier.length && CSSearchableIndex.isIndexingAvailable;
}

static CSSearchableItem *entry(NSDictionary *item) {
  CSSearchableItemAttributeSet *a;
  if (@available(macOS 11.0,*))
    a = [[CSSearchableItemAttributeSet alloc] initWithContentType:UTTypeText];
  else
    a = [[CSSearchableItemAttributeSet alloc] initWithItemContentType:@"public.text"];
  a.title = item[@"title"];
  a.textContent = item[@"text"];
  a.keywords = item[@"keywords"];
  if ([item[@"thumbnail"] isKindOfClass:NSString.class])
    a.thumbnailData = [[NSData alloc] initWithBase64EncodedString:item[@"thumbnail"] options:0];
  CSSearchableItem *result = [[CSSearchableItem alloc] initWithUniqueIdentifier:item[@"id"]
      domainIdentifier:item[@"group"] attributeSet:a];
  if ([item[@"expires"] isKindOfClass:NSNumber.class])
    result.expirationDate = [NSDate dateWithTimeIntervalSince1970:[item[@"expires"] doubleValue]];
  return result;
}

void nb_search_submit(int64_t bus, int ticket, int op, const uint16_t *text, int n) {
  nb_services_hold(bus);
  void (^finish)(NSError *) = ^(NSError *error) {
    nb_services_done(bus,ticket,error ? (int)(error.code ?: -1) : 0);
  };
  @autoreleasepool {
    NSData *bytes = [NSData dataWithBytes:text length:2*(NSUInteger)n];
    NSArray *items = [NSJSONSerialization JSONObjectWithData:bytes options:0 error:nil];
    if (![items isKindOfClass:NSArray.class] || !nb_search_available()) {
      nb_services_done(bus,ticket,-1);
      return;
    }
    CSSearchableIndex *index = CSSearchableIndex.defaultSearchableIndex;
    if (op == 0) {
      NSMutableArray *list = [NSMutableArray array];
      for (NSDictionary *item in items) [list addObject:entry(item)];
      [index indexSearchableItems:list completionHandler:finish];
    } else if (op == 1) {
      [index deleteSearchableItemsWithIdentifiers:items completionHandler:finish];
    } else {
      [index deleteSearchableItemsWithDomainIdentifiers:items completionHandler:finish];
    }
  }
}
