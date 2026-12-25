#import <AVFAudio/AVFAudio.h>
#import <CoreAudio/CoreAudio.h>
#import <AudioToolbox/AudioToolbox.h>
#import <AppKit/AppKit.h>
#include <dlfcn.h>
#include <sched.h>
#include <stdatomic.h>
#include "../../common/nb_services.h"
#include "../../common/nb_stream.h"

typedef struct {
    atomic_uint ticket;
    atomic_bool busy;
    unsigned scheduled;
    int clip, frames, channels;
    double position, step;
    const float *data;
    float gain, left, right;
    bool looping;
} Slot;

// Only the control queue can wait. The render thread never touches an object.
static void render(Slot *v, unsigned count, float *left, float *right) {
    memset(left, 0, count * sizeof(float));
    memset(right, 0, count * sizeof(float));
    if (atomic_exchange(&v->busy, true)) return;
    unsigned key = v->scheduled;
    if (key && key == v->ticket) {
        int c = v->channels;
        for (unsigned i = 0; i < count && v->position < v->frames; i++) {
            int j = (int)v->position;
            float t = v->position - j;
            const float *p = v->data + c * j, *q = j + 1 == v->frames ? (v->looping ? v->data : p) : p + c;
            left[i] = v->left * v->gain * (p[0] + t * (q[0] - p[0]));
            right[i] = v->right * v->gain * (p[c-1] + t * (q[c-1] - p[c-1]));
            v->position += v->step;
            if (v->looping) while (v->position >= v->frames) v->position -= v->frames;
        }
        if (v->position >= v->frames) atomic_compare_exchange_strong(&v->ticket, &key, 0);
    }
    v->busy = false;
}

@interface NBClipEngine : NSObject {
@public
    dispatch_queue_t queue;
    NSMutableDictionary<NSNumber *, NSData *> *bank;
    AVAudioEngine *graph;
    id change, wake, outputs;
    AudioObjectPropertyListenerBlock listener;
    AudioDeviceID device, picked; // Nothing is picked while the system's output plays.
    BOOL headphones, loaded, track, closed, ticking;
    int idle;
    atomic_int state, frames, format;
    atomic_bool unplug, uploading;
    unsigned serial;
    Slot voices[16];
    StreamRing *ring; // Plays in place of the voices.
}
@end

static AudioObjectPropertyAddress route = {kAudioHardwarePropertyDefaultOutputDevice, kAudioObjectPropertyScopeGlobal, 0};
static AudioObjectPropertyAddress source = {kAudioDevicePropertyDataSource, kAudioDevicePropertyScopeOutput, 0};

static UInt32 property(UInt32 object, AudioObjectPropertyAddress addr) {
    typeof(&AudioObjectGetPropertyData) read = dlsym(RTLD_DEFAULT, "AudioObjectGetPropertyData");
    UInt32 value = 0, n = sizeof(value);
    if (read) read(object, &addr, 0, NULL, &n, &value);
    return value;
}

static id device_info(UInt32 device, UInt32 key) {
    typeof(&AudioObjectGetPropertyData) read = dlsym(RTLD_DEFAULT, "AudioObjectGetPropertyData");
    AudioObjectPropertyAddress addr = {key, kAudioObjectPropertyScopeGlobal, 0};
    CFTypeRef value = NULL;
    UInt32 n = sizeof(value);
    if (read) read(device, &addr, 0, NULL, &n, &value);
    return CFBridgingRelease(value);
}

static AudioObjectPropertyAddress devices = {kAudioHardwarePropertyDevices, kAudioObjectPropertyScopeGlobal, 0};
static AudioObjectPropertyAddress microphone = {kAudioHardwarePropertyDefaultInputDevice, kAudioObjectPropertyScopeGlobal, 0};
static NSString *chosen;
static NSString *const NBOutputs = @"nativebit.outputs";

static void each_device(void (^visit)(UInt32 device, NSString *uid)) {
    typeof(&AudioObjectGetPropertyData) read = dlsym(RTLD_DEFAULT, "AudioObjectGetPropertyData");
    UInt32 ids[256], n = sizeof(ids);
    if (!read || read(kAudioObjectSystemObject, &devices, 0, NULL, &n, ids)) return;
    for (UInt32 i = 0; i < n / sizeof(*ids); i++) {
        NSString *uid = device_info(ids[i], kAudioDevicePropertyDeviceUID);
        if (uid.length) visit(ids[i], uid);
    }
}

