@import MediaPlayer;
#import <AppKit/AppKit.h>

static NSMutableDictionary *info;
static NSMutableArray *buttons, *targets, *pending;

static MPRemoteCommandHandlerStatus pushKey(NSMutableArray *queue, double value) {
    @synchronized ([MPRemoteCommand class]) {
        if (!queue || queue != pending) return MPRemoteCommandHandlerStatusNoActionableNowPlayingItem;
        if (queue.count >= 16) return MPRemoteCommandHandlerStatusCommandFailed;
        [queue addObject:@(value)];
        return MPRemoteCommandHandlerStatusSuccess;
    }
}

double nb_panel_poll(void) {
    @synchronized ([MPRemoteCommand class]) {
        if (!pending.count) return -64;
        double key = [pending.firstObject doubleValue];
        [pending removeObjectAtIndex:0];
        return key;
    }
}

int nb_panel_send(int mode, const unichar *title, int t, const unichar *artist, int a,
                  const uint8_t *png, int n, int mask, double pos, double duration, double rate) {
    if (!mode && !info) return 0;
    MPNowPlayingInfoCenter *panel = MPNowPlayingInfoCenter.defaultCenter;
    if (mode != 1) {
        NSMutableArray *queue = mode ? [NSMutableArray array] : nil;
        @synchronized ([MPRemoteCommand class]) { pending = queue; }
        for (NSUInteger i = 0; i < buttons.count; i++) {
            MPRemoteCommand *button = buttons[i];
            [button removeTarget:targets[i]];
            button.enabled = NO;
        }
        buttons = targets = nil;
        if (!mode) {
            panel.playbackState = MPNowPlayingPlaybackStateStopped;
            panel.nowPlayingInfo = info = nil;
            return 0;
        }
        MPRemoteCommandCenter *c = MPRemoteCommandCenter.sharedCommandCenter;
        if (!panel || !c) return 0;
        buttons = [NSMutableArray array];
        targets = [NSMutableArray array];
        NSArray *all = @[c.playCommand,c.pauseCommand,c.stopCommand,c.previousTrackCommand,
                         c.nextTrackCommand,c.changePlaybackPositionCommand,c.togglePlayPauseCommand];
        for (NSUInteger i = 0; i < all.count; i++) {
            MPRemoteCommand *button = all[i];
            int bit = i == 6 ? (rate ? 2 : 1) : (1 << i);
            button.enabled = (mask & bit) != 0;
            if (!button.enabled) continue;
            [buttons addObject:button];
            [targets addObject:[button addTargetWithHandler:^MPRemoteCommandHandlerStatus(MPRemoteCommandEvent *e) {
                return pushKey(queue, bit == 32 ? [(MPChangePlaybackPositionCommandEvent *)e positionTime] : -bit);
            }]];
        }
        info = [@{MPMediaItemPropertyTitle:[NSString stringWithCharacters:title length:t],
                  MPMediaItemPropertyArtist:[NSString stringWithCharacters:artist length:a]} mutableCopy];
        if (n) {
            NSImage *image = [[NSImage alloc] initWithData:[NSData dataWithBytes:png length:n]];
            if (image) info[MPMediaItemPropertyArtwork] = [[MPMediaItemArtwork alloc]
                initWithBoundsSize:image.size requestHandler:^NSImage *(CGSize size) { (void)size; return image; }];
        }
    }
    info[MPMediaItemPropertyPlaybackDuration] = @(duration);
    info[MPNowPlayingInfoPropertyElapsedPlaybackTime] = @(pos);
    info[MPNowPlayingInfoPropertyPlaybackRate] = @(rate);
    panel.nowPlayingInfo = info;
    panel.playbackState = rate ? MPNowPlayingPlaybackStatePlaying : MPNowPlayingPlaybackStatePaused;
    return mask | 64 | 128 | 256;
}
