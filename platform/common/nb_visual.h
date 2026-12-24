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
static inline int nb_validate_effects(NbEffects t, const uint8_t *cmd, uint32_t count) {
  if (t.n > 4096) return 0;
  uint32_t prev = 0, layers = 0, start = 0, end = 0;
  for (uint32_t i = 0; i < t.n; ++i) {
    NbVisual e = nb_effect(t,i);
    if (e.cmd < prev || e.cmd >= count || e.op != 1 || e.start >= e.end ||
        !(e.sigma >= 0 && e.sigma <= 100 && fabsf(e.x) <= 16384 && fabsf(e.y) <= 16384)) return 0;
    NbCmdWire c;
    memcpy(&c, cmd + e.cmd * sizeof(c), sizeof(c));
    if (c.tag != NB_CMD_DRAW_SHAPE) return 0;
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