static UInt32 chosen_device(void) {
    NSString *want;
    @synchronized(NBOutputs) { want = chosen; }
    __block UInt32 found = 0;
    if (want) each_device(^(UInt32 device, NSString *uid) { if ([uid isEqual:want]) found = device; });
    return found;
}

@implementation NBClipEngine
- (void)listen:(BOOL)add device:(UInt32)d key:(AudioObjectPropertyAddress)addr {
    typeof(&AudioObjectAddPropertyListenerBlock) fn = dlsym(RTLD_DEFAULT,
        add ? "AudioObjectAddPropertyListenerBlock" : "AudioObjectRemovePropertyListenerBlock");
    if (d && fn) fn(d, &addr, queue, listener);
}

- (void)routeChanged {
    if (closed) return;
    [self listen:NO device:device key:source];
    device = property(kAudioObjectSystemObject, route);
    [self listen:YES device:device key:source];
    UInt32 transport = property(device, (AudioObjectPropertyAddress){kAudioDevicePropertyTransportType, kAudioObjectPropertyScopeGlobal, 0});
    BOOL personal = property(device, source) == 'hdpn' || transport == kAudioDeviceTransportTypeBluetooth ||
                    transport == kAudioDeviceTransportTypeBluetoothLE;
    if (track && headphones && !personal) unplug = true;
    headphones = personal;
}

- (void)reset {
    if (closed) return;
    [self routeChanged];
    if (!state) return;
    // A clip that is about to end the rest keeps its voice.
    if (state != 3) for (int i = 0; i < 16; i++) voices[i].ticket = 0;
    [self drop];
    if (state != 3) [self start];
}

- (void)drop {
    if (change) [NSNotificationCenter.defaultCenter removeObserver:change];
    change = nil;
    [graph stop];
    graph = nil;
    picked = 0;
}

- (void)outputsChanged {
    if (!closed && chosen_device() != picked) [self reset];
}

- (void)watch {
    if (listener || closed) return;
    dlopen("/System/Library/Frameworks/CoreAudio.framework/CoreAudio", RTLD_LAZY | RTLD_GLOBAL);
    __weak NBClipEngine *weak = self;
    // The app's track stays on the system's output, so its plugs count in any case.
    listener = ^(UInt32 n, const AudioObjectPropertyAddress *a) {
        (void)n; (void)a;
        NBClipEngine *e = weak;
        if (e && e->picked) [e routeChanged]; else [e reset];
    };
    [self listen:YES device:kAudioObjectSystemObject key:route];
    [self routeChanged];
    dispatch_queue_t q = queue;
    outputs = [NSNotificationCenter.defaultCenter addObserverForName:NBOutputs object:nil queue:nil
        usingBlock:^(NSNotification *note) { (void)note; dispatch_async(q, ^{ [weak outputsChanged]; }); }];
    wake = [NSWorkspace.sharedWorkspace.notificationCenter addObserverForName:NSWorkspaceDidWakeNotification
        object:nil queue:nil usingBlock:^(NSNotification *note) { (void)note; dispatch_async(q, ^{ [weak reset]; }); }];
}

- (void)tick {
    if (ticking || !loaded || state != 2 || closed) return;
    ticking = YES;
    __weak NBClipEngine *weak = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC), queue, ^{
        NBClipEngine *e = weak;
        if (!e || e->closed) return;
        e->ticking = NO;
        BOOL playing = e->track;
        for (int i = 0; i < 16; i++) playing |= e->voices[i].ticket != 0;
        if (playing) e->idle = 0;
        if (++e->idle > 30 && e->state == 2) {
            e->state = 3;
            [e->graph stop];
        } else [e tick];
    });
}

- (void)start {
    if (closed) return;
    [self watch];
    idle = 0;
    [self startOn:chosen_device()];
    if (state == 4 && picked) {
        [self drop];
        [self startOn:0];
    }
    [self tick];
}

