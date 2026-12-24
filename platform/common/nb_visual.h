#pragma once
#include "nb_backdrop_blur.h"
#include <stdlib.h>

// NB_CAP_VISUAL. flags counts 32-byte records after the stop table, ordered by command.
// Matrices and convolution use encoded sRGB, blending straight sRGB. Native sRGB
// attachments convert on store. Read their UNORM views and linearize once at resolve.
typedef struct {
  uint32_t cmd, op, start, end, color;
  float sigma, x, y;
} NbVisual;
NB_STATIC_ASSERT(sizeof(NbVisual) == 32, "NBEX visual record");

typedef struct { const uint8_t *data; uint32_t n; } NbEffects;
static inline NbEffects nb_effects(const uint8_t *bytes, NbSidecarHeader h) {
  NbEffects t = {h.flags ? bytes + h.total_bytes - h.flags * sizeof(NbVisual) : NULL, h.flags};
  return t;
}
static inline NbVisual nb_effect(NbEffects t, uint32_t i) {
  NbVisual e;
  memcpy(&e, t.data + i * sizeof(e), sizeof(e));
  return e;
}
static inline NbEffects nb_effects_at(NbEffects t, uint32_t cmd) {
  uint32_t lo = 0, hi = t.n;
  while (lo < hi) {
    uint32_t i = (lo + hi) / 2;
    if (nb_effect(t, i).cmd < cmd) lo = i + 1;
    else hi = i;
  }
  if (lo) t.data += lo * sizeof(NbVisual);
  t.n -= lo;
  for (hi = 0; hi < t.n && nb_effect(t, hi).cmd == cmd; ++hi) {}
  t.n = hi;
  return t;
}
static inline float nb_curve_at(NbEffects t, uint32_t cmd) {
  if (!t.n) return 0;
  t=nb_effects_at(t,cmd);
  return t.n && nb_effect(t,0).op==2 ? nb_effect(t,0).sigma : 0;
}

static inline NbVisual nb_tone(NbEffects t, uint32_t cmd) {
  t = nb_effects_at(t,cmd);
  for (uint32_t i=0; i<t.n; i++) if (nb_effect(t,i).op == 9) return nb_effect(t,i);
  NbVisual none;
  memset(&none,0,sizeof(none));
  return none;
}

// Apply to a straight linear sample before picture adjustments.
#define NB_TONE(V) NB_SHADER_TEXT( \
V nbTone(V x, float ev, float curve) { \
  x *= exp2(ev); \
  if (curve < 0.5) return x; \
  x = max(x, V(0.0,0.0,0.0)); \
  if (curve < 1.5) return x/(1.0+x); \
  return min(V(1.0,1.0,1.0),(x*(2.51*x+0.03))/(x*(2.43*x+0.59)+0.14)); \
})

