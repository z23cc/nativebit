#import "../nb_speech.m"
#import "../nb_playing.m"
#import "../nb_sound.m"
#include <assert.h>
#include "../../../../tests/sound/capture_test.h"
#include "../../../../tests/sound/samples_test.h"
#include "../../../../tests/sound/stream_test.h"

static dispatch_semaphore_t wake;
static void testSpeech(void) {
    assert(nb_speech_cmd(0,0) == 7);
    unichar row[2048];
    assert(nb_speaker(0,row) > 0);
    AVSpeechSynthesisVoice *en = [AVSpeechSynthesisVoice voiceWithLanguage:@"en-US"];
    AVSpeechUtterance *u = utterance(@"Red 🐦 blue sky.",en.identifier,1,1.25,0.5);
    assert(u.voice && u.pitchMultiplier == 1.25 && u.volume == .5);
    NBSpeech *s = [NBSpeech new];
    static atomic_int frames, finished;
    [s->engine writeUtterance:u toBufferCallback:^(AVAudioBuffer *buffer) {
        unsigned n = ((AVAudioPCMBuffer *)buffer).frameLength;
        if (n > 1) frames += n; else finished = 1;
    }];
    for (int i=0; i<400 && !finished; i++)
        [NSRunLoop.currentRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.05]];
    [NSRunLoop.currentRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.2]];
    assert(frames && finished);
    int64_t h = (int64_t)(__bridge_retained void *)s;
    int code, words = 0;
    bool blue = false;
    while ((code = nb_speech_cmd(h,0)) > 0) {
        words++;
        blue |= code == ((11<<16)|7);
    }
    printf("MAC_SPEECH_BUFFER frames=%d words=%d blue=%d\n",frames,words,blue);
    if (words) assert(blue);
    [s speechSynthesizer:s->engine willSpeakRangeOfSpeechString:NSMakeRange(7,4) utterance:u];
    assert(nb_speech_cmd(h,0) == ((11<<16)|7));
    nb_speech_cmd(h,3);
}
void nb_panel_wake(int64_t h) { assert(h == 1); dispatch_semaphore_signal(wake); }

static atomic_int held, told;
void nb_services_hold(int64_t bus) { assert(bus == 5); held++; }
void nb_services_done(int64_t bus, int32_t ticket, int32_t code) { assert(bus == 5 && !code); told = ticket; }

// Only the system's output opens here, and that without a graph.
@interface RefusingEngine : NBClipEngine
@end
@implementation RefusingEngine
- (void)startOn:(UInt32)output { picked = output; state = output ? 4 : 2; }
@end

// Reads the list and follows a choice. No device is opened.
static void testDevices(void) {
    static uint8_t text[65536];
    int n = nb_sound_devices(text, sizeof text), outputs = 0;
    NSArray<NSString *> *parts = [[[NSString alloc] initWithBytes:text length:n encoding:NSUTF8StringEncoding]
        componentsSeparatedByString:@"\0"];
    assert(parts.count % 3 == 1 && nb_sound_devices(text, 1) == MIN(n, 1));
    int64_t h = nb_sound_new();
    NBClipEngine *e = (__bridge id)(void *)h;
    dispatch_sync(e->queue, ^{ [e watch]; });
    for (NSUInteger i = 0; i + 3 < parts.count; i += 3) {
        assert(parts[i].length == 1 && parts[i + 1].length);
        if (![parts[i].lowercaseString isEqual:@"o"]) continue;
        outputs++;
        unichar uid[512];
        NSUInteger len = MIN(parts[i + 1].length, 512u);
        [parts[i + 1] getCharacters:uid range:NSMakeRange(0, len)];
        nb_sound_choose(uid, (int)len);
        UInt32 found = chosen_device();
        assert(found && [device_info(found, kAudioDevicePropertyDeviceUID) isEqual:parts[i + 1]]);
        RefusingEngine *refusing = [RefusingEngine new];
        refusing->queue = e->queue;
        dispatch_sync(e->queue, ^{ [refusing start]; });
        assert(refusing->state == 2 && !refusing->picked);
        dispatch_sync(e->queue, ^{ refusing->closed = YES; });
    }
    const unichar gone[] = {'x'};
    nb_sound_choose(gone, 1);
    assert(!chosen_device());
    // A resting engine takes the change with its next start.
    dispatch_sync(e->queue, ^{ e->state = 3; e->picked = 9; e->voices[0].ticket = 4; });
    nb_sound_choose(NULL, 0);
    dispatch_sync(e->queue, ^{});
    assert(e->state == 3 && e->voices[0].ticket == 4 && e->device == property(kAudioObjectSystemObject, route));
    nb_sound_watch(5, 7);
    assert(held == 1 && !told);
    devices_changed();
    assert(told == 7);
    told = 0;
    devices_changed();
    dispatch_sync(e->queue, ^{});
    assert(!told && !e->graph);
    nb_sound_cmd(h, 6, 0);
    dispatch_sync(e->queue, ^{});
    printf("CoreAudio outputs %d\n", outputs);
}

