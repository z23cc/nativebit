#pragma once

namespace nb {
struct Rect { int x, y, w, h; };

inline Rect rotate(Rect r, int width, int height, unsigned turns) {
  switch (turns) {
    case 1: return {height - r.y - r.h, r.x, r.h, r.w};
    case 2: return {width - r.x - r.w, height - r.y - r.h, r.w, r.h};
    case 3: return {r.y, width - r.x - r.w, r.h, r.w};
    default: return r;
  }
}

inline Rect unrotate(Rect r, int width, int height, unsigned turns) {
  return rotate(r, turns & 1 ? height : width, turns & 1 ? width : height, (4 - turns) % 4);
}
} // namespace nb
