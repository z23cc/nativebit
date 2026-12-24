#pragma once
#include <stdint.h>
#ifdef __cplusplus
#include <atomic>
using CaptureCursor = std::atomic<uint64_t>;
using CaptureInt = std::atomic<int>;
#else
#include <stdatomic.h>
typedef _Atomic(uint64_t) CaptureCursor;
typedef atomic_int CaptureInt;
#endif

enum { Asking = 1, Capturing, Ended, Refused, Overflowed, Missing, Broken };

// One producer, one reader. Publish a batch only after writing every sample.
// Monotone counters keep the full ring distinguishable from an empty ring.
typedef struct {
    CaptureInt state, hz;
    CaptureCursor written, read;
    uint64_t limit;
    int16_t pcm[480000];
} CaptureRing;

static inline int capture_push(CaptureRing *r, const int16_t *data, int n) {
    uint64_t pos = r->written, cap = 10 * (uint64_t)r->hz;
    uint64_t end = r->read + cap;
    if (r->limit && r->limit < end) end = r->limit;
    int i = 0;
    while (i < n && pos < end) {
        r->pcm[pos % cap] = data ? data[i] : 0;
        ++i; ++pos;
    }
    r->written = pos;
    if ((r->limit && pos == r->limit) || i < n) r->state = pos == r->limit ? Ended : Overflowed;
    return r->state;
}

static inline int capture_pull(CaptureRing *r, int16_t *data, int n) {
    uint64_t pos = r->read, end = r->written, cap = 10 * (uint64_t)r->hz;
    // Only the reader advances read, so a measured prefix stays available.
    if (!n) return (int)(end - pos);
    int i = 0;
    while (pos < end && i < n) data[i++] = r->pcm[pos++ % cap];
    r->read = pos;
    return i;
}
