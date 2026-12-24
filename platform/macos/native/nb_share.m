#import "../../common/nb_panels.h"
void nb_share(const NbPanel *c, const unichar *s) {
  int64_t q=c->queue; int t=(int)c->ticket;
  nb_services_hold(q);
  NSView *v = panelWindow(c->app,(uint32_t)c->window).contentView;
  if (!v) return nb_services_done(q,t,-4);
  NSArray<NSString *> *p = fields(s,(int)c->length);
  NSRect r = NSMakeRect(p[0].doubleValue,p[1].doubleValue,p[2].doubleValue,p[3].doubleValue);
  if (!v.isFlipped) r.origin.y = NSHeight(v.bounds)-NSMaxY(r);
  NSMutableArray *items = [NSMutableArray array];
  for (NSUInteger i=5; i<p.count; i++) {
    id value = p[i];
    if ([p[4] isEqual:@"u"]) value = [NSURL URLWithString:p[i]];
    if ([p[4] isEqual:@"f"]) value = p[i].isAbsolutePath ? [NSURL fileURLWithPath:p[i]] : nil;
    if (!value) return nb_services_done(q,t,-5);
    [items addObject:value];
  }
  NSSharingServicePicker *picker = [[NSSharingServicePicker alloc] initWithItems:items];
  [picker showRelativeToRect:r ofView:v preferredEdge:NSRectEdgeMinY];
  nb_services_done(q,t,0);
}
