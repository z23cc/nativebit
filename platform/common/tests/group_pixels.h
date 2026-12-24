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

#ifndef _WIN32
#include <unistd.h>
#endif
static int nb_compare_targets(NbBlurTest *t,int64_t sdr,NbBlurShot *shot,
                              int64_t fp,int (*read_fp)(int64_t,uint16_t *)) {
  static uint16_t words[NB_BT_MAX_W*NB_BT_MAX_H*4];
  if (!nb_bt_draw(t,sdr,shot)) return 0;
  if (!fp) return 1;
  int ok=nb_bt_submit(t,fp)==NB_SUBMIT_ACCEPTED && read_fp(fp,words);
  for (int i=0;ok && i<nb_bt_w*nb_bt_h*4;++i) {
    int h=words[i], exponent=(h>>10)&31;
    double linear=ldexp((h&1023)+(exponent?1024:0),exponent?exponent-25:-24);
    if (h&32768) linear=-linear;
    double expected=(i%4==3?linear:nb_bt_srgb(linear))*255;
    if (fabs(expected-shot->px[i])>2) {
      fprintf(stderr,"wide frame=%u x=%d y=%d channel=%d byte=%d float=%.2f\n",
              t->frame_id,i/4%nb_bt_w,i/4/nb_bt_w,i%4,shot->px[i],expected);
      ok=0;
    }
  }
  return ok;
}

