#pragma once
#include "../../platform/common/nb_stream.h"
#include <assert.h>

// The audio thread's side, without a device.
static void test_stream_ring(void) {
    StreamRing *r = stream_new(8000, 2, 400, 1);
    float in[800], a[400], b[400];
    for (int i = 0; i < 400; i++) { in[2 * i] = i / 400.f; in[2 * i + 1] = -in[2 * i]; }
    stream_pull(r, a, b, 1, 10);
    assert(!a[0] && !b[9] && !stream_cmd(r, 1, 0)); // Nothing written yet.
    for (int turn = 0; turn < 3; turn++) {          // Round the end of the ring.
        stream_write(r, in, 300);
        assert(stream_cmd(r, 0, 0) == 100);
        stream_pull(r, a, b, 1, 300);
        for (int i = 0; i < 300; i++) assert(a[i] == in[2 * i] && b[i] == in[2 * i + 1]);
    }
    assert(stream_cmd(r, 0, 0) == 400 && !stream_cmd(r, 1, 0));
    stream_pull(r, a, b, 1, 50);
    stream_pull(r, a, b, 1, 50);
    assert(!a[0] && stream_cmd(r, 1, 0) == 1); // One gap, however long.

    float ones[800];
    for (int i = 0; i < 800; i++) ones[i] = 1;
    stream_write(r, ones, 400);
    r->gain = 0; // Muted, the clock goes on after a fade of 40 frames.
    stream_pull(r, a, NULL, 1, 100);
    assert(a[0] < 1 && a[0] > a[20] && a[20] > 0 && a[41] == 0 && stream_cmd(r, 0, 0) == 100);
    r->gain = 1;
    stream_pull(r, a, NULL, 1, 100);
    assert(a[99] == 1);
    stream_cmd(r, 4, 1); // A pause keeps what is left.
    stream_pull(r, a, NULL, 1, 100);
    int room = stream_cmd(r, 0, 0);
    stream_pull(r, a, NULL, 1, 100);
    assert(!a[0] && room == stream_cmd(r, 0, 0) && room < 250);
    stream_cmd(r, 4, 0);
    stream_cmd(r, 2, 0);
    float mix[800];
    stream_pull(r, mix, mix + 1, 2, 400 - room); // Interleaved.
    assert(mix[2 * (400 - room) - 1] == 1 && stream_cmd(r, 0, 0) == 400 && !stream_cmd(r, 3, 0));
    stream_cmd(r, 4, 1); // The end comes in a pause too.
    for (int i = 0; i < 4; i++) stream_pull(r, a, NULL, 1, 400);
    assert(stream_cmd(r, 3, 0) && stream_cmd(r, 1, 0) == 1);
    stream_free(r);

    // Muted or paused before its first frame, a stream makes no sound.
    r = stream_new(8000, 1, 800, 1);
    stream_write(r, ones, 400);
    stream_cmd(r, 4, 1);
    stream_pull(r, a, NULL, 1, 100);
    assert(!a[0] && stream_cmd(r, 0, 0) == 400);
    stream_cmd(r, 4, 0);
    r->gain = 0;
    stream_pull(r, a, NULL, 1, 100);
    assert(!a[0] && stream_cmd(r, 0, 0) == 500);
    stream_free(r);

    // A full buffer of 0.1 s lasts while Windows takes three blocks ahead.
    r = stream_new(8000, 1, 800, 1);
    for (int turn = 0; turn < 20; turn++) {
        stream_write(r, ones, stream_cmd(r, 0, 0));
        for (int i = 0; i < 3; i++) stream_pull(r, a, NULL, 1, 160);
    }
    assert(!stream_cmd(r, 1, 0));
    stream_free(r);
}
