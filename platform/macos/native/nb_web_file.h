#pragma once
#import <WebKit/WebKit.h>

typedef void (^Choice)(BOOL);
typedef NS_ENUM(int, End) {
  NoError, Denied, Popup, Download, External, LoadFailed, Cancelled, NoContent, TimedOut
};
typedef NS_ENUM(int, Action) { Initial = 1, Link, History, Reload, Redirect };

static inline int copyString(NSString *s, uint8_t *out) {
  NSData *data = [s dataUsingEncoding:NSUTF8StringEncoding];
  if (data.length > 65536) return 0;
  if (data.length) memcpy(out, data.bytes, data.length);
  return (int)data.length;
}

// The downloads of one page. A download is no navigation: the page's own state
// hears only of the ones that do not start.
@interface NbFiles : NSObject
@property(copy) void (^wake)(void);
@property(copy) void (^blocked)(End);
// Questions, files that wait for a place and files on their way.
@property(readonly) BOOL room;
- (void)ask:(Action)kind url:(NSString *)url then:(Choice)then;
- (void)adopt:(WKDownload *)download;
- (int)next:(int32_t *)meta out:(uint8_t *)out;
- (BOOL)command:(int)op file:(int)n flag:(BOOL)flag path:(NSString *)path;
- (void)close;
@end
