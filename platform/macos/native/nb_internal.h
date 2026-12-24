#ifndef NATIVEBIT_INTERNAL_H
#define NATIVEBIT_INTERNAL_H

// macOS shell internals layered on the Apple-shared core (`docs/phase4-spec.md` §3.2).
#import "nb_host.h"
#import "../../apple/native/nb_apple_internal.h"

@class NSView, NSEvent, NSMenu;
BOOL nb_bootstrap_nsapp_if_needed(NbAppContext *app);
NSMenu *nb_service_menu(NbAppContext *app, id target, const uint8_t *bytes, int len);
NSString *nb_key_base_chars(NSEvent *event, uint16_t mods, BOOL *translated);
@protocol NbHostPlane <NSObject>
- (const NbMetalHoles *)prepare:(const uint8_t *)bytes metrics:(uint32_t)metrics replay:(BOOL)replay;
- (void)publish;
- (void)closeViews;
- (NSView *)accessibleView:(uint64_t)packed parent:(id)parent;
- (NSView *)nativeHit:(NSPoint)point;
- (NSView *)nativeFocus;
@end
BOOL nb_window_owns_point(NSView *top, NSPoint pt);
NSView *nb_window_metal_view(int64_t handle);
NSView<NbHostPlane> *nb_window_plane(int64_t handle);
BOOL nb_window_install_plane(int64_t handle, NSView<NbHostPlane> *plane);

// Optional AX whitebox test hooks (NO / 0 in production), defined in nb_ax_macos.inc.m.
extern BOOL g_nb_test_force_voiceover_off;
extern BOOL g_nb_test_suppress_ax_notifications;
extern int32_t g_nb_test_ax_notifications_posted;

#endif // NATIVEBIT_INTERNAL_H
