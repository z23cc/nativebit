#ifndef NATIVEBIT_BOX_FILL_H
#define NATIVEBIT_BOX_FILL_H

// Reads an NB_EXT_FILL_QUAD entry, for the native renderers. The rules and the formula of each
// shape are in `packages/nativebit/engine/box_fill_wire.mbt`.
// Zero OS headers; valid C11 and C++17.

#include <math.h>
#include <stdint.h>
#include <string.h>

#include "nb_wire.h"
#include "nb_visual.h"

// The shaders take this as their constant buffer as it is, so it has the layout of
// { float4 f; float f4; uint shape; uint count; uint on_border; float4 offsets[2];
//   float4 colors[8]; }.
typedef struct {
  float f[5];
  uint32_t shape;
  uint32_t count;
  uint32_t on_border;
  float offsets[NB_FILL_MAX_STOPS];
  float colors[NB_FILL_MAX_STOPS][4]; // premultiplied sRGB
} NbBoxFill;

NB_STATIC_ASSERT(sizeof(NbBoxFill) == 192, "NbBoxFill must be 192 bytes");

// Where the stop table must end for this header, in 64 bits so that no count overflows.
static inline uint64_t nb_sidecar_expected_bytes(const NbSidecarHeader *header) {
  return (uint64_t)sizeof(NbSidecarHeader) + header->flags * sizeof(NbVisual) +
         (uint64_t)header->entry_count * (uint64_t)sizeof(NbSidecarEntry) +
         (uint64_t)header->stop_count * (uint64_t)sizeof(NbSidecarStop);
}

// The one table after the entries holds the stops of fills and the records of strokes, and only a
// header with one of their bits has it.
static inline int nb_sidecar_table_allowed(const NbSidecarHeader *header) {
  return header->stop_count == 0U ||
         (header->required_caps & (NB_CAP_BOX_FILL | NB_CAP_STROKES)) != 0U;
}

// Fills `out` and returns 1, or returns 0 when the entry breaks a rule. The host then answers
// NB_SUBMIT_UNSUPPORTED_FEATURE, never NB_SUBMIT_RETRY: the window would send the same bytes again
// for ever, and so it sends the flat box instead. `sidecar` is as long as
// `nb_sidecar_expected_bytes` says, and `first_stop` is what the entries before this one used.
// `cmd_tag` is the tag of the entry's command.
static inline int nb_read_box_fill(const uint8_t *sidecar, const NbSidecarHeader *header,
                                   const NbSidecarEntry *entry, uint32_t cmd_tag,
                                   uint32_t first_stop, NbBoxFill *out) {
  const uint32_t shape = entry->p[0] & 0xFFU;
  const uint32_t count = entry->p[0] >> 8;
  const int on_text = cmd_tag == NB_CMD_DRAW_SHAPE;
  const uint8_t *stops = sidecar + sizeof(NbSidecarHeader) +
                         (size_t)header->entry_count * sizeof(NbSidecarEntry) +
                         (size_t)first_stop * sizeof(NbSidecarStop);
  uint32_t i;
  if (shape > NB_FILL_STRIPES || count < 2U || count > NB_FILL_MAX_STOPS ||
      (shape == NB_FILL_STRIPES && count != 2U) || first_stop > header->stop_count ||
      entry->p[1] != first_stop || count > header->stop_count - first_stop ||
      (!on_text && cmd_tag != NB_CMD_DRAW_QUAD_RANGE) ||
      entry->p[7] > (on_text ? 0U : NB_FILL_ON_BORDER) ||
      ((on_text || entry->p[7] != 0U) && (header->required_caps & NB_CAP_INK_FILL) == 0U) ||
      (entry->p[8] | entry->p[9]) != 0U ||
      (shape != NB_FILL_RADIAL && (entry->p[5] | entry->p[6]) != 0U)) {
    return 0;
  }
  memset(out, 0, sizeof(*out));
  out->shape = shape;
  out->count = count;
  out->on_border = entry->p[7];
  memcpy(out->f, &entry->p[2], sizeof(out->f));
  for (i = 0; i < 5U; i++) {
    if (!isfinite(out->f[i])) {
      return 0;
    }
  }
  if ((shape == NB_FILL_LINEAR && out->f[1] == 0.0f && out->f[2] == 0.0f) ||
      (shape == NB_FILL_RADIAL && !(out->f[3] > 0.0f && out->f[4] > 0.0f)) ||
      (shape == NB_FILL_STRIPES && !(out->f[1] > 0.0f && out->f[1] <= out->f[2]))) {
    return 0;
  }
  for (i = 0; i < count; i++) {
    NbSidecarStop stop;
    float alpha;
    int c;
    memcpy(&stop, stops + (size_t)i * sizeof(NbSidecarStop), sizeof(stop));
    if (!isfinite(stop.offset) || (i > 0U && stop.offset < out->offsets[i - 1U]) ||
        (shape == NB_FILL_STRIPES && stop.offset != (float)i)) {
      return 0;
    }
    out->offsets[i] = stop.offset;
    alpha = (float)(stop.rgba >> 24) / 255.0f;
    for (c = 0; c < 3; c++) {
      out->colors[i][c] = (float)((stop.rgba >> (8 * c)) & 0xFFU) / 255.0f * alpha;
    }
    out->colors[i][3] = alpha;
  }
  return 1;
}

#endif // NATIVEBIT_BOX_FILL_H
