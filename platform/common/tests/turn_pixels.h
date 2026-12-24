#ifndef NB_TEST_TURN_PIXELS_H
#define NB_TEST_TURN_PIXELS_H

// Draws the pictures of `turn_cases.inc` turned, and holds every pixel against what the shapes cover
// of it, counted here point by point. A quarter turn is held against the upright picture with its
// pixels turned, and text, whose shapes only the host knows, against the upright text read between
// its pixels. For every native renderer; include the header of the host with its surfaces first. Valid
// C11 and C++17.

#include "backdrop_blur_pixels.h"
#include "../nb_strokes.h"

#define NB_TT_SIZE 96
// Points to a side of a pixel.
#define NB_TT_POINTS 5
// How much of a pixel, of 1, may differ from the points: an edge is smoothed by its distance, which
// at a corner and in a thin line is not quite the area. Where the edges of two clips cross in a pixel
// it is worst, as the product of both is taken for what they leave.
#define NB_TT_MOST 0.35
#define NB_TT_MEAN 0.006
// How many steps of 255 a channel may differ after a quarter turn. A host says so if its blending
// does not round the same at every place.
#ifndef NB_TT_STEPS
#define NB_TT_STEPS 0
#endif

enum {
  NB_TT_CASE,
  NB_TT_BOX,
  NB_TT_CLIP,
  NB_TT_TURN,
  NB_TT_POP,
  NB_TT_GRADIENT,
  NB_TT_LINE,
  NB_TT_ICON,
  NB_TT_PICTURE,
  NB_TT_TEXT
};

typedef struct {
  int op;
  const char *name;
  double v[12];
} NbTurnStep;

#define CASE(name) {NB_TT_CASE, name, {0}},
#define BOX(...) {NB_TT_BOX, NULL, {__VA_ARGS__}},
#define CLIP(...) {NB_TT_CLIP, NULL, {__VA_ARGS__}},
#define TURN(...) {NB_TT_TURN, NULL, {__VA_ARGS__}},
#define POP(...) {NB_TT_POP, NULL, {__VA_ARGS__}},
#define GRADIENT(...) {NB_TT_GRADIENT, NULL, {__VA_ARGS__}},
#define LINE(...) {NB_TT_LINE, NULL, {__VA_ARGS__}},
#define ICON(...) {NB_TT_ICON, NULL, {__VA_ARGS__}},
#define PICTURE(...) {NB_TT_PICTURE, NULL, {__VA_ARGS__}},
static const NbTurnStep nb_tt_steps[] = {
#include "turn_cases.inc"
    {NB_TT_CASE, NULL, {0}}};
#undef CASE
#undef BOX
#undef CLIP
#undef TURN
#undef POP
#undef GRADIENT
#undef LINE
#undef ICON
#undef PICTURE

// From flat pixels to the window: x * m[0] + y * m[2] + m[4] and x * m[1] + y * m[3] + m[5].
typedef struct {
  double m[6];
} NbTurnMatrix;

static NbTurnMatrix nb_tt_turned(const NbTurnMatrix *around, const double v[12]) {
  const double degree = acos(-1.0) / 180.0, k = tan(v[1] * degree);
  double c = cos(v[0] * degree), s = sin(v[0] * degree);
  if (fmod(v[0], 90.0) == 0.0) {
    c = round(c);
    s = round(s);
  }
  const double own[4] = {c, s, k * c - s, k * s + c}, *m = around->m;
  const double x = v[2] - v[2] * own[0] - v[3] * own[2], y = v[3] - v[2] * own[1] - v[3] * own[3];
  NbTurnMatrix out;
  for (int i = 0; i < 2; i++) {
    out.m[i] = own[0] * m[i] + own[1] * m[2 + i];
    out.m[2 + i] = own[2] * m[i] + own[3] * m[2 + i];
    out.m[4 + i] = x * m[i] + y * m[2 + i] + m[4 + i];
  }
  return out;
}

static void nb_tt_back(const NbTurnMatrix *t, double x, double y, double out[2]) {
  const double *m = t->m, area = m[0] * m[3] - m[1] * m[2];
  x -= m[4];
  y -= m[5];
  out[0] = (x * m[3] - y * m[2]) / area;
  out[1] = (y * m[0] - x * m[1]) / area;
}

typedef struct {
  NbBlurTest t; // the commands of a frame, as the blur test has them
  NbTurnMatrix at[64];
  uint32_t icon, epoch, text;
  uint32_t surface[2];
} NbTurnTest;

