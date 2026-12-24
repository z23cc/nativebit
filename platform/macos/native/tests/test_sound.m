#import "../nb_sound.m"
#include <assert.h>

// Test the actual callback and upload path, without constructing an audio graph.
int main(void) {
    @autoreleasepool {
        int64_t h = nb_sound_new();
        NBClipEngine *e = (__bridge id)(void *)h;
        const int16_t input[] = {16384, -16384, 8192, 0};
        assert(nb_sound_upload(h, 1, (const uint8_t *)input, 0, 2, 2, 48000));
        for (int i = 0; i < 16; i++) assert(nb_sound_play(h, i, 1, .5, .5));
        dispatch_sync(e->queue, ^{});
        assert(!e->graph && !e->listener && !e->ticking);
        nb_sound_cmd(h, 3, 15);
        for (int i = 0; i < 16; i++) {
            float l[5], r[5];
            render(&e->voices[i], 5, l, r);
            assert(!nb_sound_cmd(h, 2, i));
            assert(l[0] == (i == 15 ? 0.f : .25f));
            assert(l[1] == (i == 15 ? 0.f : .1875f));
            assert(r[0] == (i == 15 ? 0.f : -.25f));
            assert(l[4] == 0 && r[4] == 0);
        }
        nb_sound_cmd(h, 4, 1);
        dispatch_sync(e->queue, ^{});
        assert(!e->bank.count && !e->graph);
        nb_sound_cmd(h, 6, 0);
        dispatch_sync(e->queue, ^{});
    }
    return 0;
}
