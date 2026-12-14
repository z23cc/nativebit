#include <dispatch/dispatch.h>
#include <moonbit.h>
#include <stdatomic.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

typedef struct {
  atomic_int refs;
  atomic_int cancelled;
  atomic_int ready_seq;
  dispatch_semaphore_t consumed;
  int first, count, interval_us, length;
  char slot[64];
} LogWorker;

static void drop(LogWorker *worker) {
  if (atomic_fetch_sub(&worker->refs, 1) == 1) {
    dispatch_release(worker->consumed);
    free(worker);
  }
}

static void run(void *data) {
  LogWorker *worker = data;
  for (int seq = worker->first; seq <= worker->count; seq++) {
    if (atomic_load(&worker->cancelled)) break;

    int length;
    if (seq % 2) {
      int line = (seq + 1) / 2;
      const char *level = line % 9 == 0 ? "WARN" : "INFO";
      length = snprintf(worker->slot, sizeof worker->slot,
                        "%03d   %s   indexer   \xe2", line, level);
    } else {
      const char *detail = (seq / 2) % 9 == 0
                               ? "\x9c\x93 retried delayed batch\n"
                               : "\x9c\x93 indexed document batch\n";
      length = (int)strlen(detail);
      memcpy(worker->slot, detail, (size_t)length);
    }
    // Publishing ready transfers exclusive access to slot to the UI.
    worker->length = length;
    atomic_store(&worker->ready_seq, seq);
    dispatch_semaphore_wait(worker->consumed, DISPATCH_TIME_FOREVER);
    if (seq < worker->count && seq % 2 == 0 && !atomic_load(&worker->cancelled))
      usleep((useconds_t)worker->interval_us);
  }
  drop(worker);
}

MOONBIT_FFI_EXPORT int64_t nb_log_start(int32_t after, int32_t count,
                                       int32_t interval_us) {
  LogWorker *worker = malloc(sizeof(*worker));
  if (!worker) return 0;
  worker->consumed = dispatch_semaphore_create(0);
  if (!worker->consumed) {
    free(worker);
    return 0;
  }
  atomic_init(&worker->refs, 2);
  atomic_init(&worker->cancelled, 0);
  atomic_init(&worker->ready_seq, 0);
  worker->first = after + 1;
  worker->count = count;
  worker->interval_us = interval_us;
  dispatch_async_f(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), worker, run);
  return (int64_t)(intptr_t)worker;
}

MOONBIT_FFI_EXPORT int32_t nb_log_ready_seq(int64_t handle) {
  LogWorker *worker = (LogWorker *)(intptr_t)handle;
  return atomic_load(&worker->ready_seq);
}

MOONBIT_FFI_EXPORT moonbit_bytes_t nb_log_take(int64_t handle) {
  LogWorker *worker = (LogWorker *)(intptr_t)handle;
  int length = worker->length;
  moonbit_bytes_t bytes = moonbit_make_bytes_raw(length);
  memcpy(bytes, worker->slot, (size_t)length);
  atomic_store(&worker->ready_seq, 0);
  dispatch_semaphore_signal(worker->consumed);
  return bytes;
}

MOONBIT_FFI_EXPORT void nb_log_cancel(int64_t handle) {
  LogWorker *worker = (LogWorker *)(intptr_t)handle;
  atomic_store(&worker->cancelled, 1);
  dispatch_semaphore_signal(worker->consumed);
  drop(worker);
}

MOONBIT_FFI_EXPORT void nb_log_smoke_wait(void) {
  usleep(1000);
}
