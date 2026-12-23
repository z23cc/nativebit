#ifndef NATIVEBIT_AX_WIRE_H
#define NATIVEBIT_AX_WIRE_H

#include "nb_wire.h"

// Check the header even when an empty tree has no records to validate.
static inline int nb_ax_valid_version(uint16_t version) {
  return version == NB_AX_VERSION || version == NB_AX_VERSION_V2 || version == NB_AX_VERSION_V3 ||
         version == NB_AX_VERSION_V4 || version == NB_AX_VERSION_V5 || version == NB_AX_VERSION_V6;
}

// The v5 controls whose value can be rejected, so NB_AX_NODE_FLAG_INVALID and an ErrorMessage
// owner relationship are meaningful on them (aria-invalid parity).
static inline int nb_ax_role_allows_invalid(uint32_t role) {
  return role == NB_AX_ROLE_TEXT_FIELD || role == NB_AX_ROLE_TEXT_AREA ||
         role == NB_AX_ROLE_CHECK_BOX || role == NB_AX_ROLE_RADIO_BUTTON ||
         role == NB_AX_ROLE_SWITCH || role == NB_AX_ROLE_COMBO_BOX;
}

// Every node flag a v6 role 25..36 may carry, value mode bits included; 0 for any other role.
static inline uint32_t nb_ax_v6_role_mask(uint32_t role) {
  const uint32_t value_mode = 3U << 4;
  const uint32_t control = NB_AX_NODE_FLAG_ENABLED | NB_AX_NODE_FLAG_FOCUSED |
                           NB_AX_NODE_FLAG_FOCUSABLE | value_mode;
  switch (role) {
    case NB_AX_ROLE_LINK: return control | NB_AX_NODE_FLAG_PRESS;
    case NB_AX_ROLE_TOGGLE_BUTTON: return control | NB_AX_NODE_FLAG_PRESS | NB_AX_NODE_FLAG_CHECKED;
    case NB_AX_ROLE_DISCLOSURE: return control | NB_AX_NODE_FLAG_PRESS | NB_AX_NODE_FLAG_EXPANDED;
    case NB_AX_ROLE_SLIDER: return control | NB_AX_NODE_FLAG_SETTABLE | NB_AX_NODE_FLAG_STEPPABLE;
    case NB_AX_ROLE_TREE: return control;
    case NB_AX_ROLE_TREE_ITEM:
      return control | NB_AX_NODE_FLAG_PRESS | NB_AX_NODE_FLAG_SELECTED | NB_AX_NODE_FLAG_ACTIVE |
             NB_AX_NODE_FLAG_EXPANDED | NB_AX_NODE_FLAG_EXPANDABLE;
    // Passive, but its readable value ("42%") travels in the value string.
    case NB_AX_ROLE_PROGRESS_BAR: return NB_AX_NODE_FLAG_ENABLED | value_mode;
    case NB_AX_ROLE_SEPARATOR:
    case NB_AX_ROLE_TOOLBAR:
    case NB_AX_ROLE_MENU_BAR:
    case NB_AX_ROLE_IMAGE:
    case NB_AX_ROLE_HEADING: return NB_AX_NODE_FLAG_ENABLED;
    default: return 0U;
  }
}

static inline int nb_ax_valid_role_flags(uint16_t version, uint32_t role, uint32_t flags) {
  if (role == 0) return 0;
  if (version == NB_AX_VERSION_V6) {
    if (role > NB_AX_ROLE_MAX_V5) {
      if (role > NB_AX_ROLE_MAX_V6 || (flags & ~nb_ax_v6_role_mask(role)) != 0) return 0;
      if ((flags & (NB_AX_NODE_FLAG_FOCUSABLE | NB_AX_NODE_FLAG_ACTIVE | NB_AX_NODE_FLAG_SETTABLE |
                    NB_AX_NODE_FLAG_STEPPABLE)) &&
          !(flags & NB_AX_NODE_FLAG_ENABLED)) return 0;
      return role != NB_AX_ROLE_TREE_ITEM || !(flags & NB_AX_NODE_FLAG_EXPANDED) ||
             (flags & NB_AX_NODE_FLAG_EXPANDABLE) != 0;
    }
    version = NB_AX_VERSION_V5;  // Roles 1..24 keep their v5 rules.
  }
  if (version == NB_AX_VERSION) {
    return role <= NB_AX_ROLE_MAX_V1 && (flags & ~NB_AX_NODE_MASK_V1) == 0;
  }
  if (version == NB_AX_VERSION_V2) {
    if (role > NB_AX_ROLE_MAX_V2 || (flags & ~NB_AX_NODE_MASK_V2) != 0) return 0;
  } else if (version == NB_AX_VERSION_V3 || version == NB_AX_VERSION_V4 ||
             version == NB_AX_VERSION_V5) {
    int is_v5 = (version == NB_AX_VERSION_V5);
    if ((version == NB_AX_VERSION_V4 || is_v5) && role > NB_AX_ROLE_MAX_V3)
      return role <= (is_v5 ? NB_AX_ROLE_MAX_V5 : NB_AX_ROLE_MAX_V4) &&
             (flags & ~NB_AX_NODE_FLAG_ENABLED) == 0;
    if (role > NB_AX_ROLE_MAX_V3 ||
        (flags & ~(is_v5 ? NB_AX_NODE_MASK_V5 : NB_AX_NODE_MASK_V3)) != 0) return 0;
    if ((flags & NB_AX_NODE_FLAG_INVALID) && !nb_ax_role_allows_invalid(role)) return 0;
    if ((flags & NB_AX_NODE_FLAG_SELECTED) &&
        role != NB_AX_ROLE_TAB && role != NB_AX_ROLE_LIST_OPTION) return 0;
    if ((flags & NB_AX_NODE_FLAG_EXPANDED) && role != NB_AX_ROLE_COMBO_BOX) return 0;
    if ((flags & NB_AX_NODE_FLAG_ACTIVE) &&
        (role != NB_AX_ROLE_LIST_OPTION || !(flags & NB_AX_NODE_FLAG_ENABLED))) return 0;
    if ((flags & NB_AX_NODE_FLAG_FOCUSABLE) && role > NB_AX_ROLE_MAX_V2 &&
        role != NB_AX_ROLE_TAB && role != NB_AX_ROLE_COMBO_BOX) return 0;
  } else {
    return 0;
  }
  if ((flags & NB_AX_NODE_FLAG_FOCUSABLE) != 0 &&
      (role <= NB_AX_ROLE_MAX_V1 || (flags & NB_AX_NODE_FLAG_ENABLED) == 0)) {
    return 0;
  }
  return (flags & NB_AX_NODE_FLAG_CHECKED) == 0 || role == NB_AX_ROLE_CHECK_BOX ||
         role == NB_AX_ROLE_RADIO_BUTTON || role == NB_AX_ROLE_SWITCH;
}

