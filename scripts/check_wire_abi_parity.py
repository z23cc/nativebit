#!/usr/bin/env python3
"""Phase 4 Wave 0 CI Gate: `wire-abi-parity` (`docs/phase4-spec.md` §2.2).

1. Compiles `platform/common/nb_wire.h` using the host C compiler (`clang`, `gcc`, or MSVC `cl`)
   verifying all `NB_STATIC_ASSERT` sizes and critical `offsetof` field layouts.
2. Parses C constants from `platform/common/nb_wire.h` and cross-checks exact numeric parity
   against MoonBit `pub let` constants in `engine/` and `host/`.
"""

from __future__ import annotations

import os
import pathlib
import re
import shutil
import subprocess
import sys
import tempfile

REPO_ROOT = pathlib.Path(__file__).resolve().parent.parent
SDK_ROOT = REPO_ROOT / "packages/nativebit"
WIRE_H = REPO_ROOT / "platform" / "common" / "nb_wire.h"

C_PROBE_SOURCE = r'''
#include <stddef.h>
#include <stdio.h>
#include "platform/common/nb_ax_wire.h"
#include "platform/common/nb_backdrop_blur.h"
#include "platform/common/nb_box_fill.h"
#include "platform/common/nb_strokes.h"

NB_STATIC_ASSERT(offsetof(NbFrameHeader, magic) == 0, "FrameHeader.magic");
NB_STATIC_ASSERT(offsetof(NbFrameHeader, scale_factor) == 24, "FrameHeader.scale_factor");
NB_STATIC_ASSERT(offsetof(NbFrameHeader, total_bytes) == 44, "FrameHeader.total_bytes");
NB_STATIC_ASSERT(offsetof(NbQuad, fill_rgba) == 32, "NbQuad.fill_rgba");
NB_STATIC_ASSERT(offsetof(NbQuad, shadow_offset_y) == 52, "NbQuad.shadow_offset_y");
NB_STATIC_ASSERT(offsetof(NbQuad, shadow_offset_x) == 56, "NbQuad.shadow_offset_x");
NB_STATIC_ASSERT(offsetof(NbQuad, reserved) == 60, "NbQuad.reserved");
NB_STATIC_ASSERT(offsetof(NbEventHeader, now_ns) == 8, "NbEventHeader.now_ns");
NB_STATIC_ASSERT(offsetof(NbSidecarHeader, required_caps) == 12, "NbSidecarHeader.required_caps");
NB_STATIC_ASSERT(offsetof(NbSidecarHeader, stop_count) == 28, "NbSidecarHeader.stop_count");
NB_STATIC_ASSERT(offsetof(NbSidecarEntry, p) == 8, "NbSidecarEntry.p");
NB_STATIC_ASSERT(offsetof(NbSidecarStop, rgba) == 4, "NbSidecarStop.rgba");
NB_STATIC_ASSERT(offsetof(NbBoxFill, offsets) == 32, "NbBoxFill.offsets");
NB_STATIC_ASSERT(offsetof(NbBoxFill, colors) == 64, "NbBoxFill.colors");
NB_STATIC_ASSERT(offsetof(NbStroke, dash) == 40, "NbStroke.dash");
NB_STATIC_ASSERT(offsetof(NbStroke, rgba) == 52, "NbStroke.rgba");
NB_STATIC_ASSERT(offsetof(NbStrokeUniform, opacity) == 24, "NbStrokeUniform.opacity");
NB_STATIC_ASSERT(offsetof(NbBlurPass, weights) == 32, "NbBlurPass.weights");
NB_STATIC_ASSERT(offsetof(NbBlurPanel, opacity) == 32, "NbBlurPanel.opacity");
NB_STATIC_ASSERT(offsetof(NbTurnWire, clip_x) == 24, "NbTurnWire.clip_x");
NB_STATIC_ASSERT(offsetof(NbDispatchEntry, channel) == 8, "NbDispatchEntry.channel");
NB_STATIC_ASSERT(offsetof(NbDispatchEntry, payload_handle) == 16, "NbDispatchEntry.payload_handle");
NB_STATIC_ASSERT(offsetof(NbAxHeader, rev_flags) == 28, "NbAxHeader.rev_flags");
NB_STATIC_ASSERT(offsetof(NbAxNodeRecord, flags) == 56, "NbAxNodeRecord.flags");
NB_STATIC_ASSERT(offsetof(NbAxNodeRecord, value_total_cu) == 68, "NbAxNodeRecord.value_total_cu");

NB_STATIC_ASSERT(NB_AX_ROLE_CHECK_BOX == 11U, "NBAX checkbox role");
NB_STATIC_ASSERT(NB_AX_ROLE_RADIO_GROUP == 12U, "NBAX radio group role");
NB_STATIC_ASSERT(NB_AX_ROLE_RADIO_BUTTON == 13U, "NBAX radio button role");
NB_STATIC_ASSERT(NB_AX_ROLE_SWITCH == 14U, "NBAX switch role");
NB_STATIC_ASSERT(NB_AX_ROLE_TAB_LIST == 15U, "NBAX tab list role");
NB_STATIC_ASSERT(NB_AX_ROLE_TAB == 16U, "NBAX tab role");
NB_STATIC_ASSERT(NB_AX_ROLE_TAB_PANEL == 17U, "NBAX tab panel role");
NB_STATIC_ASSERT(NB_AX_ROLE_COMBO_BOX == 18U, "NBAX combo box role");
NB_STATIC_ASSERT(NB_AX_ROLE_LIST_BOX == 19U, "NBAX list box role");
NB_STATIC_ASSERT(NB_AX_ROLE_LIST_OPTION == 20U, "NBAX list option role");
NB_STATIC_ASSERT(NB_AX_ROLE_TOOLTIP == 21U, "NBAX tooltip role");
NB_STATIC_ASSERT(NB_AX_ROLE_STATUS == 22U, "NBAX status role");
NB_STATIC_ASSERT(NB_AX_ROLE_MODAL_DIALOG == 23U, "NBAX modal dialog role");
NB_STATIC_ASSERT(NB_AX_VERSION_V3 == 3U, "NBAX v3 version");
NB_STATIC_ASSERT(NB_AX_ROLE_MAX_V3 == 20U, "NBAX v3 role maximum");
NB_STATIC_ASSERT(NB_AX_NODE_MASK_V3 == 0x7FFU, "NBAX v3 flag mask");
NB_STATIC_ASSERT(NB_AX_VERSION_V4 == 4U, "NBAX v4 version");
NB_STATIC_ASSERT(NB_AX_ROLE_MAX_V4 == 23U, "NBAX v4 role maximum");
NB_STATIC_ASSERT(NB_AX_NODE_MASK_V4 == 0x7FFU, "NBAX v4 flag mask");
NB_STATIC_ASSERT(NB_AX_VERSION_V5 == 5U, "NBAX v5 version");
NB_STATIC_ASSERT(NB_AX_ROLE_ERROR_MESSAGE == 24U, "NBAX error message role");
NB_STATIC_ASSERT(NB_AX_ROLE_MAX_V5 == 24U, "NBAX v5 role maximum");
NB_STATIC_ASSERT(NB_AX_NODE_MASK_V5 == 0xFFFU, "NBAX v5 flag mask");
NB_STATIC_ASSERT(NB_AX_NODE_FLAG_INVALID == 0x800U, "NBAX invalid flag");
NB_STATIC_ASSERT(NB_AX_NODE_FLAG_SELECTED == 0x080U, "NBAX selected flag");
NB_STATIC_ASSERT(NB_AX_NODE_FLAG_EXPANDED == 0x100U, "NBAX expanded flag");
NB_STATIC_ASSERT(NB_AX_NODE_FLAG_ACTIVE == 0x400U, "NBAX active flag");
NB_STATIC_ASSERT(NB_AX_ACTION_EXPAND == 4U, "NBAX expand action");
NB_STATIC_ASSERT(NB_AX_ACTION_COLLAPSE == 5U, "NBAX collapse action");
NB_STATIC_ASSERT(NB_AX_VERSION_V7 == 7U, "NBAX v7 version");
NB_STATIC_ASSERT(NB_AX_ROLE_LINK == 25U, "NBAX link role");
NB_STATIC_ASSERT(NB_AX_ROLE_TREE_ITEM == 36U, "NBAX tree item role");
NB_STATIC_ASSERT(NB_AX_ROLE_MAX_V7 == 45U, "NBAX v7 role maximum");
NB_STATIC_ASSERT(NB_AX_NODE_MASK_V7 == 0x3FFFFU, "NBAX v7 flag mask");
NB_STATIC_ASSERT(NB_AX_NODE_FLAG_EXPANDABLE == 0x1000U, "NBAX expandable flag");
NB_STATIC_ASSERT(NB_AX_NODE_FLAG_STEPPABLE == 0x2000U, "NBAX steppable flag");
NB_STATIC_ASSERT(NB_AX_ACTION_INCREMENT == 6U, "NBAX increment action");
NB_STATIC_ASSERT(NB_AX_ACTION_DECREMENT == 7U, "NBAX decrement action");
NB_STATIC_ASSERT(NB_AX_ACTION_SET_RANGE == 8U, "NBAX set range action");
NB_STATIC_ASSERT(NB_SHELLCAP_NBAX_V7 == 65536U, "NBAX v7 shell capability");

// The v6 rules, written out independently of nb_ax_wire.h. nbax_v6_wire_test.mbt and
// test_web_js_unit.mjs hold the same table against the MoonBit and JavaScript decoders.
static const struct {
  uint32_t role;
  uint32_t mask;
  int32_t row_min;
  int32_t row_max;
} v6_roles[] = {
  {25U, 0x1C237U, -1, -1},         // Link
  {26U, 0x277U, -1, -1},         // ToggleButton
  {27U, 0x337U, -1, -1},         // Disclosure
  {28U, 0x223BU, 0, 10000},      // Slider
  {29U, 0x031U, -1, 10000},      // ProgressBar
  {30U, 0x001U, -1, -1},         // Separator
  {31U, 0x001U, -1, -1},         // Toolbar
  {32U, 0x001U, -1, -1},         // MenuBar
  {33U, 0x001U, -1, -1},         // Image
  {34U, 0x001U, 1, INT32_MAX},   // Heading
  {35U, 0x233U, -1, -1},         // Tree
  {36U, 0x17B7U, 1, INT32_MAX},  // TreeItem
};

static int check_nbax_v7(void) {
  static const int32_t rows[] = {INT32_MIN, -2, -1, 0, 1, 2, 9999, 10000, 10001, INT32_MAX};
  for (size_t i = 0; i < sizeof(v6_roles) / sizeof(v6_roles[0]); ++i) {
    uint32_t role = v6_roles[i].role;
    for (uint32_t version = 1U; version <= 7U; ++version) {
      for (uint32_t flags = 0; flags <= 0x7FFFU; ++flags) {
        int valid = version == 7U && (flags & ~v6_roles[i].mask) == 0U &&
                    ((flags & 0x2608U) == 0U || (flags & 1U) != 0U) &&
                    (role != 36U || (flags & 0x100U) == 0U || (flags & 0x1000U) != 0U);
        if (nb_ax_valid_role_flags((uint16_t)version, role, flags) != valid) {
          fprintf(stderr, "NBAX v7 node: version=%u role=%u flags=0x%X expected valid=%d\n",
                  (unsigned)version, (unsigned)role, (unsigned)flags, valid);
          return 0;
        }
        int expand = (flags & 1U) != 0U && ((role == 27U && (flags & 4U) != 0U) ||
                                            (role == 36U && (flags & 0x1000U) != 0U));
        int step = role == 28U && (flags & 0x2001U) == 0x2001U;
        int range = role == 28U && (flags & 9U) == 9U;
        if (nb_ax_allows_expand(role, flags) != expand || nb_ax_allows_step(role, flags) != step ||
            nb_ax_allows_set_range(role, flags) != range) {
          fprintf(stderr, "NBAX v7 action: role=%u flags=0x%X expected expand=%d step=%d range=%d\n",
                  (unsigned)role, (unsigned)flags, expand, step, range);
          return 0;
        }
      }
    }
    for (size_t r = 0; r < sizeof(rows) / sizeof(rows[0]); ++r) {
      int valid = rows[r] >= v6_roles[i].row_min && rows[r] <= v6_roles[i].row_max;
      if (nb_ax_valid_relation(role, rows[r], 3U, 1U, 1U) != valid) {
        fprintf(stderr, "NBAX v7 row_index: role=%u index=%d expected valid=%d\n",
                (unsigned)role, (int)rows[r], valid);
        return 0;
      }
    }
    // Only a Slider reads row_count as its small step and its large one.
    static const struct {
      int32_t row_count;
      int small_step;
      int large_step;
      int valid;
    } steps[] = {
      {0, 0, 0, 1},          {10000 | (10000 << 16), 10000, 10000, 1},
      {10001, 10001, 0, 0},  {10001 << 16, 0, 10001, 0},
      {-1, 0xFFFF, 0xFFFF, 0},
    };
    for (size_t s = 0; s < sizeof(steps) / sizeof(steps[0]); ++s) {
      if (nb_ax_valid_steps(role, steps[s].row_count) != (steps[s].valid || role != 28U) ||
          nb_ax_small_step(steps[s].row_count) != steps[s].small_step ||
          nb_ax_large_step(steps[s].row_count) != steps[s].large_step) {
        fprintf(stderr, "NBAX v7 steps: role=%u row_count=%d\n", (unsigned)role, (int)steps[s].row_count);
        return 0;
      }
    }
    if (!nb_ax_valid_relation(21U, 0, 1U, role, 1U) || nb_ax_valid_relation(24U, 0, 1U, role, 0x801U)) {
      fprintf(stderr, "NBAX v7 owner: role=%u must own a tooltip and no error message\n", (unsigned)role);
      return 0;
    }
  }
  static const uint32_t masks[] = {0x237,0x237,0x6b7,0x237,0x237,0x2b7,0x20277,0x277,0x2a3b};
  for (uint32_t role=37; role<=45; ++role) {
    for (uint32_t flags=0; flags<=0x3ffff; ++flags) {
      int valid = !(flags & ~masks[role-37]) && ((flags & 1) || !(flags & 0x2608)) &&
                  (flags & 0x20040) != 0x20040;
      if (nb_ax_valid_role_flags(7,role,flags) != valid) {
        fprintf(stderr,"NBAX v7 role=%u flags=%u invalid mask result\n",role,flags);
        return 0;
      }
    }
  }
  return 1;
}

static int check_nbax_validators(void) {
  static const struct {
    uint16_t version;
    int valid;
  } empty_tree_cases[] = {
    {0U, 0}, {1U, 0}, {2U, 0}, {3U, 0}, {4U, 0}, {5U, 0}, {6U, 0}, {7U, 1}, {65535U, 0},
  };
  static const struct {
    uint16_t version;
    uint32_t role;
    uint32_t flags;
    int valid;
  } node_cases[] = {
    {6U, 1U, 1U, 0},
    {7U, 1U, 0x0U, 1},
    {7U, 10U, 0x3FU, 1},
    {7U, 0U, 0x0U, 0},
    {7U, 15U, 0x0U, 1},
    {7U, 11U, 0x0U, 1},
    {7U, 12U, 0x0U, 1},
    {7U, 13U, 0x0U, 1},
    {7U, 14U, 0x0U, 1},
    {7U, 11U, 0x40U, 1},
    {7U, 13U, 0x40U, 1},
    {7U, 14U, 0x7FU, 1},
    {7U, 11U, 0x201U, 1},
    {7U, 13U, 0x200U, 0},
    {7U, 10U, 0x201U, 0},
    {7U, 10U, 0x40U, 0},
    {7U, 12U, 0x40U, 0},
    {7U, 1U, 0x80U, 0},
    {7U, 11U, 0xC0U, 0},
    {7U, 14U, 0x80000000U, 0},
    {7U, 14U, 0x100U, 0},
    {7U, 14U, 0x400U, 0},
    {7U, 20U, 0x0U, 1},
    {7U, 21U, 0x0U, 1},
    {7U, 11U, 0x241U, 1},
    {7U, 12U, 0x201U, 1},
    {7U, 13U, 0x241U, 1},
    {7U, 14U, 0x241U, 1},
    {7U, 15U, 0x81U, 0},
    {7U, 16U, 0x0U, 1},
    {7U, 16U, 0x281U, 1},
    {7U, 16U, 0x200U, 0},
    {7U, 16U, 0x40U, 0},
    {7U, 16U, 0x101U, 0},
    {7U, 16U, 0x401U, 0},
    {7U, 17U, 0x0U, 1},
    {7U, 17U, 0x81U, 0},
    {7U, 18U, 0x0U, 1},
    {7U, 18U, 0x301U, 1},
    {7U, 18U, 0x200U, 0},
    {7U, 18U, 0x81U, 0},
    {7U, 19U, 0x0U, 1},
    {7U, 19U, 0x101U, 0},
    {7U, 20U, 0x80U, 1},
    {7U, 20U, 0x401U, 1},
    {7U, 20U, 0x481U, 1},
    {7U, 20U, 0x400U, 0},
    {7U, 20U, 0x201U, 0},
    {7U, 20U, 0x801U, 0},
    {7U, 20U, 0x80000001U, 0},
    {7U, 24U, 0x0U, 1},
    {7U, 3U, 0x801U, 1},
    {7U, 11U, 0x841U, 1},
    {7U, 21U, 0x801U, 0},
    {7U, 24U, 0x1U, 1},
    {7U, 24U, 0x3U, 0},
    {7U, 24U, 0x800U, 0},
    {7U, 25U, 0x0U, 1},
    {7U, 4U, 0x801U, 1},
    {7U, 13U, 0x801U, 1},
    {7U, 14U, 0x801U, 1},
    {7U, 18U, 0x801U, 1},
    {7U, 1U, 0x801U, 0},
    {7U, 5U, 0x801U, 0},
    {7U, 12U, 0x801U, 0},
    {7U, 16U, 0x801U, 0},
    {7U, 3U, 0x1001U, 0},
    {7U, 46U, 0x0U, 0},
  };
  static const struct {
    uint32_t role;
    int32_t index;
    uint32_t current;
    uint32_t target_role;
    uint32_t target_flags;
    int valid;
  } relation_cases[] = {
    {17U, -1, 0U, 0U, 0U, 1},
    {17U, -2, 0U, 0U, 0U, 0},
    {17U, 0, 0U, 0U, 0U, 0},
    {17U, 2, 1U, 0U, 0U, 0},
    {17U, 0, 1U, 16U, 0x81U, 1},
    {17U, 0, 1U, 16U, 0x01U, 0},
    {17U, 0, 1U, 20U, 0x81U, 0},
    {19U, -1, 0U, 0U, 0U, 1},
    {19U, -2, 0U, 0U, 0U, 0},
    {19U, 1, 1U, 0U, 0U, 0},
    {19U, 2, 1U, 0U, 0U, 0},
    {19U, 0, 1U, 18U, 0x101U, 1},
    {19U, 0, 1U, 18U, 0x01U, 0},
    {19U, 0, 1U, 16U, 0x81U, 0},
    {20U, 42, 1U, 0U, 0U, 1},
    {21U, -1, 0U, 0U, 0U, 1},
    {21U, -2, 1U, 1U, 0U, 0},
    {21U, 1, 1U, 1U, 0U, 0},
    {21U, 2, 1U, 1U, 0U, 0},
    {21U, 0, 1U, 0U, 0U, 0},
    {21U, 0, 1U, 1U, 0U, 1},
    {21U, 0, 1U, 20U, 0U, 1},
    {21U, 0, 1U, 21U, 1U, 0},
    {21U, 0, 1U, 22U, 1U, 0},
    {21U, 0, 1U, 23U, 1U, 0},
    {24U, -1, 0U, 0U, 0U, 1},
    {24U, -2, 1U, 3U, 0x801U, 0},
    {24U, 1, 1U, 3U, 0x801U, 0},
    {24U, 2, 1U, 3U, 0x801U, 0},
    {24U, 0, 1U, 3U, 0x801U, 1},
    {24U, 0, 1U, 4U, 0x801U, 1},
    {24U, 0, 1U, 11U, 0x801U, 1},
    {24U, 0, 1U, 13U, 0x801U, 1},
    {24U, 0, 1U, 14U, 0x801U, 1},
    {24U, 0, 1U, 18U, 0x801U, 1},
    {24U, 0, 1U, 3U, 0x001U, 0},
    {24U, 0, 1U, 5U, 0x801U, 0},
    {24U, 0, 1U, 24U, 1U, 0},
  };

  NbAxHeader header = {
    .magic = 0x5841424EU,
    .hdr_bytes = 32U,
    .focused_idx = -1,
    .str_pool_off = 32U,
    .total_bytes = 32U,
  };
  for (size_t i = 0; i < sizeof(empty_tree_cases) / sizeof(empty_tree_cases[0]); ++i) {
    header.version = empty_tree_cases[i].version;
    if (nb_ax_valid_version(header.version) != empty_tree_cases[i].valid) {
      fprintf(stderr, "NBAX empty tree: version=%u expected valid=%d\n",
              (unsigned)header.version, empty_tree_cases[i].valid);
      return 0;
    }
  }
  for (size_t i = 0; i < sizeof(node_cases) / sizeof(node_cases[0]); ++i) {
    uint16_t version = node_cases[i].version;
    uint32_t role = node_cases[i].role;
    uint32_t flags = node_cases[i].flags;
    if (nb_ax_valid_role_flags(version, role, flags) != node_cases[i].valid) {
      fprintf(stderr, "NBAX node: version=%u role=%u flags=0x%X expected valid=%d\n",
              (unsigned)version, (unsigned)role, (unsigned)flags, node_cases[i].valid);
      return 0;
    }
  }
  for (uint32_t role = 21U; role <= 24U; ++role) {
    for (uint16_t version = 1U; version <= 7U; ++version) {
      for (uint32_t flags = 0; flags <= 0x1000U; ++flags) {
        int min_version = 7U;
        int valid = version >= min_version && flags <= 1U;
        if (nb_ax_valid_role_flags(version, role, flags) != valid) {
          fprintf(stderr, "NBAX node: version=%u role=%u flags=0x%X expected valid=%d\n",
                  (unsigned)version, (unsigned)role, (unsigned)flags, valid);
          return 0;
        }
      }
    }
  }
  for (size_t i = 0; i < sizeof(relation_cases) / sizeof(relation_cases[0]); ++i) {
    if (nb_ax_valid_relation(relation_cases[i].role, relation_cases[i].index,
                             relation_cases[i].current, relation_cases[i].target_role,
                             relation_cases[i].target_flags) != relation_cases[i].valid) {
      fprintf(stderr, "NBAX relation: role=%u index=%d current=%u target=%u flags=0x%X expected valid=%d\n",
              (unsigned)relation_cases[i].role, (int)relation_cases[i].index,
              (unsigned)relation_cases[i].current, (unsigned)relation_cases[i].target_role,
              (unsigned)relation_cases[i].target_flags, relation_cases[i].valid);
      return 0;
    }
  }
  return 1;
}

// The rows of `turn_words` in engine/turn_test.mbt. One to refuse has a name that starts with "not ".
static const struct {
  const char *name;
  float words[10];
} turn_rows[] = {
@TURN_WORDS@
};

static int check_turns(void) {
  NbTurnWire turn;
  uint32_t p[10];
  for (size_t i = 0; i < sizeof(turn_rows) / sizeof(turn_rows[0]); ++i) {
    int valid = strncmp(turn_rows[i].name, "not ", 4) != 0;
    memcpy(p, turn_rows[i].words, sizeof(p));
    if (nb_wire_turn(p, &turn) != valid ||
        (valid && memcmp(&turn, turn_rows[i].words, sizeof(turn)) != 0)) {
      fprintf(stderr, "turn: %s\n", turn_rows[i].name);
      return 0;
    }
  }
  for (int i = 0; i < 10; ++i) {
    static const uint32_t bad[] = {0x7FC00000U, 0x7F800000U, 0xFF800000U};
    for (int at = 0; at < 3; ++at) {
      memcpy(p, turn_rows[0].words, sizeof(p));
      p[i] = bad[at];
      if (nb_wire_turn(p, &turn)) {
        fprintf(stderr, "turn: word %d is 0x%X\n", i, (unsigned)bad[at]);
        return 0;
      }
    }
  }
  return 1;
}

int main(void) {
  if (!check_nbax_validators() || !check_nbax_v7() || !check_turns()) {
    return 1;
  }
  printf("NB_WIRE_ABI_OK\n");
  return 0;
}
'''