// Interpolate the circular and quartic implicit curves. Solve each ray for
// its boundary, correcting radial distance by the cosine to the normal.
// The corner region grows to hold the diagonal point still until it hits h.
#define NB_SHADER_TEXT(...) #__VA_ARGS__
#define NB_CURVE_SHADER NB_SHADER_TEXT( \
float nbCurve(float x, float y, float r, float h, float s) { \
  float k=s*(1.32-0.32*s), a=1.0-k; \
  r=min(h,r*0.29289322/(1.0-1.0/sqrt(a+sqrt(1.0+k*k)))); \
  x+=r; y+=r; \
  float d=max(x,y)-r; \
  if (min(x,y)>0.0 && r>0.0) { \
    float l=sqrt(x*x+y*y); x/=l; y/=l; \
    float u=x*x, v=y*y, t=2.0/(a+sqrt(a*a+4.0*k*(u*u+v*v))); \
    float gx=x*(a+2.0*k*t*u), gy=y*(a+2.0*k*t*v); \
    d=(l-r*sqrt(t))*(x*gx+y*gy)/sqrt(gx*gx+gy*gy); \
  } \
  return d; \
})
// A projective map from normalized group coordinates to window pixels.
// Two consecutive records, reserved words zero. No horizon inside the unit square.
static inline int nb_plane(NbEffects t, uint32_t i, float h[9]) {
  if (i+1>=t.n) return 0;
  NbVisual a=nb_effect(t,i),b=nb_effect(t,i+1);
  if (a.op!=5 || b.op!=6 || a.cmd!=b.cmd || b.sigma!=0 || b.x!=0 || b.y!=0) return 0;
  memcpy(h,&a.start,24); memcpy(h+6,&b.start,12);
  for (int k=0;k<9;k++) if (!(fabsf(h[k])<=1e12f)) return 0;
  return h[8]+fminf(0,h[6])+fminf(0,h[7])>0;
}
static inline int nb_projected(NbEffects t,uint32_t cmd) {
  t=nb_effects_at(t,cmd);
  return t.n>=2 && nb_effect(t,t.n-1).op==6;
}
typedef struct {
  uint32_t id, mask, prev, from, dst;
  uint64_t owner;
  float data[72];
} NbPicturePass;
static inline int nb_picture(NbEffects t,uint32_t i,NbPicturePass *out) {
  NbVisual v=nb_effect(t,i);
  uint32_t k,n;
  memcpy(&k,&v.sigma,4); memcpy(&n,&v.y,4);
  const uint32_t a=(k>>8)&15,b=(k>>12)&15,c=k>>16;
  if (!v.start || !(v.end|v.color) || !(k&255) || (k&255)>31 ||
      (a && (a<6 || a>=12 || a==c || a/3!=c/3)) || (b && (b<6 || b>=12 || b==c || b/3!=c/3)) ||
      (c!=2 && (c<6 || c>=12)) || !(v.x>=0 && v.x<=1) || n<4 || n>64 || n%4) return 0;
  uint32_t rows=(n+5)/6;
  if (i+rows>=t.n) return 0;
  for (uint32_t j=0;j<rows;++j) {
    NbVisual row=nb_effect(t,i+j+1);
    if (row.cmd!=v.cmd || row.op!=8) return 0;
    float values[6]; memcpy(values,&row.start,24);
    for (uint32_t l=0;l<6;++l) {
      if (!(fabsf(values[l])<=1e6f) || (6*j+l>=n && values[l]!=0)) return 0;
      if (out && 6*j+l<n) out->data[6*j+l]=values[l];
    }
  }
  if (out) {
    out->owner=((uint64_t)v.color<<32)|v.end;
    out->id=v.start; out->mask=k&255; out->prev=a; out->from=b; out->dst=c;
    out->data[70]=v.x; out->data[71]=a?1.f:0.f;
  }
  return (int)rows;
}
// The owner includes the node generation. A new window or a restored device
// has no old textures even when the packet is retried with the same slot ids.
static inline void nb_picture_slots(NbPicturePass *p, uint64_t owners[12]) {
  if (p->prev && owners[p->prev]!=p->owner) {p->prev=0; p->data[71]=0;}
  if (p->from && owners[p->from]!=p->owner) p->from=0;
  owners[p->dst]=p->owner;
}
static inline int nb_validate_effects(NbEffects t, const uint8_t *cmd, uint32_t count, const uint8_t *entries, uint32_t n) {
  if (t.n > 4096) return 0;
  uint32_t pos=0, program=0, mode=0, vertices=0, rule=0;
  uint32_t prev = 0, layers = 0, start = 0, end = 0;
  for (uint32_t i = 0; i < t.n; ++i) {
    NbVisual e = nb_effect(t,i);
    if (e.cmd < prev || e.cmd >= count) return 0;
    NbCmdWire c;
    memcpy(&c, cmd + e.cmd * sizeof(c), sizeof(c));
    if (e.cmd!=prev) vertices=0;
    // Surface: smoothing (2), tone (9), filters (3). Group: 2, 3, path (4), picture (7/8), projection (5/6).
    if (e.op==3 || e.op==4 || e.op==5 || e.op==7 || e.op==9) {
      NbSidecarEntry entry;
      do {
        if (pos>=n) return 0;
        memcpy(&entry,entries+pos*sizeof(entry),sizeof(entry));
        if (entry.cmd_ordinal<e.cmd) ++pos;
      } while (entry.cmd_ordinal<e.cmd);
      if (e.op==9) {
        if (entry.cmd_ordinal!=e.cmd || entry.kind!=NB_EXT_SURFACE_QUAD ||
            (i && e.cmd==prev && nb_effect(t,i-1).op!=2) || c.tag!=NB_CMD_DRAW_QUAD_RANGE ||
            c.w2!=1 || e.start>2 || e.end || e.color || !(fabsf(e.sigma)<=24) || e.x || e.y) return 0;
        program=0; prev=e.cmd; continue;
      }
      if (e.op==7) {
        int rows=nb_picture(t,i,NULL);
        if (!rows || entry.cmd_ordinal!=e.cmd || entry.kind!=NB_EXT_GROUP) return 0;
        i+=(uint32_t)rows;
        if (i+1<t.n && nb_effect(t,i+1).cmd==e.cmd && nb_effect(t,i+1).op!=5) return 0;
        prev=e.cmd; continue;
      }
      if (e.op==5) {
        float h[9];
        if (entry.cmd_ordinal!=e.cmd || entry.kind!=NB_EXT_GROUP || !nb_plane(t,i,h) ||
            (i+2<t.n && nb_effect(t,i+2).cmd==e.cmd)) return 0;
        prev=e.cmd; ++i; continue;
      }
      if (e.op==4) {
        float box[4];
        memcpy(box,entry.p,sizeof(box));
        if (!vertices) rule=e.end;
        if (entry.cmd_ordinal!=e.cmd || entry.kind!=NB_EXT_GROUP || box[2]>8192 || box[3]>8192 ||
            vertices>=512 || e.start>1 || (!vertices && !e.start) || e.end!=rule || rule>1 ||
            e.color || e.sigma || !(fabsf(e.x)<=16 && fabsf(e.y)<=16)) return 0;
        ++vertices; prev=e.cmd; continue;
      }
      if (vertices) return 0;
      if (!program || prev!=e.cmd) { program=0; mode=e.end; }
      uint32_t k=e.start;
      if (entry.cmd_ordinal!=e.cmd || ++program>8 || e.end!=mode || mode>15 || k>10 ||
          (entry.kind!=NB_EXT_GROUP && (entry.kind!=NB_EXT_SURFACE_QUAD || k>=9 || mode)) ||
          !(k==6 ? fabsf(e.sigma)<=360 : e.sigma>=0 && e.sigma<=(k>=9?100:k>=2 && k<=4?8:1)) ||
          !(k==10 ? fabsf(e.x)<=16384 && fabsf(e.y)<=16384 : !(e.x || e.y || e.color))) return 0;
      prev=e.cmd;
      continue;
    }
    program=0;
    if (e.op == 2) {
      if ((i && e.cmd == prev) || (c.tag != NB_CMD_PUSH_CLIP && c.tag != NB_CMD_DRAW_QUAD_RANGE) ||
          e.start || e.end || e.color || !(e.sigma > 0 && e.sigma <= 1) || e.x || e.y) return 0;
      prev=e.cmd;
      continue;
    }
    if (c.tag != NB_CMD_DRAW_SHAPE || e.op != 1 || e.start >= e.end ||
        !(e.sigma >= 0 && e.sigma <= 100 && fabsf(e.x) <= 16384 && fabsf(e.y) <= 16384)) return 0;
    if (e.cmd != prev || e.start >= end) layers = 0;
    if (layers && (e.start != start || e.end != end)) return 0;
    if (++layers > 4) return 0;
    prev = e.cmd; start = e.start; end = e.end;
  }
  return 1;
}

