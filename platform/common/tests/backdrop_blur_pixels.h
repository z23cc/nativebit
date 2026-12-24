#ifndef NB_TEST_BACKDROP_BLUR_PIXELS_H
#define NB_TEST_BACKDROP_BLUR_PIXELS_H

// Draws NB_EXT_BACKDROP_BLUR entries into an offscreen target and compares every pixel with a
// Gaussian summed here over the page's sRGB values. For every native renderer; `render.mjs` has the
// same for the browser. Valid C11 and C++17.

#include "../nb_visual.h"
#include "../nb_host_core.h"
#include <math.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#define NB_BT_MAX_W 256
#define NB_BT_MAX_H 192
// Steps of 255 a channel may differ from the sum: the averages, the stretch and ten bits a pass
// leave that much on the hard edges of the pages below.
#define NB_BT_TOLERANCE 3

// The target drawn into. Odd sides end in texels that are cut off.
static int nb_bt_w = NB_BT_MAX_W, nb_bt_h = NB_BT_MAX_H;

typedef struct {
  NbCmdWire cmds[32];
  NbQuad quads[256];
  NbSidecarEntry entries[16];
  NbSidecarStop stops[32];
  NbVisual visual[10];
  uint16_t visual_count;
  uint32_t cmd_count, quad_count, entry_count, stop_count, caps, icon_epoch, frame_id, clear;
} NbBlurTest;

typedef struct {
  uint8_t px[NB_BT_MAX_W * NB_BT_MAX_H * 4];
} NbBlurShot;

static uint32_t nb_bt_bits(float v) {
  uint32_t bits;
  memcpy(&bits, &v, sizeof(bits));
  return bits;
}

static NbCmdWire *nb_bt_cmd(NbBlurTest *t, uint32_t tag) {
  NbCmdWire *cmd = &t->cmds[t->cmd_count++];
  memset(cmd, 0, sizeof(*cmd));
  cmd->tag = tag;
  return cmd;
}

static NbSidecarEntry *nb_bt_entry(NbBlurTest *t, uint32_t kind, uint32_t cap) {
  NbSidecarEntry *entry = &t->entries[t->entry_count++];
  memset(entry, 0, sizeof(*entry));
  entry->cmd_ordinal = t->cmd_count;
  entry->kind = kind;
  t->caps |= cap;
  return entry;
}

static void nb_bt_add_quad(NbBlurTest *t, int x, int y, int w, int h, uint32_t rgba) {
  NbQuad *quad = &t->quads[t->quad_count++];
  memset(quad, 0, sizeof(*quad));
  quad->x = (float)x;
  quad->y = (float)y;
  quad->w = (float)w;
  quad->h = (float)h;
  quad->fill_rgba = rgba;
}

static void nb_bt_quad(NbBlurTest *t, int x, int y, int w, int h, uint32_t rgba) {
  NbCmdWire *cmd = nb_bt_cmd(t, NB_CMD_DRAW_QUAD_RANGE);
  cmd->w1 = t->quad_count;
  cmd->w2 = 1U;
  nb_bt_add_quad(t, x, y, w, h, rgba);
}

enum { NB_BT_TILES, NB_BT_OPPOSITE, NB_BT_RIM, NB_BT_WHITE };

// Tiles of 16 px in colours that have nothing to do with each other, or in their opposites. Or
// white, with a dark pixel at the left and at the right.
static void nb_bt_page(NbBlurTest *t, int page) {
  uint32_t seed = 7U, frame_id = t->frame_id;
  const int opposite = page == NB_BT_OPPOSITE;
  memset(t, 0, sizeof(*t));
  t->frame_id = frame_id;
  t->clear = 0xFFFFFFFFU;
  if (page == NB_BT_RIM) {
    nb_bt_quad(t, 0, 0, 1, nb_bt_h, 0xFF000000U);
    nb_bt_quad(t, nb_bt_w - 1, 0, 1, nb_bt_h, 0xFF000000U);
  }
  if (page >= NB_BT_RIM) return;
  nb_bt_cmd(t, NB_CMD_DRAW_QUAD_RANGE)->w2 = 16U * 12U;
  for (int i = 0; i < 16 * 12; i++) {
    seed = seed * 1664525U + 1013904223U;
    nb_bt_add_quad(t, i % 16 * 16, i / 16 * 16, 16, 16,
                   0xFF000000U | ((opposite ? ~seed : seed) >> 8));
  }
}

