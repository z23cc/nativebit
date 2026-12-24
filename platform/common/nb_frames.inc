#include "nb_frames.h"
#include <stdlib.h>
#ifdef _WIN32
typedef SRWLOCK NbFrameLock;
#define take_frames(f) AcquireSRWLockExclusive(&(f)->lock)
#define leave_frames(f) ReleaseSRWLockExclusive(&(f)->lock)
#else
#include <pthread.h>
typedef pthread_mutex_t NbFrameLock;
#define take_frames(f) pthread_mutex_lock(&(f)->lock)
#define leave_frames(f) pthread_mutex_unlock(&(f)->lock)
#endif

typedef struct {
  void *object;
  NbFrameDone done;
  void *ctx;
  int kind;
} NbLease;

typedef struct {
  NbFrameLock lock;
  int refs, w, h;
  int64_t app;
  uint64_t seq;
  NbLease pending;
#ifdef _WIN32
  ID3D11Device *gpu;
#endif
} NbFrames;

static int import_frame(NbFrames *, int, void *, void **);
static void finish_frame(NbLease, int);
static void wake_frames(NbFrames *);
// Returns 0 to retry, 1 on publication, -1 on permanent failure.
// A deferred completion takes the lease by clearing its object.
static int place_frame(NbFrames *, NbLease *, uint32_t, uint32_t);

int64_t nb_frames_new(int64_t app, int32_t w, int32_t h) {
  if (!app || w <= 0 || h <= 0 || (int64_t)w * h > INT32_MAX / 4) return 0;
  NbFrames *f = (NbFrames *)calloc(1, sizeof(NbFrames));
  if (!f) return 0;
#ifdef _WIN32
  // An old producer must never start issuing commands on a replacement device.
  f->gpu = media_device(app).Detach();
  if (!f->gpu) { free(f); return 0; }
#else
  pthread_mutex_init(&f->lock, NULL);
#endif
  f->refs = 1;
  f->app = app;
  f->w = w;
  f->h = h;
#ifdef __linux__
  if (!nb_frames_current((int64_t)(uintptr_t)f)) {
    nb_frames_release((int64_t)(uintptr_t)f);
    return 0;
  }
#endif
  return (int64_t)(uintptr_t)f;
}

void nb_frames_retain(int64_t writer) {
  NbFrames *f = (NbFrames *)(uintptr_t)writer;
  take_frames(f);
  ++f->refs;
  leave_frames(f);
}

void nb_frames_release(int64_t writer) {
  NbFrames *f = (NbFrames *)(uintptr_t)writer;
  take_frames(f);
  int last = !--f->refs;
  leave_frames(f);
  if (last) {
#ifndef _WIN32
    pthread_mutex_destroy(&f->lock);
#endif
    free(f);
  }
}

int32_t nb_frames_offer(int64_t writer, uint64_t seq, int32_t kind, void *object,
                        NbFrameDone done, void *ctx) {
  NbFrames *f = (NbFrames *)(uintptr_t)writer;
  if (!f || !done || !object) return NB_FRAME_FORMAT;
  NbLease next = { NULL, done, ctx, kind };
  take_frames(f);
  int error = !f->app ? NB_FRAME_CLOSED : seq <= f->seq ? NB_FRAME_LATE :
      import_frame(f, kind, object, &next.object);
  NbLease old = f->pending;
  if (!error) {
    f->seq = seq;
    f->pending = next;
    wake_frames(f);
  }
  leave_frames(f);
  if (!error && old.object) finish_frame(old, NB_FRAME_DROPPED);
  return error;
}

int32_t nb_frames_poll(int64_t writer) {
  NbFrames *f = (NbFrames *)(uintptr_t)writer;
  take_frames(f);
  int ready = f->pending.object != NULL;
  leave_frames(f);
  return ready;
}

// Place and close are serialized on the owning window thread.
int32_t nb_frames_place(int64_t writer, uint32_t sid, uint32_t gen) {
  NbFrames *f = (NbFrames *)(uintptr_t)writer;
  take_frames(f);
  NbLease next = f->pending;
  f->pending.object = NULL;
  leave_frames(f);
  if (!next.object) return 0;
  int wh[2];
  int ok = nb_host_surface_size_px(f->app, sid, gen, wh) && wh[0] == f->w && wh[1] == f->h ?
      place_frame(f, &next, sid, gen) : -1;
  if (!ok && next.object) {
    take_frames(f);
    if (f->app && !f->pending.object) {
      f->pending = next;
      next.object = NULL;
    }
    leave_frames(f);
  }
  if (next.object) finish_frame(next, ok > 0 ? NB_FRAME_OK : ok ? NB_FRAME_LOST : NB_FRAME_DROPPED);
  return ok > 0;
}

void nb_frames_close(int64_t writer) {
  NbFrames *f = (NbFrames *)(uintptr_t)writer;
  take_frames(f);
  f->app = 0;
#ifdef _WIN32
  f->gpu->Release();
  f->gpu = NULL;
#endif
  NbLease old = f->pending;
  f->pending.object = NULL;
  leave_frames(f);
  if (old.object) finish_frame(old, NB_FRAME_DROPPED);
  nb_frames_release(writer);
}