// Test the actual callback and upload path, without constructing an audio graph.
int main(void) {
    @autoreleasepool {
        test_samples(); test_capture_ring(); test_stream_ring();
        testSpeech();
        pending = [NSMutableArray array];
        NSMutableArray *old = pending;
        app = 1;
        enabledKeys = 1;
        wake = dispatch_semaphore_create(0);
        dispatch_async(dispatch_get_global_queue(0,0), ^{ assert(pushKey(old, -1) == MPRemoteCommandHandlerStatusSuccess); });
        assert(!dispatch_semaphore_wait(wake,dispatch_time(DISPATCH_TIME_NOW,NSEC_PER_SEC)));
        assert(nb_panel_poll() == -1);
        app = 0;
        for (int i = 0; i < 16; i++) assert(pushKey(old, i) == MPRemoteCommandHandlerStatusSuccess);
        assert(pushKey(old, 16) == MPRemoteCommandHandlerStatusCommandFailed);
        assert(nb_panel_poll() == 0 && nb_panel_poll() == 1);
        pending = nil;
        assert(pushKey(old, 1) == MPRemoteCommandHandlerStatusNoActionableNowPlayingItem);
        assert(nb_panel_poll() == -64);
        if (getenv("NB_TEST_PANEL") && getenv("GITHUB_ACTIONS")) {
            const unichar title[] = {'N', 'B'};
            assert(nb_panel_send(0,2,title,2,title,0,NULL,0,34,1,3,1) == (34|448));
            MPRemoteCommandCenter *remote = MPRemoteCommandCenter.sharedCommandCenter;
            assert(remote.pauseCommand.enabled && !remote.playCommand.enabled && !remote.nextTrackCommand.enabled);
            assert(MPNowPlayingInfoCenter.defaultCenter.playbackState == MPNowPlayingPlaybackStatePlaying);
            assert(nb_panel_send(0,1,title,2,title,0,NULL,0,1,1,3,0));
            assert(remote.playCommand.enabled && !remote.pauseCommand.enabled);
            nb_panel_send(0,0,NULL,0,NULL,0,NULL,0,0,0,0,0);
            assert(!buttons && !targets && !pending && !remote.playCommand.enabled);
            puts("MAC_PANEL_TEST_PASS");
        }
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
        testDevices();
        // Never started, so nothing is played.
        const float half[] = {.5f, .5f};
        h = nb_stream_open(44100, 1, 100, .5);
        nb_stream_write(h, half, 2);
        assert(nb_stream_cmd(h, 0, 0) == 98 && nb_sound_cmd(h, 0, 0) == 0);
        nb_stream_gain(h, 0);
        assert(stream_of(h)->gain == 0 && stream_of(h)->level == .5f);
        nb_sound_cmd(h, 6, 0);
    }
    return 0;
}
