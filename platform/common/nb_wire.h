#ifndef NATIVEBIT_WIRE_H
#define NATIVEBIT_WIRE_H

// Pure cross-platform binary wire protocol definitions for NativeBit
// (`docs/phase4-spec.md` §1.3 & §2.2).
// Zero OS headers, zero function prototypes (inline decoders of packed fields are fine),
// fixed-width little-endian types only.

#include <stdint.h>
#include <string.h>

#if defined(__cplusplus)
#define NB_STATIC_ASSERT(cond, msg) static_assert(cond, msg)
#else
#define NB_STATIC_ASSERT(cond, msg) _Static_assert(cond, msg)
#endif

// Protocol version handshake indices (`nb_host_protocol_versions(uint32_t out6[6])`)
#define NB_PROTO_VERSION_COUNT 6U
#define NB_WIRE_ABI_VERSION 1U
#define NB_EVENT_RING_VERSION 1U
#define NB_DISPATCH_LEDGER_VERSION 1U

// Magic: "NBFP" in little-endian wire bytes (0x5046424E)
#define NB_FRAME_MAGIC 0x5046424EU
#define NB_FRAME_VERSION 1U

// NBEX v1 sidecar magic ("NBEX" in little-endian wire bytes) & Group 1 render capability bits
#define NB_SIDECAR_MAGIC 0x5845424EU
#define NB_SIDECAR_VERSION 1U
#define NB_CAP_NONE 0U
#define NB_CAP_ROUNDED_CLIP (1U << 0)
#define NB_CAP_R8_ICON_ATLAS (1U << 1)
#define NB_CAP_OFFSCREEN_SURFACE (1U << 2)
#define NB_CAP_BOX_FILL (1U << 3)
#define NB_CAP_INK_FILL (1U << 4) // NB_EXT_FILL_QUAD on borders and text
#define NB_CAP_SURFACE_TILE (1U << 5) // NB_SURFACE_FIT_TILE in an NB_EXT_SURFACE_QUAD
#define NB_CAP_BACKDROP_BLUR (1U << 6)
#define NB_CAP_STROKES (1U << 8)
#define NB_CAP_TURN (1U << 9)
#define NB_CAP_SHADOW (1U << 10)
#define NB_CAP_GROUP (1U << 11)
#define NB_CAP_PICTURE_MATRIX (1U << 12)
#define NB_CAP_VISUAL (1U << 13)
#define NB_CAP_ALL                                                                        \
  (NB_CAP_ROUNDED_CLIP | NB_CAP_R8_ICON_ATLAS | NB_CAP_OFFSCREEN_SURFACE | NB_CAP_BOX_FILL | \
   NB_CAP_INK_FILL | NB_CAP_SURFACE_TILE | NB_CAP_BACKDROP_BLUR | NB_CAP_STROKES | NB_CAP_TURN | NB_CAP_SHADOW | NB_CAP_GROUP | NB_CAP_PICTURE_MATRIX | NB_CAP_VISUAL)
#define NB_EXT_ROUNDED_CLIP 1U
#define NB_EXT_ICON_QUAD 2U
#define NB_EXT_SURFACE_QUAD 3U
#define NB_EXT_FILL_QUAD 4U
#define NB_EXT_BACKDROP_BLUR 5U
#define NB_EXT_STROKES 7U
#define NB_EXT_TURN 8U
#define NB_EXT_SHADOW 9U
#define NB_EXT_GROUP 10U
#define NB_MAX_TURN_DEPTH 4
#define NB_FILL_LINEAR 0U
#define NB_FILL_RADIAL 1U
#define NB_FILL_CONIC 2U
#define NB_FILL_STRIPES 3U
#define NB_FILL_MAX_STOPS 8U
#define NB_FILL_ON_BORDER 1U
#define NB_MAX_ENTRY_STROKES 65536U
#define NB_MAX_FRAME_STROKES 262144U // of all entries: every host can hold them
#define NB_STROKE_SLOTS 8U
#define NB_STROKE_MAX_STEPS 128U
#define NB_STROKE_JOINS_START 1U
#define NB_STROKE_JOINS_END 2U
#define NB_STROKE_ROUND_ENDS 4U // alone: a solid stroke of one width with round ends
#define NB_BLUR_MAX_COUNT 4U
#define NB_BLUR_MAX_SIGMA 128.0f
#define NB_BLUR_MAX_STEP 16U
#define NB_BLUR_MAX_RADIUS 24 // three deviations of 8 texels
#define NB_MAX_ROUNDED_CLIP_DEPTH 8
// The low byte of p3 in an NB_EXT_SURFACE_QUAD; bit 8 above it says straight alpha.
#define NB_SURFACE_FIT_STRETCH 0U
#define NB_SURFACE_FIT_TOP_LEFT 1U
#define NB_SURFACE_FIT_TILE 2U
#define NB_SURFACE_NEAREST 0x200U
#define NB_SURFACE_STORAGE_SHARED 0U
#define NB_SURFACE_STORAGE_PRIVATE 1U