// The entry `BackdropBlur::behind` makes for the same box, and its quad with a flat red fill.
static NbBackdropBlur nb_bt_blur(NbBlurTest *t, int x, int y, int w, int h, float sigma,
                                 float opacity, uint32_t tint, uint64_t key) {
  const int reach = (int)ceilf(3.0f * sigma);
  int step = 1;
  while (step < 16 && sigma > (float)(4 * step)) step *= 2;
  int x0 = x - reach < 0 ? 0 : (x - reach) / step * step;
  int y0 = y - reach < 0 ? 0 : (y - reach) / step * step;
  int x1 = (x + w + reach + step - 1) / step * step;
  int y1 = (y + h + reach + step - 1) / step * step;
  if (x1 > nb_bt_w) x1 = nb_bt_w;
  if (y1 > nb_bt_h) y1 = nb_bt_h;
  NbSidecarEntry *entry = nb_bt_entry(t, NB_EXT_BACKDROP_BLUR, NB_CAP_BACKDROP_BLUR);
  entry->p[0] = nb_bt_bits(sigma);
  entry->p[1] = (uint32_t)x0;
  entry->p[2] = (uint32_t)y0;
  entry->p[3] = (uint32_t)(x1 - x0);
  entry->p[4] = (uint32_t)(y1 - y0);
  entry->p[5] = (uint32_t)step | ((uint32_t)lroundf(opacity * 65535.0f) << 16);
  entry->p[6] = tint;
  entry->p[7] = (uint32_t)key;
  entry->p[8] = (uint32_t)(key >> 32);
  nb_bt_quad(t, x, y, w, h, 0xFF0000FFU);
  NbBackdropBlur blur;
  if (!nb_read_backdrop_blur(entry, (uint32_t)nb_bt_w, (uint32_t)nb_bt_h, &blur)) {
    fprintf(stderr, "backdrop blur: the test made a bad entry\n");
    exit(1);
  }
  return blur;
}

static void nb_bt_clip(NbBlurTest *t, int x, int y, int w, int h, float radius) {
  if (radius > 0.0f) {
    const float box[4] = {(float)x, (float)y, (float)w, (float)h};
    NbSidecarEntry *entry = nb_bt_entry(t, NB_EXT_ROUNDED_CLIP, NB_CAP_ROUNDED_CLIP);
    for (int i = 0; i < 4; i++) {
      entry->p[i] = nb_bt_bits(box[i]);
      entry->p[4 + i] = nb_bt_bits(radius);
    }
  }
  NbCmdWire *cmd = nb_bt_cmd(t, NB_CMD_PUSH_CLIP);
  cmd->w1 = (uint32_t)x;
  cmd->w2 = (uint32_t)y;
  cmd->w3 = (uint32_t)w;
  cmd->w4 = (uint32_t)h;
}

static int32_t nb_bt_submit(NbBlurTest *t, int64_t target) {
  static uint8_t base[64 + sizeof(t->cmds) + sizeof(t->quads)];
  static uint8_t side[sizeof(NbSidecarHeader) + sizeof(t->entries) + sizeof(t->stops) + sizeof(t->visual)];
  const size_t entry_bytes = t->entry_count * sizeof(NbSidecarEntry);
  const size_t stop_bytes = t->stop_count * sizeof(NbSidecarStop);
  NbFrameHeader h;
  NbSidecarHeader s;
  memset(&h, 0, sizeof(h));
  memset(&s, 0, sizeof(s));
  h.magic = NB_FRAME_MAGIC;
  h.version = NB_FRAME_VERSION;
  h.flags = 1U;
  h.frame_id = ++t->frame_id;
  h.clear_rgba = t->clear;
  h.viewport_w_px = (uint32_t)nb_bt_w;
  h.viewport_h_px = (uint32_t)nb_bt_h;
  h.scale_factor = 1.0f;
  h.cmd_count = t->cmd_count;
  h.quad_count = t->quad_count;
  h.cmd_offset = (uint32_t)sizeof(h);
  h.quad_offset = h.cmd_offset + t->cmd_count * (uint32_t)sizeof(NbCmdWire);
  h.total_bytes = h.quad_offset + t->quad_count * (uint32_t)sizeof(NbQuad);
  memcpy(base, &h, sizeof(h));
  memcpy(base + h.cmd_offset, t->cmds, t->cmd_count * sizeof(NbCmdWire));
  memcpy(base + h.quad_offset, t->quads, t->quad_count * sizeof(NbQuad));
  s.magic = NB_SIDECAR_MAGIC;
  s.version = NB_SIDECAR_VERSION;
  s.frame_id = h.frame_id;
  s.required_caps = t->caps;
  s.icon_epoch = t->icon_epoch;
  s.entry_count = t->entry_count;
  s.stop_count = t->stop_count;
  s.flags = t->visual_count;
  s.total_bytes = (uint32_t)(sizeof(s) + entry_bytes + stop_bytes + s.flags*sizeof(NbVisual));
  memcpy(side + sizeof(s) + entry_bytes + stop_bytes, t->visual, s.flags*sizeof(NbVisual));
  memcpy(side, &s, sizeof(s));
  memcpy(side + sizeof(s), t->entries, entry_bytes);
  memcpy(side + sizeof(s) + entry_bytes, t->stops, stop_bytes);
  return nb_host_offscreen_submit_ext(target, base, (int32_t)h.total_bytes,
                                      t->entry_count != 0U ? side : NULL,
                                      t->entry_count != 0U ? (int32_t)s.total_bytes : 0);
}

