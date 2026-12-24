#import "nb_internal.h"
extern BOOL nb_bootstrap_nsapp_if_needed(NbAppContext *);
static BOOL nb_services_prepare(int64_t app) {
  return nb_bootstrap_nsapp_if_needed((__bridge NbAppContext *)(void *)(uintptr_t)app);
}
static void nb_services_wake(int64_t app) {
  @autoreleasepool {
    nb_apple_notify_surface_changed((__bridge NbAppContext *)(void *)(uintptr_t)app);
  }
}
#define NB_SERVICES_IMPLEMENTATION
#include "../../common/nb_services.h"

void nb_panel_wake(int64_t app) { nb_services_wake(app); }