// Group 2: Host shell & input capability bits (`docs/phase4-spec.md` §1.3),
// kept strictly separate from Group 1 NBEX render capabilities.
#define NB_SHELLCAP_NONE 0U
#define NB_SHELLCAP_MULTI_WINDOW (1U << 0)
#define NB_SHELLCAP_NATIVE_MENUBAR (1U << 1)
#define NB_SHELLCAP_AUX_PANEL (1U << 2)
#define NB_SHELLCAP_SYSTEM_FILE_DIALOG (1U << 3)
#define NB_SHELLCAP_HOVER_POINTER (1U << 4)
#define NB_SHELLCAP_TOUCH_DIRECT (1U << 5)
#define NB_SHELLCAP_SOFT_KEYBOARD (1U << 6)
#define NB_SHELLCAP_SAFE_AREA_INSETS (1U << 7)
#define NB_SHELLCAP_SF_SYMBOLS (1U << 8)
#define NB_SHELLCAP_SYNC_CLIPBOARD (1U << 9)
#define NB_SHELLCAP_RELIABLE_AX_DETECTION (1U << 10)
#define NB_SHELLCAP_NBAX_V7 (1U << 16)

// Modifier bitmask matching `packages/nativebit/engine/events.mbt`
#define NB_MOD_SHIFT (1U << 0)
#define NB_MOD_CTRL (1U << 1)
#define NB_MOD_ALT (1U << 2)
#define NB_MOD_META (1U << 3)

// NB Virtual Key Table v1 (`docs/phase4-spec.md` §2.1, matching `packages/nativebit/engine/events.mbt` `vk_*`)
#define NB_VK_RETURN 36U
#define NB_VK_TAB 48U
#define NB_VK_SPACE 49U
#define NB_VK_BACKSPACE 51U
#define NB_VK_ESCAPE 53U
#define NB_VK_KEYPAD_ENTER 76U
#define NB_VK_F5 96U
#define NB_VK_F6 97U
#define NB_VK_F7 98U
#define NB_VK_F3 99U
#define NB_VK_F8 100U
#define NB_VK_F9 101U
#define NB_VK_F11 103U
#define NB_VK_F10 109U
#define NB_VK_F12 111U
#define NB_VK_HOME 115U
#define NB_VK_PAGE_UP 116U
#define NB_VK_FORWARD_DELETE 117U
#define NB_VK_F4 118U
#define NB_VK_END 119U
#define NB_VK_F2 120U
#define NB_VK_PAGE_DOWN 121U
#define NB_VK_F1 122U
#define NB_VK_LEFT 123U
#define NB_VK_RIGHT 124U
#define NB_VK_DOWN 125U
#define NB_VK_UP 126U
#define NB_KEY_CODE_SYNTHETIC_IME 0xFFFFFFFFU

// SubmitResult codes matching `engine::SubmitResult`
enum {
  NB_SUBMIT_ACCEPTED = 0,
  NB_SUBMIT_RETRY = 1,
  NB_SUBMIT_NEED_FULL = 2,
  NB_SUBMIT_NEED_RESHAPE = 3,
  NB_SUBMIT_UNSUPPORTED_FEATURE = 4,
  NB_SUBMIT_NEED_ICON_REFRESH = 5,
};

// NBFP v1 opcode tags
enum {
  NB_CMD_PUSH_CLIP = 0,
  NB_CMD_POP_CLIP = 1,
  NB_CMD_DRAW_QUAD_RANGE = 2,
  NB_CMD_DRAW_SHAPE = 3,
};

// Return codes for event/dispatch polling
enum {
  NB_POLL_ERROR = -1,
  NB_POLL_BUFFER_TOO_SMALL = -2,
  NB_POLL_COMMAND_PENDING = -3,
};

