#pragma once
#include <stdint.h>
typedef struct { uint64_t since, bytes, completed; } NbIdle;
static inline int nb_stalled(NbIdle *s, uint64_t now, uint64_t bytes, uint64_t completed) {
  if (completed != s->completed || bytes > s->bytes) {
    s->since = now;
    s->bytes = bytes;
    s->completed = completed;
  }
  return now - s->since >= 60000;
}
