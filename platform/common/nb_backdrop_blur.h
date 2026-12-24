#ifndef NATIVEBIT_BACKDROP_BLUR_H
#define NATIVEBIT_BACKDROP_BLUR_H

// Reads an NB_EXT_BACKDROP_BLUR entry and plans its passes, for the native renderers. The rules are
// in `packages/nativebit/engine/backdrop_blur.mbt`.
// Zero OS headers; valid C11 and C++17.
//
// A blur is `halvings` passes that average two by two texels, a horizontal and a vertical one with
// the weights below, and a bilinear stretch while the panel is drawn. Every pass reads sRGB values,
// so the renderers look at their sRGB targets through a UNORM view.

#include <math.h>
#include <stdint.h>
#include <string.h>

#include "nb_wire.h"

typedef struct {
  float sigma;
  int32_t x;
  int32_t y;
  int32_t w;
  int32_t h;
  uint32_t step;
  uint32_t halvings; // step = 1 << halvings
  float opacity;
  float tint[4]; // straight sRGB
  uint64_t key;
} NbBackdropBlur;

// One pass, laid out as { int2 origin; int2 size; int2 along; int radius; int pad;
//   float4 weights[7]; }. It reads texels origin + clamp(p, 0, size - 1).
typedef struct {
  int32_t origin[2];
  int32_t size[2];
  int32_t along[2]; // the direction of the kernel; 0, 0 is a halving
  int32_t radius;
  int32_t pad;
  float weights[28]; // weights[i] for the texels i to either side, 0 past the radius. A halving has
                     // the part of the last column and of the last row that covers pixels
} NbBlurPass;

// What the shader of the panel needs, laid out as { float4 source; float4 tint; float opacity; }.
typedef struct {
  float source[4]; // x, y, and 1 / (texels * step) for each axis
  float tint[4];
  float opacity;
  float pad[3];
} NbBlurPanel;

NB_STATIC_ASSERT(sizeof(NbBlurPass) == 144, "NbBlurPass must be 144 bytes");
NB_STATIC_ASSERT(sizeof(NbBlurPanel) == 48, "NbBlurPanel must be 48 bytes");

// The entries and the source pixels of the packet so far.
typedef struct {
  uint32_t count;
  uint64_t pixels;
} NbBlurBudget;

// Fills `out` and returns 1, or returns 0 when the entry breaks a rule. The host then answers
// NB_SUBMIT_UNSUPPORTED_FEATURE, for the reason `nb_read_box_fill` gives. The caller checks that
// the command is one quad with a size.
static inline int nb_read_backdrop_blur(const NbSidecarEntry *entry, uint32_t viewport_w,
                                        uint32_t viewport_h, NbBackdropBlur *out) {
  const uint32_t x = entry->p[1], y = entry->p[2], w = entry->p[3], h = entry->p[4];
  const uint32_t step = entry->p[5] & 0xFFFFU;
  int c;
  memset(out, 0, sizeof(*out));
  memcpy(&out->sigma, &entry->p[0], sizeof(float));
  if (step == 0U || step > NB_BLUR_MAX_STEP || (step & (step - 1U)) != 0U || w == 0U || h == 0U ||
      w > viewport_w || h > viewport_h || x > viewport_w - w || y > viewport_h - h ||
      x % step != 0U || y % step != 0U || entry->p[9] != 0U ||
      !(out->sigma > 0.0f && out->sigma <= NB_BLUR_MAX_SIGMA && out->sigma <= 8.0f * (float)step &&
        (step == 1U || 2.0f * out->sigma >= (float)step))) {
    return 0;
  }
  out->x = (int32_t)x;
  out->y = (int32_t)y;
  out->w = (int32_t)w;
  out->h = (int32_t)h;
  out->step = step;
  while ((1U << out->halvings) < step) {
    out->halvings++;
  }
  out->opacity = (float)(entry->p[5] >> 16) / 65535.0f;
  for (c = 0; c < 4; c++) {
    out->tint[c] = (float)((entry->p[6] >> (8 * c)) & 0xFFU) / 255.0f;
  }
  out->key = (uint64_t)entry->p[7] | ((uint64_t)entry->p[8] << 32);
  return 1;
}