// Window role, resource domain policy, dispatch channel, and HostCommand tags
enum {
  NB_WINDOW_ROLE_PEER = 0U,
  NB_WINDOW_ROLE_AUXILIARY_NONACTIVATING = 1U,
};

enum {
  NB_DOMAIN_MAIN_SHARED = 0U,
  NB_DOMAIN_NEW_ISOLATED = 1U,
};

enum {
  NB_DISPATCH_CHAN_EVENT_RING = 1U,
  NB_DISPATCH_CHAN_HOST_CMD = 2U,
  NB_DISPATCH_CHAN_AX_ACTION = 3U,
};

enum {
  NB_HOST_CMD_APP_QUIT_REQUESTED = 1U,
  NB_HOST_CMD_MENU_COMMAND = 2U,
  NB_HOST_CMD_DIALOG_COMPLETED = 3U,
  NB_HOST_CMD_FILES_DROPPED = 4U,
  NB_HOST_CMD_SAFE_AREA_INSETS_CHANGED = 5U,
  NB_HOST_CMD_KEYBOARD_FRAME_CHANGED = 6U,
  NB_HOST_CMD_APP_LIFECYCLE_CHANGED = 7U,
  NB_HOST_CMD_TOOLBAR_ACTION = 8U,
};

// Fixed 64-byte FrameHeader (Little-Endian, Version 1; 4-byte naturally aligned).
typedef struct {
  uint32_t magic;
  uint16_t version;
  uint16_t flags;
  uint32_t frame_id;
  uint32_t clear_rgba;
  uint32_t viewport_w_px;
  uint32_t viewport_h_px;
  float scale_factor;
  uint32_t cmd_count;
  uint32_t quad_count;
  uint32_t cmd_offset;
  uint32_t quad_offset;
  uint32_t total_bytes;
  uint32_t aux_offset;
  uint32_t aux_bytes;
  uint8_t reserved[8];
} NbFrameHeader;

// Fixed 32-byte ordered opcode wire record (Little-Endian, Version 1)
typedef struct {
  uint32_t tag;
  uint32_t w1;
  uint32_t w2;
  uint32_t w3;
  uint32_t w4;
  uint32_t w5;
  uint32_t w6;
  uint32_t w7;
} NbCmdWire;

// The high half of a DrawShape's `w7` scales its glyphs and baselines on top of the frame's
// scale factor: a normal, positive binary16, or 0 for 1. Anything else is an invalid packet and
// returns 0. The low half is the opacity.
static inline int nb_wire_shape_zoom(uint32_t w7, float *zoom) {
  const uint32_t half = w7 >> 16;
  const uint32_t bits = half != 0U ? (half + 0x1C000U) << 13 : 0x3F800000U;
  if (half != 0U && (half < 0x0400U || half >= 0x7C00U)) {
    return 0;
  }
  memcpy(zoom, &bits, sizeof(bits));
  return 1;
}

// Fixed 64-byte NbQuad (body rect never mutated; dy@52, dx@56, reserved@60=0)
typedef struct {
  float x;
  float y;
  float w;
  float h;
  float r_tl;
  float r_tr;
  float r_br;
  float r_bl;
  uint32_t fill_rgba;
  uint32_t border_rgba;
  float border_width;
  float shadow_blur;
  uint32_t shadow_rgba;
  float shadow_offset_y;
  float shadow_offset_x;
  uint32_t reserved;
} NbQuad;

// Fixed 16-byte ring-buffer event record header (Little-Endian)
typedef struct {
  uint16_t kind;
  uint16_t byte_len;
  uint32_t window_id;
  uint64_t now_ns;
} NbEventHeader;

// Fixed 32-byte NBEX v1 SidecarHeader (Little-Endian)
typedef struct {
  uint32_t magic;
  uint16_t version;
  uint16_t flags;
  uint32_t frame_id;
  uint32_t required_caps;
  uint32_t icon_epoch;
  uint32_t entry_count;
  uint32_t total_bytes;
  uint32_t stop_count; // NbSidecarStop records after the entries; see nb_sidecar_table_allowed
} NbSidecarHeader;

// Fixed 48-byte NBEX v1 SidecarEntry (Little-Endian)
typedef struct {
  uint32_t cmd_ordinal;
  uint32_t kind;
  uint32_t p[10];
} NbSidecarEntry;

