#include "nb_win_internal.h"
static bool nb_services_prepare(int64_t) { return true; }
static void nb_services_wake(int64_t handle) {
  auto *app = reinterpret_cast<NbWinAppContext *>(handle);
  app->service_ready.store(true);
  nb_win_ledger_wake_ui(app);
}
static void nb_services_drained(int64_t handle) {
  reinterpret_cast<NbWinAppContext *>(handle)->service_ready.store(false);
}
#define NB_SERVICES_IMPLEMENTATION
#include "../../common/nb_services.h"

extern "C" void nb_panel_wake(int64_t app) { nb_services_wake(app); }
