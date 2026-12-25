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

// A value a test captures, to see when the last reference to it is gone.
void *moonbit_make_external_object(void (*finalize)(void *self), uint32_t size);
static int markers;
static void drop_marker(void *self) {
  (void)self;
  markers--;
}
void *nb_test_marker(void) {
  markers++;
  return moonbit_make_external_object(drop_marker, 8);
}
int32_t nb_test_touch(void *self) { return self != NULL; }
int32_t nb_test_markers(void) { return markers; }