// One shadow-only quad. Signed spread in pixels, then the inset flag.
static inline int nb_wire_shadow(const uint32_t p[10], const NbQuad *q) {
  float spread;
  memcpy(&spread, p, sizeof(spread));
  for (int i = 2; i < 10; ++i) if (p[i]) return 0;
  return q->w > 0 && q->h > 0 && spread >= -16777216 && spread <= 16777216 && p[1] <= 1;
}

// Only in the GPU copy. The wire's reserved word stays zero.
static inline void nb_shadow_instance(NbQuad *q, const uint32_t p[10]) {
  q->reserved = (p[0] & ~1U) | p[1]; // Low mantissa bit carries inset.
  q->fill_rgba = 0;
  q->border_rgba = 0;
}

// p4..9 of SURFACE_QUAD. Plain surfaces still require six zero words.
static inline int nb_wire_matrix(const uint32_t p[10], uint32_t *caps) {
  if (!p[4]) return !(p[5] | p[6] | p[7] | p[8] | p[9]);
  float m[3];
  memcpy(m, p + 5, sizeof(m));
  *caps |= NB_CAP_PICTURE_MATRIX;
  return p[4] == 1 && m[0] >= 0 && m[0] <= 8 && m[1] >= 0 && m[1] <= 8 &&
         m[2] >= 0 && m[2] <= 1 && !(p[8] | p[9]);
}

// PUSH_CLIP with its original box, left/top/right/bottom fades and group opacity.
static inline int nb_wire_group(const uint32_t p[10]) {
  float v[9];
  memcpy(v, p, sizeof(v));
  for (int i = 0; i < 4; ++i) {
    if (!(v[i] >= -16777216 && v[i] <= 16777216 &&
          v[i + 4] >= 0 && v[i + 4] <= v[2 + i % 2] * 0.5f)) return 0;
  }
  return v[2] > 0 && v[3] > 0 && v[8] >= 0 && v[8] <= 1 && !p[9];
}

// `p` of an NB_EXT_TURN on a PUSH_CLIP: what is drawn up to its POP_CLIP is in flat pixels, and
// x * xx + y * yx + tx and x * xy + y * yy + ty make window pixels of them. The clip the group begins
// with is flat too. engine/turn_wire.mbt has the same rules.
typedef struct {
  float xx, xy, yx, yy, tx, ty;
  float clip_x, clip_y, clip_w, clip_h;
} NbTurnWire;

// Returns 0 for a turn that breaks a rule.
static inline int nb_wire_turn(const uint32_t p[10], NbTurnWire *turn) {
  static const float most[10] = {64.0f,  64.0f,       64.0f,       64.0f,       1e9f,
                                 1e9f,   16777216.0f, 16777216.0f, 33554432.0f, 33554432.0f};
  float v[10];
  double area;
  memcpy(v, p, sizeof(v));
  for (int i = 0; i < 10; ++i) {
    if (!(v[i] >= (i < 8 ? -most[i] : 0.0f) && v[i] <= most[i])) {
      return 0;
    }
  }
  area = (double)v[0] * v[3] - (double)v[1] * v[2];
  memcpy(turn, v, sizeof(v));
  return area > 0.99 && area < 1.01;
}

// Fixed 8-byte NBEX v1 colour stop of an NB_EXT_FILL_QUAD (Little-Endian)
typedef struct {
  float offset;
  uint32_t rgba;
} NbSidecarStop;

// Fixed 24-byte sequenced dispatch ledger entry (full 64-bit barrier serial & stable handle).
typedef struct {
  uint64_t barrier_serial; // 0 = non-barrier; non-zero = full 64-bit barrier serial
  uint32_t channel;        // NB_DISPATCH_CHAN_*
  uint32_t window_id;      // target window (0 for app-global commands)
  uint64_t payload_handle; // stable monotonic uint64_t handle into channel payload store
} NbDispatchEntry;