// Feed the cached glyph coverage once. A shadow is one alpha tile in the
// same glyph batch. No second shaping, font draw, or GPU atlas readback.
typedef struct {
  const uint8_t *alpha;
  int w, h;
  uint32_t at;
  float x, y;
} NbInkGlyph;
typedef struct {
  uint8_t *pixels;
  int w, h;
  float x, y, width, height;
} NbInkTile;

static inline void nb_ink_rows(float *to, const float *from, int w, int h, const NbBlurPass *p) {
  for (int y = 0; y < h; ++y) {
    for (int x = 0; x < w; ++x) {
      float v = p->weights[0] * from[x];
      for (int i = 1; i <= p->radius; ++i)
        v += p->weights[i] * (from[x-i < 0 ? 0 : x-i] + from[x+i >= w ? w-1 : x+i]);
      to[x*h+y] = v;
    }
    from += w;
  }
}

static inline NbInkTile nb_ink_tile(NbVisual e, const NbInkGlyph *glyphs, size_t n, uint32_t *room) {
  NbInkTile t;
  memset(&t,0,sizeof(t));
  int x = INT32_MAX, y = INT32_MAX, r = INT32_MIN, b = INT32_MIN;
  for (size_t i=0; i<n; ++i) {
    NbInkGlyph g = glyphs[i];
    if (g.at < e.start || g.at >= e.end || !g.alpha) continue;
    if (!(fabsf(g.x) <= 16777216 && fabsf(g.y) <= 16777216)) return t;
    int gx = (int)g.x, gy = (int)g.y;
    if (gx < x) x = gx;
    if (gy < y) y = gy;
    if (gx + g.w > r) r = gx + g.w;
    if (gy + g.h > b) b = gy + g.h;
  }
  if (x >= r || y >= b) return t;
  int step = 1;
  while (step < 16 && e.sigma > (float)(step * 4)) step *= 2;
  int pad = (int)ceilf(3 * e.sigma) + step;
  x -= pad; y -= pad;
  int w = (r+pad-x+step-1)/step, h = (b+pad-y+step-1)/step;
  if (w > 8192 || h > 8192 || (unsigned)(w*h) > *room) return t;
  *room -= (unsigned)(w*h);
  float *a = (float *)calloc((size_t)w*h*2,sizeof(float));
  if (!a) return t;
  for (size_t i=0; i<n; ++i) {
    NbInkGlyph g = glyphs[i];
    if (g.at < e.start || g.at >= e.end || !g.alpha) continue;
    for (int j=0; j<g.h; ++j) for (int k=0; k<g.w; ++k) {
      float *v = a + ((int)g.y-y+j)/step*w + ((int)g.x-x+k)/step;
      float alpha = g.alpha[j*g.w+k];
      *v += step == 1 ? (1-*v/255)*alpha : alpha/(float)(step*step);
    }
  }
  if (e.sigma > 0) {
    NbBackdropBlur blur;
    NbBlurPass pass;
    blur.sigma=e.sigma; blur.step=(uint32_t)step;
    nb_blur_weights(&blur,&pass);
    nb_ink_rows(a+w*h,a,w,h,&pass);
    nb_ink_rows(a,a+w*h,h,w,&pass);
  }
  t.pixels=(uint8_t *)a;
  for (int i=0; i<w*h; ++i) t.pixels[i]=(uint8_t)fminf(255,a[i]+0.5f);
  t.x=(float)x+e.x; t.y=(float)y+e.y;
  t.width=(float)(w*step); t.height=(float)(h*step);
  t.w=w; t.h=h;
  return t;
}
