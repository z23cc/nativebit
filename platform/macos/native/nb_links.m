#import <AppKit/AppKit.h>
#include <errno.h>
#include <sys/stat.h>
#include "../../common/nb_services.h"

static int32_t failure(NSError *error) {
  return error.code ? (int32_t)error.code : EIO;
}

static void perform(int action, NSString *value, void (^done)(int32_t)) {
  if (![value dataUsingEncoding:NSUTF8StringEncoding]) return done(INT32_MIN);
  NSURL *url;
  if (action == 0) {
    url = [NSURL URLWithString:value];
    if (!url || url.isFileURL || [value containsString:@"\""]) return done(INT32_MIN);
  } else {
    char path[PATH_MAX];
    if (![value hasPrefix:@"/"] || ![value getFileSystemRepresentation:path maxLength:sizeof(path)])
      return done(INT32_MIN);
    struct stat st;
    if (action == 1 ? stat(path, &st) : lstat(path, &st)) return done(errno);
    url = [NSURL fileURLWithPath:value];
    if (action == 4) {
      NSError *error = nil;
      BOOL ok = [NSFileManager.defaultManager trashItemAtURL:url resultingItemURL:nil error:&error];
      return done(ok ? 0 : failure(error));
    }
    if (action == 3) {
      [NSWorkspace.sharedWorkspace activateFileViewerSelectingURLs:@[url]];
      return done(0);
    }
  }
  [NSWorkspace.sharedWorkspace openURL:url configuration:NSWorkspaceOpenConfiguration.configuration
      completionHandler:^(NSRunningApplication *app, NSError *error) {
        (void)app;
        done(error ? failure(error) : 0);
      }];
}

void nb_links_send(int64_t queue, int32_t ticket, int action, const uint16_t *text, int length) {
  NSString *value = [[NSString alloc] initWithCharacters:text length:length];
  nb_services_hold(queue);
  dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
    @autoreleasepool {
      perform(action, value, ^(int32_t code) { nb_services_done(queue, ticket, code); });
    }
  });
}