// NBAX shares the 32B header and 72B record across versions. The legacy
// six-field handshake always reports NB_AX_VERSION, even on newer hosts.
#define NB_AX_MAGIC 0x5841424EU
#define NB_AX_VERSION 1U
#define NB_AX_VERSION_V2 2U
#define NB_AX_VERSION_V3 3U
#define NB_AX_VERSION_V4 4U
#define NB_AX_VERSION_V5 5U
#define NB_AX_VERSION_V7 7U
#define NB_AX_ROLE_TEXT_FIELD 3U
#define NB_AX_ROLE_TEXT_AREA 4U
#define NB_AX_ROLE_MAX_V1 10U
#define NB_AX_ROLE_CHECK_BOX 11U
#define NB_AX_ROLE_RADIO_GROUP 12U
#define NB_AX_ROLE_RADIO_BUTTON 13U
#define NB_AX_ROLE_SWITCH 14U
#define NB_AX_ROLE_MAX_V2 14U
#define NB_AX_ROLE_TAB_LIST 15U
#define NB_AX_ROLE_TAB 16U
#define NB_AX_ROLE_TAB_PANEL 17U
#define NB_AX_ROLE_COMBO_BOX 18U
#define NB_AX_ROLE_LIST_BOX 19U
#define NB_AX_ROLE_LIST_OPTION 20U
#define NB_AX_ROLE_MAX_V3 20U
#define NB_AX_ROLE_TOOLTIP 21U
#define NB_AX_ROLE_STATUS 22U
#define NB_AX_ROLE_MODAL_DIALOG 23U
#define NB_AX_ROLE_MAX_V4 23U
#define NB_AX_ROLE_ERROR_MESSAGE 24U
#define NB_AX_ROLE_MAX_V5 24U
#define NB_AX_ROLE_LINK 25U
#define NB_AX_ROLE_TOGGLE_BUTTON 26U
#define NB_AX_ROLE_DISCLOSURE 27U
#define NB_AX_ROLE_SLIDER 28U
#define NB_AX_ROLE_PROGRESS_BAR 29U
#define NB_AX_ROLE_SEPARATOR 30U
#define NB_AX_ROLE_TOOLBAR 31U
#define NB_AX_ROLE_MENU_BAR 32U
#define NB_AX_ROLE_IMAGE 33U
#define NB_AX_ROLE_HEADING 34U
#define NB_AX_ROLE_TREE 35U
#define NB_AX_ROLE_TREE_ITEM 36U
#define NB_AX_ROLE_GRID 37U
#define NB_AX_ROLE_TABLE 38U
#define NB_AX_ROLE_TABLE_ROW 39U
#define NB_AX_ROLE_COLUMN_HEADER 40U
#define NB_AX_ROLE_ROW_HEADER 41U
#define NB_AX_ROLE_CELL 42U
#define NB_AX_ROLE_MENU_CHECK 43U
#define NB_AX_ROLE_MENU_RADIO 44U
#define NB_AX_ROLE_SPIN_BUTTON 45U
#define NB_AX_ROLE_MAX_V7 45U
#define NB_AX_NODE_CURRENT 0x1C000U
#define NB_AX_NODE_MIXED 0x20000U
// A text field whose value is a mask.
#define NB_AX_NODE_SECURE 0x40000U
#define NB_AX_NODE_PLACEHOLDER 0x80000U
#define NB_AX_NODE_SHORTCUT 0x100000U
#define NB_AX_NODE_NAMED 0x200000U
#define NB_AX_HEADER_BYTES 32U
#define NB_AX_RECORD_BYTES 72U
#define NB_AX_MAX_NODES 174761U
#define NB_AX_STR_POOL_MAX_BYTES 4194304U
#define NB_AX_MAX_LABEL_CU 256U
#define NB_AX_MAX_INLINE_VALUE_BYTES 65536U
#define NB_AX_MAX_TOTAL_BYTES 16777216U
#define NB_AX_REV_FLAG_TREE_TRUNCATED 0x80000000U
#define NB_AX_REV_FLAG_STR_TRUNCATED 0x40000000U
#define NB_AX_REV_MASK 0x3FFFFFFFU