static int nb_bt_draw(NbBlurTest *t, int64_t target, NbBlurShot *out) {
  const int32_t bytes = nb_bt_w * nb_bt_h * 4;
  return nb_bt_submit(t, target) == NB_SUBMIT_ACCEPTED &&
         nb_host_offscreen_read_rgba(target, out->px, bytes) == bytes;
}

static double nb_bt_linear(double v) {
  return v <= 0.04045 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4);
}

static double nb_bt_srgb(double v) {
  return v <= 0.0031308 ? v * 12.92 : 1.055 * pow(v, 1.0 / 2.4) - 0.055;
}

typedef struct {
  double px[NB_BT_MAX_W * NB_BT_MAX_H * 3];
} NbBlurSum;

// One direction of the Gaussian over `size` pixels from `low`, `next` values apart, for the pixels
// `at` to `end` of one line. The first and the last texel go on past the source, before the blur and
// after it: beyond their middle nothing changes, and what lies beyond the source is the mean of the
// pixels they cover.
static void nb_bt_sum_along(const double *from, double *to, int next, int low, int size, int step,
                            double sigma, int at, int end) {
  const int high = low + size, last = (high - 1) / step * step;
  const int reach = (int)ceil(4.0 * sigma), first = low + step < high ? low + step : high;
  double before = 0.0, after = 0.0;
  for (int i = low; i < first; i++) before += from[i * next] / (first - low);
  for (int i = last; i < high; i++) after += from[i * next] / (high - last);
  for (; at < end; at++) {
    const double middle = fmin(last + step / 2.0, fmax(low + step / 2.0, at + 0.5)) - 0.5;
    double sum = 0.0, total = 0.0;
    for (int i = (int)middle - reach; i <= (int)middle + reach + 1; i++) {
      const double weight = exp(-(i - middle) * (i - middle) / (2.0 * sigma * sigma));
      sum += (i < low ? before : i >= high ? after : from[i * next]) * weight;
      total += weight;
    }
    to[at * next] = sum / total;
  }
}

// The Gaussian of `b` over `behind`, for the pixels of the box.
static void nb_bt_sum(const NbBlurShot *behind, const NbBackdropBlur *b, const int box[4],
                      NbBlurSum *out) {
  static double page[NB_BT_MAX_W * NB_BT_MAX_H * 3], rows[NB_BT_MAX_W * NB_BT_MAX_H * 3];
  const int right = (int)fmin(box[0] + box[2], nb_bt_w), below = (int)fmin(box[1] + box[3], nb_bt_h);
  for (int i = 0; i < nb_bt_w * nb_bt_h; i++) {
    for (int c = 0; c < 3; c++) page[3 * i + c] = behind->px[4 * i + c] / 255.0;
  }
  for (int c = 0; c < 3; c++) {
    for (int y = b->y; y < b->y + b->h; y++) {
      const int line = y * nb_bt_w * 3 + c;
      nb_bt_sum_along(page + line, rows + line, 3, b->x, b->w, (int)b->step, b->sigma, box[0], right);
    }
    for (int x = box[0]; x < right; x++) {
      const int line = x * 3 + c;
      nb_bt_sum_along(rows + line, out->px + line, nb_bt_w * 3, b->y, b->h, (int)b->step, b->sigma,
                      box[1], below);
    }
  }
}

