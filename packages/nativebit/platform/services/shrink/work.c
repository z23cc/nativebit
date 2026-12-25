#include <moonbit.h>
#include <stdlib.h>
#include <string.h>
#include "../../../../../platform/common/nb_image.h"
#include "../../../../../platform/common/nb_services.h"

#ifdef _WIN32
#include <windows.h>
#define ADD(p, n) (InterlockedExchangeAdd(p, n) + (n))
#define worker DWORD WINAPI
#else
#include <pthread.h>
#define ADD(p, n) __atomic_add_fetch(p, n, __ATOMIC_ACQ_REL)
#define worker void *
#endif

typedef struct {
  volatile long refs, dropped;
  int64_t bus, max_pixels;
  int32_t ticket, size, max_side, quality;
  // The length of `out`, which is taken once, then the size of a picture that was refused.
  int32_t info[3];
  uint8_t *file, *out;
} Job;

static void release(Job *job) {
  if (job && !ADD(&job->refs, -1)) {
    nb_host_image_shrink_free(job->out);
    free(job->file);
    free(job);
  }
}

static void close_job(void *handle) { release(*(Job **)handle); }

static worker work(void *arg) {
  Job *job = arg;
  int32_t code = NB_IMAGE_CORRUPT;
  if (!ADD(&job->dropped, 0)) {
    code = nb_host_image_shrink(job->file, job->size, job->max_side, job->quality, job->max_pixels,
                                &job->out, job->info);
  }
  free(job->file);
  job->file = NULL;
  nb_services_done(job->bus, job->ticket, code);
  release(job);
  return 0;
}

void *nb_shrink_start(int64_t bus, int32_t ticket, moonbit_bytes_t file, int32_t max_side,
                      int32_t quality, int64_t max_pixels) {
  Job **handle = moonbit_make_external_object(close_job, sizeof(Job *));
  Job *job = *handle = calloc(1, sizeof(Job));
  nb_services_hold(bus);
  if (job) {
    job->refs = 2;
    job->bus = bus;
    job->ticket = ticket;
    job->max_side = max_side;
    job->quality = quality;
    job->max_pixels = max_pixels;
    job->size = Moonbit_array_length(file);
    job->file = malloc(job->size);
    if (job->file) {
      memcpy(job->file, file, job->size);
#ifdef _WIN32
      if (QueueUserWorkItem(work, job, WT_EXECUTELONGFUNCTION)) return handle;
#else
      pthread_t thread;
      if (!pthread_create(&thread, NULL, work, job)) {
        pthread_detach(thread);
        return handle;
      }
#endif
    }
    release(job);
  }
  nb_services_done(bus, ticket, NB_IMAGE_OUT_OF_MEMORY);
  return handle;
}

// The work is done or gets done; nobody waits for it.
void nb_shrink_cancel(Job **handle) {
  if (*handle) ADD(&(*handle)->dropped, 1);
}

moonbit_bytes_t nb_shrink_result(Job **handle) {
  Job *job = *handle;
  moonbit_bytes_t out = moonbit_make_bytes_raw(job->info[0]);
  memcpy(out, job->out, job->info[0]);
  nb_host_image_shrink_free(job->out);
  job->out = NULL;
  return out;
}

int32_t nb_shrink_side(Job **handle, int32_t high) { return (*handle)->info[1 + !!high]; }
