#import "nb_internal.h"
@import GameController;
@import CoreHaptics;

static GCController *pads[4];
static CHHapticEngine *engines[4];
static int counts[4];
static float edges[4][64];
static id observers[2];
static BOOL dirty;
static int64_t owner;

static NSArray *buttons(GCExtendedGamepad *g) {
  if (@available(macOS 11.0,*)) {
    return @[g.buttonA,g.buttonB,g.buttonX,g.buttonY,g.leftShoulder,g.rightShoulder,
      g.leftTrigger,g.rightTrigger,g.buttonOptions ?: NSNull.null,g.buttonMenu,
      g.leftThumbstickButton ?: NSNull.null,g.rightThumbstickButton ?: NSNull.null,
      g.dpad.up,g.dpad.down,g.dpad.left,g.dpad.right,g.buttonHome ?: NSNull.null];
  }
  return @[];
}

static void bindPad(int s, GCController *pad) {
  [engines[s] stopWithCompletionHandler:nil];
  engines[s] = nil;
  if (pads[s]) for (id b in buttons(pads[s].extendedGamepad))
    if (b != NSNull.null) ((GCControllerButtonInput *)b).pressedChangedHandler = nil;
  pads[s] = pad;
  counts[s] = 0;
  if (!pad) return;
  NSArray *keys = buttons(pad.extendedGamepad);
  for (int i = 0; i < (int)keys.count; ++i) {
    if (keys[i] == NSNull.null) continue;
    GCControllerButtonInput *button = keys[i];
    button.pressedChangedHandler = ^(GCControllerButtonInput *b, float value, BOOL down) {
      (void)b; (void)value;
      if (counts[s] < 64) edges[s][counts[s]++] = down ? i+1 : -i-1;
    };
  }
}

int nb_pad_ready(void) { return dirty; }

void nb_pad_active(int64_t app, int on) {
  if (!on && app != owner) return;
  NSNotificationCenter *center = NSNotificationCenter.defaultCenter;
  for (int i=0; i<4; ++i) bindPad(i,nil);
  owner = on ? app : 0;
  dirty = on;
  for (int i=0; i<2; ++i) {
    if (observers[i]) [center removeObserver:observers[i]];
    observers[i] = on ? [center addObserverForName:i ? GCControllerDidDisconnectNotification :
      GCControllerDidConnectNotification object:nil queue:NSOperationQueue.mainQueue
      usingBlock:^(NSNotification *note) {
        (void)note;
        if (owner != app) return;
        dirty = YES;
        nb_apple_notify_surface_changed((__bridge NbAppContext *)(void *)(uintptr_t)app);
      }] : nil;
  }
}

int nb_pad_read(int s, float *out, unichar *name) {
  if (!owner) return 0;
  if (dirty) {
    dirty = NO;
    NSArray *all = GCController.controllers;
    for (int i=0; i<4; ++i) if (pads[i] && ![all containsObject:pads[i]]) bindPad(i,nil);
    for (GCController *p in all) {
      if (!p.extendedGamepad || p==pads[0] || p==pads[1] || p==pads[2] || p==pads[3]) continue;
      for (int i=0; i<4; ++i) if (!pads[i]) { bindPad(i,p); break; }
    }
  }
  GCController *pad = pads[s];
  if (!pad) return 0;
  GCExtendedGamepad *g = pad.extendedGamepad;
  NSArray *keys = buttons(g);
  memset(out,0,21*sizeof(float));
  unsigned mask = 0;
  for (NSUInteger i=0; i<keys.count; ++i) if (keys[i] != NSNull.null) {
    GCControllerButtonInput *button = keys[i];
    out[i] = button.value;
    if (button.isPressed) mask |= 1u<<i;
  }
  out[85] = (float)mask;
  out[17]=g.leftThumbstick.xAxis.value; out[18]=-g.leftThumbstick.yAxis.value;
  out[19]=g.rightThumbstick.xAxis.value; out[20]=-g.rightThumbstick.yAxis.value;
  memcpy(out+21, edges[s], counts[s]*sizeof(float));
  NSString *label = pad.vendorName.length ? pad.vendorName : @"Gamepad";
  int n = (int)MIN(255,label.length);
  [label getCharacters:name range:NSMakeRange(0,n)];
  int result = n | (counts[s]<<8);
  counts[s] = 0;
  return result;
}

int nb_pad_motors(int s, float low, float high) {
  if (@available(macOS 11.0,*)) {
    if (!pads[s].haptics) return 0;
    [engines[s] stopWithCompletionHandler:nil];
    if (!low && !high) { engines[s]=nil; return 1; }
    CHHapticEngine *e = [pads[s].haptics createEngineWithLocality:GCHapticsLocalityDefault];
    engines[s]=e;
    if (![e startAndReturnError:nil]) return 0;
    NSData *data = [NSJSONSerialization dataWithJSONObject:@{@"Version":@1,
      @"Pattern":@[@{@"Event":@{@"EventType":@"HapticContinuous",@"Time":@0,@"EventDuration":@0.2,
        @"EventParameters":@[@{@"ParameterID":@"HapticIntensity",@"ParameterValue":@(MAX(low,high))},
        @{@"ParameterID":@"HapticSharpness",@"ParameterValue":@(high/(low+high))}]}}]}
      options:0 error:nil];
    return [e playPatternFromData:data error:nil];
  }
  return 0;
}