static void nb_tt_open(NbTurnTest *t, const NbTurnMatrix *m, const double clip[4]) {
  NbSidecarEntry *entry = nb_bt_entry(&t->t, NB_EXT_TURN, NB_CAP_TURN);
  for (int i = 0; i < 6; i++) entry->p[i] = nb_bt_bits((float)m->m[i]);
  for (int i = 0; i < 4; i++) entry->p[6 + i] = nb_bt_bits((float)clip[i]);
  nb_bt_clip(&t->t, 0, 0, NB_TT_SIZE, NB_TT_SIZE, 0.0f);
}

static NbQuad *nb_tt_quad(NbTurnTest *t, const double v[12], uint32_t fill) {
  nb_bt_quad(&t->t, 0, 0, 0, 0, fill);
  NbQuad *q = &t->t.quads[t->t.quad_count - 1U];
  q->x = (float)v[0];
  q->y = (float)v[1];
  q->w = (float)v[2];
  q->h = (float)v[3];
  return q;
}

static void nb_tt_round(NbQuad *q, double radius) {
  q->r_tl = q->r_tr = q->r_br = q->r_bl = (float)radius;
}

// One frame: `steps` in a group turned as `outer` says, or in none. A round clip and a plain one of
// the window, the same after a quarter turn, cut it.
static int nb_tt_draw(NbTurnTest *t, int64_t target, const NbTurnStep *steps, int count,
                      const double *outer, uint32_t clear, NbBlurShot *out) {
  static const double all[4] = {-1000, -1000, 2000, 2000};
  const uint32_t frame_id = t->t.frame_id;
  const NbTurnMatrix window = {{1, 0, 0, 1, 0, 0}};
  int depth = 0;
  memset(&t->t, 0, sizeof(t->t));
  t->t.frame_id = frame_id;
  t->t.clear = clear;
  nb_bt_clip(&t->t, 2, 2, NB_TT_SIZE - 4, NB_TT_SIZE - 4, 30.0f);
  nb_bt_clip(&t->t, 9, 9, NB_TT_SIZE - 18, NB_TT_SIZE - 18, 0.0f);
  t->at[0] = window;
  if (outer != NULL) {
    t->at[0] = nb_tt_turned(&window, outer);
    nb_tt_open(t, &t->at[0], all);
  }
  for (int i = 0; i < count; i++) {
    const double *v = steps[i].v;
    if (steps[i].op == NB_TT_BOX) {
      NbQuad *q = nb_tt_quad(t, v, (uint32_t)v[5]);
      nb_tt_round(q, v[4]);
      q->border_width = (float)v[6];
      q->border_rgba = (uint32_t)v[7];
      q->shadow_rgba = (uint32_t)v[8];
      q->shadow_blur = (float)v[9];
      q->shadow_offset_x = (float)v[10];
      q->shadow_offset_y = (float)v[11];
    } else if (steps[i].op == NB_TT_CLIP) {
      nb_bt_clip(&t->t, (int)v[0], (int)v[1], (int)v[2], (int)v[3], (float)v[4]);
      t->at[depth + 1] = t->at[depth];
      depth++;
    } else if (steps[i].op == NB_TT_TURN) {
      t->at[depth + 1] = nb_tt_turned(&t->at[depth], v);
      nb_tt_open(t, &t->at[++depth], v + 4);
    } else if (steps[i].op == NB_TT_POP) {
      nb_bt_cmd(&t->t, NB_CMD_POP_CLIP);
      depth--;
    } else if (steps[i].op == NB_TT_GRADIENT) {
      const NbSidecarStop stops[2] = {{0.0f, (uint32_t)v[5]}, {1.0f, (uint32_t)v[6]}};
      NbSidecarEntry *entry = nb_bt_entry(&t->t, NB_EXT_FILL_QUAD, NB_CAP_BOX_FILL);
      entry->p[0] = NB_FILL_LINEAR | (2U << 8);
      entry->p[1] = t->t.stop_count;
      entry->p[2] = nb_bt_bits(0.5f);
      entry->p[3] = nb_bt_bits((float)(1.0 / v[2]));
      memcpy(&t->t.stops[t->t.stop_count], stops, sizeof(stops));
      t->t.stop_count += 2U;
      nb_tt_round(nb_tt_quad(t, v, (uint32_t)v[5]), v[4]);
    } else if (steps[i].op == NB_TT_LINE) {
      const double box[12] = {0, 0, NB_TT_SIZE, NB_TT_SIZE};
      NbSidecarEntry *entry = nb_bt_entry(&t->t, NB_EXT_STROKES, NB_CAP_STROKES);
      NbStroke s;
      memset(&s, 0, sizeof(s));
      for (int k = 0; k < 8; k++) {
        s.p[k] = (float)(v[k % 2] + (v[2 + k % 2] - v[k % 2]) * (k / 2) / 3.0);
      }
      s.width[0] = s.width[1] = (float)v[4];
      s.rgba = (uint32_t)v[5];
      s.ends = v[6] != 0.0 ? NB_STROKE_ROUND_ENDS : 0U;
      entry->p[0] = 1U;
      entry->p[1] = t->t.stop_count;
      entry->p[4] = entry->p[5] = nb_bt_bits(1.0f);
      entry->p[6] = 65535U;
      memcpy(&t->t.stops[t->t.stop_count], &s, sizeof(s));
      t->t.stop_count += NB_STROKE_SLOTS;
      nb_tt_quad(t, box, 0U);
    } else if (steps[i].op == NB_TT_ICON) {
      NbSidecarEntry *entry = nb_bt_entry(&t->t, NB_EXT_ICON_QUAD, NB_CAP_R8_ICON_ATLAS);
      entry->p[0] = t->icon;
      entry->p[1] = (uint32_t)v[4];
      entry->p[2] = 65535U;
      t->t.icon_epoch = t->epoch;
      nb_tt_quad(t, v, 0U);
    } else if (steps[i].op == NB_TT_PICTURE) {
      NbSidecarEntry *entry = nb_bt_entry(&t->t, NB_EXT_SURFACE_QUAD, NB_CAP_OFFSCREEN_SURFACE);
      entry->p[0] = t->surface[0];
      entry->p[1] = t->surface[1];
      entry->p[2] = 65535U;
      nb_tt_round(nb_tt_quad(t, v, 0U), v[4]);
    } else if (steps[i].op == NB_TT_TEXT) {
      if (v[2] != 0.0) {
        const NbSidecarStop stops[2] = {{0.0f, (uint32_t)v[2]}, {1.0f, (uint32_t)v[3]}};
        NbSidecarEntry *entry = nb_bt_entry(&t->t, NB_EXT_FILL_QUAD, NB_CAP_BOX_FILL | NB_CAP_INK_FILL);
        entry->p[0] = NB_FILL_LINEAR | (2U << 8);
        entry->p[1] = t->t.stop_count;
        entry->p[3] = nb_bt_bits(1.0f / 64.0f);
        memcpy(&t->t.stops[t->t.stop_count], stops, sizeof(stops));
        t->t.stop_count += 2U;
      }
      NbCmdWire *cmd = nb_bt_cmd(&t->t, NB_CMD_DRAW_SHAPE);
      cmd->w1 = t->text;
      cmd->w3 = 2U;
      cmd->w4 = nb_bt_bits((float)v[0]);
      cmd->w5 = nb_bt_bits((float)v[1]);
      cmd->w6 = 0xFFFFFFFFU;
      cmd->w7 = 65535U;
    }
  }
  for (int i = outer != NULL ? 0 : 1; i < 3; i++) nb_bt_cmd(&t->t, NB_CMD_POP_CLIP);
  return nb_bt_draw(&t->t, target, out);
}

