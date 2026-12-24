#include <stdint.h>

// Exercise the production service queue with a frame flag instead of a window.
static int nb_services_prepare(int64_t app) { return app == 1; }
#ifdef _WIN32
#include <windows.h>
static LONG ready;
static void nb_services_wake(int64_t app) { (void)app; InterlockedExchange(&ready, 1); }
static void nb_services_drained(int64_t app) { (void)app; }
int32_t loopback_woke(void) { return InterlockedExchange(&ready, 0); }
void loopback_sleep(int32_t us) { Sleep((us + 999) / 1000); }
#else
#include <stdatomic.h>
#include <unistd.h>
static atomic_int ready;
static void nb_services_wake(int64_t app) { (void)app; atomic_store(&ready, 1); }
int32_t loopback_woke(void) { return atomic_exchange(&ready, 0); }
void loopback_sleep(int32_t us) { usleep(us); }
#endif

#define NB_SERVICES_IMPLEMENTATION
#include "../../platform/common/nb_services.h"

#include "../../platform/common/nb_http.h"
int32_t loopback_redirect_rules(void) {
    return nb_redirect(302, 5, true, false, false, "GET", 0, 0) == HTTP_REDIRECT &&
        nb_redirect(301, 1, true, true, true, "POST", 10, 0) == HTTP_GET &&
        nb_redirect(302, 1, true, true, true, "PUT", 10, 10) == 0 &&
        nb_redirect(308, 1, true, true, true, "POST", 10, 9) == HTTP_LIMIT;
}
