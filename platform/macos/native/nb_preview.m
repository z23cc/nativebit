@import Quartz;
#import "../../common/nb_panels.h"
#import <objc/runtime.h>

@interface NbPreview : NSResponder <QLPreviewPanelDataSource>
@property(nonatomic,copy) NSArray<NSURL *> *items;
@end
@implementation NbPreview
- (BOOL)acceptsPreviewPanelControl:(QLPreviewPanel *)panel { (void)panel; return self.items.count > 0; }
- (void)beginPreviewPanelControl:(QLPreviewPanel *)panel { panel.dataSource = self; }
- (void)endPreviewPanelControl:(QLPreviewPanel *)panel { panel.dataSource = nil; }
- (NSInteger)numberOfPreviewItemsInPreviewPanel:(QLPreviewPanel *)panel { (void)panel; return self.items.count; }
- (id<QLPreviewItem>)previewPanel:(QLPreviewPanel *)panel previewItemAtIndex:(NSInteger)i {
  (void)panel;
  return self.items[i];
}
@end

void nb_preview(const NbPanel *c, const unichar *s) {
  int64_t q=c->queue; int t=(int)c->ticket;
  nb_services_hold(q);
  NSWindow *win = panelWindow(c->app,(uint32_t)c->window);
  if (!win) return nb_services_done(q,t,-4);
  NbPreview *owner = objc_getAssociatedObject(win, (__bridge const void *)NbPreview.class);
  if (!c->length) {
    if (owner && QLPreviewPanel.sharedPreviewPanel.currentController == owner)
      [QLPreviewPanel.sharedPreviewPanel orderOut:nil];
    owner.items = nil;
    return nb_services_done(q,t,0);
  }
  NSArray<NSString *> *p = fields(s,(int)c->length);
  NSMutableArray *urls = [NSMutableArray array];
  for (NSUInteger i=1; i<p.count; i++) {
    if (!p[i].isAbsolutePath) return nb_services_done(q,t,-5);
    [urls addObject:[NSURL fileURLWithPath:p[i]]];
  }
  if (!owner) {
    owner = [NbPreview new];
    owner.nextResponder = win.nextResponder;
    win.nextResponder = owner;
    objc_setAssociatedObject(win,(__bridge const void *)NbPreview.class,owner,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
  }
  owner.items = urls;
  QLPreviewPanel *panel = QLPreviewPanel.sharedPreviewPanel;
  [panel updateController];
  if (panel.currentController != owner) return nb_services_done(q,t,-3);
  [panel reloadData];
  panel.currentPreviewItemIndex = p[0].integerValue;
  [panel makeKeyAndOrderFront:nil];
  nb_services_done(q,t,0);
}
