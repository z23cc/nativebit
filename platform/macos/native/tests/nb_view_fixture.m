#import "../nb_views_macos.h"
#include <assert.h>

static int releases, suspends;
@interface NbTestEditor : NSTextField <NbHostedView>
@end
@implementation NbTestEditor
+ (NSView *)newViewForWindow:(uint32_t)window packed:(uint64_t)packed instance:(uint64_t)instance {
  assert(window && packed && instance);
  return [[self alloc] initWithFrame:NSMakeRect(0, 0, 80, 36)];
}
- (void)nbSetSuspended:(BOOL)value {
  suspends += value ? 1 : -1;
}
- (void)nbInvalidate {
  releases++;
}
@end
