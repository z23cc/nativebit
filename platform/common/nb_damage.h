#ifndef NATIVEBIT_DAMAGE_H
#define NATIVEBIT_DAMAGE_H

#include "nb_strokes.h"
#include "nb_visual.h"
#include <math.h>
#include <string.h>
#ifdef __cplusplus
#include <vector>
#endif

// Input is a validated, preflighted packet. Rectangles are half-open physical pixels.
typedef struct NbDamageRect {
#ifdef __cplusplus
  int left = 0, top = 0, right = 0, bottom = 0;
  uint64_t area() const { return uint64_t(right - left) * (bottom - top); }
  void include(NbDamageRect other);
#else
  int left, top, right, bottom;
#endif
} NbDamageRect;

static inline uint64_t nb_damage_area(NbDamageRect r) {
  return (uint64_t)(r.right - r.left) * (uint64_t)(r.bottom - r.top);
}

static inline void nb_damage_add(NbDamageRect *r, NbDamageRect q) {
  if (!nb_damage_area(q)) return;
  if (!nb_damage_area(*r)) {
    *r = q;
    return;
  }
  if (q.left < r->left) r->left = q.left;
  if (q.top < r->top) r->top = q.top;
  if (q.right > r->right) r->right = q.right;
  if (q.bottom > r->bottom) r->bottom = q.bottom;
}

static inline NbDamageRect nb_damage_bounds(NbDamageRect view, double x, double y, double w, double h) {
  if (w <= 0 || h <= 0) {
    NbDamageRect empty = {0, 0, 0, 0};
    return empty;
  }
  const NbDamageRect r = {
      (int)fmin(view.right, fmax(0, floor(x) - 2)), (int)fmin(view.bottom, fmax(0, floor(y) - 2)),
      (int)fmin(view.right, fmax(0, ceil(x + w) + 2)), (int)fmin(view.bottom, fmax(0, ceil(y + h) + 2))};
  return r;
}

// Add every external change that can invalidate retained pixels here. The color
// key includes the transfer function (both targets currently use fixed sRGB).
typedef struct {
  uint64_t device, color;
  uint32_t font, icon, atlas;
} NbDamageEpochs;

typedef struct {
  NbFrameHeader header;
  NbDamageEpochs epochs;
  const NbCmdWire *cmd;
  const NbQuad *quad;
  const NbSidecarEntry *entries;
  uint32_t count;
  const NbSidecarStop *table;
  const NbDamageRect *ink;
  const uint64_t *revision;
  NbEffects effects;
} NbDamageView;

static inline int nb_damage_bounded(NbFrameHeader h) {
  return (h.flags & 1U) && (uint64_t)h.cmd_count + h.quad_count <= 65536;
}

static inline int nb_damage_eligible(NbDamageView f) {
  if (!nb_damage_bounded(f.header)) return 0;
  // A legacy packet without extensions may repeat a range or use an empty one.
  uint32_t quads = 0;
  for (uint32_t i = 0; i < f.header.cmd_count; ++i) {
    if (f.cmd[i].tag != NB_CMD_DRAW_QUAD_RANGE) continue;
    if (f.cmd[i].w1 != quads || !f.cmd[i].w2) return 0;
    quads += f.cmd[i].w2;
  }
  if (quads != f.header.quad_count) return 0;
  for (uint32_t i = 0; i < f.header.quad_count; ++i) {
    const NbQuad *q = f.quad + i;
    if (q->shadow_rgba >> 24 || !isfinite(q->x) || !isfinite(q->y) || !isfinite(q->w) || !isfinite(q->h))
      return 0;
  }
  for (uint32_t i = 0; i < f.count; ++i) {
    switch (f.entries[i].kind) {
    case NB_EXT_GROUP: {
      // Blur and drop shadow sample neighbors outside a dirty rectangle.
      const NbEffects t=nb_effects_at(f.effects,f.entries[i].cmd_ordinal);
      for (uint32_t j=0;j<t.n;++j) {
        const NbVisual v=nb_effect(t,j);
        if (v.op==5 || v.op==7 || (v.op==3 && v.start>=9)) return 0;
      }
      break;
    }
    case NB_EXT_SURFACE_QUAD:
      if (!f.revision) return 0;
      break;
    case NB_EXT_ROUNDED_CLIP:
    case NB_EXT_FILL_QUAD:
    case NB_EXT_ICON_QUAD:
    case NB_EXT_STROKES:
      break;
    default:
      return 0;
    }
  }
  return 1;
}

