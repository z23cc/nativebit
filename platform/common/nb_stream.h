#pragma once
#include <math.h>
#include <stdint.h>
#include <stdlib.h>
#ifdef __cplusplus
#include <atomic>
typedef std::atomic<uint64_t> StreamCursor;
typedef std::atomic<int> StreamInt;
typedef std::atomic<float> StreamGain;
#else
#include <stdatomic.h>
typedef _Atomic(uint64_t) StreamCursor;
typedef atomic_int StreamInt;
typedef _Atomic(float) StreamGain;
#endif

// The app writes frames, one audio thread pulls them. The ring outlives the
// output, so a new device goes on where the old one stopped.
typedef struct {
    StreamCursor written, read;
    StreamInt finished, paused, underruns, done;
    StreamGain gain;
    int rate, channels, frames;
    // Of the audio thread.
    float level;
    int starved, tail;
    float *pcm;
} StreamRing;

static inline StreamRing *stream_new(int rate, int channels, int frames, double gain) {
    StreamRing *r = (StreamRing *)calloc(1, sizeof(StreamRing));
    float *pcm = (float *)malloc((size_t)frames * (size_t)channels * sizeof(float));
    if (!r || !pcm) { free(r); free(pcm); return NULL; }
    r->rate = rate; r->channels = channels; r->frames = frames; r->pcm = pcm;
    r->gain = r->level = (float)gain;
    return r;
}

static inline void stream_free(StreamRing *r) {
    if (r) free(r->pcm);
    free(r);
}

static inline void stream_write(StreamRing *r, const float *data, int n) {
    uint64_t pos = r->written;
    for (int i = 0; i < n; i++)
        for (int c = 0; c < r->channels; c++)
            r->pcm[(pos + i) % r->frames * r->channels + c] = data[i * r->channels + c];
    r->written = pos + n;
}

// Pausing and new gains fade over 5 ms, once there was a frame to fade. A
// stream is done 200 ms after its last frame was pulled, when the output has
// played it too, also in a pause.
static inline void stream_pull(StreamRing *r, float *left, float *right, int stride, int n) {
    int last = r->finished, paused = r->paused;
    uint64_t pos = r->read, end = r->written;
    float want = r->gain, step = 200.f / r->rate;
    if (paused) want = 0;
    if (!pos) r->level = want;
    for (int i = 0; i < n; i++) {
        r->level += fminf(step, fmaxf(-step, want - r->level));
        float a = 0, b = 0;
        if (paused && r->level == 0 && pos < end) {
        } else if (pos < end) {
            const float *p = r->pcm + pos++ % r->frames * r->channels;
            a = p[0] * r->level;
            b = p[r->channels - 1] * r->level;
            r->starved = 0;
        } else if (last) {
            if (++r->tail >= r->rate / 5) r->done = 1;
        } else if (end && !paused && !r->starved) {
            r->starved = 1;
            r->underruns++;
        }
        left[i * stride] = a;
        if (right) right[i * stride] = b;
    }
    r->read = pos;
}

// 0 free frames, 1 underruns, 2 finish, 3 done, 4 pause.
static inline int stream_cmd(StreamRing *r, int op, int arg) {
    switch (op) {
    case 0: return r->frames - (int)(r->written - r->read);
    case 1: return r->underruns;
    case 2: r->finished = 1; break;
    case 3: return r->done;
    case 4: r->paused = arg; break;
    }
    return 0;
}
