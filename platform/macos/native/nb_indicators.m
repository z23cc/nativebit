#import <AppKit/AppKit.h>
@interface NbDockProgress : NSView
@property(nonatomic) int percent;
@end
@implementation NbDockProgress
- (void)drawRect:(NSRect)dirty {
  (void)dirty;
  [NSApp.applicationIconImage drawInRect:self.bounds];
  NSRect bar = NSInsetRect(self.bounds, self.bounds.size.width * .08, 0);
  bar.size.height *= .09;
  bar.origin.y += bar.size.height;
  [NSColor.blackColor setFill];
  NSRectFill(bar);
  bar = NSInsetRect(bar, 2, 2);
  bar.size.width *= self.percent / 100.;
  [NSColor.systemBlueColor setFill];
  NSRectFill(bar);
}
@end

int nb_indicate(int64_t app, uint32_t window, int op, int n) {
  (void)app; (void)window;
  static NSInteger attention;
  static NbDockProgress *progress;
  static NSView *prior;
  NSDockTile *tile = NSApp.dockTile;
  if (!tile) return -1;
  if (op == 0 || op == 3) tile.badgeLabel = n ? @(n).stringValue : nil;
  if (op == 2 || op == 3) {
    if (attention) [NSApp cancelUserAttentionRequest:attention];
    attention = n ? [NSApp requestUserAttention:NSInformationalRequest] : 0;
  }
  if (op == 1 && n >= 0) {
    if (!progress) {
      prior = tile.contentView;
      progress = [[NbDockProgress alloc] initWithFrame:(NSRect){NSZeroPoint,tile.size}];
      tile.contentView = progress;
    }
    progress.percent = n;
  } else if ((op == 1 || op == 3) && progress) {
    if (tile.contentView == progress) tile.contentView = prior;
    prior = progress = nil;
  }
  [tile display];
  return 0;
}