// What pixel (x, y) shows: `sum`, the tint over it, and all of it over `behind` at the opacity of
// `b`, in linear light as every other box.
static void nb_bt_want(const NbBlurSum *sum, const NbBlurShot *behind, const NbBackdropBlur *b,
                       int x, int y, double out[3]) {
  for (int c = 0; c < 3; c++) {
    const double tint = (double)b->tint[3];
    const double color =
        sum->px[(y * nb_bt_w + x) * 3 + c] * (1.0 - tint) + (double)b->tint[c] * tint;
    const double under = behind->px[(y * nb_bt_w + x) * 4 + c] / 255.0;
    out[c] = 255.0 * nb_bt_srgb(nb_bt_linear(color) * (double)b->opacity +
                                nb_bt_linear(under) * (1.0 - (double)b->opacity));
  }
}

// How far `shot` is from the sum anywhere in the box, and from `behind` anywhere else.
static int nb_bt_compare(const char *name, const NbBlurShot *shot, const NbBlurShot *behind,
                         const NbBackdropBlur *b, int x, int y, int w, int h) {
  static NbBlurSum sum;
  const int box[4] = {x, y, w, h};
  double most = 0.0, total = 0.0;
  nb_bt_sum(behind, b, box, &sum);
  for (int py = 0; py < nb_bt_h; py++) {
    for (int px = 0; px < nb_bt_w; px++) {
      const uint8_t *got = &shot->px[(py * nb_bt_w + px) * 4];
      double want[3];
      if (px >= x && px < x + w && py >= y && py < y + h) {
        nb_bt_want(&sum, behind, b, px, py, want);
      } else if (memcmp(got, &behind->px[(py * nb_bt_w + px) * 4], 4) != 0) {
        fprintf(stderr, "backdrop blur %s: drew outside the box at (%d,%d)\n", name, px, py);
        return 0;
      } else {
        continue;
      }
      for (int c = 0; c < 3; c++) {
        const double off = fabs((double)got[c] - want[c]);
        total += off;
        most = fmax(most, off);
      }
    }
  }
  if (most <= NB_BT_TOLERANCE) return 1;
  fprintf(stderr, "backdrop blur %s: off by up to %.2f and %.2f on average\n", name, most,
          total / (3.0 * w * h));
  return 0;
}

