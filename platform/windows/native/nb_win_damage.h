#ifndef NATIVEBIT_WIN_DAMAGE_H
#define NATIVEBIT_WIN_DAMAGE_H

#include "../../common/nb_wire.h"

#include <algorithm>
#include <cmath>
#include <cstring>
#include <vector>

// Input is a validated, preflighted packet. Rectangles are half-open physical pixels.
namespace nb_damage {

struct Rect {
  int left = 0, top = 0, right = 0, bottom = 0;

  uint64_t area() const {
    return static_cast<uint64_t>(right - left) * static_cast<uint64_t>(bottom - top);
  }

  void include(Rect other) {
    if (!other.area()) return;
    if (!area()) {
      *this = other;
      return;
    }
    left = std::min(left, other.left);
    top = std::min(top, other.top);
    right = std::max(right, other.right);
    bottom = std::max(bottom, other.bottom);
  }
};

struct Frame {
  NbFrameHeader header{};
  uint32_t font_epoch = 0, icon_epoch = 0;
  std::vector<NbCmdWire> commands;
  std::vector<NbQuad> quads;
  std::vector<NbSidecarEntry> entries;
  std::vector<NbSidecarStop> stops;
  std::vector<Rect> ink;

  Rect viewport() const {
    return {0, 0, static_cast<int>(header.viewport_w_px), static_cast<int>(header.viewport_h_px)};
  }

  Rect bounds(const NbQuad &q) const {
    if (q.w <= 0 || q.h <= 0) return {};
    const auto view = viewport();
    if (!std::isfinite(q.x) || !std::isfinite(q.y) || !std::isfinite(q.w) || !std::isfinite(q.h))
      return view;
    auto clamp = [](double v, int limit) {
      return static_cast<int>(std::clamp(v, 0.0, static_cast<double>(limit)));
    };
    // Include the shader's antialias fringe. Clamp before narrowing extreme coordinates.
    return {clamp(std::floor(double(q.x)) - 2, view.right),
            clamp(std::floor(double(q.y)) - 2, view.bottom),
            clamp(std::ceil(double(q.x) + q.w) + 2, view.right),
            clamp(std::ceil(double(q.y) + q.h) + 2, view.bottom)};
  }
};

inline bool bounded(const NbFrameHeader &h) {
  return (h.flags & 1U) && uint64_t{h.cmd_count} + h.quad_count <= 16384;
}

inline bool eligible(const Frame &frame) {
  if (!bounded(frame.header)) return false;
  for (const auto &q : frame.quads)
    if (q.shadow_rgba >> 24) return false;
  for (const auto &e : frame.entries)
    if (e.kind == NB_EXT_SURFACE_QUAD) return false;
  return true;
}

inline Rect plan(const Frame &old, const Frame &next) {
  const auto full = next.viewport();
  const auto &a = old.header;
  const auto &b = next.header;
  if (a.viewport_w_px != b.viewport_w_px || a.viewport_h_px != b.viewport_h_px ||
      a.scale_factor != b.scale_factor || a.clear_rgba != b.clear_rgba ||
      old.font_epoch != next.font_epoch || old.icon_epoch != next.icon_epoch ||
      old.commands.size() != next.commands.size() || old.quads.size() != next.quads.size() ||
      old.entries.size() != next.entries.size() ||
      old.stops.size() != next.stops.size() ||
      (!next.entries.empty() && std::memcmp(old.entries.data(), next.entries.data(),
                                            next.entries.size() * sizeof(NbSidecarEntry))) ||
      (!next.stops.empty() && std::memcmp(old.stops.data(), next.stops.data(),
                                          next.stops.size() * sizeof(NbSidecarStop)))) {
    return full;
  }
  Rect region;
  for (size_t i = 0; i < next.commands.size(); ++i) {
    const auto &before = old.commands[i];
    const auto &after = next.commands[i];
    if (!std::memcmp(&before, &after, sizeof(before))) continue;
    if (before.tag != NB_CMD_DRAW_SHAPE || after.tag != NB_CMD_DRAW_SHAPE) return full;
    region.include(old.ink[i]);
    region.include(next.ink[i]);
  }
  for (size_t i = 0; i < next.quads.size(); ++i) {
    if (!std::memcmp(&old.quads[i], &next.quads[i], sizeof(NbQuad))) continue;
    region.include(old.bounds(old.quads[i]));
    region.include(next.bounds(next.quads[i]));
  }
  return region.area() * 5 > full.area() * 3 ? full : region;
}

} // namespace nb_damage
#endif