- (void)startOn:(UInt32)output {
    @try {
        if (!graph) {
            dlopen("/System/Library/Frameworks/AVFoundation.framework/AVFoundation", RTLD_LAZY);
            graph = [NSClassFromString(@"AVAudioEngine") new];
            picked = output && [graph.outputNode.AUAudioUnit setDeviceID:output error:NULL] ? output : 0;
            StreamRing *r = ring;
            AVAudioFormat *fmt = [[NSClassFromString(@"AVAudioFormat") alloc]
                initStandardFormatWithSampleRate:r ? r->rate : 48000 channels:r ? r->channels : 2];
            for (int i = 0; i < (r ? 1 : 16); i++) {
                Slot *v = voices + i;
                AVAudioSourceNode *src = [[NSClassFromString(@"AVAudioSourceNode") alloc] initWithFormat:fmt
                    renderBlock:^OSStatus(BOOL *silent, const AudioTimeStamp *ts, AVAudioFrameCount n, AudioBufferList *buf) {
                        (void)ts; (void)silent;
                        if (r) stream_pull(r, buf->mBuffers[0].mData, r->channels > 1 ? buf->mBuffers[1].mData : NULL, 1, n);
                        else render(v, n, buf->mBuffers[0].mData, buf->mBuffers[1].mData);
                        return 0;
                    }];
                [graph attachNode:src];
#if __MAC_OS_X_VERSION_MAX_ALLOWED >= 270000
                if (@available(macOS 27, *)) {
                    if (![graph connect:src to:graph.mainMixerNode format:fmt error:NULL]) { state = 4; graph = nil; return; }
                } else
#endif
#if __MAC_OS_X_VERSION_MIN_REQUIRED < 270000
                [graph connect:src to:graph.mainMixerNode format:fmt];
#else
                return;
#endif
            }
            __weak NBClipEngine *weak = self;
            dispatch_queue_t q = queue;
            change = [NSNotificationCenter.defaultCenter addObserverForName:@"AVAudioEngineConfigurationChangeNotification"
                object:graph queue:nil usingBlock:^(NSNotification *note) {
                    dispatch_async(q, ^{ NBClipEngine *e = weak; if (e && e->graph == note.object) [e reset]; });
                }];
        }
        state = graph.running || [graph startAndReturnError:NULL] ? 2 : 4;
    } @catch (NSException *exception) { state = 4; }
}

- (void)dealloc { stream_free(ring); }
@end

int64_t nb_sound_new(void) {
    NBClipEngine *e = [NBClipEngine new];
    e->bank = [NSMutableDictionary new];
    e->queue = dispatch_queue_create("nativebit.clips", DISPATCH_QUEUE_SERIAL);
    return (int64_t)CFBridgingRetain(e);
}

static NSMutableArray<dispatch_block_t> *waiting; // For the next change of the devices.

static void devices_changed(void) {
    NSArray<dispatch_block_t> *all;
    @synchronized(NBOutputs) { all = waiting; waiting = nil; }
    [NSNotificationCenter.defaultCenter postNotificationName:NBOutputs object:nil];
    for (dispatch_block_t done in all) done();
}

static BOOL has_streams(UInt32 device, BOOL input) {
    typeof(&AudioObjectGetPropertyDataSize) size = dlsym(RTLD_DEFAULT, "AudioObjectGetPropertyDataSize");
    AudioObjectPropertyAddress addr = {kAudioDevicePropertyStreams,
        input ? kAudioDevicePropertyScopeInput : kAudioDevicePropertyScopeOutput, 0};
    UInt32 n = 0;
    return size && !size(device, &addr, 0, NULL, &n) && n;
}

