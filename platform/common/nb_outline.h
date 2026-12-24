#ifndef NATIVEBIT_OUTLINE_H
#define NATIVEBIT_OUTLINE_H

// The outlines of a piece of text in installed fonts, for text in SVG pictures (`docs/vector.md`):
// CoreText on Apple hosts, DirectWrite on Windows. It needs no window and keeps nothing. In a browser
// `platform/web/text_outlines.mjs` answers the same numbers.

#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

#define NB_OUTLINE_ITALIC 1
#define NB_OUTLINE_NO_LIGATURES 2

// How many numbers a span has.
#define NB_OUTLINE_SPAN 5

// `text` is one line. The host puts its letters in order, from the right with `rtl`. Every span of
// it has one font, and is these numbers: where it ends in `text`, where the name of its family ends
// in `families`, the size, the weight and the flags above. A span begins where the last one ended.
//
// `serif`, `sans-serif`, `monospace`, `cursive`, `fantasy` and `system-ui` are generic names. A
// letter that the font does not have comes from another font of the system.
//
// Answers how many numbers the text takes, or 0 when a family is not installed or the text cannot be
// laid out. They are written only when `capacity` is enough. All lengths are in the unit of the
// size, with y pointing down:
//   the width of the line, then for the font of each span: ascent, descent, x height,
//   the middle of an underline below the baseline, of a strike above it, the thickness of both,
//   how far a subscript goes down and a superscript up,
// then the count of glyphs, and for each glyph, in the order of their places from left to right:
//   UTF-16 offset of its cluster, x and y of its origin, 1 for a glyph with colors in place of an
//   outline, the count of path commands, and each command with its points from the origin:
//   0 move x y, 1 line x y, 2 quadratic x1 y1 x y, 3 cubic x1 y1 x2 y2 x y, 4 close.
//
// Without text it answers 1 when the family that `families` names is installed, and else 0, and
// writes nothing. Only the browser writes a number then: the work that a new letter costs it, in
// units of 10 ns.
int32_t nb_host_text_outline(
    const uint16_t *text, int32_t len, const uint16_t *families, int32_t families_len,
    const double *spans, int32_t spans_len, int32_t rtl, double *out, int32_t capacity);

// Whether the spans cover the text one after the other.
static inline int32_t nb_outline_spans_fit(
    const double *spans, int32_t spans_len, int32_t len, int32_t families_len) {
  double text = 0.0, names = 0.0;
  if (!spans || spans_len <= 0 || spans_len % NB_OUTLINE_SPAN != 0) {
    return 0;
  }
  for (int32_t i = 0; i < spans_len; i += NB_OUTLINE_SPAN) {
    const double *s = spans + i;
    if (!(s[0] > text && s[0] <= len && s[1] >= names && s[1] <= families_len && s[2] > 0.0 &&
          s[2] < 1.0e6)) {
      return 0;
    }
    text = s[0];
    names = s[1];
  }
  return text == len;
}

#ifdef __cplusplus
}
#endif

#endif // NATIVEBIT_OUTLINE_H