// For panels, popups, tooltips and error messages, row_index links to an earlier owner in this
// snapshot. An error message owns only a control currently published as invalid, mirroring how
// aria-errormessage is honored solely while aria-invalid holds. On the v6 roles row_index is a
// 1-based level, a position in basis points (-1 for an indeterminate ProgressBar) or -1.
static inline int nb_ax_valid_relation(uint32_t role, int32_t idx, uint32_t current,
                                       uint32_t target_role, uint32_t target_flags) {
  if (role > NB_AX_ROLE_MAX_V5) {
    if (role == NB_AX_ROLE_HEADING || role == NB_AX_ROLE_TREE_ITEM) return idx >= 1;
    if (role == NB_AX_ROLE_SLIDER) return idx >= 0 && idx <= NB_AX_RANGE_MAX;
    return idx == -1 || (role == NB_AX_ROLE_PROGRESS_BAR && idx >= 0 && idx <= NB_AX_RANGE_MAX);
  }
  if (role != NB_AX_ROLE_TAB_PANEL && role != NB_AX_ROLE_LIST_BOX &&
      role != NB_AX_ROLE_TOOLTIP && role != NB_AX_ROLE_ERROR_MESSAGE) return 1;
  if (idx == -1) return 1;
  if (idx < 0 || (uint32_t)idx >= current) return 0;
  // The overlay roles 21..24 never own a tooltip.
  if (role == NB_AX_ROLE_TOOLTIP)
    return target_role > 0 &&
           (target_role <= NB_AX_ROLE_MAX_V3 || target_role > NB_AX_ROLE_MAX_V5);
  if (role == NB_AX_ROLE_ERROR_MESSAGE)
    return nb_ax_role_allows_invalid(target_role) && (target_flags & NB_AX_NODE_FLAG_INVALID) != 0;
  if (role == NB_AX_ROLE_TAB_PANEL)
    return target_role == NB_AX_ROLE_TAB && (target_flags & NB_AX_NODE_FLAG_SELECTED) != 0;
  return target_role == NB_AX_ROLE_COMBO_BOX && (target_flags & NB_AX_NODE_FLAG_EXPANDED) != 0;
}

// The step sizes in a Slider's row_count, in basis points. Other roles count rows in it.
static inline int32_t nb_ax_small_step(int32_t row_count) { return row_count & 0xFFFF; }
static inline int32_t nb_ax_large_step(int32_t row_count) { return (row_count >> 16) & 0xFFFF; }

static inline int nb_ax_valid_steps(uint32_t role, int32_t row_count) {
  return role != NB_AX_ROLE_SLIDER ||
         (nb_ax_small_step(row_count) <= NB_AX_RANGE_MAX &&
          nb_ax_large_step(row_count) <= NB_AX_RANGE_MAX);
}

// Expand and Collapse need Press on the controls a press opens; an expandable TreeItem has its own.
static inline int nb_ax_allows_expand(uint32_t role, uint32_t flags) {
  if (!(flags & NB_AX_NODE_FLAG_ENABLED)) return 0;
  if (role == NB_AX_ROLE_TREE_ITEM) return (flags & NB_AX_NODE_FLAG_EXPANDABLE) != 0;
  return (role == NB_AX_ROLE_COMBO_BOX || role == NB_AX_ROLE_DISCLOSURE) &&
         (flags & NB_AX_NODE_FLAG_PRESS) != 0;
}

// Increment and Decrement.
static inline int nb_ax_allows_step(uint32_t role, uint32_t flags) {
  return role == NB_AX_ROLE_SLIDER && (flags & NB_AX_NODE_FLAG_ENABLED) != 0 &&
         (flags & NB_AX_NODE_FLAG_STEPPABLE) != 0;
}

// SetRange.
static inline int nb_ax_allows_set_range(uint32_t role, uint32_t flags) {
  return role == NB_AX_ROLE_SLIDER && (flags & NB_AX_NODE_FLAG_ENABLED) != 0 &&
         (flags & NB_AX_NODE_FLAG_SETTABLE) != 0;
}

#endif
