#pragma once
#include <stdint.h>

// Chord tag 15 is private to machine controls. Only the modifier family
// crosses this boundary. Every other key or mouse press is a cancellation.
typedef struct {
  int tickets[5];
  int modifier, edges;
  uint32_t start;
} NbTap;

static inline int nb_tap_modifier(uint32_t chord) {
  return chord >= 0xf1 && chord <= 0xf4 ? (int)(chord - 0xf0) : 0;
}
static inline int nb_tap_any(const NbTap *t) {
  return t->tickets[1] || t->tickets[2] || t->tickets[3] || t->tickets[4];
}
static inline int nb_tap_remove(NbTap *t, int ticket) {
  for (int i=1; i<=4; ++i) if (t->tickets[i]==ticket) {
    t->tickets[i]=0;
    if (t->modifier==i) t->edges=0;
    return 1;
  }
  return 0;
}
static inline int nb_tap_step(NbTap *t, int mod, int down, uint32_t now, uint32_t limit) {
  // Unsigned elapsed time survives a 32-bit host timestamp wrapping.
  if (now-t->start > limit || mod!=t->modifier) t->edges=0;
  if (!t->tickets[mod] || down!=(t->edges%2==0)) {
    t->edges=0;
    return 0;
  }
  if (!t->edges) { t->start=now; t->modifier=mod; }
  if (++t->edges<4) return 0;
  t->edges=0;
  return t->tickets[mod];
}