int nb_sound_devices(uint8_t *out, int cap) {
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        dlopen("/System/Library/Frameworks/CoreAudio.framework/CoreAudio", RTLD_LAZY | RTLD_GLOBAL);
        typeof(&AudioObjectAddPropertyListenerBlock) add = dlsym(RTLD_DEFAULT, "AudioObjectAddPropertyListenerBlock");
        dispatch_queue_t queue = dispatch_queue_create("nativebit.outputs", DISPATCH_QUEUE_SERIAL);
        AudioObjectPropertyListenerBlock call = ^(UInt32 n, const AudioObjectPropertyAddress *a) {
            (void)n; (void)a;
            devices_changed();
        };
        if (add) for (int i = 0; i < 3; i++)
            add(kAudioObjectSystemObject, (AudioObjectPropertyAddress *[]){&devices, &route, &microphone}[i], queue, call);
    });
    NSMutableData *text = [NSMutableData data];
    UInt32 speaker = property(kAudioObjectSystemObject, route), mic = property(kAudioObjectSystemObject, microphone);
    each_device(^(UInt32 device, NSString *uid) {
        // An audio engine builds devices of its own that only this process sees.
        if (property(device, (AudioObjectPropertyAddress){kAudioDevicePropertyTransportType, kAudioObjectPropertyScopeGlobal, 0}) ==
                kAudioDeviceTransportTypeAggregate &&
            [[device_info(device, kAudioAggregateDevicePropertyComposition) objectForKey:@kAudioAggregateDeviceIsPrivateKey] boolValue]) return;
        NSString *name = device_info(device, kAudioObjectPropertyName) ?: @"";
        for (int input = 0; input < 2; input++) {
            if (!has_streams(device, input)) continue;
            NSString *kind = input ? device == mic ? @"I" : @"i" : device == speaker ? @"O" : @"o";
            for (NSString *part in @[kind, uid, name]) {
                [text appendData:[part dataUsingEncoding:NSUTF8StringEncoding]];
                [text appendBytes:"" length:1];
            }
        }
    });
    int n = MIN((int)text.length, cap);
    memcpy(out, text.bytes, n);
    return n;
}

void nb_sound_watch(int64_t bus, int32_t ticket) {
    nb_services_hold(bus);
    @synchronized(NBOutputs) {
        if (!waiting) waiting = [NSMutableArray array];
        [waiting addObject:^{ nb_services_done(bus, ticket, 0); }];
    }
}

void nb_sound_choose(const uint16_t *uid, int n) {
    @synchronized(NBOutputs) { chosen = n ? [NSString stringWithCharacters:uid length:n] : nil; }
    [NSNotificationCenter.defaultCenter postNotificationName:NBOutputs object:nil];
}

static StreamRing *stream_of(int64_t h) { return ((__bridge NBClipEngine *)(void *)h)->ring; }

int64_t nb_stream_open(int rate, int channels, int frames, double gain) {
    StreamRing *r = stream_new(rate, channels, frames, gain);
    if (!r) return 0;
    int64_t h = nb_sound_new();
    NBClipEngine *e = (__bridge id)(void *)h;
    e->ring = r;
    e->loaded = YES;
    return h;
}

int nb_stream_cmd(int64_t h, int op, int arg) { return stream_cmd(stream_of(h), op, arg); }
void nb_stream_gain(int64_t h, double gain) { stream_of(h)->gain = gain; }
void nb_stream_write(int64_t h, const float *samples, int frames) { stream_write(stream_of(h), samples, frames); }

typedef struct { int frames, channels, hz; float samples[]; } PCM;

static SInt64 clip_size(void *ref) { return ((__bridge NSData *)ref).length; }

static OSStatus clip_read(void *ref, SInt64 at, UInt32 count, void *out, UInt32 *read) {
    NSData *data = (__bridge id)ref;
    *read = at < 0 || (NSUInteger)at >= data.length ? 0 : MIN(data.length - at, count);
    if (*read) memcpy(out, (const uint8_t *)data.bytes + at, *read);
    return noErr;
}

#include "../../common/nb_samples.h"
static int decode_clip(NBClipEngine *e, int key, NSData *input, NBReader *r) {
    static void *lib;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ lib = dlopen("/System/Library/Frameworks/AudioToolbox.framework/AudioToolbox", RTLD_LAZY); });
    if (!lib) return -1;
#define SOUND_FN(name) typeof(&name) fn##name = dlsym(lib, #name); if (!fn##name) return -1
    SOUND_FN(AudioFileOpenWithCallbacks);
    SOUND_FN(AudioFileClose);
    SOUND_FN(ExtAudioFileWrapAudioFileID);
    SOUND_FN(ExtAudioFileDispose);
    SOUND_FN(ExtAudioFileGetProperty);
    SOUND_FN(ExtAudioFileSetProperty);
    SOUND_FN(ExtAudioFileRead);
