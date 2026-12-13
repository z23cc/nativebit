#ifndef NATIVEBIT_IOS_ADMISSION_H
#define NATIVEBIT_IOS_ADMISSION_H

// Phase 5 §8 iOS admission recorder. Records raw per-run evidence only; the pass/fail decision is
// made offline by `scripts/check_ios_admission.py` so the gate lives in exactly one place.

#ifdef __OBJC__
#import <Foundation/Foundation.h>

#define NB_ADMISSION_RUN_SCHEMA @"nativebit.ios_admission.run.v1"

// Observer sources whose callbacks re-check the composition (marked text) state.
typedef NS_ENUM(NSInteger, NbAdmissionSource) {
  NbAdmissionSourceTick = 0,
  NbAdmissionSourceScroll,
  NbAdmissionSourceText,
  NbAdmissionSourceSelection,
  NbAdmissionSourceKeyboard,
  NbAdmissionSourceEnd,
  NbAdmissionSourceCount,
};

// Main thread only. One recorder per session; each run is one drag through deceleration end.
@interface NbAdmissionRecorder : NSObject
@property(nonatomic, readonly) NSString *sessionId;
@property(nonatomic, readonly) BOOL running;
@property(nonatomic, readonly) NSInteger runCount;
// `device`: machine, system_version, simulator, ios_app_on_mac. `build`: bundle_version, commit,
// env_c_patched_sha256. `path` receives one JSON line per finished run (nil: no file).
- (instancetype)initWithSession:(NSString *)session
                         device:(NSDictionary *)device
                          build:(NSDictionary *)build
                           path:(NSString *)path;
// `conditions`: maximum_fps, low_power, thermal. `requestedFps`: min, max, preferred.
- (void)beginRunAt:(double)t
           offsetY:(double)offsetY
            marked:(BOOL)marked
        conditions:(NSDictionary *)conditions
      requestedFps:(NSDictionary *)requestedFps;
- (void)observe:(NbAdmissionSource)source marked:(BOOL)marked;
- (void)scrolledTo:(double)offsetY marked:(BOOL)marked;
- (void)tickAt:(double)timestamp target:(double)target marked:(BOOL)marked;
// `completed` NO marks a run cut short (resign active, new drag, dismissal). Returns the record
// written and printed as `IOS_ADMISSION_RUN <json>`, or nil when no run was active.
- (NSDictionary *)endRunAt:(double)t
                    reason:(NSString *)reason
                 completed:(BOOL)completed
                    marked:(BOOL)marked
                conditions:(NSDictionary *)conditions;
@end
#endif

#ifdef __cplusplus
extern "C" {
#endif

// Writes `pass_120hz.jsonl` (three passing runs) and `fail_60hz.jsonl` into `dir` through the
// same recorder the app uses, so the build can check exporter and validator agree. Returns 0 on
// success.
int nb_ios_admission_write_synthetic(const char *dir);

#ifdef __cplusplus
}
#endif

#endif // NATIVEBIT_IOS_ADMISSION_H
