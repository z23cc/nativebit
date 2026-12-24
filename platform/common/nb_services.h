#pragma once
#include <stdint.h>
#ifdef __cplusplus
extern "C" {
#endif
int64_t nb_services_new(int64_t app);
void nb_services_close(int64_t handle);
int32_t nb_services_take(int64_t handle, int32_t *code);
void nb_services_hold(int64_t handle);
void nb_services_done(int64_t handle, int32_t ticket, int32_t code);

// Check (0), suggest (1) or learn (2). Poll returns -1 while busy, then
// byte count of UTF-16 pairs [start,end) or LF-separated suggestions.
int64_t nb_spell_start(int32_t, const uint16_t *, int32_t, const uint16_t *, int32_t);
int32_t nb_spell_poll(int64_t, void *out4096);
void nb_spell_drop(int64_t);

#ifdef NB_SERVICES_IMPLEMENTATION
#include <stdlib.h>
#ifdef _WIN32
#define NB_LOCK SRWLOCK
#define LOCK(q) AcquireSRWLockExclusive(&(q)->lock)
#define UNLOCK(q) ReleaseSRWLockExclusive(&(q)->lock)
#elif defined(__linux__)
#include <glib.h>
#define NB_LOCK GMutex
#define LOCK(q) g_mutex_lock(&(q)->lock)
#define UNLOCK(q) g_mutex_unlock(&(q)->lock)
#else
#include <os/lock.h>
#define NB_LOCK os_unfair_lock
#define LOCK(q) os_unfair_lock_lock(&(q)->lock)
#define UNLOCK(q) os_unfair_lock_unlock(&(q)->lock)
#endif

// Each UI reservation owns one completion slot and one worker reference.
// Close detaches the app under the same lock as wake. A late worker can
// only release its own generation, even if the app address is reused.
typedef struct {
  NB_LOCK lock;
  int64_t app;
  unsigned refs, head, count;
  int32_t tickets[64], codes[64];
} NbServices;

int64_t nb_services_new(int64_t app) {
  if (app && !nb_services_prepare(app)) return 0;
  NbServices *q = (NbServices *)calloc(1, sizeof(NbServices));
  if (!q) return 0;
  q->app = app ? app : -1; // No app means manual polling.
  q->refs = 1;
  return (int64_t)(uintptr_t)q;
}

void nb_services_hold(int64_t handle) {
  NbServices *q = (NbServices *)(uintptr_t)handle;
  LOCK(q);
  ++q->refs;
  UNLOCK(q);
}

void nb_services_done(int64_t handle, int32_t ticket, int32_t code) {
  NbServices *q = (NbServices *)(uintptr_t)handle;
  LOCK(q);
  if (!ticket) q->app = 0;
  if (q->app) {
    unsigned tail = (q->head + q->count++) % 64;
    q->tickets[tail] = ticket;
    q->codes[tail] = code;
    if (q->count == 1 && q->app != -1) nb_services_wake(q->app);
  }
  unsigned remaining = --q->refs;
  UNLOCK(q);
  if (!remaining) {
#ifdef __linux__
    g_mutex_clear(&q->lock);
#endif
    free(q);
  }
}

void nb_services_close(int64_t handle) {
  nb_services_done(handle, 0, 0);
}

int32_t nb_services_take(int64_t handle, int32_t *code) {
  NbServices *q = (NbServices *)(uintptr_t)handle;
  int32_t ticket = 0;
  LOCK(q);
  if (q->count) {
    ticket = q->tickets[q->head];
    *code = q->codes[q->head];
    q->head = (q->head + 1) % 64;
    --q->count;
#ifdef _WIN32
    if (!q->count && q->app != -1) nb_services_drained(q->app);
#endif
  }
  UNLOCK(q);
  return ticket;
}
#endif
#ifdef __cplusplus
}
#endif