def eval_c_uint(expr: str) -> int | None:
    expr = expr.split("//")[0].strip()
    expr = re.sub(r"\b(\d+|0x[0-9a-fA-F]+)[uUlL]+\b", r"\1", expr)
    if re.fullmatch(r"[0-9xXa-fA-F\s()<>|&+\-]+", expr):
        try:
            return int(eval(expr, {"__builtins__": {}}, {}))
        except Exception:
            return None
    return None


def parse_c_macros(path: pathlib.Path) -> dict[str, int]:
    out: dict[str, int] = {}
    for line in path.read_text(encoding="utf-8").splitlines():
        m = re.match(r"^\s*#define\s+(NB_[A-Z0-9_]+)\s+(.+)$", line)
        if m:
            val = eval_c_uint(m.group(2))
            if val is not None:
                out[m.group(1)] = val
    return out


def parse_mbt_uint_lets(paths: list[pathlib.Path]) -> dict[str, int]:
    out: dict[str, int] = {}
    for p in paths:
        for line in p.read_text(encoding="utf-8").splitlines():
            m = re.match(r"^(?:pub\s+)?(?:let|const)\s+([A-Za-z0-9_]+)\s*:\s*(?:UInt32|Int32|UInt16)\s*=\s*(.+)$", line)
            if m:
                expr = re.sub(r"\((\d+)\s*:\s*UInt16\)", r"\1", m.group(2))
                val = eval_c_uint(expr)
                if val is not None:
                    out[m.group(1)] = val
    return out


