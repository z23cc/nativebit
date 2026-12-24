@import AVFAudio;

@interface NBSpeech : NSObject <AVSpeechSynthesizerDelegate> {
@public
    AVSpeechSynthesizer *engine;
    NSMutableArray<NSNumber *> *events;
}
@end

@implementation NBSpeech
- (instancetype)init {
    if ((self = [super init])) {
        engine = [AVSpeechSynthesizer new];
        engine.delegate = self;
        events = [NSMutableArray array];
    }
    return self;
}
- (void)speechSynthesizer:(AVSpeechSynthesizer *)s willSpeakRangeOfSpeechString:(NSRange)r
                utterance:(AVSpeechUtterance *)u {
    (void)s;
    if (r.location < u.speechString.length && r.length <= u.speechString.length - r.location)
        @synchronized (self) { [events addObject:@((NSMaxRange(r) << 16) | r.location)]; }
}
- (void)speechSynthesizer:(AVSpeechSynthesizer *)s didFinishSpeechUtterance:(AVSpeechUtterance *)u {
    (void)s; (void)u;
    @synchronized (self) { [events addObject:@(-1)]; }
}
- (void)speechSynthesizer:(AVSpeechSynthesizer *)s didCancelSpeechUtterance:(AVSpeechUtterance *)u {
    (void)s; (void)u;
    @synchronized (self) { [events addObject:@(-2)]; }
}
@end

int nb_speaker(int i, unichar *out) {
    NSArray *list = AVSpeechSynthesisVoice.speechVoices;
    if ((NSUInteger)i >= list.count) return 0;
    AVSpeechSynthesisVoice *v = list[i];
    NSString *s = [@[v.identifier,v.name,v.language] componentsJoinedByString:@"\t"];
    if (s.length > 2048) return 0;
    [s getCharacters:out range:NSMakeRange(0,s.length)];
    return (int)s.length;
}

static AVSpeechUtterance *utterance(NSString *text, NSString *voice, double rate, double pitch, double volume) {
    AVSpeechUtterance *u = [AVSpeechUtterance speechUtteranceWithString:text];
    if (voice.length) {
        u.voice = [AVSpeechSynthesisVoice voiceWithIdentifier:voice];
        if (!u.voice) return nil;
    }
    u.rate = AVSpeechUtteranceDefaultSpeechRate * rate;
    u.pitchMultiplier = pitch;
    u.volume = volume;
    return u;
}

int64_t nb_say(const unichar *text, int n, const unichar *voice, int m, double r, double p, double v) {
    AVSpeechUtterance *u = utterance([NSString stringWithCharacters:text length:n],
        [NSString stringWithCharacters:voice length:m],r,p,v);
    if (!u) return 0;
    NBSpeech *s = [NBSpeech new];
    [s->engine speakUtterance:u];
    return (int64_t)(__bridge_retained void *)s;
}

int nb_speech_cmd(int64_t handle, int cmd) {
    if (!handle) return AVSpeechSynthesisVoice.speechVoices.count ? 7 : 0;
    NBSpeech *s = (__bridge id)(void *)handle;
    if (cmd == 1) return [s->engine pauseSpeakingAtBoundary:AVSpeechBoundaryImmediate];
    if (cmd == 2) return [s->engine continueSpeaking];
    if (cmd == 3) {
        s->engine.delegate = nil;
        [s->engine stopSpeakingAtBoundary:AVSpeechBoundaryImmediate];
        CFRelease((CFTypeRef)(void *)handle);
        return 1;
    }
    @synchronized (s) {
        if (!s->events.count) return 0;
        int code = s->events.firstObject.intValue;
        [s->events removeObjectAtIndex:0];
        return code;
    }
}
