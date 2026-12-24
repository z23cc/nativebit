#ifndef NATIVEBIT_VIEWS_MACOS_H
#define NATIVEBIT_VIEWS_MACOS_H
#import <AppKit/AppKit.h>

// Implement this protocol in the platform package. Only the class name and
// integer identities cross the MoonBit boundary. All methods run on the UI thread.
@protocol NbHostedView <NSObject>
+ (NSView *)newViewForWindow:(uint32_t)window packed:(uint64_t)packed instance:(uint64_t)instance;
@optional
- (void)nbSetSuspended:(BOOL)suspended;
- (void)nbInvalidate;
@end
#endif