def table_rows(path: str, name: str) -> list[tuple[str, list[float]]]:
    """The rows of numbers between `<name> begin` and `<name> end`, each with a string before it."""
    text = (REPO_ROOT / path).read_text(encoding="utf-8")
    part = re.search(rf"{name} begin(.*?){name} end", text, re.DOTALL)
    rows = re.findall(r'"([^"]+)",\s*[\[{]([^\]}]*)[\]}]', part[1] if part else "")
    return [(row, [float(v) for v in values.split(",") if v.strip()]) for row, values in rows]


def compile_and_run_c_probe() -> str:
    with tempfile.TemporaryDirectory() as td:
        td_path = pathlib.Path(td)
        src = td_path / "wire_probe.c"
        exe = td_path / ("wire_probe.exe" if os.name == "nt" else "wire_probe")
        turns = table_rows("packages/nativebit/engine/turn_test.mbt", "turn words")
        rows = [f'  {{"{name}", {{{", ".join(f"{v!r}f" for v in words)}}}}},' for name, words in turns]
        src.write_text(C_PROBE_SOURCE.replace("@TURN_WORDS@", "\n".join(rows)), encoding="utf-8")

        if os.name == "nt":
            cl = shutil.which("cl")
            clang_cl = shutil.which("clang-cl")
            gcc = shutil.which("gcc")
            clang = shutil.which("clang")
            if cl:
                cmd = [
                    cl,
                    "/nologo",
                    "/std:c11",
                    "/W4",
                    "/WX",
                    f"/I{REPO_ROOT}",
                    f"/Fo:{td_path}{os.sep}",
                    str(src),
                    f"/Fe:{exe}",
                ]
                compiler = "msvc-cl"
            elif clang_cl:
                cmd = [
                    clang_cl,
                    "/nologo",
                    "/std:c11",
                    "/W4",
                    "/WX",
                    f"/I{REPO_ROOT}",
                    f"/Fo:{td_path}{os.sep}",
                    str(src),
                    f"/Fe:{exe}",
                ]
                compiler = "clang-cl"
            elif clang:
                cmd = [clang, "-std=c11", "-Wall", "-Wextra", "-Werror", f"-I{REPO_ROOT}", str(src), "-o", str(exe)]
                compiler = "clang"
            elif gcc:
                cmd = [gcc, "-std=c11", "-Wall", "-Wextra", "-Werror", f"-I{REPO_ROOT}", str(src), "-o", str(exe)]
                compiler = "gcc"
            else:
                raise RuntimeError("No C11 compiler (cl/clang-cl/clang/gcc) found on Windows PATH")
        else:
            cc = shutil.which("clang") or shutil.which("gcc") or shutil.which("cc")
            if not cc:
                raise RuntimeError("No C11 compiler (clang/gcc/cc) found on PATH")
            cmd = [cc, "-std=c11", "-Wall", "-Wextra", "-Werror", f"-I{REPO_ROOT}", str(src), "-o", str(exe)]
            compiler = pathlib.Path(cc).name

        res = subprocess.run(cmd, cwd=REPO_ROOT, capture_output=True, text=True)
        if res.returncode != 0:
            raise RuntimeError(f"C11 compile failed ({compiler}):\n{res.stdout}\n{res.stderr}")
        run_res = subprocess.run([str(exe)], cwd=REPO_ROOT, capture_output=True, text=True)
        if run_res.returncode != 0 or "NB_WIRE_ABI_OK" not in run_res.stdout:
            raise RuntimeError(f"C11 probe execution failed: {run_res.stdout}\n{run_res.stderr}")
        return compiler


