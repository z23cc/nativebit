#ifndef NATIVEBIT_AX_WIRE_H
#define NATIVEBIT_AX_WIRE_H

#include "nb_wire.h"
#include <string.h>
#include <float.h>

// Check the header even when an empty tree has no records to validate.
static inline int nb_ax_valid_version(uint16_t version) {
  return version == NB_AX_VERSION_V7;
}

static inline int nb_ax_role_is_text(uint32_t role) {
  return role == NB_AX_ROLE_TEXT_FIELD || role == NB_AX_ROLE_TEXT_AREA;
}

// The v5 controls whose value can be rejected, so NB_AX_NODE_FLAG_INVALID and an ErrorMessage
// owner relationship are meaningful on them (aria-invalid parity).
static inline int nb_ax_role_allows_invalid(uint32_t role) {
  return role == NB_AX_ROLE_SPIN_BUTTON || role == NB_AX_ROLE_TEXT_FIELD || role == NB_AX_ROLE_TEXT_AREA ||
         role == NB_AX_ROLE_CHECK_BOX || role == NB_AX_ROLE_RADIO_BUTTON ||
         role == NB_AX_ROLE_SWITCH || role == NB_AX_ROLE_COMBO_BOX;
}

// Every node flag a v6 role 25..36 may carry, value mode bits included; 0 for any other role.
static inline uint32_t nb_ax_role_mask(uint32_t role) {
  const uint32_t value_mode = 3U << 4;
  const uint32_t control = NB_AX_NODE_FLAG_ENABLED | NB_AX_NODE_FLAG_FOCUSED |
                           NB_AX_NODE_FLAG_FOCUSABLE | value_mode;
  switch (role) {
    case NB_AX_ROLE_LINK: return control | NB_AX_NODE_FLAG_PRESS | NB_AX_NODE_CURRENT;
    case NB_AX_ROLE_GRID:
    case NB_AX_ROLE_TABLE:
    case NB_AX_ROLE_COLUMN_HEADER:
    case NB_AX_ROLE_ROW_HEADER: return control | NB_AX_NODE_FLAG_PRESS;
    case NB_AX_ROLE_CELL:
      return control | NB_AX_NODE_FLAG_PRESS | NB_AX_NODE_FLAG_SELECTED;
    case NB_AX_ROLE_TABLE_ROW: return control | NB_AX_NODE_FLAG_PRESS | NB_AX_NODE_FLAG_SELECTED | NB_AX_NODE_FLAG_ACTIVE;
    case NB_AX_ROLE_MENU_CHECK:
    case NB_AX_ROLE_MENU_RADIO: return control | NB_AX_NODE_FLAG_PRESS | NB_AX_NODE_FLAG_CHECKED |
        (role == NB_AX_ROLE_MENU_CHECK ? NB_AX_NODE_MIXED : 0U);
    case NB_AX_ROLE_SPIN_BUTTON: return control | NB_AX_NODE_FLAG_SETTABLE |
        NB_AX_NODE_FLAG_STEPPABLE | NB_AX_NODE_FLAG_INVALID;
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
  if (version != NB_AX_VERSION_V7 || role == 0 || (flags & NB_AX_NODE_CURRENT) > 0x10000U ||
      ((flags & NB_AX_NODE_MIXED) && (flags & NB_AX_NODE_FLAG_CHECKED))) return 0;
  flags &= ~NB_AX_NODE_SHORTCUT;
  if (role == 2) flags &= ~NB_AX_NODE_NAMED;
  if (role == 2 || role == 5 || role == 16 || role == 20) flags &= ~NB_AX_NODE_CURRENT;
  if (role == NB_AX_ROLE_CHECK_BOX) flags &= ~NB_AX_NODE_MIXED;
  if (role == NB_AX_ROLE_TEXT_FIELD) flags &= ~NB_AX_NODE_SECURE;
  if (nb_ax_role_is_text(role)) flags &= ~NB_AX_NODE_PLACEHOLDER;
  {
    if (role > NB_AX_ROLE_MAX_V5) {
      if (role > NB_AX_ROLE_MAX_V7 || (flags & ~nb_ax_role_mask(role)) != 0) return 0;
      if ((flags & (NB_AX_NODE_FLAG_FOCUSABLE | NB_AX_NODE_FLAG_ACTIVE | NB_AX_NODE_FLAG_SETTABLE |
                    NB_AX_NODE_FLAG_STEPPABLE)) &&
          !(flags & NB_AX_NODE_FLAG_ENABLED)) return 0;
      return role != NB_AX_ROLE_TREE_ITEM || !(flags & NB_AX_NODE_FLAG_EXPANDED) ||
             (flags & NB_AX_NODE_FLAG_EXPANDABLE) != 0;
    }
  }
  if (role > NB_AX_ROLE_MAX_V3) return (flags & ~NB_AX_NODE_FLAG_ENABLED) == 0;
  if ((flags & ~NB_AX_NODE_MASK_V5) != 0) return 0;
  {
    if ((flags & NB_AX_NODE_FLAG_INVALID) && !nb_ax_role_allows_invalid(role)) return 0;
    if ((flags & NB_AX_NODE_FLAG_SELECTED) &&
        role != NB_AX_ROLE_TAB && role != NB_AX_ROLE_LIST_OPTION) return 0;
    if ((flags & NB_AX_NODE_FLAG_EXPANDED) && role != NB_AX_ROLE_COMBO_BOX) return 0;
    if ((flags & NB_AX_NODE_FLAG_ACTIVE) &&
        (role != NB_AX_ROLE_LIST_OPTION || !(flags & NB_AX_NODE_FLAG_ENABLED))) return 0;
    if ((flags & NB_AX_NODE_FLAG_FOCUSABLE) && role > NB_AX_ROLE_MAX_V2 &&
        role != NB_AX_ROLE_TAB && role != NB_AX_ROLE_COMBO_BOX) return 0;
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
    if (role >= NB_AX_ROLE_GRID && role <= NB_AX_ROLE_MENU_RADIO) return 1;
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
  // The list of completions of a text field, which keeps the focus.
  if (nb_ax_role_is_text(target_role)) return 1;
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
  return (role == NB_AX_ROLE_SLIDER || role == NB_AX_ROLE_SPIN_BUTTON) && (flags & NB_AX_NODE_FLAG_ENABLED) != 0 &&
         (flags & NB_AX_NODE_FLAG_STEPPABLE) != 0;
}

// SetRange.
static inline int nb_ax_allows_set_range(uint32_t role, uint32_t flags) {
  return role == NB_AX_ROLE_SLIDER && (flags & NB_AX_NODE_FLAG_ENABLED) != 0 &&
         (flags & NB_AX_NODE_FLAG_SETTABLE) != 0;
}

typedef struct {
  int32_t position, size, rows, columns, sort;
  uint32_t hint_off, hint_cu, key_off, key_cu;
  double value, min, max, step;
} NbAxState;

static inline uint32_t nb_ax_extension_size(uint32_t role) {
  switch (role) {
    case NB_AX_ROLE_TREE_ITEM:
    case NB_AX_ROLE_ROW_HEADER:
    case NB_AX_ROLE_CELL: return 8;
    case NB_AX_ROLE_COLUMN_HEADER: return 12;
    case NB_AX_ROLE_SPIN_BUTTON: return 32;
    default: return 0;
  }
}

// Both native hosts check the complete extension boundary before reading any state.
static inline int nb_ax_extensions(const uint8_t *bytes, uint32_t length, NbAxHeader h) {
  if (h.node_count > NB_AX_MAX_NODES || h.str_pool_off > length) return 0;
  uint32_t end = NB_AX_HEADER_BYTES + h.node_count * NB_AX_RECORD_BYTES;
  if (end > h.str_pool_off) return 0;
  for (uint32_t i = 0; i < h.node_count; ++i) {
    uint32_t role;
    memcpy(&role, bytes + NB_AX_HEADER_BYTES + i * NB_AX_RECORD_BYTES + 12, 4);
    uint32_t flags;
    memcpy(&flags, bytes + NB_AX_HEADER_BYTES + i * NB_AX_RECORD_BYTES + 56, 4);
    if ((flags & NB_AX_NODE_PLACEHOLDER) && !nb_ax_role_is_text(role)) return 0;
    for (uint32_t bit = NB_AX_NODE_PLACEHOLDER; bit <= NB_AX_NODE_SHORTCUT; bit <<= 1) {
      if (!(flags & bit)) continue;
      if (end + 8 > h.str_pool_off) return 0;
      uint32_t hint[2];
      memcpy(hint, bytes + end, 8);
      if (hint[0] % 2 || hint[1] > NB_AX_MAX_LABEL_CU || hint[0] + 2ULL * hint[1] > length - h.str_pool_off) return 0;
      end += 8;
    }
    end += nb_ax_extension_size(role);
  }
  return end == h.str_pool_off;
}

// Parents precede their children and have already passed validation.
static inline int nb_ax_read_state(const uint8_t *records, const uint8_t **cursor,
                                   NbAxNodeRecord n, NbAxState *s) {
  memset(s, 0, sizeof(*s));
  const uint8_t *p = *cursor;
  if (n.flags & NB_AX_NODE_PLACEHOLDER) {
    memcpy(&s->hint_off, p, 4);
    memcpy(&s->hint_cu, p+4, 4);
    p += 8;
  }
  if (n.flags & NB_AX_NODE_SHORTCUT) {
    memcpy(&s->key_off, p, 4);
    memcpy(&s->key_cu, p+4, 4);
    p += 8;
  }
  *cursor = p + nb_ax_extension_size(n.role);
  switch (n.role) {
    case 7: case 9: case 16: case 20: case NB_AX_ROLE_MENU_CHECK: case NB_AX_ROLE_MENU_RADIO:
      s->position = n.row_index;
      s->size = n.row_count;
      break;
    case NB_AX_ROLE_TREE_ITEM:
      memcpy(&s->position, p, 4);
      memcpy(&s->size, p + 4, 4);
      break;
    case NB_AX_ROLE_GRID: case NB_AX_ROLE_TABLE:
      return n.row_index >= 0 && n.row_count > 0;
    case NB_AX_ROLE_TABLE_ROW: case NB_AX_ROLE_CELL:
    case NB_AX_ROLE_COLUMN_HEADER: case NB_AX_ROLE_ROW_HEADER: {
      if (n.parent_idx < 0 || n.row_index < 1) return 0;
      NbAxNodeRecord t;
      memcpy(&t, records + (size_t)n.parent_idx * sizeof(t), sizeof(t));
      if (n.role != NB_AX_ROLE_TABLE_ROW) {
        if (t.role != NB_AX_ROLE_TABLE_ROW || t.row_index != n.row_index || t.parent_idx < 0) return 0;
        memcpy(&t, records + (size_t)t.parent_idx * sizeof(t), sizeof(t));
      }
      if ((t.role != NB_AX_ROLE_TABLE && t.role != NB_AX_ROLE_GRID) || n.row_index > t.row_index) return 0;
      if (n.role == NB_AX_ROLE_TABLE_ROW) return n.row_count == 0;
      memcpy(&s->rows, p, 4);
      memcpy(&s->columns, p + 4, 4);
      if (n.role == NB_AX_ROLE_COLUMN_HEADER) memcpy(&s->sort, p + 8, 4);
      return s->sort >= 0 && s->sort <= 2 && s->rows > 0 && s->columns > 0 && n.row_count > 0 &&
             s->rows - 1 <= t.row_index - n.row_index && s->columns - 1 <= t.row_count - n.row_count;
    }
    case NB_AX_ROLE_SPIN_BUTTON:
      memcpy(&s->value, p, 8);
      memcpy(&s->min, p + 8, 8);
      memcpy(&s->max, p + 16, 8);
      memcpy(&s->step, p + 24, 8);
      return n.row_count >= 0 && n.row_count <= 3 && -DBL_MAX <= s->min && s->min <= s->value && s->value <= s->max &&
             s->max <= DBL_MAX && s->step > 0 && s->step <= DBL_MAX;
    default: return 1;
  }
  return (!s->position && !s->size) || (s->position > 0 && s->position <= s->size);
}

#endif
