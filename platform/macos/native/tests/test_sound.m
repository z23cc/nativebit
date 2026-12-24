#import "../nb_sound.m"
#include <assert.h>
#include "../../../../tests/sound/capture_test.h"

// Test the actual callback and upload path, without constructing an audio graph.
int main(void) {
    @autoreleasepool {
        test_capture_ring();
        assert(![NSBundle.mainBundle objectForInfoDictionaryKey:@"NSMicrophoneUsageDescription"]);
        assert(nb_mic_permission() == 3);
        int64_t mic = nb_mic_open(0);
        assert(nb_mic_cmd(mic, 0) == Missing);
        nb_mic_cmd(mic, 3);
        int64_t h = nb_sound_new();
        NBClipEngine *e = (__bridge id)(void *)h;
        const int16_t input[] = {16384, -16384, 8192, 0};
        assert(nb_sound_upload(h, 1, (const uint8_t *)input, 0, 2, 2, 48000));
        for (int i = 0; i < 16; i++) assert(nb_sound_play(h, i, 1, .5, .5, 0, 0));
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
        assert(nb_sound_play(h, 0, 1, 1, 1, -1, 1));
        assert(nb_sound_play(h, 1, 1, 1, 1, 1, 1));
        nb_sound_play(h, 1, 0, .5, 1, 0, 0);
        dispatch_sync(e->queue, ^{});
        float l[5], r[5], a[5], b[5];
        render(&e->voices[0], 5, l, r);
        render(&e->voices[1], 5, a, b);
        assert(l[4] == .5 && b[4] == -.25 && r[4] == 0 && a[4] == 0);
        assert(nb_sound_cmd(h, 2, 0));
        nb_sound_cmd(h, 3, 0);
        render(&e->voices[0], 5, l, r);
        assert(l[0] == 0 && r[0] == 0);
        nb_sound_cmd(h, 4, 1);
        dispatch_sync(e->queue, ^{});
        assert(!e->bank.count && !e->graph);
        for (NSString *ext in @[@"mp3", @"m4a", @"flac", @"ogg", @"long.flac"]) {
            NSData *file = [NSData dataWithContentsOfFile:[@"tests/sound/clip." stringByAppendingString:ext]];
            assert(file.length > 0);
            assert(nb_sound_upload(h, 2, file.bytes, -1, (int)file.length, 0, 0));
            dispatch_sync(e->queue, ^{});
            int frames = nb_sound_cmd(h, 8, 0);
            printf("CoreAudio %s %d\n", ext.UTF8String, frames);
            if ([ext isEqual:@"long.flac"]) assert(frames == -2);
            else if ([ext isEqual:@"ogg"] && frames == -1) assert(!e->bank.count);
            else {
                assert(frames > 0 && nb_sound_cmd(h, 9, 0) == 96001);
                const PCM *p = e->bank[@2].bytes;
                if ([ext isEqual:@"flac"]) assert(p->samples[0] == .5f && p->samples[1] == -.5f);
            }
            nb_sound_cmd(h, 4, 2);
            dispatch_sync(e->queue, ^{});
            assert(!e->bank.count && !e->graph);
        }
        nb_sound_cmd(h, 6, 0);
        dispatch_sync(e->queue, ^{});
    }
    return 0;
}
