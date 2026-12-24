#pragma once
#include "backdrop_blur_pixels.h"

static int check_curve_pixels(int64_t app) {
  NbBlurTest t;
  static NbBlurShot shot;
  memset(&t,0,sizeof(t));
  int64_t target = nb_host_offscreen_create(app,nb_bt_w,nb_bt_h);
  nb_bt_quad(&t,0,0,80,80,0xff0000ffu);
  NbQuad *q = t.quads;
  q->r_tl = q->r_tr = q->r_br = q->r_bl = 40;
  q->border_width = 3;
  q->border_rgba = 0xffff0000u;
  nb_bt_clip(&t,80,0,80,80,40);
  nb_bt_quad(&t,80,0,80,80,0xff0000ffu);
  nb_bt_cmd(&t,NB_CMD_POP_CLIP);
  t.caps |= NB_CAP_VISUAL;
  t.visual_count = 2;
  t.visual[0].op = t.visual[1].op = 2;
  t.visual[1].cmd = 1;
  int ok = target != 0;
  for (int frame=0; frame<3 && ok; ++frame) {
    t.visual[0].sigma = t.visual[1].sigma = frame == 1 ? 0.01f : 1.f;
    ok = nb_bt_draw(&t,target,&shot);
    const int channel = frame == 1 ? 0 : 255;
    const int ring = (7*nb_bt_w+7)*4, fill = (10*nb_bt_w+10)*4;
    if (!ok || shot.px[ring+2] != channel || shot.px[fill] != channel ||
        shot.px[fill+4*80] != channel || shot.px[4*(4*nb_bt_w+4)+3]) {
      fprintf(stderr,"curve frame=%d ring=%d fill=%d clip=%d\n",frame,shot.px[ring+2],shot.px[fill],shot.px[fill+4*80]);
      ok = 0;
    }
  }
  t.visual[1].sigma = NAN;
  ok &= nb_bt_submit(&t,target)==NB_SUBMIT_RETRY;
  nb_host_offscreen_destroy(target);
  return ok;
}
