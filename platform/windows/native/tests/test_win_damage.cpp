#include "../../../common/nb_damage.h"

#include <cstdio>
#include <cstdlib>

namespace {

using nb_damage::Frame;
using nb_damage::Rect;
using nb_damage::eligible;
using nb_damage::plan;

void check(bool ok, const char *label) {
  if (ok) return;
  std::fprintf(stderr, "WIN_DAMAGE_TEST_FAIL %s\n", label);
  std::exit(EXIT_FAILURE);
}

void expect_rect(const char *label, Rect got, Rect want) {
  if (got.left == want.left && got.top == want.top &&
      got.right == want.right && got.bottom == want.bottom) return;
  std::fprintf(stderr, "WIN_DAMAGE_TEST_FAIL %s got {%d,%d,%d,%d}, expected {%d,%d,%d,%d}\n",
               label, got.left, got.top, got.right, got.bottom,
               want.left, want.top, want.right, want.bottom);
  std::exit(EXIT_FAILURE);
}

} // namespace

int main() {
  const Rect full{0, 0, 100, 80};
  Frame clear;
  clear.header.viewport_w_px = 100;
  clear.header.viewport_h_px = 80;
  clear.header.scale_factor = 1.0f;
  check(!eligible(clear), "missing clear flag");
  clear.header.flags = 1;

  Frame base = clear;
  base.header.cmd_count = 3;
  base.header.quad_count = 1;
  base.commands = {{NB_CMD_PUSH_CLIP, 0, 0, 100, 80, 0, 0, 0},
                   {NB_CMD_DRAW_QUAD_RANGE, 0, 1, 0, 0, 0, 0, 0},
                   {NB_CMD_POP_CLIP, 0, 0, 0, 0, 0, 0, 0}};
  NbQuad quad{};
  quad.x = 12.25f;
  quad.y = 63.75f;
  quad.w = 7.25f;
  quad.h = 6.5f;
  quad.fill_rgba = 0xff0000ff;
  base.quads = {quad};
  base.ink.resize(base.header.cmd_count);
  check(eligible(base), "eligible clear frame");
  expect_rect("first frame", plan({}, base), full);
  expect_rect("remove all draws", plan(base, clear), full);

  Frame next = base;
  ++next.header.frame_id;
  check(plan(base, next).area() == 0, "frame id only");
  next.quads[0].x = -2.25f;
  next.quads[0].y = 74.25f;
  expect_rect("moved fractional quad", plan(base, next), {0, 61, 22, 80});
  next.quads[0].w = 0;
  expect_rect("erase prior quad", plan(base, next), {10, 61, 22, 73});

  next = base;
  next.quads[0].x = next.quads[0].y = 5;
  next.quads[0].w = 85;
  next.quads[0].h = 64;
  expect_rect("damage over 60 percent", plan(base, next), full);
  next.quads[0].shadow_rgba = 0xff000000;
  check(!eligible(next), "visible quad shadow");

  next = base;
  next.header.clear_rgba = 0xff010203;
  expect_rect("clear color", plan(base, next), full);
  next = base;
  next.header.scale_factor = 1.25f;
  expect_rect("scale factor", plan(base, next), full);
  next = base;
  ++next.epochs.font;
  expect_rect("font epoch", plan(base, next), full);
  next = base;
  --next.commands[0].w3;
  expect_rect("clip change", plan(base, next), full);

  next = base;
  ++next.epochs.icon;
  expect_rect("icon epoch", plan(base, next), full);
  next = base;
  ++next.epochs.atlas;
  expect_rect("atlas rebuilt", plan(base, next), full);
  next = base;
  ++next.epochs.device;
  expect_rect("device replaced", plan(base, next), full);
  next = base;
  ++next.epochs.color;
  expect_rect("color space", plan(base, next), full);
  next = base;
  next.commands[1].w2 = 0;
  check(!eligible(next), "empty range in a legacy packet");

  Frame icon = base;
  icon.entries = {{1, NB_EXT_ICON_QUAD, {1, 0xffffffff, 65535}}};
  next = icon;
  next.entries[0].p[1] = 0xff00ff00;
  expect_rect("sidecar entry change", plan(icon, next), {10, 61, 22, 73});
  next.entries[0] = {1, NB_EXT_SURFACE_QUAD, {1, 1, 65535, 0}};
  check(!eligible(next), "unknown publication");
  next.revision.resize(3);
  check(eligible(next), "pinned publication");
  Frame picture = next;
  ++next.revision[1];
  expect_rect("picture published", plan(picture, next), {10, 61, 22, 73});
  check(plan(next,next).area() == 0, "picture unchanged");

  Frame fill = base;
  fill.entries = {{1, NB_EXT_FILL_QUAD, {NB_FILL_LINEAR | (2U << 8U), 0, 0, 0x3f800000U}}};
  fill.stops = {{0.0f, 0xff0000ffU}, {1.0f, 0xffff0000U}};
  next = fill;
  ++next.header.frame_id;
  check(eligible(fill) && plan(fill, next).area() == 0, "equal fill stops");
  next.stops[1].rgba = 0xff00ff00U;
  expect_rect("fill stop color", plan(fill, next), {10, 61, 22, 73});
  next = fill;
  next.stops[1].offset = 0.75f;
  expect_rect("fill stop offset", plan(fill, next), {10, 61, 22, 73});

  // A stroke is in the same table, so a control point that moves is a stop that differs.
  Frame stroke = base;
  stroke.entries = {{1, NB_EXT_STROKES, {1, 0, 0, 0, 0x3f800000U, 0x3f800000U, 65535}}};
  stroke.stops.assign(NB_STROKE_SLOTS, {1.0f, 0x40000000U});
  next = stroke;
  check(eligible(stroke) && plan(stroke, next).area() == 0, "equal strokes");
  next.stops[2].offset = 1.5f;
  expect_rect("stroke control point", plan(stroke, next), {0, 0, 22, 73});

  Frame text = base;
  text.commands.push_back({NB_CMD_DRAW_SHAPE, 1, 0, 1, 0, 0, 0xffffffff, 65535});
  ++text.header.cmd_count;
  text.ink.push_back({40, 25, 60, 43});
  next = text;
  next.commands.back().w6 = 0xff00ff00;
  expect_rect("glyph tint", plan(text, next), {40, 25, 60, 43});
  text.entries = fill.entries;
  text.entries[0].cmd_ordinal = 3;
  text.stops = fill.stops;
  next = text;
  ++next.stops[0].rgba;
  expect_rect("text fill", plan(text, next), {40, 25, 60, 43});
  std::puts("WIN_DAMAGE_TEST_PASS");
}