// How far (x, y) is outside a box, less than nothing inside it.
static double nb_tt_away(const double box[4], double radius, double x, double y) {
  const double dx = fabs(x - box[0] - box[2] / 2) - box[2] / 2 + radius;
  const double dy = fabs(y - box[1] - box[3] / 2) - box[3] / 2 + radius;
  return fmin(fmax(dx, dy), 0.0) + hypot(fmax(dx, 0.0), fmax(dy, 0.0)) - radius;
}

static void nb_tt_over(double on[3], uint32_t rgba, double part) {
  const double alpha = part * (rgba >> 24) / 255.0;
  for (int c = 0; c < 3; c++) {
    on[c] += (nb_bt_linear(((rgba >> (8 * c)) & 0xFFU) / 255.0) - on[c]) * alpha;
  }
}

// What the point (x, y) of the window shows, in linear light on white.
static void nb_tt_point(const NbTurnStep *steps, int count, const double *outer, double x, double y,
                        double on[3]) {
  static const double ring[4] = {2, 2, NB_TT_SIZE - 4, NB_TT_SIZE - 4};
  static const double cut[4] = {9, 9, NB_TT_SIZE - 18, NB_TT_SIZE - 18};
  NbTurnMatrix at[16] = {{{1, 0, 0, 1, 0, 0}}};
  int seen[16], depth = 0;
  double p[2];
  on[0] = on[1] = on[2] = 1.0;
  seen[0] = nb_tt_away(ring, 30, x, y) < 0.0 && nb_tt_away(cut, 0, x, y) < 0.0;
  if (outer != NULL) at[0] = nb_tt_turned(&at[0], outer);
  nb_tt_back(&at[0], x, y, p);
  for (int i = 0; i < count; i++) {
    const double *v = steps[i].v;
    if (steps[i].op == NB_TT_POP) {
      nb_tt_back(&at[--depth], x, y, p);
    } else if (steps[i].op == NB_TT_CLIP) {
      at[depth + 1] = at[depth];
      seen[depth + 1] = seen[depth] && nb_tt_away(v, v[4], p[0], p[1]) < 0.0;
      depth++;
    } else if (steps[i].op == NB_TT_TURN) {
      at[depth + 1] = nb_tt_turned(&at[depth], v);
      nb_tt_back(&at[depth + 1], x, y, p);
      seen[depth + 1] = seen[depth] && nb_tt_away(v + 4, 0, p[0], p[1]) < 0.0;
      depth++;
    } else if (!seen[depth]) {
      continue;
    } else if (steps[i].op == NB_TT_BOX) {
      const double away = nb_tt_away(v, v[4], p[0], p[1]);
      if (away < 0.0) {
        nb_tt_over(on, away < -v[6] ? (uint32_t)v[5] : (uint32_t)v[7], 1.0);
      } else {
        const double from = nb_tt_away(v, v[4], p[0] - v[10], p[1] - v[11]);
        nb_tt_over(on, (uint32_t)v[8],
                   v[9] > 0.0 ? 0.5 * erfc(from / (sqrt(2.0) * v[9])) : from < 0.0 ? 1.0 : 0.0);
      }
    } else if (steps[i].op == NB_TT_LINE) {
      const double dx = v[2] - v[0], dy = v[3] - v[1], length = hypot(dx, dy);
      const double along = ((p[0] - v[0]) * dx + (p[1] - v[1]) * dy) / length;
      const double across = ((p[1] - v[1]) * dx - (p[0] - v[0]) * dy) / length;
      const double past = fmax(fmax(-along, along - length), 0.0);
      if (v[6] != 0.0 ? hypot(across, past) < v[4] / 2 : past == 0.0 && fabs(across) < v[4] / 2) {
        nb_tt_over(on, (uint32_t)v[5], 1.0);
      }
    } else if (nb_tt_away(v, steps[i].op == NB_TT_ICON ? 0.0 : v[4], p[0], p[1]) < 0.0) {
      const double u = (p[0] - v[0]) / v[2], w = (p[1] - v[1]) / v[3];
      if (steps[i].op == NB_TT_ICON) {
        nb_tt_over(on, (uint32_t)v[4], 1.0);
      } else if (steps[i].op == NB_TT_GRADIENT) {
        for (int c = 0; c < 3; c++) {
          const double from = ((uint32_t)v[5] >> (8 * c)) & 0xFFU;
          const double to = ((uint32_t)v[6] >> (8 * c)) & 0xFFU;
          on[c] = nb_bt_linear((from + (to - from) * u) / 255.0);
        }
      } else {
        // Between the middles of the two texels at the seam.
        const double right = fmin(fmax(16.0 * u - 7.5, 0.0), 1.0);
        const double low = fmin(fmax(16.0 * w - 7.5, 0.0), 1.0);
        on[0] = (1.0 - low) * (1.0 - right) + low * right;
        on[1] = right;
        on[2] = low * (1.0 - right);
      }
    }
  }
}

