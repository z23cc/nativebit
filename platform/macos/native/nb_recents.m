#import <AppKit/AppKit.h>
#import <objc/runtime.h>
#import "nb_internal.h"

extern void nb_launch_task(uint32_t item);
@interface NbAppDelegate : NSObject <NSApplicationDelegate>
@end
@implementation NbAppDelegate (DockMenu)
- (NSMenu *)applicationDockMenu:(NSApplication *)sender {
  (void)sender;
  return objc_getAssociatedObject(self, _cmd);
}
- (void)onMenuItem:(NSMenuItem *)item {
  nb_launch_task((uint32_t)item.tag);
  if (item.representedObject)
    [NSApp sendAction:NSSelectorFromString(item.representedObject) to:nil from:item];
}
@end

int nb_tasks(int64_t app, const uint8_t *rows, int n) {
  NbAppContext *ctx = (__bridge NbAppContext *)(void *)app;
  if (!nb_bootstrap_nsapp_if_needed(ctx)) return 0;
  NSMenu *menu = nb_service_menu(ctx, NSApp.delegate, rows, n);
  if (!menu) return 0;
  objc_setAssociatedObject(NSApp.delegate, @selector(applicationDockMenu:),
      menu.numberOfItems ? menu : nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
  return 1;
}
int nb_recent(const unichar *path, int n) {
  NSDocumentController *controller = NSDocumentController.sharedDocumentController;
  if (!n) [controller clearRecentDocuments:nil];
  else {
    NSString *file = [NSString stringWithCharacters:path length:n];
    if (!file.isAbsolutePath) return 0;
    [controller noteNewRecentDocumentURL:[NSURL fileURLWithPath:file]];
  }
  return 1;
}
