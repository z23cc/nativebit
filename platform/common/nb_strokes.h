#ifndef NATIVEBIT_STROKES_H
#define NATIVEBIT_STROKES_H

// Reads an NB_EXT_STROKES entry, for the native renderers. The rules, and what a host draws, are in
// `packages/nativebit/engine/stroke_wire.mbt`.
// Zero OS headers; valid C11 and C++17.

#include <math.h>
#include <stdint.h>
#include <string.h>

#include "nb_wire.h"

// One record, as it is in the packet and as the shaders read it.
typedef struct {
  float p[8]; // the four points of a cubic
  float width[2];
  float dash;
  float gap;
  float phase;
  uint32_t rgba;
  uint32_t ends; // NB_STROKE_JOINS_* or NB_STROKE_ROUND_ENDS
  uint32_t zero;
} NbStroke;

NB_STATIC_ASSERT(sizeof(NbStroke) == 64, "NbStroke must be 64 bytes");
NB_STATIC_ASSERT(sizeof(NbStroke) == NB_STROKE_SLOTS * sizeof(NbSidecarStop), "slots of a stroke");

// What the vertex shader takes for one entry:
// { float2 viewport; float2 origin; float2 scale; float opacity; uint steps; uint first; uint3 }.
typedef struct {
  float viewport[2];
  float origin[2];
  float scale[2];
  float opacity;
  uint32_t steps; // the most straight pieces a stroke of the entry has
  uint32_t first; // its first record in the buffer the host made
  uint32_t pad[3];
} NbStrokeUniform;

NB_STATIC_ASSERT(sizeof(NbStrokeUniform) == 48, "NbStrokeUniform must be 48 bytes");

static inline const uint8_t *nb_stroke_records(const uint8_t *sidecar,
                                               const NbSidecarHeader *header,
                                               uint32_t first_slot) {
  return sidecar + sizeof(NbSidecarHeader) +
         (size_t)header->entry_count * sizeof(NbSidecarEntry) +
         (size_t)first_slot * sizeof(NbSidecarStop);
}

static inline int nb_stroke_number_ok(float v) { return v >= -1.0e9f && v <= 1.0e9f; }

// How many slots of the table the entry uses, or 0 when it breaks a rule. The host then answers
// NB_SUBMIT_UNSUPPORTED_FEATURE, as for a box fill. `sidecar` is as long as
// `nb_sidecar_expected_bytes` says, and `first_slot` is what the entries before this one used.
// `frame_strokes` counts the strokes of the frame and is 0 before its first entry.
static inline uint32_t nb_check_strokes(const uint8_t *sidecar, const NbSidecarHeader *header,
                                        const NbSidecarEntry *entry, uint32_t first_slot,
                                        uint32_t *frame_strokes) {
  const uint32_t count = entry->p[0];
  const uint8_t *records;
  float place[4];
  uint32_t i;
  int k;
  memcpy(place, &entry->p[2], sizeof(place));
  if (count == 0U || count > NB_MAX_ENTRY_STROKES ||
      count > NB_MAX_FRAME_STROKES - *frame_strokes || entry->p[1] != first_slot ||
      first_slot > header->stop_count ||
      count * NB_STROKE_SLOTS > header->stop_count - first_slot || entry->p[6] > 0xFFFFU ||
      (entry->p[7] | entry->p[8] | entry->p[9]) != 0U) {
    return 0;
  }
  for (k = 0; k < 4; k++) {
    if (!nb_stroke_number_ok(place[k])) {
      return 0;
    }
  }
  if (!(place[2] > 0.0f && place[3] > 0.0f)) {
    return 0;
  }
  records = nb_stroke_records(sidecar, header, first_slot);
  for (i = 0; i < count; i++) {
    NbStroke s;
    float numbers[13];
    int solid, dashed;
    memcpy(&s, records + (size_t)i * sizeof(s), sizeof(s));
    memcpy(numbers, &s, sizeof(numbers));
    for (k = 0; k < 13; k++) {
      if (!nb_stroke_number_ok(numbers[k])) {
        return 0;
      }
    }
    solid = s.dash == 0.0f && s.gap == 0.0f && s.phase == 0.0f;
    dashed = s.dash > 0.0f && s.gap > 0.0f && s.phase >= 0.0f &&
             s.phase <= (float)(s.dash + s.gap) && s.width[0] == s.width[1];
    if (s.width[0] < 0.0f || s.width[1] < 0.0f || !(solid || dashed) ||
        s.ends > NB_STROKE_ROUND_ENDS ||
        (s.ends == NB_STROKE_ROUND_ENDS && !(solid && s.width[0] == s.width[1])) || s.zero != 0U) {
      return 0;
    }
  }
  *frame_strokes += count;
  return count * NB_STROKE_SLOTS;
}

// What to draw a checked entry with. A stroke is `2 * (steps + 1)` vertices of a triangle strip.
static inline NbStrokeUniform nb_stroke_uniform(const uint8_t *sidecar,
                                                const NbSidecarHeader *header,
                                                const NbSidecarEntry *entry, float viewport_w,
                                                float viewport_h) {
  const uint8_t *records = nb_stroke_records(sidecar, header, entry->p[1]);
  NbStrokeUniform u;
  float most = 0.0f, unit;
  uint32_t i;
  int c;
  memset(&u, 0, sizeof(u));
  u.viewport[0] = viewport_w;
  u.viewport[1] = viewport_h;
  memcpy(u.origin, &entry->p[2], sizeof(u.origin));
  memcpy(u.scale, &entry->p[4], sizeof(u.scale));
  u.opacity = (float)entry->p[6] / 65535.0f;
  unit = u.scale[0] < u.scale[1] ? u.scale[0] : u.scale[1];
  for (i = 0; i < entry->p[0]; i++) {
    NbStroke s;
    float bend[2] = {0.0f, 0.0f}, m, w;
    memcpy(&s, records + (size_t)i * sizeof(s), sizeof(s));
    for (c = 0; c < 2; c++) {
      const float a = (s.p[c] - 2.0f * s.p[2 + c] + s.p[4 + c]) * u.scale[c];
      const float b = (s.p[2 + c] - 2.0f * s.p[4 + c] + s.p[6 + c]) * u.scale[c];
      bend[0] += a * a;
      bend[1] += b * b;
    }
    m = sqrtf(bend[0] > bend[1] ? bend[0] : bend[1]);
    w = (s.width[0] > s.width[1] ? s.width[0] : s.width[1]) * unit;
    if (m >= 0.01f && m + w > most) {
      most = m + w;
    }
  }
  most = ceilf(sqrtf(3.0f * most));
  // Written so that a number past any float is the most as well.
  u.steps = most < (float)NB_STROKE_MAX_STEPS ? (uint32_t)most : NB_STROKE_MAX_STEPS;
  if (u.steps == 0U) {
    u.steps = 1U;
  }
  return u;
}

#endif // NATIVEBIT_STROKES_H