static void nb_tt_light(const NbBlurShot *shot, int x, int y, double out[3]) {
  for (int c = 0; c < 3; c++) out[c] = nb_bt_linear(shot->px[(y * NB_TT_SIZE + x) * 4 + c] / 255.0);
}

static int nb_tt_compare(const NbTurnStep *steps, int count, const double *outer,
                         const NbBlurShot *shot) {
  double most = 0.0, total = 0.0;
  int at[2] = {0, 0};
  for (int y = 0; y < NB_TT_SIZE; y++) {
    for (int x = 0; x < NB_TT_SIZE; x++) {
      double want[3] = {0, 0, 0}, got[3], off = 0.0;
      for (int i = 0; i < NB_TT_POINTS * NB_TT_POINTS; i++) {
        double on[3];
        nb_tt_point(steps + 1, count, outer, x + (i % NB_TT_POINTS + 0.5) / NB_TT_POINTS,
                    y + (i / NB_TT_POINTS + 0.5) / NB_TT_POINTS, on);
        for (int c = 0; c < 3; c++) want[c] += on[c] / (NB_TT_POINTS * NB_TT_POINTS);
      }
      nb_tt_light(shot, x, y, got);
      for (int c = 0; c < 3; c++) off = fmax(off, fabs(got[c] - want[c]));
      total += off;
      if (off > most) {
        most = off;
        at[0] = x;
        at[1] = y;
      }
    }
  }
  total /= NB_TT_SIZE * NB_TT_SIZE;
#ifdef NB_TT_SHOW
  fprintf(stderr, "%-18s %5.0f %3.0f most %.3f at (%d,%d) mean %.4f\n", steps->name,
          outer != NULL ? outer[0] : 0.0, outer != NULL ? outer[1] : 0.0, most, at[0], at[1], total);
#endif
  if (most <= NB_TT_MOST && total <= NB_TT_MEAN) return 1;
  fprintf(stderr, "turned %s by %g, skewed %g: off by %.3f at (%d,%d) and %.4f on average\n",
          steps->name, outer != NULL ? outer[0] : 0.0, outer != NULL ? outer[1] : 0.0, most, at[0],
          at[1], total);
  return 0;
}

