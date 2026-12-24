#pragma once
#include <algorithm>
#include <cstdint>
#include <vector>

namespace nb_view {
struct Placement {
  uint64_t id;
  uint32_t command;
  bool inert;
  float x, y, w, h, left, top, width, height, opacity, zoom;
  std::vector<float> regions;
};

struct Frame {
  uint32_t id = 0, metrics = 0;
  float scale = 0;
  std::vector<Placement> rows;
};

// First the visible clip, then the interactive regions painted after it.
inline bool contains(const Placement& p, float x, float y) {
  if (p.inert) return false;
  const float *a = p.regions.data(), *end = a + p.regions.size();
  bool base = true;
  while (end - a >= 5) {
    bool inside = x >= a[0] && y >= a[1] && x < a[0] + a[2] && y < a[1] + a[3];
    int rounds = int(a[4]);
    a += 5;
    if (rounds < 0 || rounds > (end - a) / 8) return false;
    for (; rounds; --rounds, a += 8) {
      float u = x - a[0], v = y - a[1];
      int c = u < a[2] / 2 ? (v < a[3] / 2 ? 4 : 7) : (v < a[3] / 2 ? 5 : 6);
      float r = std::min(a[c], std::min(a[2], a[3]) * 0.5f);
      float dx = std::max(0.f, r - std::min(u, a[2] - u)), dy = std::max(0.f, r - std::min(v, a[3] - v));
      if (dx * dx + dy * dy > r * r) inside = false;
    }
    if (inside != base) return false;
    base = false;
  }
  return !base && a == end;
}
} // namespace nb_view
