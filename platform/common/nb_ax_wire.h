#ifndef NATIVEBIT_AX_WIRE_H
#define NATIVEBIT_AX_WIRE_H

#include "nb_wire.h"

// Check the header even when an empty tree has no records to validate.
static inline int nb_ax_valid_version(uint16_t version) {
  return version == NB_AX_VERSION || version == NB_AX_VERSION_V2;
}

static inline int nb_ax_valid_role_flags(uint16_t version, uint32_t role, uint32_t flags) {
  if (role == 0) return 0;
  if (version == NB_AX_VERSION) {
    return role <= NB_AX_ROLE_MAX_V1 && (flags & ~NB_AX_NODE_MASK_V1) == 0;
  }
  if (version != NB_AX_VERSION_V2 || role > NB_AX_ROLE_MAX_V2 ||
      (flags & ~NB_AX_NODE_MASK_V2) != 0) {
    return 0;
  }
  if ((flags & NB_AX_NODE_FLAG_FOCUSABLE) != 0 &&
      (role <= NB_AX_ROLE_MAX_V1 || (flags & NB_AX_NODE_FLAG_ENABLED) == 0)) {
    return 0;
  }
  return (flags & NB_AX_NODE_FLAG_CHECKED) == 0 || role == NB_AX_ROLE_CHECK_BOX ||
         role == NB_AX_ROLE_RADIO_BUTTON || role == NB_AX_ROLE_SWITCH;
}

#endif
