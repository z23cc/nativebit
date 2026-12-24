#pragma once
#include "../../platform/common/nb_capture.h"
#include <string.h>
#include <assert.h>
#include <stdlib.h>

static void test_capture_ring(void) {
#ifdef __cplusplus
    auto *r = new CaptureRing{};
#else
    CaptureRing *r = calloc(1, sizeof(*r));
#endif
    r->hz = 48000;
    r->state = Capturing;
    const int16_t samples[4] = {16384, -16384, 8192, 0};
    int16_t out[4];
    assert(capture_push(r, samples, 4) == Capturing);
    assert(capture_push(r, NULL, 479996) == Capturing);
    assert(capture_pull(r, out, 4) == 4 && !memcmp(samples, out, sizeof(out)));
    assert(capture_push(r, samples, 4) == Capturing);
    assert(capture_pull(r, NULL, 0) == 480000);
    assert(capture_push(r, samples, 1) == Overflowed);
    assert(capture_pull(r, NULL, 0) == 480000);
    for (int i = 0; i < 119999; ++i) assert(capture_pull(r, out, 4) == 4 && !out[0]);
    assert(capture_pull(r, out, 4) == 4 && !memcmp(samples, out, sizeof(out)));
    assert(capture_pull(r, out, 4) == 0);
    r->state = Capturing;
    r->limit = r->written + 3;
    assert(capture_push(r, samples, 4) == Ended);
    assert(capture_pull(r, out, 4) == 3 && out[2] == 8192);
#ifdef __cplusplus
    delete r;
#else
    free(r);
#endif
}
