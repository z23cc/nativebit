#import "../../common/nb_panels.h"
void nb_alert(const NbPanel *c, const unichar *s) {
  int64_t q=c->queue; int t=(int)c->ticket;
  nb_services_hold(q);
  NSWindow *win = panelWindow(c->app,(uint32_t)c->window);
  if (!win || win.attachedSheet) return nb_services_done(q,t,win ? -3 : -4);
  NSArray<NSString *> *p = fields(s,(int)c->length);
  NSAlert *box = [NSAlert new];
  box.alertStyle = (NSAlertStyle[]){NSAlertStyleInformational,NSAlertStyleWarning,NSAlertStyleCritical}[p[0].intValue];
  box.messageText = p[3];
  box.informativeText = p[4];
  for (NSUInteger i=5; i<p.count; i++) [box addButtonWithTitle:p[i]].keyEquivalent = @"";
  int cancel = p[2].intValue;
  box.buttons[cancel].keyEquivalent = @"\033";
  box.window.defaultButtonCell = box.buttons[p[1].intValue].cell;
  [box beginSheetModalForWindow:win completionHandler:^(NSModalResponse r) {
    nb_services_done(q,t,r < NSAlertFirstButtonReturn ? cancel : (int)(r-NSAlertFirstButtonReturn));
  }];
}
