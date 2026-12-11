#ifndef NATIVEBIT_INTERNAL_H
#define NATIVEBIT_INTERNAL_H

// macOS shell internals layered on the Apple-shared core (`docs/phase4-spec.md` §3.2).
#import "nb_host.h"
#import "../../apple/native/nb_apple_internal.h"

// Optional AX whitebox test hooks (NO / 0 in production), defined in nb_ax_macos.inc.m.
extern BOOL g_nb_test_force_voiceover_off;
extern BOOL g_nb_test_suppress_ax_notifications;
extern int32_t g_nb_test_ax_notifications_posted;

#endif // NATIVEBIT_INTERNAL_H
