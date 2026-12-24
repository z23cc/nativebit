#ifndef NB_TEST_BACKDROP_BLUR_PIXELS_H
#define NB_TEST_BACKDROP_BLUR_PIXELS_H

// Draws NB_EXT_BACKDROP_BLUR entries into an offscreen target and compares every pixel with a
// Gaussian summed here over the page's sRGB values. For every native renderer; `render.mjs` has the
// same for the browser. Valid C11 and C++17.

#include "../nb_backdrop_blur.h"
#include "../nb_host_core.h"
#include <math.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#define NB_BT_W 256
#define NB_BT_H 192
#define NB_BT_BYTES (NB_BT_W * NB_BT_H * 4)
// Steps of 255 a channel may differ from the sum: the averages, the stretch and ten bits a pass
// leave that much on the hard edges of the page below. Within a texel of the edge of the source,
// where a texel repeats and not a pixel, it is more.
#define NB_BT_TOLERANCE 3
#define NB_BT_EDGE_TOLERANCE 8

typedef struct {
  NbCmdWire cmds[32];
  NbQuad quads[256];
  NbSidecarEntry entries[16];
  uint32_t cmd_count, quad_count, entry_count, caps, frame_id;
} NbBlurTest;

typedef struct {
  uint8_t px[NB_BT_BYTES];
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

// Tiles of 16 px in colours that have nothing to do with each other, or in their opposites.
static void nb_bt_page(NbBlurTest *t, int opposite) {
  uint32_t seed = 7U, frame_id = t->frame_id;
  memset(t, 0, sizeof(*t));
  t->frame_id = frame_id;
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
  if (x1 > NB_BT_W) x1 = NB_BT_W;
  if (y1 > NB_BT_H) y1 = NB_BT_H;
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
  if (!nb_read_backdrop_blur(entry, NB_BT_W, NB_BT_H, &blur)) {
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
  static uint8_t side[sizeof(NbSidecarHeader) + sizeof(t->entries)];
  NbFrameHeader h;
  NbSidecarHeader s;
  memset(&h, 0, sizeof(h));
  memset(&s, 0, sizeof(s));
  h.magic = NB_FRAME_MAGIC;
  h.version = NB_FRAME_VERSION;
  h.flags = 1U;
  h.frame_id = ++t->frame_id;
  h.clear_rgba = 0xFFFFFFFFU;
  h.viewport_w_px = NB_BT_W;
  h.viewport_h_px = NB_BT_H;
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
  s.entry_count = t->entry_count;
  s.total_bytes = (uint32_t)(sizeof(s) + t->entry_count * sizeof(NbSidecarEntry));
  memcpy(side, &s, sizeof(s));
  memcpy(side + sizeof(s), t->entries, t->entry_count * sizeof(NbSidecarEntry));
  return nb_host_offscreen_submit_ext(target, base, (int32_t)h.total_bytes,
                                      t->entry_count != 0U ? side : NULL,
                                      t->entry_count != 0U ? (int32_t)s.total_bytes : 0);
}

static int nb_bt_draw(NbBlurTest *t, int64_t target, NbBlurShot *out) {
  return nb_bt_submit(t, target) == NB_SUBMIT_ACCEPTED &&
         nb_host_offscreen_read_rgba(target, out->px, NB_BT_BYTES) == NB_BT_BYTES;
}

static double nb_bt_linear(double v) {
  return v <= 0.04045 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4);
}

static double nb_bt_srgb(double v) {
  return v <= 0.0031308 ? v * 12.92 : 1.055 * pow(v, 1.0 / 2.4) - 0.055;
}

typedef struct {
  double px[NB_BT_W * NB_BT_H * 3];
} NbBlurSum;

// One direction of the Gaussian of `b` over the pixels of its source, whose edges repeat.
static void nb_bt_sum_along(const double *from, double *to, const NbBackdropBlur *b, int dx, int dy) {
  double weights[1025]; // four deviations of 128 px to either side
  const int reach = (int)ceil(4.0 * (double)b->sigma);
  double total = 0.0;
  for (int i = -reach; i <= reach; i++) {
    weights[i + reach] = exp(-(double)(i * i) / (2.0 * (double)b->sigma * (double)b->sigma));
    total += weights[i + reach];
  }
  for (int y = b->y; y < b->y + b->h; y++) {
    for (int x = b->x; x < b->x + b->w; x++) {
      double sum[3] = {0.0, 0.0, 0.0};
      for (int i = -reach; i <= reach; i++) {
        int px = x + dx * i, py = y + dy * i;
        px = px < b->x ? b->x : px >= b->x + b->w ? b->x + b->w - 1 : px;
        py = py < b->y ? b->y : py >= b->y + b->h ? b->y + b->h - 1 : py;
        for (int c = 0; c < 3; c++) {
          sum[c] += from[(py * NB_BT_W + px) * 3 + c] * weights[i + reach];
        }
      }
      for (int c = 0; c < 3; c++) to[(y * NB_BT_W + x) * 3 + c] = sum[c] / total;
    }
  }
}

static void nb_bt_sum(const NbBlurShot *behind, const NbBackdropBlur *b, NbBlurSum *out) {
  static double page[NB_BT_W * NB_BT_H * 3], rows[NB_BT_W * NB_BT_H * 3];
  for (int i = 0; i < NB_BT_W * NB_BT_H; i++) {
    for (int c = 0; c < 3; c++) page[3 * i + c] = behind->px[4 * i + c] / 255.0;
  }
  nb_bt_sum_along(page, rows, b, 1, 0);
  nb_bt_sum_along(rows, out->px, b, 0, 1);
}

// What pixel (x, y) shows: `sum`, the tint over it, and all of it over `behind` at the opacity of
// `b`, in linear light as every other box.
static void nb_bt_want(const NbBlurSum *sum, const NbBlurShot *behind, const NbBackdropBlur *b,
                       int x, int y, double out[3]) {
  for (int c = 0; c < 3; c++) {
    const double tint = (double)b->tint[3];
    const double color =
        sum->px[(y * NB_BT_W + x) * 3 + c] * (1.0 - tint) + (double)b->tint[c] * tint;
    const double under = behind->px[(y * NB_BT_W + x) * 4 + c] / 255.0;
    out[c] = 255.0 * nb_bt_srgb(nb_bt_linear(color) * (double)b->opacity +
                                nb_bt_linear(under) * (1.0 - (double)b->opacity));
  }
}

// How far `shot` is from the sum anywhere in the box, and from `behind` anywhere else.
static int nb_bt_compare(const char *name, const NbBlurShot *shot, const NbBlurShot *behind,
                         const NbBackdropBlur *b, int x, int y, int w, int h) {
  static NbBlurSum sum;
  double most[2] = {0.0, 0.0}, total = 0.0;
  const int step = (int)b->step;
  nb_bt_sum(behind, b, &sum);
  for (int py = 0; py < NB_BT_H; py++) {
    for (int px = 0; px < NB_BT_W; px++) {
      const uint8_t *got = &shot->px[(py * NB_BT_W + px) * 4];
      double want[3];
      if (px >= x && px < x + w && py >= y && py < y + h) {
        nb_bt_want(&sum, behind, b, px, py, want);
      } else if (memcmp(got, &behind->px[(py * NB_BT_W + px) * 4], 4) != 0) {
        fprintf(stderr, "backdrop blur %s: drew outside the box at (%d,%d)\n", name, px, py);
        return 0;
      } else {
        continue;
      }
      const int edge = px < b->x + step || py < b->y + step || px >= b->x + b->w - step ||
                       py >= b->y + b->h - step;
      for (int c = 0; c < 3; c++) {
        const double off = fabs((double)got[c] - want[c]);
        total += off;
        most[edge] = fmax(most[edge], off);
      }
    }
  }
  if (most[0] <= NB_BT_TOLERANCE && most[1] <= NB_BT_EDGE_TOLERANCE) return 1;
  fprintf(stderr, "backdrop blur %s: off by up to %.2f, %.2f at the edge and %.2f on average\n",
          name, most[0], most[1], total / (3.0 * w * h));
  return 0;
}

#define NB_BT_CHECK(cond)                                                       \
  do {                                                                          \
    if (!(cond)) {                                                              \
      fprintf(stderr, "backdrop blur: line %d: %s\n", __LINE__, #cond);         \
      ok = 0;                                                                   \
    }                                                                           \
  } while (0)

static int check_backdrop_blur_pixels(int64_t app) {
  static NbBlurTest t;
  static NbBlurShot page, shot, other, under;
  static NbBlurSum sum;
  const int64_t target = nb_host_offscreen_create(app, NB_BT_W, NB_BT_H);
  int ok = target != 0;
  uint64_t key = 1U;
  if (!ok) return 0;
  nb_bt_page(&t, 0);
  NB_BT_CHECK(nb_bt_draw(&t, target, &page));

  // Every step the encoder picks, in the middle and at two corners of the window.
  static const float sigmas[] = {0.4f, 1.5f, 4.0f, 7.0f, 12.0f, 20.0f, 30.0f, 48.0f, 90.0f};
  static const int boxes[][4] = {{70, 50, 90, 70}, {0, 0, 61, 47}, {181, 121, 75, 71}};
  for (size_t s = 0; s < sizeof(sigmas) / sizeof(sigmas[0]); s++) {
    for (size_t i = 0; i < 3; i++) {
      const int *b = boxes[i];
      char name[64];
      nb_bt_page(&t, 0);
      const NbBackdropBlur blur =
          nb_bt_blur(&t, b[0], b[1], b[2], b[3], sigmas[s], 1.0f, 0U, key++);
      snprintf(name, sizeof(name), "sigma %.1f step %u box %d", (double)sigmas[s], blur.step,
               (int)i);
      NB_BT_CHECK(nb_bt_draw(&t, target, &shot));
      NB_BT_CHECK(nb_bt_compare(name, &shot, &page, &blur, b[0], b[1], b[2], b[3]));
    }
  }

  // The tint lies over the blur, and the opacity takes both back.
  nb_bt_page(&t, 0);
  NbBackdropBlur blur = nb_bt_blur(&t, 70, 50, 90, 70, 9.0f, 0.5f, 0x80F0E0D0U, key++);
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
    double want[2][3];
    nb_bt_sum(&page, &blur, &sum);
    nb_bt_want(&sum, &page, &blur, 100, 100, want[0]);
    nb_bt_sum(&other, &blur, &sum);
    nb_bt_want(&sum, &other, &blur, 100, 100, want[1]);
    double off[2] = {0.0, 0.0};
    for (int c = 0; c < 3; c++) {
      const double got = shot.px[(100 * NB_BT_W + 100) * 4 + c];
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
  for (int i = 0; i < NB_BT_W * NB_BT_H; i++) {
    // A pixel on the round edge shows a little of what is under it.
    const int x = i % NB_BT_W, y = i / NB_BT_W;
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
  nb_host_offscreen_destroy(target);
  return ok;
}

#endif // NB_TEST_BACKDROP_BLUR_PIXELS_H
