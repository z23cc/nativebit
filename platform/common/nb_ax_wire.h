#ifndef NATIVEBIT_AX_WIRE_H
#define NATIVEBIT_AX_WIRE_H

#include "nb_wire.h"

// Check the header even when an empty tree has no records to validate.
static inline int nb_ax_valid_version(uint16_t version) {
  return version == NB_AX_VERSION || version == NB_AX_VERSION_V2 || version == NB_AX_VERSION_V3 ||
         version == NB_AX_VERSION_V4 || version == NB_AX_VERSION_V5;
}

// The v5 controls whose value can be rejected, so NB_AX_NODE_FLAG_INVALID and an ErrorMessage
// owner relationship are meaningful on them (aria-invalid parity).
static inline int nb_ax_role_allows_invalid(uint32_t role) {
  return role == NB_AX_ROLE_TEXT_FIELD || role == NB_AX_ROLE_TEXT_AREA ||
         role == NB_AX_ROLE_CHECK_BOX || role == NB_AX_ROLE_RADIO_BUTTON ||
         role == NB_AX_ROLE_SWITCH || role == NB_AX_ROLE_COMBO_BOX;
}

static inline int nb_ax_valid_role_flags(uint16_t version, uint32_t role, uint32_t flags) {
  if (role == 0) return 0;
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
// aria-errormessage is honored solely while aria-invalid holds.
static inline int nb_ax_valid_relation(uint32_t role, int32_t idx, uint32_t current,
                                       uint32_t target_role, uint32_t target_flags) {
  if (role != NB_AX_ROLE_TAB_PANEL && role != NB_AX_ROLE_LIST_BOX &&
      role != NB_AX_ROLE_TOOLTIP && role != NB_AX_ROLE_ERROR_MESSAGE) return 1;
  if (idx == -1) return 1;
  if (idx < 0 || (uint32_t)idx >= current) return 0;
  if (role == NB_AX_ROLE_TOOLTIP) return target_role > 0 && target_role <= NB_AX_ROLE_MAX_V3;
  if (role == NB_AX_ROLE_ERROR_MESSAGE)
    return nb_ax_role_allows_invalid(target_role) && (target_flags & NB_AX_NODE_FLAG_INVALID) != 0;
  if (role == NB_AX_ROLE_TAB_PANEL)
    return target_role == NB_AX_ROLE_TAB && (target_flags & NB_AX_NODE_FLAG_SELECTED) != 0;
  return target_role == NB_AX_ROLE_COMBO_BOX && (target_flags & NB_AX_NODE_FLAG_EXPANDED) != 0;
}

#endif
