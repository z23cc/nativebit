#pragma once
#include "backdrop_blur_pixels.h"
#include "../nb_filters.h"

#ifdef __cplusplus
extern "C"
#endif
uint64_t nb_test_group_allocations(int64_t handle);

static int check_filter_pixels(int64_t target, NbBlurShot *shot) {
  // W3C compositing, b=(64,128,192), s=(192,96,64). The nested layer
  // must sample its parent here, not the original window.
  static const int expected[][3]={{192,96,64},{48,48,48},{208,176,208},{96,97,161},{64,96,64},{192,128,192},{255,205,255},{1,0,4},{161,96,96},{96,112,168},{128,32,128},{160,128,160},{187,91,59},{64,128,192},{187,91,59},{69,133,197}};
  const float box[]={20,20,100,100,0,0,0,0,1};
  NbBlurTest t;
  memset(&t,0,sizeof(t));
  for (int level=0;level<2;++level) {
    memcpy(nb_bt_entry(&t,NB_EXT_GROUP,NB_CAP_GROUP|NB_CAP_VISUAL)->p,box,sizeof(box));
    nb_bt_clip(&t,20,20,100,100,0);
    if (!level) nb_bt_quad(&t,20,20,100,100,0xffc08040U);
  }
  nb_bt_quad(&t,20,20,100,100,0xff4060c0U);
  nb_bt_cmd(&t,NB_CMD_POP_CLIP);
  nb_bt_cmd(&t,NB_CMD_POP_CLIP);
  t.visual_count=1; t.visual[0].cmd=2; t.visual[0].op=3;
  for (uint32_t k=0;k<16;++k) {
    t.visual[0].end=k;
    if (!nb_bt_draw(&t,target,shot)) {fprintf(stderr,"blend %u refused\n",k);return 0;}
    uint8_t *pixel=shot->px+4*(50*nb_bt_w+50);
    for (int j=0;j<3;++j) if (abs(pixel[j]-expected[k][j])>2) {
      fprintf(stderr,"blend %u channel %d got %d want %d\n",k,j,pixel[j],expected[k][j]); return 0;
    }
  }
  t.visual[0].end=1;
  t.entries[1].p[8]=nb_bt_bits(0.5f);
  if (!nb_bt_draw(&t,target,shot)) return 0;
  uint8_t *mix=shot->px+4*(50*nb_bt_w+50);
  if (abs(mix[0]-56)>2 || abs(mix[1]-88)>2 || abs(mix[2]-120)>2) {
    fprintf(stderr,"half multiply %d %d %d\n",mix[0],mix[1],mix[2]);return 0;
  }
  // A blur after an inversion must keep the interior color. The shadow
  // lands clear of the group and its neighbor sample is transparent.
  memset(&t,0,sizeof(t));
  memcpy(nb_bt_entry(&t,NB_EXT_GROUP,NB_CAP_GROUP|NB_CAP_VISUAL)->p,box,sizeof(box));
  nb_bt_clip(&t,20,20,100,100,0);
  nb_bt_quad(&t,74,30,42,42,0xff0000ffU);
  nb_bt_cmd(&t,NB_CMD_POP_CLIP);
  const NbVisual program[]={{0,3,7,0,0,1,0,0},{0,3,9,0,0,3,0,0},{0,3,10,0,0xff00ff00U,2,60,0}};
  t.visual_count=3;
  memcpy(t.visual,program,sizeof(program));
  if (!nb_bt_draw(&t,target,shot)) return 0;
  uint8_t *row=shot->px+4*50*nb_bt_w;
  if (row[4*94+1]<253 || row[4*94+2]<253 || row[4*154+1]<253 || row[4*154+2] ||
      row[4*190+3] || abs(row[4*74+3]-144)>2) {
    fprintf(stderr,"filter cyan %d/%d green %d/%d outside %d blur %d\n",row[4*94+1],row[4*94+2],
      row[4*154+1],row[4*154+2],row[4*190+3],row[4*74+3]);return 0;
  }
  t.visual[1].sigma=101;
  if (nb_bt_submit(&t,target)==NB_SUBMIT_ACCEPTED) return 0;
  const NbVisual path[]={{0,4,1,0,0,0,0,0},{0,4,0,0,0,0,1,0},{0,4,0,0,0,0,0,1}};
  // The right bound rounds up by a pixel at maximum width.
  const float wide[]={0.99999f,0,8192,1};
  const NbEffects edges={(const uint8_t*)path,3};
  NbProgram pg=nb_program(edges,0,wide,0,10000,1);
  int src,other;
  if (nb_pass(&pg,&src,&other)>=0) return 0;
  const NbFxRect bounds=nb_fx_rect(&pg);
  static uint8_t strip[8192*4+256];
  nb_raster_path(&pg,bounds,strip);
  if (strip[3] || strip[4*100+3]<223 || strip[4*8000+3]>32) return 0;
  memcpy(t.visual,path,sizeof(path));
  uint64_t allocated=0;
  for(int i=0;i<10;++i) {
    t.visual[1].x=1.0f-i*0.01f;
    if (!nb_bt_draw(&t,target,shot)) return 0;
    if (!i) allocated=nb_test_group_allocations(target);
    int border=(int)row[4*89+3];
    if (allocated!=nb_test_group_allocations(target) || row[4*76+3]!=255 ||
        row[4*95+3]!=0 || (!i && abs(border-128)>2) || (i>2 && border!=0)) {
      fprintf(stderr,"path frame %d samples %d %d %d\n",i,row[4*76+3],border,row[4*95+3]);return 0;
    }
  }
  t.visual[1].x=NAN;
  return nb_bt_submit(&t,target)!=NB_SUBMIT_ACCEPTED;
}

