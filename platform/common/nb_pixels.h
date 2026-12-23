#ifndef NATIVEBIT_PIXELS_H
#define NATIVEBIT_PIXELS_H

// Pixel checks and conversions shared by the native surface uploads and image decoders.
// Zero OS headers; valid C11 and C++17.

#include <stdint.h>
#include <string.h>

typedef struct {
  int32_t x;
  int32_t y;
  int32_t w;
  int32_t h;
} NbPixelRect;

// Whether `rect` lies in a `width` x `height` surface and its rows, from byte `offset` on and
// `stride` apart, lie in `len` bytes.
static inline int nb_pixel_rows_fit(NbPixelRect rect, int32_t width, int32_t height, int64_t len,
                                    int32_t offset, int32_t stride) {
  const int64_t row = (int64_t)rect.w * 4;
  return rect.x >= 0 && rect.y >= 0 && rect.w > 0 && rect.h > 0 &&
         (int64_t)rect.x + rect.w <= width && (int64_t)rect.y + rect.h <= height && offset >= 0 &&
         (int64_t)stride >= row && (int64_t)offset + (int64_t)stride * (rect.h - 1) + row <= len;
}

// One row of premultiplied BGRA8 to straight alpha. Surfaces decode sRGB before they blend, so
// color multiplied while still encoded would come out too dark at every soft edge.
static inline void nb_unpremultiply_row(uint8_t *dst, const uint8_t *src, int32_t width) {
  int32_t i;
  for (i = 0; i < width; i++, dst += 4, src += 4) {
    const uint32_t a = src[3];
    int c;
    if (a == 255U) {
      memcpy(dst, src, 4);
      continue;
    }
    for (c = 0; c < 3; c++) {
      const uint32_t v = a == 0U ? 0U : ((uint32_t)src[c] * 255U + a / 2U) / a;
      dst[c] = (uint8_t)(v > 255U ? 255U : v);
    }
    dst[3] = (uint8_t)a;
  }
}

#endif // NATIVEBIT_PIXELS_H
