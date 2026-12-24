#pragma once
#include "nb_backdrop_blur.h"
#include "nb_box_fill.h"
#include "nb_strokes.h"
#include <algorithm>
#include <cmath>
#include <cstring>

namespace nb_packet {
constexpr uint32_t kMaxTexture = 16384;
constexpr size_t kMaxClipDepth = 64;

struct Packet {
  NbFrameHeader header{};
  NbSidecarHeader sidecar{};
  const uint8_t *commands = nullptr;
  const uint8_t *quads = nullptr;
  const uint8_t *entries = nullptr;
  const uint8_t *extra = nullptr;
};

template <typename T> T read_wire(const void *bytes) {
  T value;
  std::memcpy(&value, bytes, sizeof(value));
  return value;
}

template <typename T> T record(const uint8_t *bytes, uint32_t index) {
  return read_wire<T>(bytes + static_cast<size_t>(index) * sizeof(T));
}

inline bool good_dimensions(uint32_t w, uint32_t h) {
  return w > 0 && h > 0 && w <= kMaxTexture && h <= kMaxTexture;
}

inline bool valid_quad(const NbQuad &q) {
  return q.reserved == 0 && std::isfinite(q.x) && std::isfinite(q.y) && std::isfinite(q.w) &&
         std::isfinite(q.h) && std::isfinite(q.r_tl) && std::isfinite(q.r_tr) &&
         std::isfinite(q.r_br) && std::isfinite(q.r_bl) && std::isfinite(q.border_width) &&
         std::isfinite(q.shadow_blur) && std::isfinite(q.shadow_offset_x) &&
         std::isfinite(q.shadow_offset_y);
}

inline int32_t validate(const uint8_t *base, int32_t base_len, const uint8_t *extra, int32_t extra_len,
                 Packet &packet) {
  if (!base || base_len < static_cast<int32_t>(sizeof(NbFrameHeader))) {
    return NB_SUBMIT_RETRY;
  }
  const auto h = read_wire<NbFrameHeader>(base);
  const uint64_t cmd_end = sizeof(h) + uint64_t{h.cmd_count} * sizeof(NbCmdWire);
  const uint64_t quad_offset = (cmd_end + 15U) & ~uint64_t{15};
  const uint64_t total = quad_offset + uint64_t{h.quad_count} * sizeof(NbQuad);
  if (h.magic != NB_FRAME_MAGIC || h.version != NB_FRAME_VERSION || (h.flags & ~1U) != 0 ||
      !std::isfinite(h.scale_factor) || h.scale_factor <= 0.0f || h.cmd_offset != sizeof(h) ||
      h.quad_offset != quad_offset || h.total_bytes != total ||
      total != static_cast<uint64_t>(base_len) || h.aux_offset != 0 || h.aux_bytes != 0 ||
      read_wire<uint64_t>(h.reserved) != 0) {
    return NB_SUBMIT_RETRY;
  }
  for (size_t i = static_cast<size_t>(cmd_end); i < h.quad_offset; ++i) {
    if (base[i] != 0) {
      return NB_SUBMIT_RETRY;
    }
  }
  packet.header = h;
  packet.commands = base + h.cmd_offset;
  packet.quads = base + h.quad_offset;
  size_t depth = 0;
  for (uint32_t i = 0; i < h.cmd_count; ++i) {
    const auto cmd = record<NbCmdWire>(packet.commands, i);
    switch (cmd.tag) {
    case NB_CMD_PUSH_CLIP:
      if ((cmd.w5 | cmd.w6 | cmd.w7) != 0 || depth == kMaxClipDepth) {
        return NB_SUBMIT_RETRY;
      }
      ++depth;
      break;
    case NB_CMD_POP_CLIP:
      if ((cmd.w1 | cmd.w2 | cmd.w3 | cmd.w4 | cmd.w5 | cmd.w6 | cmd.w7) != 0 || depth == 0) {
        return NB_SUBMIT_RETRY;
      }
      --depth;
      break;
    case NB_CMD_DRAW_QUAD_RANGE:
      if ((cmd.w3 | cmd.w4 | cmd.w5 | cmd.w6 | cmd.w7) != 0 ||
          uint64_t{cmd.w1} + cmd.w2 > h.quad_count) {
        return NB_SUBMIT_RETRY;
      }
      break;
    case NB_CMD_DRAW_SHAPE: {
      float zoom = 1.0f;
      if (!nb_wire_shape_zoom(cmd.w7, &zoom) || !std::isfinite(read_wire<float>(&cmd.w4)) ||
          !std::isfinite(read_wire<float>(&cmd.w5))) {
        return NB_SUBMIT_RETRY;
      }
      break;
    }
    default:
      return NB_SUBMIT_RETRY;
    }
  }
  if (depth != 0) {
    return NB_SUBMIT_RETRY;
  }
  for (uint32_t i = 0; i < h.quad_count; ++i) {
    if (record<NbQuad>(packet.quads, i).reserved != 0) {
      return NB_SUBMIT_RETRY;
    }
  }
  if (extra_len != 0) {
    if (!extra || extra_len < static_cast<int32_t>(sizeof(NbSidecarHeader))) {
      return NB_SUBMIT_RETRY;
    }
    const auto sh = read_wire<NbSidecarHeader>(extra);
    if (sh.magic != NB_SIDECAR_MAGIC) {
      return NB_SUBMIT_RETRY;
    }
    if (sh.version != NB_SIDECAR_VERSION) {
      return NB_SUBMIT_UNSUPPORTED_FEATURE;
    }
    const uint64_t bytes = nb_sidecar_expected_bytes(&sh);
    if ((sh.flags != 0) != ((sh.required_caps & NB_CAP_VISUAL) != 0) || !nb_sidecar_table_allowed(&sh) ||
        sh.frame_id != h.frame_id ||
        sh.entry_count > h.cmd_count || sh.total_bytes != bytes ||
        bytes != static_cast<uint64_t>(extra_len)) {
      return NB_SUBMIT_RETRY;
    }
    if ((sh.required_caps & ~NB_CAP_ALL) != 0) {
      return NB_SUBMIT_UNSUPPORTED_FEATURE;
    }
    packet.sidecar = sh;
    packet.entries = extra + sizeof(sh);
    packet.extra = extra;
  }

  if (!good_dimensions(h.viewport_w_px, h.viewport_h_px)) {
    return NB_SUBMIT_RETRY;
  }
  for (uint32_t i = 0; i < h.quad_count; ++i) {
    if (!valid_quad(record<NbQuad>(packet.quads, i))) {
      return NB_SUBMIT_RETRY;
    }
  }
  uint32_t entry_index = 0;
  if (!nb_validate_effects(nb_effects(extra,packet.sidecar), packet.commands,h.cmd_count,packet.entries,packet.sidecar.entry_count)) return NB_SUBMIT_RETRY;
  uint32_t caps = packet.sidecar.flags ? NB_CAP_VISUAL : 0;
  uint32_t rounded = 0;
  uint32_t turned = 0;
  uint32_t next_stop = 0;
  uint32_t frame_strokes = 0;
  NbBlurBudget blur_budget{};
  uint32_t grouped = 0, groups = 0;
  uint32_t clip_kinds[kMaxClipDepth]{}; // of the entry on each, 0 without one
  uint64_t next_quad = 0;
  const auto count = packet.sidecar.entry_count;
  auto entry = count ? record<NbSidecarEntry>(packet.entries, 0) : NbSidecarEntry{};
  for (uint32_t i = 0; i < h.cmd_count; ++i) {
    const auto cmd = record<NbCmdWire>(packet.commands, i);
    if (cmd.tag == NB_CMD_DRAW_QUAD_RANGE) {
      if (cmd.w2 == 0 || cmd.w1 != next_quad) {
        return NB_SUBMIT_RETRY;
      }
      next_quad += cmd.w2;
    }
    const bool has_entry = entry_index < count && entry.cmd_ordinal == i;
    if (cmd.tag == NB_CMD_PUSH_CLIP) {
      clip_kinds[depth++] = has_entry ? entry.kind : 0U;
    } else if (cmd.tag == NB_CMD_POP_CLIP) {
      --depth;
      rounded -= clip_kinds[depth] == NB_EXT_ROUNDED_CLIP ? 1U : 0U;
      grouped -= clip_kinds[depth] == NB_EXT_GROUP ? 1U : 0U;
      turned -= clip_kinds[depth] == NB_EXT_TURN ? 1U : 0U;
    }
    if (!has_entry) {
      continue;
    }
    switch (entry.kind) {
    case NB_EXT_ROUNDED_CLIP: {
      caps |= NB_CAP_ROUNDED_CLIP;
      float p[8];
      std::memcpy(p, entry.p, sizeof(p));
      if (cmd.tag != NB_CMD_PUSH_CLIP || (entry.p[8] | entry.p[9]) != 0 ||
          !std::all_of(p, p + 8, [](float x) { return std::isfinite(x); }) || p[2] <= 0.0f ||
          p[3] <= 0.0f || *std::min_element(p + 4, p + 8) < 0.0f ||
          *std::max_element(p + 4, p + 8) <= 0.0f) {
        return NB_SUBMIT_RETRY;
      }
      if (++rounded > NB_MAX_ROUNDED_CLIP_DEPTH) {
        return NB_SUBMIT_UNSUPPORTED_FEATURE;
      }
      break;
    }
    case NB_EXT_ICON_QUAD:
    case NB_EXT_SURFACE_QUAD: {
      const bool icon = entry.kind == NB_EXT_ICON_QUAD;
      caps |= icon ? NB_CAP_R8_ICON_ATLAS : NB_CAP_OFFSCREEN_SURFACE;
      if (cmd.tag != NB_CMD_DRAW_QUAD_RANGE || cmd.w2 != 1 || entry.p[0] == 0 ||
          (entry.p[2] >> 16) != 0 ||
          (!icon && (entry.p[1] == 0 || (entry.p[3] & ~(0x100U | NB_SURFACE_NEAREST)) > NB_SURFACE_FIT_TILE))) {
        return NB_SUBMIT_RETRY;
      }
      if (!icon && (entry.p[3] & 0xFFU) == NB_SURFACE_FIT_TILE) {
        caps |= NB_CAP_SURFACE_TILE;
      }
      const auto q = record<NbQuad>(packet.quads, cmd.w1);
      if (q.w <= 0.0f || q.h <= 0.0f ||
          (icon ? std::any_of(entry.p + 3, entry.p + 10, [](uint32_t v) { return v != 0; })
                : !nb_wire_matrix(entry.p, &caps))) {
        return NB_SUBMIT_RETRY;
      }
      break;
    }
    case NB_EXT_FILL_QUAD: {
      caps |= NB_CAP_BOX_FILL;
      NbBoxFill fill;
      if (nb_read_box_fill(packet.extra, &packet.sidecar, &entry, cmd.tag, next_stop, &fill) == 0) {
        return NB_SUBMIT_UNSUPPORTED_FEATURE;
      }
      if (cmd.tag == NB_CMD_DRAW_QUAD_RANGE) {
        const auto q = cmd.w2 == 1 ? record<NbQuad>(packet.quads, cmd.w1) : NbQuad{};
        if (q.w <= 0.0f || q.h <= 0.0f) {
          return NB_SUBMIT_UNSUPPORTED_FEATURE;
        }
      }
      if (cmd.tag == NB_CMD_DRAW_SHAPE || fill.on_border != 0) {
        caps |= NB_CAP_INK_FILL;
      }
      next_stop += fill.count;
      break;
    }
    case NB_EXT_STROKES: {
      caps |= NB_CAP_STROKES;
      if (cmd.tag != NB_CMD_DRAW_QUAD_RANGE || cmd.w2 != 1) {
        return NB_SUBMIT_UNSUPPORTED_FEATURE;
      }
      const auto q = record<NbQuad>(packet.quads, cmd.w1);
      const auto slots = nb_check_strokes(packet.extra, &packet.sidecar, &entry, next_stop,
                                         &frame_strokes);
      if (q.w <= 0.0f || q.h <= 0.0f || slots == 0) {
        return NB_SUBMIT_UNSUPPORTED_FEATURE;
      }
      next_stop += slots;
      break;
    }
    case NB_EXT_BACKDROP_BLUR: {
      caps |= NB_CAP_BACKDROP_BLUR;
      const bool one = cmd.tag == NB_CMD_DRAW_QUAD_RANGE && cmd.w2 == 1;
      const auto q = one ? record<NbQuad>(packet.quads, cmd.w1) : NbQuad{};
      if (q.w <= 0.0f || q.h <= 0.0f || grouped || turned != 0 ||
          nb_check_backdrop_blur(&entry, &h, &blur_budget) == 0) {
        return NB_SUBMIT_UNSUPPORTED_FEATURE;
      }
      break;
    }
    case NB_EXT_SHADOW: {
      caps |= NB_CAP_SHADOW;
      if (cmd.tag != NB_CMD_DRAW_QUAD_RANGE || cmd.w2 != 1) return NB_SUBMIT_UNSUPPORTED_FEATURE;
      const auto q = record<NbQuad>(packet.quads, cmd.w1);
      if (!nb_wire_shadow(entry.p, &q)) return NB_SUBMIT_UNSUPPORTED_FEATURE;
      break;
    }
    case NB_EXT_GROUP:
      caps |= NB_CAP_GROUP;
      if (cmd.tag != NB_CMD_PUSH_CLIP || grouped>=2 || turned || ++groups > 64 ||
          !nb_wire_group(entry.p)) return NB_SUBMIT_UNSUPPORTED_FEATURE;
      ++grouped;
      break;
    case NB_EXT_TURN: {
      caps |= NB_CAP_TURN;
      NbTurnWire turn;
      if (cmd.tag != NB_CMD_PUSH_CLIP || ++turned > NB_MAX_TURN_DEPTH ||
          nb_wire_turn(entry.p, &turn) == 0) {
        return NB_SUBMIT_UNSUPPORTED_FEATURE;
      }
      break;
    }
    default:
      return NB_SUBMIT_UNSUPPORTED_FEATURE;
    }
    if (++entry_index < count) {
      entry = record<NbSidecarEntry>(packet.entries, entry_index);
      if (entry.cmd_ordinal <= i) {
        return NB_SUBMIT_RETRY;
      }
    }
  }
  if (next_quad != h.quad_count || entry_index != count) {
    return NB_SUBMIT_RETRY;
  }
  if (next_stop != packet.sidecar.stop_count) {
    return NB_SUBMIT_UNSUPPORTED_FEATURE;
  }
  const bool icons = (caps & NB_CAP_R8_ICON_ATLAS) != 0;
  return caps == packet.sidecar.required_caps && icons == (packet.sidecar.icon_epoch != 0)
             ? NB_SUBMIT_ACCEPTED
             : NB_SUBMIT_RETRY;
}
} // namespace nb_packet
