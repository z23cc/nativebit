#import "../../common/nb_panels.h"
static int channel(CGFloat v) { return (int)lround(fmin(1, fmax(0, v))*255); }
void nb_sample(const NbPanel *c, const unichar *s) {
  int64_t q=c->queue; int t=(int)c->ticket;
  (void)s;
  nb_services_hold(q);
  if (!panelWindow(c->app,(uint32_t)c->window)) return nb_services_done(q,t,-4);
  [[NSColorSampler new] showSamplerWithSelectionHandler:^(NSColor *picked) {
    NSColor *color = [picked colorUsingColorSpace:NSColorSpace.sRGBColorSpace];
    int rgb = channel(color.redComponent)<<16 | channel(color.greenComponent)<<8 | channel(color.blueComponent);
    nb_services_done(q,t,color ? rgb : -1);
  }];
}
