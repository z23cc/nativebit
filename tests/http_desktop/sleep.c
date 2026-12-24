#include <stdint.h>
#ifdef _WIN32
#include <windows.h>
void loopback_sleep(int32_t us) { Sleep((us + 999) / 1000); }
#else
#include <unistd.h>
void loopback_sleep(int32_t us) { usleep(us); }
#endif


// Use the production service queue with a frame flag instead of starting AppKit.
#include <stdatomic.h>
static atomic_int ready;
static int nb_services_prepare(int64_t app) { return app == 1; }
static void nb_services_wake(int64_t app) { (void)app; atomic_store(&ready, 1); }
#ifdef _WIN32
static void nb_services_drained(int64_t app) { (void)app; }
#endif
#define NB_SERVICES_IMPLEMENTATION
#include "../../platform/common/nb_services.h"

int32_t loopback_woke(void) { return atomic_exchange(&ready, 0); }