// Whether `shot` is `upright` with its pixels turned by quarters.
static int nb_tt_same_turned(const char *name, const NbBlurShot *shot, const NbBlurShot *upright,
                             int quarters) {
  const int last = NB_TT_SIZE - 1;
  for (int y = 0; y < NB_TT_SIZE; y++) {
    for (int x = 0; x < NB_TT_SIZE; x++) {
      const int fx = quarters == 1 ? last - y : quarters == 2 ? last - x : y;
      const int fy = quarters == 1 ? x : quarters == 2 ? last - y : last - x;
      const uint8_t *got = &shot->px[(fy * NB_TT_SIZE + fx) * 4];
      const uint8_t *want = &upright->px[(y * NB_TT_SIZE + x) * 4];
      int steps = 0;
      for (int c = 0; c < 4; c++) steps = (int)fmax(steps, abs(got[c] - want[c]));
      if (steps > NB_TT_STEPS) {
        fprintf(stderr, "%s turned by %d is not the upright one at (%d,%d): %02X%02X%02X, %02X%02X%02X\n",
                name, 90 * quarters, fx, fy, got[0], got[1], got[2], want[0], want[1], want[2]);
        return 0;
      }
    }
  }
  return 1;
}

// White text on black, which every host blends by its coverage.
static int nb_tt_check_text(NbTurnTest *t, int64_t target) {
  static NbBlurShot upright, shot;
  const NbTurnStep text = {NB_TT_TEXT, NULL, {20, 28}};
  const NbTurnStep filled = {NB_TT_TEXT, NULL, {20, 28, 0xFF0040FF, 0xFFFF8000}};
  int ok = 1, ink = 0;
  // The plain one last, for what follows.
  for (int plain = 0; plain < 2; plain++) {
    const NbTurnStep *step = plain ? &text : &filled;
    NB_BT_CHECK(nb_tt_draw(t, target, step, 1, NULL, 0xFF000000U, &upright));
    for (int quarters = 1; quarters < 4; quarters++) {
      const double outer[12] = {90.0 * quarters, 0, NB_TT_SIZE / 2, NB_TT_SIZE / 2};
      NB_BT_CHECK(nb_tt_draw(t, target, step, 1, outer, 0xFF000000U, &shot));
      ok &= nb_tt_same_turned(plain ? "text" : "filled text", &shot, &upright, quarters);
    }
  }
  const double outer[12] = {30, 0, NB_TT_SIZE / 2, NB_TT_SIZE / 2};
  const NbTurnMatrix window = {{1, 0, 0, 1, 0, 0}}, m = nb_tt_turned(&window, outer);
  NB_BT_CHECK(nb_tt_draw(t, target, &text, 1, outer, 0xFF000000U, &shot));
  for (int y = 24; y < NB_TT_SIZE - 24; y++) {
    for (int x = 24; x < NB_TT_SIZE - 24; x++) {
      double p[2], got[3], want = 0.0;
      nb_tt_back(&m, x + 0.5, y + 0.5, p);
      const int fx = (int)floor(p[0] - 0.5), fy = (int)floor(p[1] - 0.5);
      const double u = p[0] - 0.5 - fx, v = p[1] - 0.5 - fy;
      for (int i = 0; i < 4; i++) {
        double on[3];
        nb_tt_light(&upright, fx + i % 2, fy + i / 2, on);
        want += on[0] * (i % 2 ? u : 1.0 - u) * (i / 2 ? v : 1.0 - v);
      }
      nb_tt_light(&shot, x, y, got);
      ink += want > 0.5;
      if (fabs(got[0] - want) > 0.03) {
        fprintf(stderr, "turned text at (%d,%d) is %.3f, not %.3f\n", x, y, got[0], want);
        return 0;
      }
    }
  }
  NB_BT_CHECK(ink > 50);
  return ok;
}