def stroke_shape_mismatches() -> list[str]:
    """The pixel tests of all hosts go through the same shapes of strokes, with the same numbers."""
    files = (
        "packages/nativebit/platform/macos/metal_tests/stroke_wbtest.mbt",
        "platform/windows/native/tests/test_win_render_dwrite.cpp",
        "bench/web/render.mjs",
    )
    lists = [table_rows(name, "stroke shapes") for name in files]
    if not lists[0]:
        return [f"no stroke shapes in {files[0]}"]
    return [f"stroke shapes of {name} differ from {files[0]}" for name, rows in zip(files, lists) if rows != lists[0]]


def web_consumer_mismatches(newest: int | None) -> list[str]:
    """Every page that mounts the mirror speaks the newest NBAX."""
    wire = REPO_ROOT / "platform/web/js/nb_wire.mjs"
    declared = re.search(r"^export const AX_VERSION = (\d+);", wire.read_text(encoding="utf-8"), re.MULTILINE)
    problems = []
    if declared is None or int(declared[1]) != newest:
        problems.append(f"AX_VERSION in {wire.name} is not NB_AX_VERSION_V7={newest}")
    for top in ("platform", "bench", "scripts", "templates", "examples", "apps"):
        for path in sorted((REPO_ROOT / top).rglob("*")):
            if path.suffix not in {".mjs", ".js", ".html", ".in"} or "node_modules" in path.parts:
                continue
            text = path.read_text(encoding="utf-8", errors="replace")
            where = path.relative_to(REPO_ROOT)
            # A test may publish an older packet on purpose.
            if not path.name.startswith("test_") and re.search(r"\.negotiate\(\s*\d", text):
                problems.append(f"{where} negotiates a fixed NBAX version instead of AX_VERSION")
    return problems


