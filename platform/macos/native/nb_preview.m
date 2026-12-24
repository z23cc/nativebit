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

NSPrintOperation *nb_pdf_operation(NSData *data, NSPrintInfo *info) {
  PDFDocument *pdf = [[PDFDocument alloc] initWithData:data];
  return [pdf printOperationForPrintInfo:info scalingMode:kPDFPrintPageScaleToFit autoRotate:YES];
}

@interface NbPrintReply : NSObject
@end
@implementation NbPrintReply
+ (void)operation:(NSPrintOperation *)op success:(BOOL)ok context:(void *)ctx {
  (void)op;
  void (^finish)(BOOL) = (__bridge_transfer id)ctx;
  finish(ok);
}
@end

void nb_print(const NbPanel *c, const void *data) {
  int64_t q=c->queue; int t=(int)c->ticket;
  nb_services_hold(q);
  NSWindow *win = panelWindow(c->app,(uint32_t)c->window);
  if (!win || win.attachedSheet) return nb_services_done(q,t,win ? -3 : -4);
  NSPrintOperation *op = nb_pdf_operation([NSData dataWithBytes:data length:c->length],
                                          NSPrintInfo.sharedPrintInfo.copy);
  if (!op) return nb_services_done(q,t,-5);
  op.showsPrintPanel = YES;
  void (^finish)(BOOL) = ^(BOOL ok){ nb_services_done(q,t,ok ? 0 : -1); };
  [op runOperationModalForWindow:win delegate:NbPrintReply.class
                 didRunSelector:@selector(operation:success:context:)
                    contextInfo:(__bridge_retained void *)[finish copy]];
}