// Logical draws are independent of where the encoder split a quad range.
typedef struct {
  const NbDamageView *frame;
  uint32_t i, entry, offset;
} NbDrawCursor;

static inline uint32_t nb_draw_tag(NbDrawCursor c) {
  return c.i == c.frame->header.cmd_count ? UINT32_MAX : c.frame->cmd[c.i].tag;
}

static inline const NbSidecarEntry *nb_draw_entry(NbDrawCursor c) {
  return c.entry < c.frame->count && c.frame->entries[c.entry].cmd_ordinal == c.i ? c.frame->entries + c.entry
                                                                                  : NULL;
}

static inline NbDrawCursor nb_draw_next(NbDrawCursor c) {
  if (nb_draw_tag(c) == NB_CMD_DRAW_QUAD_RANGE && ++c.offset < c.frame->cmd[c.i].w2) return c;
  if (nb_draw_entry(c)) ++c.entry;
  ++c.i;
  c.offset = 0;
  return c;
}

static inline const NbQuad *nb_draw_quad(NbDrawCursor c) {
  return c.frame->quad + c.frame->cmd[c.i].w1 + c.offset;
}

static inline int nb_draw_equal(NbDrawCursor a, NbDrawCursor b) {
  const uint32_t tag = nb_draw_tag(a);
  if (tag != nb_draw_tag(b)) return 0;
  if (tag == UINT32_MAX) return 1;
  if (tag == NB_CMD_DRAW_QUAD_RANGE) {
    if (memcmp(nb_draw_quad(a), nb_draw_quad(b), sizeof(NbQuad))) return 0;
  } else if (memcmp(a.frame->cmd + a.i, b.frame->cmd + b.i, sizeof(NbCmdWire)))
    return 0;
  if (a.frame->effects.n || b.frame->effects.n) {
    const NbEffects u = nb_effects_at(a.frame->effects, a.i), v = nb_effects_at(b.frame->effects, b.i);
    if (u.n && tag == NB_CMD_DRAW_SHAPE &&
        memcmp(a.frame->ink + a.i,b.frame->ink + b.i,sizeof(NbDamageRect))) return 0;
    if (u.n != v.n || (u.n && memcmp(u.data, v.data, u.n * sizeof(NbVisual)))) return 0;
  }
  const NbSidecarEntry *x = nb_draw_entry(a), *y = nb_draw_entry(b);
  if (!x || !y) return x == y;
  if (x->kind != y->kind || x->p[0] != y->p[0]) return 0;
  if (x->kind == NB_EXT_STROKES || x->kind == NB_EXT_FILL_QUAD) {
    const uint32_t n = x->kind == NB_EXT_STROKES ? x->p[0] * NB_STROKE_SLOTS : x->p[0] >> 8;
    return !memcmp(x->p + 2, y->p + 2, 8 * sizeof(uint32_t)) &&
           !memcmp(a.frame->table + x->p[1], b.frame->table + y->p[1], n * sizeof(NbSidecarStop));
  }
  return !memcmp(x->p, y->p, sizeof(x->p)) &&
         (x->kind != NB_EXT_SURFACE_QUAD || a.frame->revision[a.i] == b.frame->revision[b.i]);
}

static inline NbDamageRect nb_draw_box(NbDrawCursor c, NbDamageRect view) {
  if (nb_draw_tag(c) == NB_CMD_DRAW_SHAPE) return c.frame->ink[c.i];
  const NbQuad *q = nb_draw_quad(c);
  NbDamageRect r = nb_damage_bounds(view, q->x, q->y, q->w, q->h);
  const NbSidecarEntry *e = nb_draw_entry(c);
  if (e && e->kind == NB_EXT_STROKES) {
    // The quad is a hint, not a scissor. Include the transformed control hull.
    float t[4];
    memcpy(t, e->p + 2, sizeof(t));
    for (uint32_t i = 0; i < e->p[0]; ++i) {
      NbStroke s;
      memcpy(&s, c.frame->table + e->p[1] + i * NB_STROKE_SLOTS, sizeof(s));
      double d = 1 + fmin(t[2], t[3]) * fmax(s.width[0], s.width[1]) * 0.5;
      for (int j = 0; j < 8; j += 2)
        nb_damage_add(
            &r, nb_damage_bounds(view, t[0] + s.p[j] * t[2] - d, t[1] + s.p[j + 1] * t[3] - d, 2 * d, 2 * d));
    }
  }
  return r;
}