static int check_picture_pixels(int64_t app,int64_t target,NbBlurShot *shot,
                                int64_t fp, int (*read_fp)(int64_t,uint16_t *)) {
  // Effect::source from effect/sample_test.mbt, with all four inputs.
  const char *source=
    "//nb-picture\n"
    "float pEncode(float x) {return x>0.0031308?1.055*pow(x,1.0/2.4)-0.055:x*12.92;}\n"
    "float4 encoded(float4 c) {\n"
    "  float4 v=clamp(c/max(c.a,0.000001),0.0,1.0);\n"
    "  return float4(pEncode(v.r),pEncode(v.g),pEncode(v.b),1.0)*c.a;\n"
    "}\n"
    "float pDecode(float x) {return x>0.04045?pow((x+0.055)/1.055,2.4):x/12.92;}\n"
    "float4 linearColor(float4 c) {\n"
    "  c=clamp(c,0.0,1.0);\n"
    "  return float4(pDecode(c.r),pDecode(c.g),pDecode(c.b),1.0)*c.a;\n"
    "}\n"
    "float4 tap(PICTURE_INPUTS float u, float v) {\n"
    "float2 q=clamp(float2(u,v),0.0,1.0)*i[16].zw-0.5;\n"
    "float4 c=float4(0.0,0.0,0.0,0.0);\n"
    "for (int j=0;j<4;++j) {\n"
    "  float2 a=floor(q)+float2(float(j&1),float(j>>1)), w=1.0-abs(q-a);\n"
    "  a=clamp(i[16].xy+clamp(a,float2(0.0,0.0),i[16].zw-1.0),float2(0.0,0.0),i[17].xy-1.0);\n"
    "  float4 t=READ_IMAGE(a);\n"
    "  c+=t*w.x*w.y;\n"
    "}\n"
    "return float4(clamp(c.rgb/max(c.a,0.000001),0.0,1.0),c.a);\n"
    "}\n"
    "float hash(float a, float b) {\n"
    "uint h = (uint(int(floor(clamp(a, -1.0e9, 1.0e9)))) * 0x9E3779B1u) ^ (uint(int(floor(clamp(b, -1.0e9, 1.0e9)))) * 0x85EBCA77u);\n"
    "h = (h ^ (h >> 15)) * 0x2C1B3C6Du;\n"
    "h = (h ^ (h >> 12)) * 0x297A2D39u;\n"
    "h = h ^ (h >> 15);\n"
    "return float(h >> 8) / 16777216.0;\n"
    "}\n"
    "float quot(float a, float b) {\n"
    "return abs(b) < 1.0e-12 ? 0.0 : clamp(a / b, -1.0e12, 1.0e12);\n"
    "}\n"
    "float angle(float a, float b) {\n"
    "return a == 0.0 ? (b < 0.0 ? 3.1415927 : 0.0) : atan2(a, b);\n"
    "}\n"
    "float4 shade(SHADE_INPUTS float x, float y) {\n"
    "float4 c2=tap(IMAGE_ARG(tex0) x, y);\n"
    "float v2 = c2[0];\n"
    "float v3 = c2[1];\n"
    "float v4 = c2[2];\n"
    "float v5 = c2[3];\n"
    "float4 c6=tap(IMAGE_ARG(tex1) x, y);\n"
    "float v6 = c6[0];\n"
    "float v7 = c6[1];\n"
    "float v8 = c6[2];\n"
    "float v9 = c6[3];\n"
    "float4 c10=tap(IMAGE_ARG(tex2) x, y) * i[17].w;\n"
    "float v10 = c10[0];\n"
    "float v11 = c10[1];\n"
    "float v12 = c10[2];\n"
    "float v13 = c10[3];\n"
    "float4 c14=tap(IMAGE_ARG(tex3) x, y);\n"
    "float v14 = c14[0];\n"
    "float v15 = c14[1];\n"
    "float v16 = c14[2];\n"
    "float v17 = c14[3];\n"
    "float v19 = v14 - v2;\n"
    "float v20 = v19 * i[17].z;\n"
    "float v21 = v2 + v20;\n"
    "return float4(v21, v7, v10, (1.0));\n"
    "}\n";
  uint32_t id=nb_host_effect_open(app,(const uint8_t *)source,(int32_t)strlen(source));
  if (!id) {fprintf(stderr,"no picture device\n");return 0;}
  uint8_t reason[512]={0};
  for(int wait=0;wait<10000;++wait) {
    int state=nb_host_effect_state(app,id,reason,511);
    if (state==1) break;
    if (state<0 || wait==9999) {fprintf(stderr,"picture shader: %s\n",(char *)reason);return 0;}
#ifdef _WIN32
    Sleep(1);
#else
    usleep(1000);
#endif
  }
  for(int theme=0;theme<2;++theme) {
    NbBlurTest t;
    memset(&t,0,sizeof(t));
    const float box[]={20,20,100,100,0,0,0,0,1};
    nb_bt_quad(&t,0,0,150,150,theme?0xff102030u:0xffe0d0c0u);
    memcpy(nb_bt_entry(&t,NB_EXT_GROUP,NB_CAP_GROUP|NB_CAP_VISUAL)->p,box,sizeof(box));
    nb_bt_clip(&t,20,20,100,100,0);
    nb_bt_quad(&t,20,20,100,100,0xff806040U);
    nb_bt_cmd(&t,NB_CMD_POP_CLIP);
    t.visual_count=2;
    t.visual[0].op=7; t.visual[0].cmd=t.visual[1].cmd=1;
    t.visual[0].start=id; t.visual[0].end=42;
    t.visual[1].op=8; t.visual[1].start=t.visual[1].end=nb_bt_bits(100);
    t.visual[1].sigma=1;
    uint32_t words[]={31|(6<<16),nb_bt_bits(1),4};
    memcpy(&t.visual[0].sigma,words,12);
    if (!nb_compare_targets(&t,target,shot,fp,read_fp)) {fprintf(stderr,"picture start refused\n");return 0;}
    const uint8_t *pixel=shot->px+4*(50*nb_bt_w+50);
    if (abs(pixel[0]-64)>2 || abs(pixel[1]-(theme?32:208))>2 || pixel[2]>2) {
      fprintf(stderr,"picture start %d %d %d\n",pixel[0],pixel[1],pixel[2]);return 0;
    }
    t.quads[1].fill_rgba=0xff4060c0U;
    words[0]=31|(7<<16)|(6<<8)|(6<<12); words[1]=nb_bt_bits(.5f);
    memcpy(&t.visual[0].sigma,words,12);
    if (!nb_compare_targets(&t,target,shot,fp,read_fp)) {fprintf(stderr,"picture history refused\n");return 0;}
    if (abs(pixel[0]-128)>2 || abs(pixel[1]-(theme?32:208))>2 || abs(pixel[2]-64)>2) {
      fprintf(stderr,"picture history %d %d %d\n",pixel[0],pixel[1],pixel[2]);return 0;
    }
    const NbVisual path[]={{1,4,1,0,0,0,0,0},{1,4,0,0,0,0,1,0},{1,4,0,0,0,0,0,1}};
    memcpy(t.visual+2,path,sizeof(path)); t.visual_count=5;
    if (nb_bt_submit(&t,target)==NB_SUBMIT_ACCEPTED) return 0;
    memmove(t.visual+3,t.visual,64); memcpy(t.visual,path,sizeof(path));
    if (!nb_compare_targets(&t,target,shot,fp,read_fp) || abs(pixel[0]-128)>2 ||
        abs(shot->px[4*(90*nb_bt_w+90)]-(theme?48:192))>2) {
      fprintf(stderr,"picture mask failed\n"); return 0;
    }
    memmove(t.visual,t.visual+3,64); t.visual_count=2;
    t.visual[1].op=9;
    if (nb_bt_submit(&t,target)==NB_SUBMIT_ACCEPTED) return 0;
    t.visual[1].op=8;
    words[0]=31|(6<<16)|(6<<8);
    memcpy(&t.visual[0].sigma,words,12);
    if (nb_bt_submit(&t,target)==NB_SUBMIT_ACCEPTED) return 0;
  }
  nb_host_effect_close(app,id);
  fprintf(stderr,"PICTURE_PASS content backdrop previous from to light dark\n");
  return 1;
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
  if (ok) ok=check_picture_pixels(app,target,&shot,0,NULL);
  if (ok) ok=check_filter_pixels(target,&shot);
  nb_host_offscreen_destroy(target);
  return ok;
}