// What breaks a rule is refused and leaves the picture, and a frame after a turned one owes it
// nothing.
static int nb_tt_check_rules(NbTurnTest *t, int64_t app, int64_t target) {
  static NbBlurShot before, shot;
  static const uint32_t bad[][2] = {{0, 0x7FC00000U}, {1, 0x3F800000U}, {0, 0U}, {4, 0x7F800000U},
                                    {8, 0xBF800000U}, {3, 0x42C80000U}};
  static const double whole[4] = {0, 0, NB_TT_SIZE, NB_TT_SIZE};
  const NbTurnStep box = {NB_TT_BOX, NULL, {20, 30, 50, 20, 4, 0xFF2040C0}};
  const NbTurnMatrix half = {{-1, 0, 0, -1, NB_TT_SIZE, NB_TT_SIZE}};
  const double outer[12] = {30, 0, NB_TT_SIZE / 2, NB_TT_SIZE / 2};
  int ok = nb_tt_draw(t, target, &box, 1, outer, 0xFFFFFFFFU, &before);
  const NbSidecarEntry good = t->t.entries[1];
  const int32_t bytes = NB_TT_SIZE * NB_TT_SIZE * 4;
  for (size_t i = 0; i < sizeof(bad) / sizeof(bad[0]); i++) {
    t->t.entries[1] = good;
    t->t.entries[1].p[bad[i][0]] = bad[i][1];
    NB_BT_CHECK(nb_bt_submit(&t->t, target) == NB_SUBMIT_UNSUPPORTED_FEATURE);
  }
  t->t.entries[1] = good;
  t->t.entries[1].cmd_ordinal = 3U;
  NB_BT_CHECK(nb_bt_submit(&t->t, target) == NB_SUBMIT_UNSUPPORTED_FEATURE);
  for (int deep = 4; deep <= 5; deep++) {
    nb_bt_page(&t->t, NB_BT_WHITE);
    for (int i = 0; i < deep; i++) nb_tt_open(t, &half, whole);
    nb_bt_quad(&t->t, 20, 30, 50, 20, 0xFF2040C0U);
    for (int i = 0; i < deep; i++) nb_bt_cmd(&t->t, NB_CMD_POP_CLIP);
    NB_BT_CHECK(deep == 4 || nb_bt_submit(&t->t, target) == NB_SUBMIT_UNSUPPORTED_FEATURE);
  }
  NB_BT_CHECK(nb_host_offscreen_read_rgba(target, shot.px, bytes) == bytes &&
              memcmp(shot.px, before.px, (size_t)bytes) == 0);
  // The same upright frame before a turned one, after it, and after a group in it.
  nb_bt_page(&t->t, NB_BT_WHITE);
  nb_bt_quad(&t->t, 20, 30, 50, 20, 0xFF2040C0U);
  NB_BT_CHECK(nb_bt_draw(&t->t, target, &before));
  NB_BT_CHECK(nb_tt_draw(t, target, &box, 1, outer, 0xFFFFFFFFU, &shot));
  nb_bt_page(&t->t, NB_BT_WHITE);
  nb_bt_quad(&t->t, 20, 30, 50, 20, 0xFF2040C0U);
  NB_BT_CHECK(nb_bt_draw(&t->t, target, &shot) && memcmp(&shot, &before, (size_t)bytes) == 0);
  nb_bt_page(&t->t, NB_BT_WHITE);
  nb_tt_open(t, &half, whole);
  nb_bt_quad(&t->t, 2, 2, 5, 5, 0xFFFFFFFFU);
  nb_bt_cmd(&t->t, NB_CMD_POP_CLIP);
  nb_bt_quad(&t->t, 20, 30, 50, 20, 0xFF2040C0U);
  NB_BT_CHECK(nb_bt_draw(&t->t, target, &shot) && memcmp(&shot, &before, (size_t)bytes) == 0);
  if ((nb_host_app_caps(app) & NB_CAP_BACKDROP_BLUR) == 0U) return ok;
  // A blur after a group is drawn, and one in a group is refused.
  for (int in = 0; in < 2; in++) {
    nb_bt_page(&t->t, NB_BT_TILES);
    nb_tt_open(t, &half, whole);
    if (in == 0) nb_bt_cmd(&t->t, NB_CMD_POP_CLIP);
    nb_bt_blur(&t->t, 20, 20, 40, 40, 3.0f, 1.0f, 0U, 77U);
    nb_bt_quad(&t->t, 30, 30, 9, 9, 0xFF2040C0U);
    if (in != 0) nb_bt_cmd(&t->t, NB_CMD_POP_CLIP);
    NB_BT_CHECK(nb_bt_submit(&t->t, target) ==
                (in == 0 ? NB_SUBMIT_ACCEPTED : NB_SUBMIT_UNSUPPORTED_FEATURE));
  }
  return ok;
}