def run_face_mismatches() -> list[str]:
    """The bits of a run's face in `StyledText::packed`, which each host names for itself."""
    # The engine keeps the two flags four bits higher.
    names = {
        "packages/nativebit/engine/text_style.mbt": {"FaceBits": 0xFF00000F, "RunColorBit": 0x100, "RunBoxBit": 0x200},
        "platform/apple/native/nb_apple_text_atlas.m": {"NB_FACE_MASK": 0xFF000F, "NB_RUN_COLORED": 0x10, "NB_RUN_BOX": 0x20},
        "platform/windows/native/nb_win_dwrite.cpp": {"kFaceMask": 0xFF000F, "kRunColored": 0x10, "kRunBox": 0x20},
        "platform/web/js/nb_text_shaper.mjs": {"baseBits": 0xFF000F, "runColored": 0x10, "runBox": 0x20},
    }
    problems = []
    for path, bits in names.items():
        source = (REPO_ROOT / path).read_text(encoding="utf-8")
        for name, bit in bits.items():
            found = re.search(rf"\b{name}(?: : UInt32)? = (\w+?)U?\b", source)
            if found is None or int(found[1], 0) != bit:
                problems.append(f"{path} does not have {name} = {bit:#x}")
    return problems


def main() -> int:
    compiler = compile_and_run_c_probe()
    c_vals = parse_c_macros(WIRE_H)
    mbt_vals = parse_mbt_uint_lets(
        [
            SDK_ROOT / "host" / "host_protocol.mbt",
            SDK_ROOT / "engine" / "packet.mbt",
            SDK_ROOT / "engine" / "events.mbt",
            SDK_ROOT / "engine" / "packet_ext.mbt",
            SDK_ROOT / "engine" / "backdrop_blur.mbt",
            SDK_ROOT / "engine" / "box_fill.mbt",
            SDK_ROOT / "engine" / "box_fill_wire.mbt",
            SDK_ROOT / "engine" / "stroke_wire.mbt",
            SDK_ROOT / "engine" / "turn.mbt",
            SDK_ROOT / "engine" / "turn_wire.mbt",
            SDK_ROOT / "host" / "shell_caps.mbt",
            SDK_ROOT / "host" / "ax_packet.mbt",
        ]
    )

    parity_pairs = [
        ("NB_FRAME_VERSION", "frame_version"),
        ("NB_SIDECAR_VERSION", "sidecar_version"),
        ("NB_EVENT_RING_VERSION", "event_ring_version"),
        ("NB_DISPATCH_LEDGER_VERSION", "dispatch_ledger_version"),
        ("NB_AX_VERSION", "nbax_version"),
        ("NB_WIRE_ABI_VERSION", "wire_abi_version"),
        # NBAX v2 and later are negotiated separately from the v1 baseline handshake.
        ("NB_AX_VERSION_V7", "nbax_version_v7"),
        ("NB_AX_HEADER_BYTES", "nbax_header_bytes"),
        ("NB_AX_RECORD_BYTES", "nbax_record_bytes"),
        ("NB_AX_ROLE_MAX_V1", "ax_role_max_v1"),
        ("NB_AX_ROLE_TEXT_FIELD", "ax_role_text_field"),
        ("NB_AX_ROLE_TEXT_AREA", "ax_role_text_area"),
        ("NB_AX_ROLE_CHECK_BOX", "ax_role_check_box"),
        ("NB_AX_ROLE_RADIO_GROUP", "ax_role_radio_group"),
        ("NB_AX_ROLE_RADIO_BUTTON", "ax_role_radio_button"),
        ("NB_AX_ROLE_SWITCH", "ax_role_switch"),
        ("NB_AX_ROLE_MAX_V2", "ax_role_max_v2"),
        ("NB_AX_ROLE_TAB_LIST", "ax_role_tab_list"),
        ("NB_AX_ROLE_TAB", "ax_role_tab"),
        ("NB_AX_ROLE_TAB_PANEL", "ax_role_tab_panel"),
        ("NB_AX_ROLE_COMBO_BOX", "ax_role_combo_box"),
        ("NB_AX_ROLE_LIST_BOX", "ax_role_list_box"),
        ("NB_AX_ROLE_LIST_OPTION", "ax_role_list_option"),
        ("NB_AX_ROLE_MAX_V3", "ax_role_max_v3"),
        ("NB_AX_ROLE_TOOLTIP", "ax_role_tooltip"),
        ("NB_AX_ROLE_STATUS", "ax_role_status"),
        ("NB_AX_ROLE_MODAL_DIALOG", "ax_role_modal_dialog"),
        ("NB_AX_ROLE_MAX_V4", "ax_role_max_v4"),
        ("NB_AX_ROLE_ERROR_MESSAGE", "ax_role_error_message"),
        ("NB_AX_ROLE_MAX_V5", "ax_role_max_v5"),
        ("NB_AX_ROLE_LINK", "ax_role_link"),
        ("NB_AX_ROLE_TOGGLE_BUTTON", "ax_role_toggle_button"),
        ("NB_AX_ROLE_DISCLOSURE", "ax_role_disclosure"),
        ("NB_AX_ROLE_SLIDER", "ax_role_slider"),
        ("NB_AX_ROLE_PROGRESS_BAR", "ax_role_progress_bar"),
        ("NB_AX_ROLE_SEPARATOR", "ax_role_separator"),
        ("NB_AX_ROLE_TOOLBAR", "ax_role_toolbar"),
        ("NB_AX_ROLE_MENU_BAR", "ax_role_menu_bar"),
        ("NB_AX_ROLE_IMAGE", "ax_role_image"),
        ("NB_AX_ROLE_HEADING", "ax_role_heading"),
        ("NB_AX_ROLE_TREE", "ax_role_tree"),
        ("NB_AX_ROLE_TREE_ITEM", "ax_role_tree_item"),
        ("NB_AX_ROLE_GRID", "AX_ROLE_GRID"),
        ("NB_AX_ROLE_TABLE", "AX_ROLE_TABLE"),
        ("NB_AX_ROLE_TABLE_ROW", "AX_ROLE_TABLE_ROW"),
        ("NB_AX_ROLE_COLUMN_HEADER", "AX_ROLE_COLUMN_HEADER"),
        ("NB_AX_ROLE_ROW_HEADER", "AX_ROLE_ROW_HEADER"),
        ("NB_AX_ROLE_CELL", "AX_ROLE_CELL"),
        ("NB_AX_ROLE_MENU_CHECK", "AX_ROLE_MENU_CHECK"),
        ("NB_AX_ROLE_MENU_RADIO", "AX_ROLE_MENU_RADIO"),
        ("NB_AX_ROLE_SPIN_BUTTON", "AX_ROLE_SPIN_BUTTON"),
        ("NB_AX_NODE_CURRENT", "AX_NODE_CURRENT"),
        ("NB_AX_NODE_MIXED", "AX_NODE_MIXED"),
        ("NB_AX_NODE_SECURE", "AX_NODE_SECURE"),
        ("NB_AX_NODE_SHORTCUT", "AX_NODE_SHORTCUT"),
        ("NB_AX_NODE_NAMED", "AX_NODE_NAMED"),
        ("NB_AX_NODE_PLACEHOLDER", "AX_NODE_PLACEHOLDER"),
        ("NB_AX_ROLE_MAX_V7", "ax_role_max_v7"),
        ("NB_AX_NODE_MASK_V1", "ax_node_mask_v1"),
        ("NB_AX_NODE_MASK_V2", "ax_node_mask_v2"),
        ("NB_AX_NODE_MASK_V3", "ax_node_mask_v3"),
        ("NB_AX_NODE_MASK_V4", "ax_node_mask_v4"),
        ("NB_AX_NODE_MASK_V5", "ax_node_mask_v5"),
        ("NB_AX_NODE_MASK_V7", "ax_node_mask_v7"),
        ("NB_AX_NODE_FLAG_ENABLED", "ax_node_flag_enabled"),
        ("NB_AX_NODE_FLAG_FOCUSED", "ax_node_flag_focused"),
        ("NB_AX_NODE_FLAG_PRESS", "ax_node_flag_press"),
        ("NB_AX_NODE_FLAG_SETTABLE", "ax_node_flag_settable"),
        ("NB_AX_NODE_FLAG_CHECKED", "ax_node_flag_checked"),
        ("NB_AX_NODE_FLAG_SELECTED", "ax_node_flag_selected"),
        ("NB_AX_NODE_FLAG_EXPANDED", "ax_node_flag_expanded"),
        ("NB_AX_NODE_FLAG_FOCUSABLE", "ax_node_flag_focusable"),
        ("NB_AX_ACTION_EXPAND", "ax_action_expand"),
        ("NB_AX_ACTION_COLLAPSE", "ax_action_collapse"),
        ("NB_AX_NODE_FLAG_ACTIVE", "ax_node_flag_active"),
        ("NB_AX_NODE_FLAG_INVALID", "ax_node_flag_invalid"),
        ("NB_AX_NODE_FLAG_EXPANDABLE", "ax_node_flag_expandable"),
        ("NB_AX_ACTION_INCREMENT", "ax_action_increment"),
        ("NB_AX_ACTION_DECREMENT", "ax_action_decrement"),
        ("NB_AX_NODE_FLAG_STEPPABLE", "ax_node_flag_steppable"),
        ("NB_AX_ACTION_SET_RANGE", "ax_action_set_range"),
        ("NB_AX_RANGE_MAX", "ax_range_max"),
        # Modifiers
        ("NB_MOD_SHIFT", "mod_shift"),
        ("NB_MOD_CTRL", "mod_ctrl"),
        ("NB_MOD_ALT", "mod_alt"),
        ("NB_MOD_META", "mod_meta"),
        # NB Virtual Key Table v1
        ("NB_VK_RETURN", "vk_return"),
        ("NB_VK_TAB", "vk_tab"),
        ("NB_VK_SPACE", "vk_space"),
        ("NB_VK_BACKSPACE", "vk_backspace"),
        ("NB_VK_ESCAPE", "vk_escape"),
        ("NB_VK_KEYPAD_ENTER", "vk_keypad_enter"),
        ("NB_VK_F1", "vk_f1"),
        ("NB_VK_F2", "vk_f2"),
        ("NB_VK_F3", "vk_f3"),
        ("NB_VK_F4", "vk_f4"),
        ("NB_VK_F5", "vk_f5"),
        ("NB_VK_F6", "vk_f6"),
        ("NB_VK_F7", "vk_f7"),
        ("NB_VK_F8", "vk_f8"),
        ("NB_VK_F9", "vk_f9"),
        ("NB_VK_F10", "vk_f10"),
        ("NB_VK_F11", "vk_f11"),
        ("NB_VK_F12", "vk_f12"),
        ("NB_VK_HOME", "vk_home"),
        ("NB_VK_PAGE_UP", "vk_page_up"),
        ("NB_VK_FORWARD_DELETE", "vk_forward_delete"),
        ("NB_VK_END", "vk_end"),
        ("NB_VK_PAGE_DOWN", "vk_page_down"),
        ("NB_VK_LEFT", "vk_left"),
        ("NB_VK_RIGHT", "vk_right"),
        ("NB_VK_DOWN", "vk_down"),
        ("NB_VK_UP", "vk_up"),
        ("NB_KEY_CODE_SYNTHETIC_IME", "key_code_synthetic_ime"),
        # Group 1 NBEX render caps
        ("NB_CAP_NONE", "host_cap_none"),
        ("NB_CAP_ROUNDED_CLIP", "host_cap_rounded_clip"),
        ("NB_CAP_R8_ICON_ATLAS", "host_cap_r8_icon_atlas"),
        ("NB_CAP_OFFSCREEN_SURFACE", "host_cap_offscreen_surface"),
        ("NB_CAP_BOX_FILL", "host_cap_box_fill"),
        ("NB_CAP_INK_FILL", "host_cap_ink_fill"),
        ("NB_CAP_SURFACE_TILE", "host_cap_surface_tile"),
        ("NB_CAP_BACKDROP_BLUR", "host_cap_backdrop_blur"),
        ("NB_CAP_STROKES", "host_cap_strokes"),
        ("NB_CAP_PICTURE_MATRIX", "host_cap_picture_matrix"),
        ("NB_CAP_VISUAL", "host_cap_visual"),
        ("NB_CAP_GROUP", "host_cap_group"),
        ("NB_EXT_GROUP", "ext_kind_group"),
        ("NB_CAP_SHADOW", "host_cap_shadow"),
        ("NB_EXT_SHADOW", "ext_kind_shadow"),
        ("NB_CAP_TURN", "host_cap_turn"),
        # NBEX entry kinds and box fills
        ("NB_EXT_ROUNDED_CLIP", "ext_kind_rounded_clip"),
        ("NB_EXT_ICON_QUAD", "ext_kind_icon_quad"),
        ("NB_EXT_SURFACE_QUAD", "ext_kind_surface_quad"),
        ("NB_SURFACE_NEAREST", "surface_nearest"),
        ("NB_EXT_FILL_QUAD", "ext_kind_fill_quad"),
        ("NB_FILL_LINEAR", "fill_linear"),
        ("NB_FILL_RADIAL", "fill_radial"),
        ("NB_FILL_CONIC", "fill_conic"),
        ("NB_FILL_STRIPES", "fill_stripes"),
        ("NB_FILL_MAX_STOPS", "max_fill_stops"),
        ("NB_FILL_ON_BORDER", "fill_place_border"),
        ("NB_EXT_BACKDROP_BLUR", "ext_kind_backdrop_blur"),
        ("NB_BLUR_MAX_COUNT", "max_backdrop_blurs"),
        ("NB_BLUR_MAX_STEP", "max_backdrop_step"),
        ("NB_EXT_STROKES", "ext_kind_strokes"),
        ("NB_MAX_ENTRY_STROKES", "max_entry_strokes"),
        ("NB_MAX_FRAME_STROKES", "max_frame_strokes"),
        ("NB_STROKE_SLOTS", "stroke_slots"),
        ("NB_STROKE_JOINS_START", "stroke_joins_start"),
        ("NB_STROKE_JOINS_END", "stroke_joins_end"),
        ("NB_STROKE_ROUND_ENDS", "stroke_round_ends"),
        ("NB_EXT_TURN", "ext_kind_turn"),
        ("NB_MAX_TURN_DEPTH", "max_turn_depth"),
        # Group 2 Shell caps
        ("NB_SHELLCAP_NONE", "shell_cap_none"),
        ("NB_SHELLCAP_MULTI_WINDOW", "shell_cap_multi_window"),
        ("NB_SHELLCAP_NATIVE_MENUBAR", "shell_cap_native_menubar"),
        ("NB_SHELLCAP_AUX_PANEL", "shell_cap_aux_panel"),
        ("NB_SHELLCAP_SYSTEM_FILE_DIALOG", "shell_cap_system_file_dialog"),
        ("NB_SHELLCAP_HOVER_POINTER", "shell_cap_hover_pointer"),
        ("NB_SHELLCAP_TOUCH_DIRECT", "shell_cap_touch_direct"),
        ("NB_SHELLCAP_SOFT_KEYBOARD", "shell_cap_soft_keyboard"),
        ("NB_SHELLCAP_SAFE_AREA_INSETS", "shell_cap_safe_area_insets"),
        ("NB_SHELLCAP_SF_SYMBOLS", "shell_cap_sf_symbols"),
        ("NB_SHELLCAP_SYNC_CLIPBOARD", "shell_cap_sync_clipboard"),
        ("NB_SHELLCAP_RELIABLE_AX_DETECTION", "shell_cap_reliable_ax_detection"),
        ("NB_SHELLCAP_NBAX_V7", "shell_cap_nbax_v7"),
    ]

    mismatches: list[str] = []
    wire_js = (REPO_ROOT / "platform/web/js/nb_wire.mjs").read_text(encoding="utf-8")
    js_vals = dict(re.findall(r"^export const (AX_\w+|surface_nearest) = (0x[\da-fA-F]+|\d+);", wire_js, re.MULTILINE))
    for c_name, mbt_name in parity_pairs:
        cv = c_vals.get(c_name)
        mv = mbt_vals.get(mbt_name)
        if cv is None:
            mismatches.append(f"missing C macro {c_name} in nb_wire.h")
        elif mv is None:
            mismatches.append(f"missing MoonBit constant {mbt_name}")
        elif cv != mv:
            mismatches.append(f"mismatch {c_name}={cv} vs {mbt_name}={mv}")
        if (mbt_name.startswith("AX_") or mbt_name == "surface_nearest") and int(js_vals.get(mbt_name, "-1"), 0) != cv:
            mismatches.append(f"missing or mismatched JS constant {mbt_name} in nb_wire.mjs")
    mismatches += stroke_shape_mismatches()
    mismatches += web_consumer_mismatches(c_vals.get("NB_AX_VERSION_V7"))
    mismatches += run_face_mismatches()

    if mismatches:
        print("WIRE_ABI_PARITY_FAIL:")
        for m in mismatches:
            print(f"  - {m}")
        return 1

    print(
        f"WIRE_ABI_PARITY_PASS (compiler={compiler}, structs=11 _Static_assert + 19 offsetof, {len(parity_pairs)} C/MoonBit constants matched)"
    )
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
