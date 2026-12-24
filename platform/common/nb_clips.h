#ifndef NATIVEBIT_CLIPS_H
#define NATIVEBIT_CLIPS_H

// The rounded clips and the turned groups open at one command, for the native renderers. The rules
// are in `packages/nativebit/engine/turn_wire.mbt`. Valid C11 and C++17.
//
// A group is cut by the scissor of the window, by the clips in it, and by all that is open around it,
// each in the pixels of its own group.

#include <stdint.h>
#include <string.h>

#include "nb_wire.h"

typedef struct {
  float axes[4]; // xx xy yx yy of NbTurnWire, from flat pixels to the window
  float inverse[4]; // the same from the window to flat pixels
  float shift[2];
  float back[2];
  float clip[4]; // left, top, right, bottom of the plain clips of the group, in flat pixels
} NbOpenTurn;

// The shaders take this as it is, in rows of 16 bytes: all up to `turn` in one constant buffer, and
// `turn` in another, which is there in a turned group alone.
typedef struct {
  uint32_t count; // of rounded clips
  uint32_t turns;
  uint32_t owners; // four bits for each rounded clip: 0 for the window, n for the nth open turn
  float curve;
  float rects[NB_MAX_ROUNDED_CLIP_DEPTH][4]; // x y w h
  float radii[NB_MAX_ROUNDED_CLIP_DEPTH][4];
  float curves[NB_MAX_ROUNDED_CLIP_DEPTH];
  NbOpenTurn turn[NB_MAX_TURN_DEPTH]; // the last open one is what is drawn in
} NbClipUniform;

NB_STATIC_ASSERT(sizeof(NbClipUniform) == 560, "NbClipUniform must be 560 bytes");

// What a push changes, for its pop.
typedef struct {
  uint32_t count;
  uint32_t turns;
  float clip[4];
} NbClipMark;

static inline NbClipMark nb_clip_mark(const NbClipUniform *c) {
  NbClipMark mark;
  memset(&mark, 0, sizeof(mark));
  mark.count = c->count;
  mark.turns = c->turns;
  if (c->turns != 0U) {
    memcpy(mark.clip, c->turn[c->turns - 1U].clip, sizeof(mark.clip));
  }
  return mark;
}

static inline void nb_clip_pop(NbClipUniform *c, const NbClipMark *mark) {
  c->count = mark->count;
  c->turns = mark->turns;
  if (mark->turns != 0U) {
    memcpy(c->turn[mark->turns - 1U].clip, mark->clip, sizeof(mark->clip));
  }
}

// Opens the clip of a checked PUSH_CLIP and of the entry on it, which is NULL without one. Returns 0
// when nothing of its group is left to see. Outside a turned group the caller cuts its scissor.
static inline int nb_clip_push(NbClipUniform *c, const NbCmdWire *cmd, const NbSidecarEntry *entry) {
  float *clip;
  if (entry != NULL && entry->kind == NB_EXT_TURN) {
    NbOpenTurn *t = &c->turn[c->turns];
    NbTurnWire w;
    double area;
    if (nb_wire_turn(entry->p, &w) == 0) {
      return 0;
    }
    area = (double)w.xx * w.yy - (double)w.xy * w.yx;
    memcpy(t->axes, &w.xx, sizeof(t->axes));
    memcpy(t->shift, &w.tx, sizeof(t->shift));
    t->inverse[0] = (float)(w.yy / area);
    t->inverse[1] = (float)(-w.xy / area);
    t->inverse[2] = (float)(-w.yx / area);
    t->inverse[3] = (float)(w.xx / area);
    t->back[0] = (float)(((double)w.ty * w.yx - (double)w.tx * w.yy) / area);
    t->back[1] = (float)(((double)w.tx * w.xy - (double)w.ty * w.xx) / area);
    t->clip[0] = w.clip_x;
    t->clip[1] = w.clip_y;
    t->clip[2] = w.clip_x + w.clip_w;
    t->clip[3] = w.clip_y + w.clip_h;
    c->turns++;
  } else {
    if (entry != NULL && entry->kind == NB_EXT_ROUNDED_CLIP) {
      const uint32_t at = 4U * c->count;
      c->owners = (c->owners & ~(15U << at)) | (c->turns << at);
      memcpy(c->rects[c->count], entry->p, sizeof(c->rects[0]));
      memcpy(c->radii[c->count], entry->p + 4, sizeof(c->radii[0]));
      c->curves[c->count] = c->curve;
      c->count++;
    }
    if (c->turns == 0U) {
      return 1;
    }
    clip = c->turn[c->turns - 1U].clip;
    for (int i = 0; i < 2; i++) {
      const float low = (float)(int32_t)(i == 0 ? cmd->w1 : cmd->w2);
      const float high = low + (float)(int32_t)(i == 0 ? cmd->w3 : cmd->w4);
      if (low > clip[i]) clip[i] = low;
      if (high < clip[2 + i]) clip[2 + i] = high;
    }
  }
  clip = c->turn[c->turns - 1U].clip;
  return clip[2] > clip[0] && clip[3] > clip[1];
}

#endif // NATIVEBIT_CLIPS_H