// The same for a validator, which holds a packet to its limits too, and to an opaque ground.
static inline int nb_check_backdrop_blur(const NbSidecarEntry *entry, const NbFrameHeader *frame,
                                         NbBlurBudget *budget) {
  NbBackdropBlur blur;
  if (++budget->count > NB_BLUR_MAX_COUNT || frame->clear_rgba >> 24 != 255U ||
      !nb_read_backdrop_blur(entry, frame->viewport_w_px, frame->viewport_h_px, &blur)) {
    return 0;
  }
  budget->pixels += (uint64_t)blur.w * (uint64_t)blur.h;
  return budget->pixels <= 2ULL * frame->viewport_w_px * frame->viewport_h_px;
}

// Whether the two blur the same pixels the same way.
static inline int nb_same_blur(const NbBackdropBlur *a, const NbBackdropBlur *b) {
  return a->key == b->key && a->sigma == b->sigma && a->step == b->step && a->x == b->x &&
         a->y == b->y && a->w == b->w && a->h == b->h;
}

// The texels of a side after `halvings`: the last one may cover less than the others.
static inline int32_t nb_blur_texels(int32_t px, uint32_t halvings) {
  return (px + (1 << halvings) - 1) >> halvings;
}

// Has `pass` read what `done` halvings leave, as the next one does. That one weighs a texel by the
// pixels it covers, so every texel is the mean of its pixels, also one that is cut off.
static inline void nb_blur_halving(const NbBackdropBlur *blur, uint32_t done, NbBlurPass *pass) {
  const float texel = (float)(1 << done);
  pass->size[0] = nb_blur_texels(blur->w, done);
  pass->size[1] = nb_blur_texels(blur->h, done);
  pass->weights[0] = (float)(blur->w - ((pass->size[0] - 1) << done)) / texel;
  pass->weights[1] = (float)(blur->h - ((pass->size[1] - 1) << done)) / texel;
}

// The Gaussian over the texels that are left. The averages and the stretch blur a little too, so
// their variance is taken off: a box as wide as a texel, and a triangle twice as wide.
static inline void nb_blur_weights(const NbBackdropBlur *blur, NbBlurPass *pass) {
  const double step = (double)blur->step;
  double variance = (double)blur->sigma * blur->sigma / (step * step);
  double sum = 1.0;
  int i;
  if (blur->step > 1U) {
    variance -= (1.0 - 1.0 / (step * step)) / 12.0 + 1.0 / 6.0;
  }
  memset(pass->weights, 0, sizeof(pass->weights));
  pass->radius = (int32_t)ceil(3.0 * sqrt(variance));
  if (pass->radius > NB_BLUR_MAX_RADIUS) {
    pass->radius = NB_BLUR_MAX_RADIUS;
  }
  for (i = 1; i <= pass->radius; i++) {
    sum += 2.0 * exp(-(double)(i * i) / (2.0 * variance));
  }
  pass->weights[0] = (float)(1.0 / sum);
  for (i = 1; i <= pass->radius; i++) {
    pass->weights[i] = (float)(exp(-(double)(i * i) / (2.0 * variance)) / sum);
  }
}

static inline void nb_blur_panel(const NbBackdropBlur *blur, NbBlurPanel *out) {
  memset(out, 0, sizeof(*out));
  out->source[0] = (float)blur->x;
  out->source[1] = (float)blur->y;
  out->source[2] = 1.0f / (float)(nb_blur_texels(blur->w, blur->halvings) * (int32_t)blur->step);
  out->source[3] = 1.0f / (float)(nb_blur_texels(blur->h, blur->halvings) * (int32_t)blur->step);
  memcpy(out->tint, blur->tint, sizeof(out->tint));
  out->opacity = blur->opacity;
}

#endif // NATIVEBIT_BACKDROP_BLUR_H
