#pragma once
#include "../nb_visual.h"
#include "backdrop_blur_pixels.h"

static int check_ink_pixels(int64_t app) {
  const uint16_t mm[] = {'M','M'};
  uint32_t meta[4] = {0};
  float size[2] = {0};
  uint32_t id = nb_host_shape_paragraph(app,mm,2,30,-1,meta,size);
  int64_t target = nb_host_offscreen_create(app,200,160);
  struct { NbFrameHeader h; NbCmdWire clip, text, pop; } frame;
  struct { NbSidecarHeader h; NbVisual layers[3]; } fx;
  uint8_t pixels[200*160*4];
  memset(&frame,0,sizeof(frame)); memset(&fx,0,sizeof(fx));
  frame.h.magic = NB_FRAME_MAGIC; frame.h.version = frame.h.flags = 1;
  frame.h.scale_factor = 1; frame.h.viewport_w_px = 200; frame.h.viewport_h_px = 160;
  frame.h.cmd_count = 3; frame.h.cmd_offset = sizeof(frame.h);
  frame.h.quad_offset = frame.h.total_bytes = sizeof(frame);
  frame.clip.tag = NB_CMD_PUSH_CLIP; frame.clip.w3 = 160; frame.clip.w4 = 120;
  frame.pop.tag = NB_CMD_POP_CLIP;
  frame.text.tag = NB_CMD_DRAW_SHAPE; frame.text.w1 = id; frame.text.w3 = 1;
  frame.text.w6 = 0xffffffffU; frame.text.w7 = 65535;
  fx.h.magic = NB_SIDECAR_MAGIC; fx.h.version = 1; fx.h.flags = 3;
  fx.h.required_caps = NB_CAP_VISUAL; fx.h.total_bytes = sizeof(fx);
  NbVisual r = {1,1,0,1,0xff0000ff,0,0,50}, b = {1,1,1,2,0xffff0000,2,0,50};
  fx.layers[0]=fx.layers[1]=r; fx.layers[2]=b;
  fx.layers[1].color=0xff00ff00; fx.layers[1].y=105;
  int ok = id && target;
  for (int i=0; i<4 && ok; ++i) {
    fx.layers[0].x = i == 2 ? NAN : i == 3 ? 75.f : 0.f;
    int status = nb_host_offscreen_submit_ext(target,(const uint8_t *)&frame,sizeof(frame),
                                              (const uint8_t *)&fx,sizeof(fx));
    if (i==2) { ok = status == NB_SUBMIT_RETRY; continue; }
    ok = status == NB_SUBMIT_ACCEPTED && nb_host_offscreen_read_rgba(target,pixels,sizeof(pixels));
    int red = 0, blue = 0, green = 0;
    for (int y=50; y<160 && ok; ++y) for (int x=0; x<200; ++x) {
      uint8_t *p = pixels+4*(y*200+x);
      if (y>=120 && p[3]) ok=0;
      if (p[0]>20) { ++red; if ((x>=70)!=(i==3)) ok=0; }
      blue+=p[2]>20; green+=p[1]>20;
    }
    if (!ok || red<25 || blue<25 || green<5) {
      fprintf(stderr,"ink frame=%d status=%d rgb=%d,%d,%d\n",i,status,red,green,blue);
      ok=0;
    }
  }
  nb_host_release_shape(app,id);
  nb_host_offscreen_destroy(target);
  return ok;
}