// A skew brings both edges of a thin shape into one pixel. A row still has as much ink as it is wide.
static int nb_tt_check_thin(NbTurnTest *t, int64_t target) {
  static NbBlurShot shot;
  static const NbTurnStep thin[][4] = {
      {{NB_TT_CASE, "thin box", {0}}, {NB_TT_BOX, NULL, {47.5, 10, 1, 76, 0, 0xFF000000}}},
      {{NB_TT_CASE, "thin line", {0}}, {NB_TT_LINE, NULL, {48, 10, 48, 86, 1, 0xFF000000, 0}}},
      {{NB_TT_CASE, "thin clip", {0}},
       {NB_TT_CLIP, NULL, {48, 10, 1, 76, 0}},
       {NB_TT_BOX, NULL, {0, 0, 96, 96, 0, 0xFF000000}},
       {NB_TT_POP, NULL, {0}}},
      {{NB_TT_CASE, "thin border", {0}},
       {NB_TT_BOX, NULL, {38, 10, 20, 76, 0, 0xFFFFFFFF, 1, 0xFF000000}}},
      {{NB_TT_CASE, "thin shadow", {0}},
       {NB_TT_BOX, NULL, {7.5, 10, 1, 76, 0, 0xFFFFFFFF, 0, 0, 0xFF000000, 0, 40, 0}}},
      {{NB_TT_CASE, "box 0.5 wide", {0}}, {NB_TT_BOX, NULL, {47.75, 10, 0.5, 76, 0, 0xFF000000}}},
      {{NB_TT_CASE, "box 3 wide", {0}}, {NB_TT_BOX, NULL, {46.5, 10, 3, 76, 0, 0xFF000000}}}};
  static const double wide[] = {1, 1, 1, 2, 1, 0.5, 3};
  int ok = 1;
  for (size_t i = 0; i < sizeof(thin) / sizeof(thin[0]); i++) {
    const double outer[12] = {0, 80, NB_TT_SIZE / 2, NB_TT_SIZE / 2};
    double ink = 0.0;
    int count = 0;
    while (count < 3 && thin[i][1 + count].op != NB_TT_CASE) count++;
    NB_BT_CHECK(nb_tt_draw(t, target, thin[i] + 1, count, outer, 0xFFFFFFFFU, &shot));
    for (int y = 43; y < 53; y++) {
      for (int x = 0; x < NB_TT_SIZE; x++) {
        double got[3];
        nb_tt_light(&shot, x, y, got);
        ink += (1.0 - got[0]) / 10.0;
      }
    }
    if (fabs(ink - wide[i]) > 0.04 * wide[i]) {
      fprintf(stderr, "%s skewed by 80 has %.3f of ink in a row, not %g\n", thin[i][0].name, ink, wide[i]);
      ok = 0;
    }
  }
  return ok;
}

// A mask drawn larger than it is has soft edges, inside its quad.
static int nb_tt_check_masks(NbTurnTest *t, int64_t app, int64_t target) {
  static NbBlurShot upright, shot;
  const NbTurnMatrix window = {{1, 0, 0, 1, 0, 0}};
  const NbTurnStep mask = {NB_TT_ICON, NULL, {24, 24, 48, 48, 0xFF000000}};
  const uint32_t icon = t->icon, epoch = t->epoch;
  uint8_t ink[16 * 16];
  int ok = 1;
  memset(ink, 255, sizeof(ink));
  for (int n = 4; n <= 16; n *= 2) {
    char name[32];
    snprintf(name, sizeof(name), "mask of %d at 48", n);
    t->icon = nb_host_register_r8_icon(app, n, n, ink, n * n, &t->epoch);
    NB_BT_CHECK(t->icon != 0U && nb_tt_draw(t, target, &mask, 1, NULL, 0xFFFFFFFFU, &upright));
    for (int quarters = 0; quarters < 4; quarters++) {
      const double outer[12] = {quarters ? 90.0 * quarters : 30.0, 0, NB_TT_SIZE / 2, NB_TT_SIZE / 2};
      const NbTurnMatrix m = nb_tt_turned(&window, outer);
      NB_BT_CHECK(nb_tt_draw(t, target, &mask, 1, outer, 0xFFFFFFFFU, &shot));
      if (quarters) ok &= nb_tt_same_turned(name, &shot, &upright, quarters);
      for (int i = 0; ok && i < NB_TT_SIZE * NB_TT_SIZE; i++) {
        double p[2];
        nb_tt_back(&m, i % NB_TT_SIZE + 0.5, i / NB_TT_SIZE + 0.5, p);
        if (nb_tt_away(mask.v, 0, p[0], p[1]) > 0.75 && shot.px[4 * i] != 255) {
          fprintf(stderr, "%s turned by %g is outside its quad at (%d,%d)\n", name, outer[0],
                  i % NB_TT_SIZE, i / NB_TT_SIZE);
          ok = 0;
        }
      }
    }
    nb_host_release_icon(app, t->icon, t->epoch);
  }
  t->icon = icon;
  t->epoch = epoch;
  return ok;
}