#undef SOUND_FN
    AudioFileID f = NULL;
    ExtAudioFileRef ext = NULL;
    if (fnAudioFileOpenWithCallbacks((__bridge void *)input, clip_read, NULL, clip_size, NULL, 0, &f)) return -1;
    int result = -1;
    do {
        if (fnExtAudioFileWrapAudioFileID(f, false, &ext)) break;
        AudioStreamBasicDescription src = {};
        UInt32 size = sizeof(src);
        if (fnExtAudioFileGetProperty(ext, kExtAudioFileProperty_FileDataFormat, &size, &src)) break;
        UInt32 c = src.mChannelsPerFrame;
        if (r) {
            if (!c || c > 8 || !(src.mSampleRate >= 1 && src.mSampleRate <= INT32_MAX)) break;
            AudioStreamBasicDescription dest = {src.mSampleRate,kAudioFormatLinearPCM,
                kAudioFormatFlagIsSignedInteger | kAudioFormatFlagIsPacked,2*c,1,2*c,c,16,0};
            if (fnExtAudioFileSetProperty(ext,kExtAudioFileProperty_ClientDataFormat,sizeof(dest),&dest)) break;
            r->channels = c; r->hz = (int)src.mSampleRate;
            size = sizeof(r->total);
            fnExtAudioFileGetProperty(ext,kExtAudioFileProperty_FileLengthFrames,&size,&r->total);
            int16_t *buf = malloc(NB_PCM_BLOCK*c*2);
            if (!buf) break;
            result = -3;
            for (;;) {
                UInt32 n = NB_PCM_BLOCK;
                AudioBufferList list = {1, {{c,n*c*2,buf}}};
                if (fnExtAudioFileRead(ext,&n,&list)) { result = -3; break; }
                if (!n || !pcm_offer(r,buf,n)) break;
                result = -4;
            }
            free(buf);
            break;
        }
        if (!c || c > 2 || !(src.mSampleRate >= 8000 && src.mSampleRate <= 48000)) break;
        AudioStreamBasicDescription dst = {src.mSampleRate, kAudioFormatLinearPCM, kAudioFormatFlagIsFloat |
            kAudioFormatFlagIsPacked, 4*c, 1, 4*c, c, 32, 0};
        if (fnExtAudioFileSetProperty(ext, kExtAudioFileProperty_ClientDataFormat, sizeof(dst), &dst)) break;
        UInt32 cap = 5 * (int)src.mSampleRate + 1, used = 0;
        NSMutableData *data = [NSMutableData dataWithLength:sizeof(PCM) + cap*c*4];
        PCM *p = data.mutableBytes;
        result = -3;
        while (used < cap) {
            UInt32 n = cap - used;
            AudioBufferList list = {1, {{c, n*c*4, p->samples + used*c}}};
            if (fnExtAudioFileRead(ext, &n, &list)) break;
            if (!n) {
                if (used) {
                    result = p->frames = used; p->channels = c; p->hz = src.mSampleRate;
                    e->format = 2*p->hz + c-1;
                    data.length = sizeof(PCM) + used*c*4;
                    e->bank[@(key)] = data;
                }
                break;
            }
            used += n;
        }
        if (used >= cap) result = -2;
    } while (0);
    if (ext) fnExtAudioFileDispose(ext);
    fnAudioFileClose(f);
    return result;
}

int nb_sound_upload(int64_t h, int key, const uint8_t *bytes, int start, int n, int c, int hz) {
    NBClipEngine *e = (__bridge id)(void *)h;
    if (atomic_exchange(&e->uploading, true)) return 0;
    if (start < 0) {
        NSData *data = [NSData dataWithBytes:bytes length:n];
        dispatch_async(e->queue, ^{
            e->frames = decode_clip(e, key, data, NULL);
            if (e->frames > 0) e->loaded = YES;
            e->uploading = false;
        });
        return 1;
    }
    NSData *input = [NSData dataWithBytes:bytes + start length:2 * n * c];
    dispatch_async(e->queue, ^{
        NSMutableData *data = [NSMutableData dataWithLength:sizeof(PCM) + n * c * sizeof(float)];
        PCM *p = data.mutableBytes;
        p->frames = n; p->channels = c; p->hz = hz;
        for (int i = 0; i < n*c; i++) p->samples[i] = ((const int16_t *)input.bytes)[i] / 32768.f;
        e->bank[@(key)] = data;
        e->loaded = YES;
        e->uploading = false;
        [e tick];
    });
    return 1;
}