#define NB_AX_NODE_FLAG_ENABLED (1U << 0)
#define NB_AX_NODE_FLAG_FOCUSED (1U << 1)
#define NB_AX_NODE_FLAG_PRESS (1U << 2)
#define NB_AX_NODE_FLAG_SETTABLE (1U << 3)
// Bits 4 and 5 encode the value mode in both versions.
#define NB_AX_NODE_FLAG_CHECKED (1U << 6)
#define NB_AX_NODE_FLAG_SELECTED (1U << 7)
#define NB_AX_NODE_FLAG_EXPANDED (1U << 8)
// Independent of PRESS. Bits 7 and 8 remain reserved for selection and expansion.
#define NB_AX_NODE_FLAG_FOCUSABLE (1U << 9)
#define NB_AX_NODE_FLAG_ACTIVE (1U << 10)
#define NB_AX_NODE_FLAG_INVALID (1U << 11)
#define NB_AX_NODE_FLAG_EXPANDABLE (1U << 12)
// v6 Slider: takes Increment and Decrement. SETTABLE on a Slider takes SetRange, never SetValue.
#define NB_AX_NODE_FLAG_STEPPABLE (1U << 13)
#define NB_AX_NODE_MASK_V1 0x3FU
#define NB_AX_NODE_MASK_V2 0x27FU
#define NB_AX_NODE_MASK_V3 0x7FFU
#define NB_AX_NODE_MASK_V4 0x7FFU
#define NB_AX_NODE_MASK_V5 0xFFFU
#define NB_AX_NODE_MASK_V7 0x3FFFFU
#define NB_AX_VALUE_MODE_EMPTY 0U
#define NB_AX_VALUE_MODE_INLINE 1U
#define NB_AX_VALUE_MODE_UNCHANGED 2U
#define NB_AX_VALUE_MODE_EXTERNAL 3U

#define NB_AX_ACTION_PRESS 1U
#define NB_AX_ACTION_FOCUS 2U
#define NB_AX_ACTION_SET_VALUE 3U
#define NB_AX_ACTION_EXPAND 4U
#define NB_AX_ACTION_COLLAPSE 5U
#define NB_AX_ACTION_INCREMENT 6U
#define NB_AX_ACTION_DECREMENT 7U
// The value text is the target position in basis points, in decimal.
#define NB_AX_ACTION_SET_RANGE 8U
// Slider and ProgressBar row_index: the position in basis points of the range. A Slider's
// row_count holds its small step in the low 16 bits and its large step above, 0 when unknown.
#define NB_AX_RANGE_MAX 10000

typedef struct {
  uint32_t magic;
  uint16_t version;
  uint16_t hdr_bytes;
  uint32_t frame_id;
  int32_t focused_idx;
  uint32_t node_count;
  uint32_t str_pool_off;
  uint32_t total_bytes;
  uint32_t rev_flags;
} NbAxHeader;

typedef struct {
  uint64_t packed_id;
  int32_t parent_idx;
  uint32_t role;
  float x;
  float y;
  float w;
  float h;
  uint32_t label_off;
  uint32_t label_cu;
  uint32_t value_off;
  uint32_t value_cu;
  int32_t sel_start;
  int32_t sel_len;
  uint32_t flags;
  int32_t row_index;
  int32_t row_count;
  uint32_t value_total_cu;
} NbAxNodeRecord;

// Compile-time ABI size assertions (enforced across clang, MSVC, and GCC in `wire-abi-parity` CI)
NB_STATIC_ASSERT(sizeof(NbFrameHeader) == 64, "NbFrameHeader must be 64 bytes");
NB_STATIC_ASSERT(sizeof(NbCmdWire) == 32, "NbCmdWire must be 32 bytes");
NB_STATIC_ASSERT(sizeof(NbQuad) == 64, "NbQuad must be 64 bytes");
NB_STATIC_ASSERT(sizeof(NbEventHeader) == 16, "NbEventHeader must be 16 bytes");
NB_STATIC_ASSERT(sizeof(NbSidecarHeader) == 32, "NbSidecarHeader must be 32 bytes");
NB_STATIC_ASSERT(sizeof(NbSidecarEntry) == 48, "NbSidecarEntry must be 48 bytes");
NB_STATIC_ASSERT(sizeof(NbSidecarStop) == 8, "NbSidecarStop must be 8 bytes");
NB_STATIC_ASSERT(sizeof(NbTurnWire) == 40, "NbTurnWire must be the ten words of an entry");
NB_STATIC_ASSERT(sizeof(NbDispatchEntry) == 24, "NbDispatchEntry must be 24 bytes");
NB_STATIC_ASSERT(sizeof(NbAxHeader) == 32, "NbAxHeader must be 32 bytes");
NB_STATIC_ASSERT(sizeof(NbAxNodeRecord) == 72, "NbAxNodeRecord must be 72 bytes");

#endif // NATIVEBIT_WIRE_H
