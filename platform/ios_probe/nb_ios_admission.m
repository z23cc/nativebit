// Foundation-only admission recorder (see nb_ios_admission.h). Linked into the probe library so
// the Mac Catalyst host smoke can exercise the exact serializer the device app uses.

#import "nb_ios_admission.h"
#include <stdio.h>

static NSString *const kSourceNames[NbAdmissionSourceCount] = {
    @"tick", @"scroll", @"text", @"selection", @"keyboard", @"end",
};

@implementation NbAdmissionRecorder {
  NSDictionary *_device;
  NSDictionary *_build;
  NSString *_path;
  double _start, _startOffset, _displacement;
  BOOL _markedAtStart;
  NSInteger _checks, _present;
  NSString *_firstLoss;
  NSInteger _observers[NbAdmissionSourceCount];
  NSMutableArray<NSNumber *> *_timestamps, *_targets;
  NSDictionary *_startConditions, *_requestedFps;
}

- (instancetype)initWithSession:(NSString *)session
                         device:(NSDictionary *)device
                          build:(NSDictionary *)build
                           path:(NSString *)path {
  if ((self = [super init])) {
    _sessionId = [session copy];
    _device = [device copy];
    _build = [build copy];
    _path = [path copy];
  }
  return self;
}

- (void)beginRunAt:(double)t
           offsetY:(double)offsetY
            marked:(BOOL)marked
        conditions:(NSDictionary *)conditions
      requestedFps:(NSDictionary *)requestedFps {
  _running = YES;
  _start = t;
  _startOffset = offsetY;
  _displacement = 0;
  _markedAtStart = marked;
  _checks = _present = 0;
  _firstLoss = nil;
  for (NSInteger i = 0; i < NbAdmissionSourceCount; ++i) _observers[i] = 0;
  _timestamps = [NSMutableArray array];
  _targets = [NSMutableArray array];
  _startConditions = [conditions copy];
  _requestedFps = [requestedFps copy];
}

- (void)observe:(NbAdmissionSource)source marked:(BOOL)marked {
  if (!_running) return;
  ++_observers[source];
  ++_checks;
  if (marked) {
    ++_present;
  } else if (_firstLoss == nil) {
    _firstLoss = kSourceNames[source];
  }
}

- (void)scrolledTo:(double)offsetY marked:(BOOL)marked {
  if (!_running) return;
  _displacement = MAX(_displacement, fabs(offsetY - _startOffset));
  [self observe:NbAdmissionSourceScroll marked:marked];
}

- (void)tickAt:(double)timestamp target:(double)target marked:(BOOL)marked {
  if (!_running) return;
  [_timestamps addObject:@(timestamp)];
  [_targets addObject:@(target)];
  [self observe:NbAdmissionSourceTick marked:marked];
}