int nb_sound_play(int64_t h, int slot, int key, double gain, double rate, double pan, int looping) {
    NBClipEngine *e = (__bridge id)(void *)h;
    Slot *v = e->voices + slot;
    if (!key) {
        unsigned current = v->ticket;
        dispatch_async(e->queue, ^{
            while (atomic_exchange(&v->busy, true)) sched_yield();
            if (v->ticket == current) v->gain = gain;
            v->busy = false;
        });
        return 1;
    }
    unsigned ticket = ++e->serial ?: ++e->serial;
    v->ticket = ticket;
    dispatch_async(e->queue, ^{
        if (v->ticket != ticket) return;
        const PCM *p = e->bank[@(key)].bytes;
        if (!p) { unsigned t = ticket; atomic_compare_exchange_strong(&v->ticket, &t, 0); return; }
        while (atomic_exchange(&v->busy, true)) sched_yield();
        v->clip = key; v->frames = p->frames; v->channels = p->channels;
        v->position = 0; v->step = rate * p->hz / 48000; v->data = p->samples;
        v->looping = looping; v->left = 1 - fmax(0, pan); v->right = 1 + fmin(0, pan);
        v->scheduled = ticket; v->gain = gain;
        v->busy = false;
        e->idle = 0;
        if (e->state == 3) [e start];
        if (e->state == 4) { unsigned t = ticket; atomic_compare_exchange_strong(&v->ticket, &t, 0); }
    });
    return 1;
}

int nb_sound_cmd(int64_t h, int op, int arg) {
    NBClipEngine *e = (__bridge id)(void *)h;
    switch (op) {
    case 0: return e->uploading ? 1 : e->state;
    case 1: {
        if (e->state != 2) e->state = 1;
        dispatch_async(e->queue, ^{ [e start]; });
        break; }
    case 2: return e->voices[arg].ticket != 0;
    case 3: e->voices[arg].ticket = 0; break;
    case 4: { dispatch_async(e->queue, ^{
        for (int i = 0; i < 16; i++) {
            Slot *v = e->voices + i;
            if (v->clip != arg) continue;
            while (atomic_exchange(&v->busy, true)) sched_yield();
            v->scheduled = 0;
            v->busy = false;
        }
        [e->bank removeObjectForKey:@(arg)];
    }); break; }
    case 5: { dispatch_async(e->queue, ^{ if (arg) [e watch]; e->track = arg; e->idle = 0; }); break; }
    case 6: {
        dispatch_async(e->queue, ^{
            e->closed = YES;
            if (e->listener) {
                [e listen:NO device:e->device key:source];
                [e listen:NO device:kAudioObjectSystemObject key:route];
                [NSWorkspace.sharedWorkspace.notificationCenter removeObserver:e->wake];
                [NSNotificationCenter.defaultCenter removeObserver:e->outputs];
            }
            if (e->change) [NSNotificationCenter.defaultCenter removeObserver:e->change];
            [e->graph stop];
        });
        CFBridgingRelease((void *)h);
        break; }
    case 7: return atomic_exchange(&e->unplug, false);
    case 8: return e->frames;
    case 9: return e->format;
    }
    return 0;
}

#import "../../common/nb_capture.h"
#import <AVFoundation/AVCaptureDevice.h>

@interface NBRecording : NSObject {
@public
    CaptureRing ring;
    AVAudioEngine *graph;
    id change;
}
@end
@implementation NBRecording
@end

// The bundle must opt in before AVFoundation sees a permission query.
static Class capture_device(void) {
    id reason = [NSBundle.mainBundle objectForInfoDictionaryKey:@"NSMicrophoneUsageDescription"];
    if (![reason isKindOfClass:NSString.class] || ![reason length]) return Nil;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ dlopen("/System/Library/Frameworks/AVFoundation.framework/AVFoundation", RTLD_LAZY); });
    return NSClassFromString(@"AVCaptureDevice");
}

int nb_mic_permission(void) {
    Class device = capture_device();
    if (!device) return 3;
    AVAuthorizationStatus state = [device authorizationStatusForMediaType:@"soun"];
    return state == AVAuthorizationStatusAuthorized ? 1 : state == AVAuthorizationStatusNotDetermined ? 0 : 2;
}

