#ifndef NATIVEBIT_OUTLINE_H
#define NATIVEBIT_OUTLINE_H

// The outlines of a piece of text in installed fonts, for text in SVG pictures (`docs/vector.md`):
// CoreText on Apple hosts, DirectWrite on Windows. It needs no window and keeps nothing.

#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

#define NB_OUTLINE_ITALIC 1
#define NB_OUTLINE_NO_LIGATURES 2
#define NB_OUTLINE_RTL 4

// `families` are names split by '\n', the first choice first. `serif`, `sans-serif`, `monospace`,
// `cursive`, `fantasy` and `system-ui` are generic. A letter that no font of the list has comes
// from another font of the system.
//
// Answers how many numbers the text takes, or 0 when it cannot be laid out. They are written only
// when `capacity` is enough. All lengths are in the unit of `size`, with y pointing down:
//   width, ascent, descent, x height,
//   the middle of an underline below the baseline, of a strike above it, the thickness of both,
//   how far a subscript goes down and a superscript up, the count of glyphs,
// then for each glyph, in the order of their places from left to right:
//   UTF-16 offset of its cluster, x and y of its origin, 1 for a glyph with colors in place of an
//   outline, the count of path commands, and each command with its points from the origin:
//   0 move x y, 1 line x y, 2 quadratic x1 y1 x y, 3 cubic x1 y1 x2 y2 x y, 4 close.
int32_t nb_host_text_outline(
    const uint16_t *text, int32_t len, const uint16_t *families, int32_t families_len,
    double size, int32_t weight, int32_t flags, double *out, int32_t capacity);

#ifdef __cplusplus
}
#endif

#endif // NATIVEBIT_OUTLINE_H