#define NB_BT_CHECK(cond)                                                       \
  do {                                                                          \
    if (!(cond)) {                                                              \
      fprintf(stderr, "backdrop blur: line %d: %s\n", __LINE__, #cond);         \
      ok = 0;                                                                   \
    }                                                                           \
  } while (0)

// Every step the encoder picks, in the middle and at two corners of a target of this size.
static int nb_bt_check_sigmas(int64_t app, int w, int h) {
  static const float sigmas[] = {0.4f, 1.5f, 4.0f, 7.0f, 12.0f, 20.0f, 30.0f, 48.0f, 90.0f};
  static const int boxes[][4] = {{70, 50, 90, 70}, {0, 0, 61, 47}, {181, 121, 75, 71}};
  static NbBlurTest t;
  static NbBlurShot page, shot;
  uint64_t key = 1U;
  nb_bt_w = w;
  nb_bt_h = h;
  const int64_t target = nb_host_offscreen_create(app, w, h);
  int ok = target != 0;
  for (int kind = NB_BT_TILES; ok && kind <= NB_BT_WHITE; kind++) {
    if (kind == NB_BT_OPPOSITE) continue;
    nb_bt_page(&t, kind);
    NB_BT_CHECK(nb_bt_draw(&t, target, &page));
    for (size_t s = 0; s < sizeof(sigmas) / sizeof(sigmas[0]); s++) {
      for (size_t i = 0; i < 3; i++) {
        const int *b = boxes[i];
        char name[64];
        nb_bt_page(&t, kind);
        const NbBackdropBlur blur =
            nb_bt_blur(&t, b[0], b[1], b[2], b[3], sigmas[s], 1.0f, 0U, key++);
        snprintf(name, sizeof(name), "sigma %.1f step %u box %d page %d of %d", (double)sigmas[s],
                 blur.step, (int)i, kind, w);
        NB_BT_CHECK(nb_bt_draw(&t, target, &shot));
        if (kind == NB_BT_WHITE) {
          NB_BT_CHECK(memcmp(&shot, &page, (size_t)(w * h * 4)) == 0);
        } else {
          NB_BT_CHECK(nb_bt_compare(name, &shot, &page, &blur, b[0], b[1], b[2], b[3]));
        }
      }
    }
  }
  nb_host_offscreen_destroy(target);
  nb_bt_w = NB_BT_MAX_W;
  nb_bt_h = NB_BT_MAX_H;
  return ok;
}

// `fail` has the `n`th thing the renderer makes for a blur from now on fail, or none for -1. It
// answers whether the last one asked for did.
static int check_backdrop_blur_pixels(int64_t app, int (*fail)(int n)) {
  static NbBlurTest t;
  static NbBlurShot page, shot, other, under;
  static NbBlurSum sum;
  int ok = nb_bt_check_sigmas(app, NB_BT_MAX_W, NB_BT_MAX_H);
  ok &= nb_bt_check_sigmas(app, NB_BT_MAX_W - 9, NB_BT_MAX_H - 7);
  const int64_t target = nb_host_offscreen_create(app, NB_BT_MAX_W, NB_BT_MAX_H);
  uint64_t key = 1U;
  if (target == 0) return 0;
  nb_bt_page(&t, 0);
  NB_BT_CHECK(nb_bt_draw(&t, target, &page));

  // A source smaller than the box ends inside it, and goes on there.
  nb_bt_page(&t, 0);
  NbBackdropBlur blur = nb_bt_blur(&t, 70, 50, 90, 70, 5.0f, 1.0f, 0U, key++);
  const uint32_t inner[4] = {90U, 60U, 30U, 22U};
  memcpy(&t.entries[0].p[1], inner, sizeof(inner));
  NB_BT_CHECK(nb_read_backdrop_blur(&t.entries[0], NB_BT_MAX_W, NB_BT_MAX_H, &blur));
  NB_BT_CHECK(nb_bt_draw(&t, target, &shot));
  NB_BT_CHECK(nb_bt_compare("of a small source", &shot, &page, &blur, 70, 50, 90, 70));

  // The tint lies over the blur, and the opacity takes both back.
  nb_bt_page(&t, 0);
  blur = nb_bt_blur(&t, 70, 50, 90, 70, 9.0f, 0.5f, 0x80F0E0D0U, key++);
  NB_BT_CHECK(nb_bt_draw(&t, target, &shot));
  NB_BT_CHECK(nb_bt_compare("tint and opacity", &shot, &page, &blur, 70, 50, 90, 70));

  // The same key shows the same blur, though the page is another one by now and so is the tint: it
  // was not blurred again. A new key takes up the page.
  nb_bt_page(&t, 1);
  NB_BT_CHECK(nb_bt_draw(&t, target, &other));
  nb_bt_page(&t, 0);
  blur = nb_bt_blur(&t, 70, 50, 90, 70, 9.0f, 1.0f, 0U, key);
  NB_BT_CHECK(nb_bt_draw(&t, target, &shot));
  for (int pass = 0; pass < 2; pass++) {
    nb_bt_page(&t, 1);
    blur = nb_bt_blur(&t, 70, 50, 90, 70, 9.0f, 1.0f, 0x4000F020U, key + (uint64_t)pass);
    NB_BT_CHECK(nb_bt_draw(&t, target, &shot));
    const int box[4] = {100, 100, 1, 1};
    double want[2][3];
    nb_bt_sum(&page, &blur, box, &sum);
    nb_bt_want(&sum, &page, &blur, 100, 100, want[0]);
    nb_bt_sum(&other, &blur, box, &sum);
    nb_bt_want(&sum, &other, &blur, 100, 100, want[1]);
    double off[2] = {0.0, 0.0};
    for (int c = 0; c < 3; c++) {
      const double got = shot.px[(100 * NB_BT_MAX_W + 100) * 4 + c];
      off[0] = fmax(off[0], fabs(got - want[0][c]));
      off[1] = fmax(off[1], fabs(got - want[1][c]));
    }
    NB_BT_CHECK(off[pass] <= NB_BT_TOLERANCE && off[1 - pass] > 3 * NB_BT_TOLERANCE);
  }
  key += 2U;

  // A frame without the blur keeps nothing of it.
  nb_bt_page(&t, 0);
  NB_BT_CHECK(nb_bt_draw(&t, target, &shot) && memcmp(&shot, &page, sizeof(page)) == 0);
  nb_bt_page(&t, 0);
  blur = nb_bt_blur(&t, 70, 50, 90, 70, 9.0f, 1.0f, 0U, key - 1U);
  NB_BT_CHECK(nb_bt_draw(&t, target, &shot));
  NB_BT_CHECK(nb_bt_compare("after a frame without", &shot, &page, &blur, 70, 50, 90, 70));

  // A panel over another one blurs it too.
  nb_bt_page(&t, 0);
  nb_bt_blur(&t, 30, 30, 120, 90, 6.0f, 1.0f, 0x40000000U, key);
  NB_BT_CHECK(nb_bt_draw(&t, target, &under));
  nb_bt_page(&t, 0);
  nb_bt_blur(&t, 30, 30, 120, 90, 6.0f, 1.0f, 0x40000000U, key++);
  blur = nb_bt_blur(&t, 90, 70, 120, 90, 6.0f, 1.0f, 0U, key++);
  NB_BT_CHECK(nb_bt_draw(&t, target, &shot));
  NB_BT_CHECK(nb_bt_compare("over a blur", &shot, &under, &blur, 90, 70, 120, 90));

  // Two in one place stay apart when only the upper one changes, and a new step is a new blur.
  for (int pass = 0; pass < 2; pass++) {
    nb_bt_page(&t, 0);
    nb_bt_blur(&t, 64, 48, 90, 70, 2.0f, 1.0f, 0x800000FFU, key);
    blur = nb_bt_blur(&t, 64, 48, 90, 70, 2.0f, 1.0f, pass ? 0x40000000U : 0U, key + 1U);
    NB_BT_CHECK(nb_bt_draw(&t, target, &shot));
  }
  nb_bt_page(&t, 0);
  nb_bt_blur(&t, 64, 48, 90, 70, 2.0f, 1.0f, 0x800000FFU, key);
  NB_BT_CHECK(nb_bt_draw(&t, target, &under));
  NB_BT_CHECK(nb_bt_compare("in the place of another", &shot, &under, &blur, 64, 48, 90, 70));
  for (int pass = 0; pass < 2; pass++) {
    nb_bt_page(&t, 0);
    blur = nb_bt_blur(&t, 0, 0, 90, 70, 4.0f, 1.0f, 0U, key + 2U);
    if (pass != 0) blur.step = t.entries[0].p[5] = 2U;
    t.entries[0].p[5] |= 0xFFFF0000U;
    NB_BT_CHECK(nb_bt_draw(&t, target, pass != 0 ? &shot : &other));
  }
  NB_BT_CHECK(memcmp(&shot, &other, sizeof(shot)) != 0);
  NB_BT_CHECK(nb_bt_compare("of another step", &shot, &page, &blur, 0, 0, 90, 70));
  key += 3U;

  // Under a rounded clip, what is drawn after the blur is still cut by it. The clip goes on in a
  // render pass of its own where a renderer has to end one for the blur.
  nb_bt_page(&t, 0);
  nb_bt_clip(&t, 40, 40, 100, 80, 30.0f);
  nb_bt_quad(&t, 0, 0, 256, 192, 0xFF20C040U);
  nb_bt_quad(&t, 0, 60, 256, 30, 0xFF2040C0U);
  nb_bt_cmd(&t, NB_CMD_POP_CLIP);
  NB_BT_CHECK(nb_bt_draw(&t, target, &under));
  nb_bt_page(&t, 0);
  nb_bt_clip(&t, 40, 40, 100, 80, 30.0f);
  nb_bt_blur(&t, 20, 20, 200, 150, 5.0f, 1.0f, 0U, key++);
  nb_bt_quad(&t, 0, 0, 256, 192, 0xFF20C040U);
  nb_bt_quad(&t, 0, 60, 256, 30, 0xFF2040C0U);
  nb_bt_cmd(&t, NB_CMD_POP_CLIP);
  NB_BT_CHECK(nb_bt_draw(&t, target, &shot));
  for (int i = 0; i < NB_BT_MAX_W * NB_BT_MAX_H; i++) {
    // A pixel on the round edge shows a little of what is under it.
    const int x = i % NB_BT_MAX_W, y = i / NB_BT_MAX_W;
    const double dx = fmax(fmax(70.0 - x - 0.5, x + 0.5 - 110.0), 0.0);
    const double dy = fmax(fmax(70.0 - y - 0.5, y + 0.5 - 90.0), 0.0);
    if (fabs(sqrt(dx * dx + dy * dy) - 30.0) > 1.0 &&
        memcmp(&shot.px[4 * i], &under.px[4 * i], 4) != 0) {
      fprintf(stderr, "backdrop blur: the clip is lost at (%d,%d)\n", x, y);
      ok = 0;
      break;
    }
  }

  // The limits: four in a packet and two windows of source.
  nb_bt_page(&t, 0);
  for (int i = 0; i < 4; i++) nb_bt_blur(&t, 10 + 50 * i, 20, 40, 40, 2.0f, 1.0f, 0U, key++);
  NB_BT_CHECK(nb_bt_submit(&t, target) == NB_SUBMIT_ACCEPTED);
  nb_bt_blur(&t, 210, 20, 40, 40, 2.0f, 1.0f, 0U, key++);
  NB_BT_CHECK(nb_bt_submit(&t, target) == NB_SUBMIT_UNSUPPORTED_FEATURE);
  nb_bt_page(&t, 0);
  for (int i = 0; i < 2; i++) nb_bt_blur(&t, 0, 0, 256, 192, 60.0f, 1.0f, 0U, key++);
  NB_BT_CHECK(nb_bt_submit(&t, target) == NB_SUBMIT_ACCEPTED);
  nb_bt_blur(&t, 0, 0, 9, 9, 1.0f, 1.0f, 0U, key++);
  NB_BT_CHECK(nb_bt_submit(&t, target) == NB_SUBMIT_UNSUPPORTED_FEATURE);
  nb_bt_page(&t, 0);
  nb_bt_blur(&t, 70, 50, 90, 70, 9.0f, 1.0f, 0U, key++);
  t.entries[0].p[5] = 3U;
  NB_BT_CHECK(nb_bt_submit(&t, target) == NB_SUBMIT_UNSUPPORTED_FEATURE);

  // Texels so large that averaging them blurs more than is asked for, and a window that shows
  // through, which has no ground to blur.
  nb_bt_page(&t, 0);
  nb_bt_blur(&t, 0, 0, 90, 70, 1.9f, 1.0f, 0U, key++);
  t.entries[0].p[5] = 4U;
  NB_BT_CHECK(nb_bt_submit(&t, target) == NB_SUBMIT_UNSUPPORTED_FEATURE);
  t.entries[0].p[0] = nb_bt_bits(2.0f);
  NB_BT_CHECK(nb_bt_draw(&t, target, &shot));
  t.clear =0xFEFFFFFFU;
  NB_BT_CHECK(nb_bt_submit(&t, target) == NB_SUBMIT_UNSUPPORTED_FEATURE);

  // Whatever cannot be made for a blur leaves its panel flat, and the frame is taken as it is.
  // Another size each time, so that nothing of the last one will do.
  for (int n = 0, failed = 1; failed; n++) {
    nb_bt_page(&t, 0);
    nb_bt_quad(&t, 70, 50, 90, 70 + n, 0xFF0000FFU);
    NB_BT_CHECK(nb_bt_draw(&t, target, &other));
    for (int pass = 0; pass < 2; pass++) {
      nb_bt_page(&t, 0);
      blur = nb_bt_blur(&t, 70, 50, 90, 70 + n, 12.0f, 1.0f, 0U, key + (uint64_t)pass);
      fail(pass == 0 ? n : -1);
      NB_BT_CHECK(nb_bt_draw(&t, target, &shot));
      if (pass == 0) failed = fail(-1);
      if (pass == 0 && failed) {
        NB_BT_CHECK(memcmp(&shot, &other, sizeof(shot)) == 0);
      } else {
        NB_BT_CHECK(nb_bt_compare("after a failure", &shot, &page, &blur, 70, 50, 90, 70 + n));
      }
    }
    key += 2U;
    NB_BT_CHECK(n >= 3 || failed);
  }
  nb_host_offscreen_destroy(target);
  return ok;
}

#endif // NB_TEST_BACKDROP_BLUR_PIXELS_H