static void finish_input(NBRecording *r) {
    if (r->change) [NSNotificationCenter.defaultCenter removeObserver:r->change];
    r->change = nil;
    [r->graph stop];
    r->graph = nil;
}

static void open_input(NBRecording *r) {
    if (r->ring.state != Asking) return;
    @try {
        r->graph = [NSClassFromString(@"AVAudioEngine") new];
        AVAudioInputNode *input = r->graph.inputNode;
        AVAudioFormat *format = [input outputFormatForBus:0];
        if (!(format.sampleRate >= 8000 && format.sampleRate <= 48000) ||
            !format.channelCount || format.commonFormat != AVAudioPCMFormatFloat32 || format.isInterleaved) {
            r->ring.state = Missing;
            finish_input(r);
            return;
        }
        r->ring.hz = format.sampleRate;
        __weak NBRecording *weak = r;
        AVAudioNodeTapBlock tap = ^(AVAudioPCMBuffer *buffer, AVAudioTime *time) {
            (void)time;
            NBRecording *rec = weak;
            if (!rec || rec->ring.state != Capturing) return;
            const float *samples = buffer.floatChannelData[0];
            int16_t block[1024];
            for (unsigned i = 0; i < buffer.frameLength;) {
                unsigned n = MIN(1024u, buffer.frameLength - i);
                for (unsigned j = 0; j < n; j++)
                    block[j] = fminf(32767, fmaxf(-32768, samples[i++] * 32768));
                if (capture_push(&rec->ring, block, n) != Capturing) {
                    dispatch_async(dispatch_get_main_queue(), ^{ finish_input(rec); });
                    break;
                }
            }
        };
#if __MAC_OS_X_VERSION_MAX_ALLOWED >= 270000
        if (@available(macOS 27, *)) {
            if (![input installTapOnBus:0 bufferSize:1024 format:format error:NULL block:tap]) {
                r->ring.state = Broken;
                finish_input(r);
                return;
            }
        } else
#endif
#if __MAC_OS_X_VERSION_MIN_REQUIRED < 270000
        [input installTapOnBus:0 bufferSize:1024 format:format block:tap];
#else
        return;
#endif
        r->change = [NSNotificationCenter.defaultCenter addObserverForName:@"AVAudioEngineConfigurationChangeNotification"
            object:r->graph queue:NSOperationQueue.mainQueue usingBlock:^(NSNotification *note) {
                NBRecording *rec = weak;
                if (!rec || note.object != rec->graph || rec->ring.state != Capturing) return;
                finish_input(rec);
                rec->ring.state = Broken;
            }];
        r->ring.state = Capturing;
        if ([r->graph startAndReturnError:NULL]) return;
    } @catch (NSException *error) { (void)error; }
    r->ring.state = Broken;
    finish_input(r);
}

int64_t nb_mic_open(int limit) {
    NBRecording *r = [NBRecording new];
    r->ring.limit = limit;
    r->ring.state = Asking;
    switch (nb_mic_permission()) {
    case 0: {
        [capture_device() requestAccessForMediaType:@"soun" completionHandler:^(BOOL ok) {
            dispatch_async(dispatch_get_main_queue(), ^{
                if (r->ring.state != Asking) return;
                if (ok) open_input(r); else r->ring.state = Refused;
            });
        }];
        break; }
    case 1: open_input(r); break;
    case 2: r->ring.state = Refused; break;
    default: r->ring.state = Missing;
    }
    return (int64_t)CFBridgingRetain(r);
}

int nb_mic_cmd(int64_t handle, int op) {
    NBRecording *r = (__bridge id)(void *)handle;
    if (!op) return r->ring.state;
    if (op == 1) return r->ring.hz;
    finish_input(r);
    if (r->ring.state <= Capturing) r->ring.state = Ended;
    if (op == 3) CFBridgingRelease((void *)handle);
    return 0;
}

int nb_mic_pull(int64_t handle, int16_t *data, int n) {
    NBRecording *r = (__bridge id)(void *)handle;
    return capture_pull(&r->ring, data, n);
}

static int pcm_decode(NBReader *r) {
    @autoreleasepool {
        NSData *input = [NSData dataWithBytesNoCopy:r->bytes length:r->size freeWhenDone:NO];
        return decode_clip(nil,0,input,r);
    }
}