#if defined(__APPLE__) || defined(_WIN32)
// Compare the complete opaque scene, not just the centers of its quads.
static int check_wide_scene(int64_t app, int64_t fp, uint64_t key,
                            int (*read_fp)(int64_t,uint16_t *)) {
  static NbBlurShot shot;
  int64_t sdr=nb_host_offscreen_create(app,nb_bt_w,nb_bt_h);
  NbBlurTest t;
  memset(&t,0,sizeof(t));
  t.clear=0xff000000u;
  nb_bt_quad(&t,0,0,nb_bt_w,nb_bt_h,0xffa08060u);
  nb_bt_quad(&t,180,0,60,nb_bt_h,0xff6080a0u);
  const float box[]={20,20,100,100,0,0,0,0,1};
  memcpy(nb_bt_entry(&t,NB_EXT_GROUP,NB_CAP_GROUP|NB_CAP_VISUAL)->p,box,sizeof(box));
  nb_bt_clip(&t,20,20,100,100,0);
  nb_bt_quad(&t,24,24,90,90,0xff6080a0u);
  nb_bt_cmd(&t,NB_CMD_POP_CLIP);
  NbSidecarEntry *e=nb_bt_entry(&t,NB_EXT_SURFACE_QUAD,NB_CAP_OFFSCREEN_SURFACE);
  e->p[0]=(uint32_t)key; e->p[1]=(uint32_t)(key>>32); e->p[2]=65535;
  nb_bt_quad(&t,16,130,60,40,0);
  NbQuad *q=&t.quads[t.quad_count-1];
  q->r_tl=q->r_tr=q->r_bl=q->r_br=12;
  const NbVisual program[]={
    {2,3,2,0,0,1,0,0},{2,3,9,0,0,2,0,0},{2,3,10,0,0x804080c0u,2,2,2},
    {2,4,1,0,0,0,0,0},{2,4,0,0,0,0,1,0},{2,4,0,0,0,0,0,1},
    {5,2,0,0,0,.75f,0,0},{5,9,1,0,0,-2,0,0},{5,3,7,0,0,.25f,0,0}};
  t.visual_count=(uint16_t)(sizeof(program)/sizeof(program[0]));
  memcpy(t.visual,program,sizeof(program));
  nb_bt_blur(&t,140,20,90,70,3,1,0,11);
  nb_bt_blur(&t,140,110,90,60,20,1,0,12);
  // Blend an opaque swatch, so color burn cannot amplify UNORM rounding at
  // the translucent edge of the filtered group into a multi-code difference.
  const float swatch[]={88,130,40,40,0,0,0,0,1};
  NbVisual *blend=&t.visual[t.visual_count++];
  blend->cmd=t.cmd_count; blend->op=3;
  memcpy(nb_bt_entry(&t,NB_EXT_GROUP,NB_CAP_GROUP)->p,swatch,sizeof(swatch));
  nb_bt_clip(&t,88,130,40,40,0);
  nb_bt_quad(&t,88,130,40,40,0xff4060c0u);
  nb_bt_cmd(&t,NB_CMD_POP_CLIP);
  int ok=sdr!=0;
  for (uint32_t mode=0;ok && mode<16;++mode) {
    blend->end=mode;
    ok=nb_compare_targets(&t,sdr,&shot,fp,read_fp);
    const unsigned char *center=shot.px+4*(150*nb_bt_w+40);
    if (abs(center[0]-158)>2 || abs(center[1]-64)>2 || abs(center[2]-111)>2) {
      fprintf(stderr,"tone before invert: %d %d %d\n",center[0],center[1],center[2]);
      ok=0;
    }
    // Flat red is the packet's fallback. Check that both blur resolutions actually ran.
    if (shot.px[4*(50*nb_bt_w+180)+1]<110 || shot.px[4*(140*nb_bt_w+180)+1]<110) ok=0;
  }
  t.visual[7]=program[8]; t.visual[8]=program[7];
  if (nb_bt_submit(&t,sdr)==NB_SUBMIT_ACCEPTED) ok=0;
  if (ok) ok=check_picture_pixels(app,sdr,&shot,fp,read_fp);
  // The path is sampled in local coordinates. Its child is tone mapped before projection.
  memset(&t,0,sizeof(t));
  t.clear=0xff000000u;
  memcpy(nb_bt_entry(&t,NB_EXT_GROUP,NB_CAP_GROUP|NB_CAP_VISUAL)->p,box,sizeof(box));
  nb_bt_clip(&t,20,20,100,100,0);
  e=nb_bt_entry(&t,NB_EXT_SURFACE_QUAD,NB_CAP_OFFSCREEN_SURFACE);
  e->p[0]=(uint32_t)key; e->p[1]=(uint32_t)(key>>32); e->p[2]=65535;
  nb_bt_quad(&t,20,20,100,100,0);
  nb_bt_cmd(&t,NB_CMD_POP_CLIP);
  const float h[]={160,0,40,0,100,20,0.5f,0,1};
  memcpy(t.visual,program+3,3*sizeof(NbVisual));
  for (int i=0;i<3;++i) t.visual[i].cmd=0;
  t.visual[3].op=5; t.visual[4].op=6;
  memcpy(&t.visual[3].start,h,24); memcpy(&t.visual[4].start,h+6,12);
  t.visual[5]=program[7]; t.visual[5].cmd=1; t.visual_count=6;
  if (ok) ok=nb_compare_targets(&t,sdr,&shot,fp,read_fp);
  const unsigned char *inside=shot.px+4*(52*nb_bt_w+94);
  if (abs(inside[0]-188)>2 || inside[1]>2 || abs(inside[2]-94)>2 ||
      shot.px[4*(35*nb_bt_w+125)] || shot.px[4*(25*nb_bt_w+25)]) ok=0;
  static uint16_t raw[NB_BT_MAX_W*NB_BT_MAX_H*4];
  t.visual_count=5;
  if (ok) ok=nb_bt_submit(&t,fp)==NB_SUBMIT_ACCEPTED && read_fp(fp,raw);
  const uint16_t *pixel=raw+4*(52*nb_bt_w+94);
  if (abs(pixel[0]-0x4400)>1 || abs(pixel[1]-0xb400)>1) ok=0;
  if (ok) puts("WIDE_POSE_PATH_TONE_PASS");
  nb_host_offscreen_destroy(sdr);
  if (ok) puts("WIDE_VISUAL_PASS");
  return ok;
}
#endif