static inline NbDamageRect nb_damage_plan(NbDamageView old, NbDamageView next) {
  const NbFrameHeader *h = &next.header;
  const NbDamageRect full = {0, 0, (int)h->viewport_w_px, (int)h->viewport_h_px};
  const NbDamageEpochs *x = &old.epochs, *y = &next.epochs;
  if (old.header.viewport_w_px != h->viewport_w_px || old.header.viewport_h_px != h->viewport_h_px ||
      old.header.clear_rgba != h->clear_rgba || old.header.scale_factor != h->scale_factor ||
      x->font != y->font || x->icon != y->icon || x->atlas != y->atlas || x->device != y->device ||
      x->color != y->color)
    return full;
  NbDamageRect r = {0, 0, 0, 0};
  NbDrawCursor a = {&old, 0, 0, 0}, b = {&next, 0, 0, 0};
  int64_t delta = (int64_t)old.header.quad_count - h->quad_count;
  while (a.i < old.header.cmd_count || b.i < h->cmd_count) {
    if (nb_draw_equal(a, b)) {
      a = nb_draw_next(a);
      b = nb_draw_next(b);
      continue;
    }
    const uint32_t u = nb_draw_tag(a), v = nb_draw_tag(b);
    if (delta > 0 && u == NB_CMD_DRAW_QUAD_RANGE && nb_draw_equal(nb_draw_next(a), b)) {
      nb_damage_add(&r, nb_draw_box(a, full));
      a = nb_draw_next(a);
      --delta;
    } else if (delta < 0 && v == NB_CMD_DRAW_QUAD_RANGE && nb_draw_equal(a, nb_draw_next(b))) {
      nb_damage_add(&r, nb_draw_box(b, full));
      b = nb_draw_next(b);
      ++delta;
    } else {
      if (u != v || (u != NB_CMD_DRAW_QUAD_RANGE && u != NB_CMD_DRAW_SHAPE)) return full;
      nb_damage_add(&r, nb_draw_box(a, full));
      nb_damage_add(&r, nb_draw_box(b, full));
      a = nb_draw_next(a);
      b = nb_draw_next(b);
    }
    if (nb_damage_area(r) * 5 > nb_damage_area(full) * 3) return full;
  }
  return r;
}

#ifdef __cplusplus
inline void NbDamageRect::include(NbDamageRect other) { nb_damage_add(this, other); }
namespace nb_damage {
using Rect = NbDamageRect;
struct Frame {
  NbFrameHeader header{};
  NbDamageEpochs epochs{};
  std::vector<NbCmdWire> commands;
  std::vector<NbQuad> quads;
  std::vector<NbSidecarEntry> entries;
  std::vector<NbSidecarStop> stops;
  std::vector<Rect> ink;
  std::vector<uint64_t> revision;
  std::vector<uint8_t> effects;
  void capture_effects(NbEffects t) {
    if (t.n) effects.assign(t.data, t.data + t.n * sizeof(NbVisual));
  }

  Rect viewport() const {
    return {0, 0, static_cast<int>(header.viewport_w_px), static_cast<int>(header.viewport_h_px)};
  }
  Rect bounds(const NbQuad &q) const { return nb_damage_bounds(viewport(), q.x, q.y, q.w, q.h); }
  NbDamageView view() const {
    return {header,       epochs,         commands.data(),
            quads.data(), entries.data(), static_cast<uint32_t>(entries.size()),
            stops.data(), ink.data(),     revision.data(),
            {effects.data(), static_cast<uint32_t>(effects.size() / sizeof(NbVisual))}};
  }
};
inline bool bounded(const NbFrameHeader &h) { return nb_damage_bounded(h); }
inline bool eligible(const Frame &f) { return nb_damage_eligible(f.view()); }
inline Rect plan(const Frame &a, const Frame &b) { return nb_damage_plan(a.view(), b.view()); }
} // namespace nb_damage
#endif
#endif
