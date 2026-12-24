// One worker and one UI reader. The worker lends its decoder's buffer until
// consumed. Cancellation wakes it and never joins a codec on the UI thread.
#pragma once
#include <stdint.h>
#include <stdlib.h>
#include <string.h>
#ifdef _WIN32
#define PCM_LOCK AcquireSRWLockExclusive(&r->lock)
#define PCM_UNLOCK ReleaseSRWLockExclusive(&r->lock)
#define PCM_SIGNAL WakeConditionVariable(&r->cv)
#define PCM_WAIT SleepConditionVariableSRW(&r->cv,&r->lock,INFINITE,0)
#else
#include <pthread.h>
#define PCM_LOCK pthread_mutex_lock(&r->lock)
#define PCM_UNLOCK pthread_mutex_unlock(&r->lock)
#define PCM_SIGNAL pthread_cond_signal(&r->cv)
#define PCM_WAIT pthread_cond_wait(&r->cv,&r->lock)
#endif

enum { NB_PCM_BLOCK=16384 };
typedef struct {
#ifdef _WIN32
    SRWLOCK lock;
    CONDITION_VARIABLE cv;
#else
    pthread_mutex_t lock;
    pthread_cond_t cv;
#endif
    int hz, channels, state, cancelled, refs, size;
    int64_t total, offered;
    const int16_t *block;
    uint8_t *bytes;
} NBReader;

static int pcm_decode(NBReader *r);
static int pcm_offer(NBReader *r, const int16_t *data, int frames) {
    while (frames > 0) {
        int n = frames > NB_PCM_BLOCK ? NB_PCM_BLOCK : frames;
        PCM_LOCK;
        r->offered++;
        r->state = n;
        r->block = data;
        while (!r->cancelled && r->state > 0) PCM_WAIT;
        int stop = r->cancelled;
        PCM_UNLOCK;
        if (stop) return 0;
        frames -= n;
        data += n * r->channels;
    }
    return 1;
}
static void pcm_release(NBReader *r) {
    int last = !--r->refs;
    PCM_UNLOCK;
    if (!last) return;
#ifndef _WIN32
    pthread_cond_destroy(&r->cv);
    pthread_mutex_destroy(&r->lock);
#endif
    free(r);
}
#ifdef _WIN32
static DWORD WINAPI pcm_run(void *ptr) {
#else
static void *pcm_run(void *ptr) {
#endif
    NBReader *r = (NBReader *)ptr;
    int code = pcm_decode(r);
    free(r->bytes);
    PCM_LOCK;
    r->state = code;
    pcm_release(r);
    return 0;
}

#ifdef __cplusplus
extern "C" {
#endif
int64_t nb_pcm_open(const uint8_t *bytes, int n) {
    if (!bytes || n <= 0 || n > 64*1024*1024) return 0;
    NBReader *r = (NBReader *)calloc(1,sizeof(NBReader));
    if (!r) return 0;
    r->bytes = (uint8_t *)malloc((size_t)n);
    if (!r->bytes) { free(r); return 0; }
    memcpy(r->bytes,bytes,(size_t)n);
    r->size = n;
    r->refs = 2;
#ifdef _WIN32
    HANDLE thread = CreateThread(NULL,0,pcm_run,r,0,NULL);
    if (thread) { CloseHandle(thread); return (int64_t)r; }
#else
    pthread_t thread;
    pthread_mutex_init(&r->lock,NULL);
    pthread_cond_init(&r->cv,NULL);
    if (!pthread_create(&thread,NULL,pcm_run,r)) {
        pthread_detach(thread);
        return (int64_t)r;
    }
    pthread_cond_destroy(&r->cv);
    pthread_mutex_destroy(&r->lock);
#endif
    free(r->bytes); free(r); return 0;
}
int64_t nb_pcm_info(int64_t h, int op) {
    NBReader *r = (NBReader *)h;
    PCM_LOCK;
    if (op == 4) {
        r->cancelled = 1;
        PCM_SIGNAL;
        pcm_release(r);
        return 0;
    }
    int64_t value = r->state;
    if (value > 0 && op) value = op==1 ? r->hz : op==2 ? r->channels : r->total;
    if (op==5) value=r->offered;
    PCM_UNLOCK;
    return value;
}
int nb_pcm_read(int64_t h, uint8_t *out, int len) {
    NBReader *r = (NBReader *)h;
    PCM_LOCK;
    int ok = r->state > 0 && len == r->state*r->channels*2;
    if (ok) {
        memcpy(out,r->block,(size_t)len);
        r->state = 0;
        PCM_SIGNAL;
    }
    PCM_UNLOCK;
    return ok;
}
#ifdef __cplusplus
}
#endif
