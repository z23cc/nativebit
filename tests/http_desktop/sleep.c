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

#ifdef _WIN32
#include <psapi.h>
int64_t loopback_peak(void) {
  PROCESS_MEMORY_COUNTERS stats;
  return K32GetProcessMemoryInfo(GetCurrentProcess(), &stats, sizeof(stats)) ?
      (int64_t)stats.PeakWorkingSetSize : 0;
}
#else
#include <sys/resource.h>
int64_t loopback_peak(void) {
  struct rusage usage;
  return getrusage(RUSAGE_SELF, &usage) ? 0 : usage.ru_maxrss;
}
#endif

#include "../../platform/common/nb_upload.h"
int32_t loopback_boundary(void) {
  NbUpload *upload = NULL;
  const char plan[] = "F0:-1:boundary.bin";
  int valid = !nb_up_open(&upload, plan, sizeof(plan), 128) && nb_up_same(upload);
  if (valid) {
    uint8_t block[96];
    memcpy(upload->delimiter, "--0123456789abcdef0123456789abcdef", 35);
    valid = nb_up_read(upload, 0, block, 64) == 64 &&
            nb_up_read(upload, 64, block, 64) < 0;
  }
  nb_up_free(upload);
  return valid;
}