static int check_turn_pixels(int64_t app) {
  static const double views[][2] = {{90, 0}, {180, 0}, {270, 0}, {30, 0}, {-75, 0}, {200, 25}};
  static NbTurnTest t;
  static NbBlurShot upright, shot;
  uint8_t texels[16 * 16 * 4], ink[24 * 16];
  uint32_t meta[4] = {0};
  float size[2];
  // Letters apart: where two touch, each covers a part of a turned pixel and is blended by itself, so
  // the pixel is a little fainter than the upright ones it is read from.
  static const uint16_t words[] = {'T', ' ', 'u', ' ', 'r', ' ', 'n', '\n',
                                   'F', ' ', 'g', ' ', '8', ' ', 'W'};
  int ok = 1;
  for (int i = 0; i < 16 * 16; i++) {
    const int right = i % 16 >= 8, low = i / 16 >= 8;
    texels[4 * i] = low && !right ? 255 : 0;
    texels[4 * i + 1] = right ? 255 : 0;
    texels[4 * i + 2] = low == right ? 255 : 0;
    texels[4 * i + 3] = 255;
  }
  memset(ink, 255, sizeof(ink));
  nb_bt_w = nb_bt_h = NB_TT_SIZE;
  const int64_t target = nb_host_offscreen_create(app, NB_TT_SIZE, NB_TT_SIZE);
  t.icon = nb_host_register_r8_icon(app, 24, 16, ink, (int32_t)sizeof(ink), &t.epoch);
  t.text = nb_host_shape_paragraph(app, words, 15, 17.0f, -1.0f, meta, size);
  NB_BT_CHECK(target != 0 && t.icon != 0U && t.text != 0U && meta[2] == 2U);
  NB_BT_CHECK(nb_host_surface_create(app, 16, 16, NB_SURFACE_STORAGE_SHARED, t.surface) == 1);
  NB_BT_CHECK(nb_host_surface_upload_bgra8(app, t.surface[0], t.surface[1], texels,
                                           (int32_t)sizeof(texels), 16, 16, 64) == 1);
  for (const NbTurnStep *from = nb_tt_steps; ok && from->name != NULL;) {
    int count = 0;
    while (from[1 + count].op != NB_TT_CASE) count++;
    NB_BT_CHECK(nb_tt_draw(&t, target, from + 1, count, NULL, 0xFFFFFFFFU, &upright));
    ok &= nb_tt_compare(from, count, NULL, &upright);
    for (size_t i = 0; i < sizeof(views) / sizeof(views[0]); i++) {
      const double outer[12] = {views[i][0], views[i][1], NB_TT_SIZE / 2, NB_TT_SIZE / 2};
      NB_BT_CHECK(nb_tt_draw(&t, target, from + 1, count, outer, 0xFFFFFFFFU, &shot));
      ok &= i < 3 ? nb_tt_same_turned(from->name, &shot, &upright, (int)i + 1)
                  : nb_tt_compare(from, count, outer, &shot);
    }
    from += 1 + count;
  }
  ok &= nb_tt_check_text(&t, target);
  ok &= nb_tt_check_thin(&t, target);
  ok &= nb_tt_check_rules(&t, app, target);
  nb_host_surface_destroy(app, t.surface[0], t.surface[1]);
  nb_host_release_icon(app, t.icon, t.epoch);
  ok &= nb_tt_check_masks(&t, app, target);
  nb_host_release_shape(app, t.text);
  nb_host_offscreen_destroy(target);
  nb_bt_w = NB_BT_MAX_W;
  nb_bt_h = NB_BT_MAX_H;
  return ok;
}

#endif // NB_TEST_TURN_PIXELS_H