- (NSDictionary *)endRunAt:(double)t
                    reason:(NSString *)reason
                 completed:(BOOL)completed
                    marked:(BOOL)marked
                conditions:(NSDictionary *)conditions {
  if (!_running) return nil;
  [self observe:NbAdmissionSourceEnd marked:marked];
  _running = NO;
  ++_runCount;
  NSMutableDictionary *observers = [NSMutableDictionary dictionary];
  for (NSInteger i = 0; i < NbAdmissionSourceCount; ++i) observers[kSourceNames[i]] = @(_observers[i]);
  NSDictionary *record = @{
    @"schema" : NB_ADMISSION_RUN_SCHEMA,
    @"session" : _sessionId,
    @"captured_at" : [[NSISO8601DateFormatter new] stringFromDate:NSDate.date],
    @"run_index" : @(_runCount),
    @"status" : completed ? @"completed" : @"aborted",
    @"end_reason" : reason,
    @"metric" : @"CADisplayLink callback cadence; not presentation rate",
    @"device" : _device,
    @"build" : _build,
    @"requested_fps" : _requestedFps,
    @"start" : @{@"t" : @(_start), @"conditions" : _startConditions},
    @"end" : @{@"t" : @(t), @"conditions" : [conditions copy]},
    @"scroll" : @{@"start_offset_y" : @(_startOffset), @"max_displacement_pt" : @(_displacement)},
    @"composition" : @{
      @"marked_at_start" : @(_markedAtStart),
      @"marked_at_end" : @(marked),
      @"checks" : @(_checks),
      @"present" : @(_present),
      @"first_loss" : _firstLoss ?: (id)NSNull.null,
    },
    @"observers" : observers,
    @"ticks" : @{@"timestamp" : _timestamps, @"target" : _targets},
  };
  NSError *error = nil;
  NSData *json = [NSJSONSerialization dataWithJSONObject:record
                                                 options:NSJSONWritingSortedKeys
                                                   error:&error];
  if (json == nil) {
    printf("IOS_ADMISSION_ERROR serialize=%s\n", error.localizedDescription.UTF8String);
    fflush(stdout);
    return record;
  }
  NSMutableData *line = [json mutableCopy];
  [line appendBytes:"\n" length:1];
  if (_path != nil) {
    NSFileManager *fm = NSFileManager.defaultManager;
    if (![fm fileExistsAtPath:_path]) [fm createFileAtPath:_path contents:nil attributes:nil];
    NSFileHandle *out = [NSFileHandle fileHandleForWritingAtPath:_path];
    if (out == nil || ![out seekToEndReturningOffset:nil error:&error] ||
        ![out writeData:line error:&error] || ![out closeAndReturnError:&error]) {
      printf("IOS_ADMISSION_ERROR write=%s path=%s\n",
             error ? error.localizedDescription.UTF8String : "open", _path.UTF8String);
    }
  }
  printf("IOS_ADMISSION_RUN %.*s", (int)line.length, (const char *)line.bytes);
  fflush(stdout);
  return record;
}

@end

static void synthetic_session(NSString *path, double hz, NSInteger runs) {
  [NSFileManager.defaultManager removeItemAtPath:path error:nil];
  NSDictionary *conditions = @{@"maximum_fps" : @((NSInteger)hz), @"low_power" : @NO,
                               @"thermal" : @"nominal"};
  NbAdmissionRecorder *rec = [[NbAdmissionRecorder alloc]
      initWithSession:NSUUID.UUID.UUIDString
               device:@{@"machine" : @"synthetic", @"system_version" : @"0",
                        @"simulator" : @NO, @"ios_app_on_mac" : @NO}
                build:@{@"bundle_version" : @"synthetic", @"commit" : @"synthetic",
                        @"env_c_patched_sha256" : @"synthetic"}
                 path:path];
  double t = 100.0;
  for (NSInteger r = 0; r < runs; ++r) {
    [rec beginRunAt:t offsetY:0 marked:YES conditions:conditions
        requestedFps:@{@"min" : @60, @"max" : @120, @"preferred" : @120}];
    for (int i = 0; i <= 90; ++i) {
      double ts = t + i / hz;
      [rec tickAt:ts target:ts + 1.0 / hz marked:YES];
      [rec scrolledTo:i * 4.0 marked:YES];
    }
    t += 91.0 / hz;
    [rec endRunAt:t reason:@"decelerated" completed:YES marked:YES conditions:conditions];
    t += 1.0;
  }
}

int nb_ios_admission_write_synthetic(const char *dir) {
  @autoreleasepool {
    NSString *base = [NSString stringWithUTF8String:dir];
    if (![NSFileManager.defaultManager createDirectoryAtPath:base withIntermediateDirectories:YES
                                                  attributes:nil error:nil]) {
      return 1;
    }
    synthetic_session([base stringByAppendingPathComponent:@"pass_120hz.jsonl"], 120.0, 3);
    synthetic_session([base stringByAppendingPathComponent:@"fail_60hz.jsonl"], 60.0, 3);
    return 0;
  }
}
