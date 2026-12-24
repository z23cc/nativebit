#ifndef NB_TEXT_RANGES_H
#define NB_TEXT_RANGES_H
#include <stdint.h>
#include <stdbool.h>

// Text v1. Positions are UTF-16 gaps. The last gap is always a boundary.
enum { NB_CHAR = 1, NB_WORD = 2, NB_PARAGRAPH = 4, NB_LINE = 8, NB_DOCUMENT = 16 };
typedef struct {
  const uint8_t *marks;
  int32_t length;
  const int32_t *lines;
  int32_t count;
} NbText;
typedef struct { int32_t start, end; } NbTextRange;
typedef struct { int32_t start, removed, inserted; } NbSplice;
typedef struct { uint64_t revision; NbSplice edits[64]; } NbEdits;
typedef struct { int32_t start, end; float x, y, w, h, caret; } NbTextBox;

static inline void nb_text_edit(NbEdits *log, NbSplice change) {
  log->edits[log->revision++ % 64] = change;
}

// An insertion at the caret advances it. An endpoint in replaced text
// follows its leading or trailing edge, keeping a collapsed range collapsed.
static inline bool nb_text_track(const NbEdits *log, uint64_t rev, NbTextRange *r) {
  if (log->revision - rev > 64) return false;
  while (rev < log->revision) {
    NbSplice s = log->edits[rev++ % 64];
    int32_t last = s.start + s.removed, delta = s.inserted - s.removed;
    bool caret = r->start == r->end;
    if (r->start >= last) r->start += delta;
    else if (r->start > s.start) r->start = s.start + (caret ? s.inserted : 0);
    if (r->end >= last) r->end += delta;
    else if (r->end > s.start) r->end = s.start + s.inserted;
  }
  return true;
}

static inline int32_t nb_text_line(NbText t, int32_t pos) {
  if (pos < 0 || pos > t.length || t.count <= 0 || !t.lines) return -1;
  int32_t lo = 0, hi = t.count;
  while (lo + 1 < hi) {
    int32_t mid = lo + (hi - lo) / 2;
    if (t.lines[mid] > pos) hi = mid;
    else lo = mid;
  }
  return lo;
}

static inline int32_t nb_text_step(NbText t, int32_t pos, int unit, int dir) {
  if (pos < 0) return 0;
  if (pos > t.length) return t.length;
  if (t.count <= 0 || !t.lines || !t.marks) return pos;
  if (unit == NB_DOCUMENT) return dir < 0 ? 0 : t.length;
  if (unit == NB_LINE) {
    int32_t i = nb_text_line(t, pos);
    if (dir < 0) return t.lines[i > 0 && pos == t.lines[i] ? i - 1 : i];
    return i + 1 < t.count ? t.lines[i + 1] : t.length;
  }
  while (dir < 0 ? pos > 0 : pos < t.length) {
    pos += dir < 0 ? -1 : 1;
    if (t.marks[pos] & unit) break;
  }
  return pos;
}

static inline NbTextRange nb_text_unit(NbText t, int32_t pos, int unit) {
  if (pos < 0 || pos > t.length || t.count <= 0 || !t.lines || !t.marks ||
      (pos == t.length && (unit == NB_LINE || unit == NB_PARAGRAPH) && t.lines[t.count-1] == pos)) {
    int32_t at = pos < 0 ? 0 : pos > t.length ? t.length : pos;
    NbTextRange empty = {at,at};
    return empty;
  }
  int32_t start = pos ? nb_text_step(t, pos + (pos < t.length), unit, -1) : 0;
  int32_t end = nb_text_step(t, start, unit, 1);
  NbTextRange r = {start, end};
  return r;
}
#endif