static int check_depth_pixels(int64_t target, NbBlurShot *shot) {
  NbBlurTest t;
  memset(&t,0,sizeof(t));
  const float box[]={20,20,100,100,0,0,0,0,1};
  memcpy(nb_bt_entry(&t,NB_EXT_GROUP,NB_CAP_GROUP|NB_CAP_VISUAL)->p,box,sizeof(box));
  nb_bt_clip(&t,20,20,100,100,0);
  nb_bt_quad(&t,20,20,50,100,0xffc08040U);
  nb_bt_quad(&t,70,20,50,100,0xff4060c0U);
  nb_bt_cmd(&t,NB_CMD_POP_CLIP);
  // x=(160u+40)/(1+u/2), y=(100v+20)/(1+u/2). The join is x=96.
  const float h[]={160,0,40,0,100,20,0.5f,0,1};
  t.visual_count=2; t.visual[0].op=5; t.visual[1].op=6;
  memcpy(&t.visual[0].start,h,24); memcpy(&t.visual[1].start,h+6,12);
  if (!nb_bt_draw(&t,target,shot)) return 0;
  const int samples[][5]={{50,92,64,128,192},{94,40,64,128,192},{125,35,192,96,64}};
  for (int j=0;j<3;++j) {
    const int *p=samples[j];
    const uint8_t *rgb=shot->px+4*(p[1]*nb_bt_w+p[0]);
    for (int k=0;k<3;++k) if (abs(rgb[k]-p[k+2])>2) {
      fprintf(stderr,"depth sample %d channel %d got %d\n",j,k,rgb[k]); return 0;
    }
  }
  if (shot->px[4*(100*nb_bt_w+120)+3]) return 0;
  const NbVisual triangle[]={{0,4,1,0,0,0,0,0},{0,4,0,0,0,0,1,0},{0,4,0,0,0,0,0,1}};
  memmove(t.visual+3,t.visual,64); memcpy(t.visual,triangle,sizeof(triangle)); t.visual_count=5;
  if (!nb_bt_draw(&t,target,shot) || !shot->px[4*(52*nb_bt_w+94)+3] ||
      shot->px[4*(35*nb_bt_w+125)+3]) {fprintf(stderr,"projected path failed\n");return 0;}
  memmove(t.visual,t.visual+3,64); t.visual_count=2;
  t.visual[1].start=nb_bt_bits(-2);
  if (nb_bt_submit(&t,target)==NB_SUBMIT_ACCEPTED) return 0;
  t.visual[1].op=98;
  return nb_bt_submit(&t,target)!=NB_SUBMIT_ACCEPTED;
}

static int check_group_pixels(int64_t app) {
  static NbBlurShot shot;
  NbBlurTest t;
  memset(&t, 0, sizeof(t));
  int64_t target = nb_host_offscreen_create(app, nb_bt_w, nb_bt_h);
  if (!target) return 0;
  for (int i = 0; i < 2; ++i) {
    const float p[] = {20, 20, 100, 100, 20, 10, 30, 40, 0.5f};
    memcpy(nb_bt_entry(&t, NB_EXT_GROUP, NB_CAP_GROUP)->p, p, sizeof(p));
    nb_bt_clip(&t, 20, 20, 100, 100, 0);
    if (i == 0) {
      nb_bt_quad(&t, 0, 0, 140, 140, 0xff0000ffu);
      nb_bt_quad(&t, 0, 0, 140, 140, 0xffff0000u);
    } else {
      // The second pass must find no blue in its scratch target.
      nb_bt_quad(&t, 20, 20, 5, 5, 0xff00ff00u);
    }
    nb_bt_cmd(&t, NB_CMD_POP_CLIP);
  }
  nb_bt_quad(&t, 140, 20, 10, 10, 0xff0000ffu);
  int ok = nb_test_group_allocations(target) == 0;
  for (int frame = 0; ok && frame < 10; ++frame) {
    t.entries[0].p[8] = nb_bt_bits(frame == 9 ? 0.5f : 0.05f * (frame + 1));
    ok = nb_bt_draw(&t, target, &shot) && nb_test_group_allocations(target) == 1;
  }
  for (int y = 0; ok && y < 140; y++) {
    for (int x = 0; x < 140; x++) {
      if (x < 25 && y < 25) continue;
      const double horizontal = fmin(1, fmin((x-19.5)/20, (119.5-x)/30));
      const double vertical = fmin(1, fmin((y-19.5)/10, (119.5-y)/40));
      const double alpha = 127.5 * fmax(0, horizontal) * fmax(0, vertical);
      const uint8_t *pixel = shot.px + 4 * (y * nb_bt_w + x);
      if (pixel[0] || pixel[1] || fabs(alpha - pixel[3]) > 1.5) {
        fprintf(stderr, "group %d,%d: got %d %d %d %d want blue alpha %.2f\n",
                x, y, pixel[0], pixel[1], pixel[2], pixel[3], alpha);
        ok = 0;
        break;
      }
    }
  }
  ok &= shot.px[(25 * nb_bt_w + 145) * 4] == 255;
  t.entries[0].p[8] = nb_bt_bits(1.5f);
  ok &= nb_bt_submit(&t, target) == NB_SUBMIT_UNSUPPORTED_FEATURE;
  if (ok) ok=check_depth_pixels(target,&shot);
  if (ok) ok=check_filter_pixels(target,&shot);
  nb_host_offscreen_destroy(target);
  return ok;
}
