// Windows x64 host (Lane B): on-demand UI Automation bridge for NBAX v1..v6 snapshots.
// WM_GETOBJECT -> IRawElementProviderFragmentRoot; strict NBAX validation into an immutable
// snapshot; publish stages a candidate that is committed only once its frame is Accepted;
// wrappers are bound to (window_gen, epoch, packed_id) and turn stale with
// UIA_E_ELEMENTNOTAVAILABLE; Invoke / Toggle / Select / Expand / Collapse / SetValue / SetFocus
// only enqueue ledger AX actions (Toggle and Select are Press, RangeValue.SetValue is SetRange);
// UIA notifications are raised outside every lock; 30 s inactivity hysteresis.

#ifndef _CRT_SECURE_NO_WARNINGS
#define _CRT_SECURE_NO_WARNINGS
#endif
#ifndef _WIN32_WINNT
#define _WIN32_WINNT 0x0A00
#endif

#include "nb_win_views.h"
#include "../../common/nb_ax_wire.h"
#include "../../common/nb_text_ranges.h"
#include <algorithm>
#include <cstdio>

#include <ole2.h>
#include <uiautomation.h>

#include <cmath>
#include <cstring>
#include <memory>
#include <string>
#include <utility>

// ---------------------------------------------------------------------------
// Lane B private cross-TU hooks.
// ---------------------------------------------------------------------------
void nb_win_ledger_purge_ax_actions(NbWinAppContext *app, uint32_t window_id);

namespace {

// UIA_E_* are unsigned literals in the SDK headers: keep explicit HRESULT casts (/W4 C4245).
const HRESULT kElementNotAvailable = static_cast<HRESULT>(0x80040201UL);
const HRESULT kNotSupported = static_cast<HRESULT>(0x80040204UL);
const HRESULT kNotEnabled = static_cast<HRESULT>(0x80040200UL);
const HRESULT kInvalidOperation = static_cast<HRESULT>(0x80131509UL);
constexpr uint64_t kAxInactivityNs = 30000000000ULL;
constexpr uint64_t kAxMaxStagedValueBytes = 16777216ULL;
constexpr uint64_t kAxMaxStagedWindowBytes = 67108864ULL;
constexpr size_t kAxMaxSetValueUtf8 = 4194304U;
// HeadingLevel_None; HeadingLevel1..HeadingLevel9 follow it. Older SDK headers lack the names.
constexpr LONG kHeadingLevelNone = 80050;

struct NbDocument {
  int focus;
  bool upstream;
  std::vector<uint8_t> marks;
  std::vector<int32_t> lines;
  std::vector<NbTextBox> boxes;
  NbText text() const {
    return {marks.data(), static_cast<int>(marks.size())-1, lines.data(), static_cast<int>(lines.size())};
  }
};

struct NbAxNode {
  std::vector<uint16_t> placeholder, shortcut;
  std::shared_ptr<const NbDocument> doc;
  bool password() const { return doc && doc->focus < 0; }
  uint64_t packed_id = 0ULL;
  int32_t parent = -1;
  uint32_t role = 0U;
  float x = 0.0f;
  float y = 0.0f;
  float w = 0.0f;
  float h = 0.0f;
  uint32_t flags = 0U;
  int32_t sel_start = 0;
  int32_t sel_len = 0;
  NbAxState state{};
  int32_t row_index = 0;
  int32_t row_count = 0;
  std::vector<uint16_t> label;
  std::shared_ptr<const std::vector<uint16_t>> value;
  std::vector<int32_t> children;
  // Index of the Tooltip whose relation names this node, or -1.
  int32_t tooltip = -1;
  // Index of the first ErrorMessage whose relation names this invalid control, or -1.
  int32_t error_message = -1;
};

struct NbAxSnapshot {
  uint32_t rev = 0U;
  // Wire version of the packet. Validity is reported from v5, the first version that can say it.
  int32_t focused_idx = -1;
  // What UIA reports as focused: the active option of the focused, expanded ComboBox's popup or
  // the active item of the focused Tree, else focused_idx. Keyboard focus stays on the container.
  int32_t effective_focus_idx = -1;
  std::vector<NbAxNode> nodes;
  std::vector<int32_t> roots;
  std::unordered_map<uint64_t, int32_t> index;
};

struct NbAxStaged {
  uint32_t total_cu = 0U;
  uint32_t received_cu = 0U;
  std::vector<uint16_t> data;
};

using NbSnapPtr = std::shared_ptr<const NbAxSnapshot>;

struct NbTextView {
  NbSnapPtr snap;
  const NbAxNode *node = nullptr;
  double x = 0, y = 0, scale = 1;
};

// Shared (refcounted) by the window and every live COM wrapper so a wrapper outliving its
// window only ever observes `alive == false`.
struct NbAxShared {
  // Serializes provider app calls with shutdown. Take before the snapshot or ledger lock.
  SRWLOCK app_lock = SRWLOCK_INIT;
  SRWLOCK lock = SRWLOCK_INIT;  // leaf lock
  bool alive = true;
  NbWinAppContext *app = nullptr;
  uint32_t window_id = 0U;
  uint32_t window_gen = 0U;
  HWND hwnd = nullptr;
  uint32_t epoch = 1U;
  NbSnapPtr committed;
  std::vector<NbWinAxChild> children;
  const NbWinAxChild *child(HWND child_hwnd, uint64_t id) const {
    for (const auto &c : children) if (c.hwnd == child_hwnd && c.instance == id) return &c;
    return nullptr;
  }
  NbSnapPtr candidate;
  bool last_submit_accepted = false;
  bool accepted_valid = false;
  int32_t accepted_origin_x = 0;
  int32_t accepted_origin_y = 0;
  float accepted_scale = 1.0f;
  std::vector<NbPopupMap> planes;
  uint32_t staged_rev = 0U;
  uint32_t doc_rev = 0;
  std::unordered_map<uint64_t, std::shared_ptr<const NbDocument>> docs;
  std::unordered_map<uint64_t, NbAxStaged> staged;
  uint64_t staged_bytes = 0ULL;
  bool active = false;
  uint64_t last_query_ns = 0ULL;
  bool in_live_sizing = false;
  bool pending_focus = false;
  bool pending_structure = false;
  // Committed snapshot before the first commit deferred by live sizing; diffed when sizing ends.
  bool pending_state_armed = false;
  NbSnapPtr pending_state_base;
  uint32_t last_announcement = 0;
  std::vector<uint64_t> *test_status_log = nullptr;
  int32_t notifications_raised = 0;
};

class NbUiaProvider;

}  // namespace

struct NbWinUiaState {
  std::shared_ptr<NbAxShared> shared;
  NbUiaProvider *root = nullptr;
};

namespace {

bool nb_rev_is_newer(uint32_t candidate, uint32_t current) {
  const uint32_t c = candidate & NB_AX_REV_MASK;
  if (c == 0U) return false;
  const uint32_t cur = current & NB_AX_REV_MASK;
  if (cur == 0U) return true;
  const uint32_t diff = (c - cur) & NB_AX_REV_MASK;
  return diff != 0U && diff < 0x20000000U;
}

uint32_t nb_latest_rev_locked(const NbAxShared *sh) {
  if (sh->candidate) return sh->candidate->rev;
  return sh->committed ? sh->committed->rev : 0U;
}

// UTF-16LE decode with strict lone-surrogate -> U+FFFD replacement (bijective with MoonBit).
std::vector<uint16_t> nb_decode_utf16(const uint8_t *raw, uint32_t cu) {
  std::vector<uint16_t> out(cu);
  for (uint32_t i = 0U; i < cu; i++) {
    out[i] = static_cast<uint16_t>(raw[i * 2U] | (raw[i * 2U + 1U] << 8));
  }
  for (uint32_t i = 0U; i < cu; i++) {
    const uint16_t u = out[i];
    if (u >= 0xD800U && u <= 0xDBFFU) {
      if (i + 1U < cu && out[i + 1U] >= 0xDC00U && out[i + 1U] <= 0xDFFFU) {
        i++;
        continue;
      }
      out[i] = 0xFFFDU;
    } else if (u >= 0xDC00U && u <= 0xDFFFU) {
      out[i] = 0xFFFDU;
    }
  }
  return out;
}

void nb_mark_queried(const std::shared_ptr<NbAxShared> &sh) {
  NbWinSrwReadGuard app_guard(&sh->app_lock);
  bool became_active = false;
  NbWinAppContext *app = nullptr;
  {
    NbWinSrwWriteGuard g(&sh->lock);
    if (!sh->alive) return;
    sh->last_query_ns = nb_host_now_ns();
    if (!sh->active) {
      sh->active = true;
      became_active = true;
      app = sh->app;
    }
  }
  if (became_active && app != nullptr) nb_win_window_notify_surface_changed(app);
}


long nb_control_type(uint32_t role) {
  switch (role) {
    case 2U: return UIA_ButtonControlTypeId;
    case 3U:
    case 4U: return UIA_EditControlTypeId;
    case 5U: return UIA_TextControlTypeId;
    case 6U: return UIA_ListControlTypeId;
    case 7U: return UIA_ListItemControlTypeId;
    case 8U: return UIA_MenuControlTypeId;
    case 9U: return UIA_MenuItemControlTypeId;
    case 10U: return UIA_PaneControlTypeId;
    case NB_AX_ROLE_CHECK_BOX: return UIA_CheckBoxControlTypeId;
    case NB_AX_ROLE_RADIO_BUTTON: return UIA_RadioButtonControlTypeId;
    // A switch is a Button with the Toggle pattern, like the WinUI ToggleSwitch.
    case NB_AX_ROLE_SWITCH: return UIA_ButtonControlTypeId;
    case NB_AX_ROLE_TAB_LIST: return UIA_TabControlTypeId;
    case NB_AX_ROLE_TAB: return UIA_TabItemControlTypeId;
    case NB_AX_ROLE_TAB_PANEL: return UIA_PaneControlTypeId;
    case NB_AX_ROLE_COMBO_BOX: return UIA_ComboBoxControlTypeId;
    case NB_AX_ROLE_LIST_BOX: return UIA_ListControlTypeId;
    case NB_AX_ROLE_LIST_OPTION: return UIA_ListItemControlTypeId;
    case NB_AX_ROLE_TOOLTIP: return UIA_ToolTipControlTypeId;
    // Core-AAM maps ARIA status to StatusBar with a polite LiveSetting.
    case NB_AX_ROLE_STATUS: return UIA_StatusBarControlTypeId;
    // Core-AAM maps ARIA dialog to Pane with IsDialog; only role 23 asserts IsDialog.
    case NB_AX_ROLE_MODAL_DIALOG: return UIA_PaneControlTypeId;
    // The text of an aria-errormessage; its control points at it through DescribedBy.
    case NB_AX_ROLE_ERROR_MESSAGE: return UIA_TextControlTypeId;
    // The v6 roles follow Core-AAM's mapping of the ARIA role each one is named after.
    case NB_AX_ROLE_LINK: return UIA_HyperlinkControlTypeId;
    case NB_AX_ROLE_TOGGLE_BUTTON:
    case NB_AX_ROLE_DISCLOSURE: return UIA_ButtonControlTypeId;
    case NB_AX_ROLE_SLIDER: return UIA_SliderControlTypeId;
    case NB_AX_ROLE_PROGRESS_BAR: return UIA_ProgressBarControlTypeId;
    case NB_AX_ROLE_SEPARATOR: return UIA_SeparatorControlTypeId;
    case NB_AX_ROLE_TOOLBAR: return UIA_ToolBarControlTypeId;
    case NB_AX_ROLE_MENU_BAR: return UIA_MenuBarControlTypeId;
    case NB_AX_ROLE_IMAGE: return UIA_ImageControlTypeId;
    case NB_AX_ROLE_HEADING: return UIA_TextControlTypeId;
    case NB_AX_ROLE_TREE: return UIA_TreeControlTypeId;
    case NB_AX_ROLE_TREE_ITEM: return UIA_TreeItemControlTypeId;
    case NB_AX_ROLE_GRID: return UIA_DataGridControlTypeId;
    case NB_AX_ROLE_TABLE: return UIA_TableControlTypeId;
    case NB_AX_ROLE_TABLE_ROW:
    case NB_AX_ROLE_CELL: return UIA_DataItemControlTypeId;
    case NB_AX_ROLE_COLUMN_HEADER:
    case NB_AX_ROLE_ROW_HEADER: return UIA_HeaderItemControlTypeId;
    case NB_AX_ROLE_MENU_CHECK:
    case NB_AX_ROLE_MENU_RADIO: return UIA_MenuItemControlTypeId;
    case NB_AX_ROLE_SPIN_BUTTON: return UIA_SpinnerControlTypeId;
    default: return UIA_GroupControlTypeId;
  }
}

bool nb_is_invalid(const NbAxNode &n) {
  return (n.flags & NB_AX_NODE_FLAG_INVALID) != 0U && nb_ax_role_allows_invalid(n.role);
}

// The nodes DescribedBy names: the Tooltip, then the first ErrorMessage while invalid.
std::vector<uint64_t> nb_described_by(const NbAxSnapshot &snap, const NbAxNode &n) {
  std::vector<uint64_t> out;
  if (n.tooltip >= 0) out.push_back(snap.nodes[static_cast<size_t>(n.tooltip)].packed_id);
  if (nb_is_invalid(n) && n.error_message >= 0) {
    out.push_back(snap.nodes[static_cast<size_t>(n.error_message)].packed_id);
  }
  return out;
}

// What a control's HelpText reads, as macOS AXHelp does: its Tooltip, then the reason its value
// was rejected. An invalid control with no ErrorMessage still says so.
std::vector<uint16_t> nb_help_text(const NbAxSnapshot &snap, const NbAxNode &n) {
  static const char16_t kInvalidFallback[] = u"Invalid value";
  std::vector<uint16_t> tip;
  if (n.tooltip >= 0) tip = snap.nodes[static_cast<size_t>(n.tooltip)].label;
  else tip = n.placeholder;
  std::vector<uint16_t> err;
  if (nb_is_invalid(n)) {
    if (n.error_message >= 0) err = snap.nodes[static_cast<size_t>(n.error_message)].label;
    if (err.empty()) {
      err.assign(kInvalidFallback, kInvalidFallback + (sizeof(kInvalidFallback) / sizeof(char16_t)) - 1U);
    }
  }
  if (err.empty()) return tip;
  if (tip.empty()) return err;
  tip.push_back(static_cast<uint16_t>(u' '));
  tip.insert(tip.end(), err.begin(), err.end());
  return tip;
}

bool nb_is_toggle_role(uint32_t role) {
  return role == NB_AX_ROLE_MENU_CHECK || role == NB_AX_ROLE_CHECK_BOX || role == NB_AX_ROLE_SWITCH || role == NB_AX_ROLE_TOGGLE_BUTTON;
}

bool nb_is_selection_item_role(uint32_t role) {
  if (role == NB_AX_ROLE_TABLE_ROW || role == NB_AX_ROLE_CELL) return true;
  return role == NB_AX_ROLE_MENU_RADIO || role == NB_AX_ROLE_RADIO_BUTTON || role == NB_AX_ROLE_TAB || role == NB_AX_ROLE_LIST_OPTION ||
         role == NB_AX_ROLE_TREE_ITEM;
}

bool nb_is_selection_role(uint32_t role) {
  if (role == NB_AX_ROLE_GRID) return true;
  return role == NB_AX_ROLE_RADIO_GROUP || role == NB_AX_ROLE_TAB_LIST || role == NB_AX_ROLE_LIST_BOX ||
         role == NB_AX_ROLE_TREE;
}

bool nb_is_expand_role(uint32_t role) {
  return role == NB_AX_ROLE_COMBO_BOX || role == NB_AX_ROLE_DISCLOSURE || role == NB_AX_ROLE_TREE_ITEM;
}

bool nb_is_range_role(uint32_t role) {
  return role == NB_AX_ROLE_SPIN_BUTTON || role == NB_AX_ROLE_SLIDER || role == NB_AX_ROLE_PROGRESS_BAR;
}

// Choice roles act through Toggle / SelectionItem / ExpandCollapse instead of Invoke.
bool nb_is_choice_role(uint32_t role) {
  return nb_is_toggle_role(role) || nb_is_selection_role(role) || nb_is_selection_item_role(role) ||
         nb_is_expand_role(role);
}

// Whether the Value pattern takes text. A ComboBox is a non-editable select, so its value is
// read-only even if SETTABLE arrives; on a slider that flag is about RangeValue.
bool nb_is_settable(const NbAxNode &n) {
  return (n.flags & NB_AX_NODE_FLAG_SETTABLE) != 0U && n.role != NB_AX_ROLE_COMBO_BOX &&
         (!nb_is_range_role(n.role) || n.role == NB_AX_ROLE_SPIN_BUTTON);
}

// The only place that says which patterns a node has. Asking for a pattern, using one a client
// still holds and announcing that one came or went all go through it.
bool nb_has_pattern(const NbAxNode &n, PATTERNID pattern) {
  switch (pattern) {
    case UIA_GridPatternId:
    case UIA_TablePatternId: return n.role == NB_AX_ROLE_GRID || n.role == NB_AX_ROLE_TABLE;
    case UIA_GridItemPatternId:
    case UIA_TableItemPatternId: return n.state.rows > 0;
    case UIA_InvokePatternId: return !nb_is_choice_role(n.role) && (n.flags & NB_AX_NODE_FLAG_PRESS) != 0U;
    case UIA_TextPatternId:
    case UIA_TextPattern2Id: return n.doc && !n.password();
    case UIA_ValuePatternId:
      if (n.password()) return false;
      return n.role == NB_AX_ROLE_SPIN_BUTTON || nb_is_settable(n) || n.role == NB_AX_ROLE_TEXT_FIELD || n.role == NB_AX_ROLE_TEXT_AREA ||
             n.role == NB_AX_ROLE_COMBO_BOX || (n.role != NB_AX_ROLE_COLUMN_HEADER && n.value && !n.value->empty());
    case UIA_TogglePatternId: return nb_is_toggle_role(n.role);
    case UIA_SelectionPatternId: return nb_is_selection_role(n.role);
    case UIA_SelectionItemPatternId: return nb_is_selection_item_role(n.role);
    case UIA_ExpandCollapsePatternId: return nb_is_expand_role(n.role);
    // An indeterminate progress bar has no value to report.
    case UIA_RangeValuePatternId: return n.role == NB_AX_ROLE_SPIN_BUTTON ? n.row_count == 0 : (nb_is_range_role(n.role) && n.row_index >= 0);
    default: return false;
  }
}

bool nb_is_checked(const NbAxNode &n) { return (n.flags & NB_AX_NODE_FLAG_CHECKED) != 0U; }

bool nb_is_expanded(const NbAxNode &n) { return (n.flags & NB_AX_NODE_FLAG_EXPANDED) != 0U; }

ExpandCollapseState nb_expand_state(const NbAxNode &n) {
  if (n.role == NB_AX_ROLE_TREE_ITEM && (n.flags & NB_AX_NODE_FLAG_EXPANDABLE) == 0U) {
    return ExpandCollapseState_LeafNode;
  }
  return nb_is_expanded(n) ? ExpandCollapseState_Expanded : ExpandCollapseState_Collapsed;
}

// The position of a slider or progress bar as a percentage.
double nb_range_value(const NbAxNode &n) { return n.role == NB_AX_ROLE_SPIN_BUTTON ? n.state.value : static_cast<double>(n.row_index) / 100.0; }

// The property that carries a Heading's or TreeItem's level, or 0, and what it reads.
PROPERTYID nb_level_property(uint32_t role) {
  if (role == NB_AX_ROLE_HEADING) return UIA_HeadingLevelPropertyId;
  return role == NB_AX_ROLE_TREE_ITEM ? UIA_LevelPropertyId : 0;
}
LONG nb_level(const NbAxNode &n) {
  if (n.role != NB_AX_ROLE_HEADING) return n.row_index;
  return kHeadingLevelNone + (n.row_index < 9 ? n.row_index : 9);
}

// Radios report selection through CHECKED (v2); tabs and options through SELECTED (v3).
bool nb_is_selected(const NbAxNode &n) {
  return (n.flags & ((n.role == NB_AX_ROLE_RADIO_BUTTON || n.role == NB_AX_ROLE_MENU_RADIO) ? NB_AX_NODE_FLAG_CHECKED : NB_AX_NODE_FLAG_SELECTED)) != 0U;
}

// Selection container of item `idx`: the nearest radio group for a radio, the nearest Tree for a
// tree item, the direct TabList parent for a tab, the direct ListBox parent for an option; -1 when
// there is none.
int32_t nb_selection_container_of(const NbAxSnapshot &snap, int32_t idx) {
  const NbAxNode &item = snap.nodes[static_cast<size_t>(idx)];
  const int32_t p = item.parent;
  if (p < 0) return -1;
  const uint32_t parent_role = snap.nodes[static_cast<size_t>(p)].role;
  if (item.role == NB_AX_ROLE_TABLE_ROW || item.role == NB_AX_ROLE_CELL) {
    const int32_t grid = item.role == NB_AX_ROLE_CELL ? snap.nodes[p].parent : p;
    return grid >= 0 && snap.nodes[grid].role == NB_AX_ROLE_GRID ? grid : -1;
  }
  if (item.role == NB_AX_ROLE_MENU_RADIO) return parent_role == 8U ? p : -1;
  if (item.role == NB_AX_ROLE_TAB) return parent_role == NB_AX_ROLE_TAB_LIST ? p : -1;
  if (item.role == NB_AX_ROLE_LIST_OPTION) return parent_role == NB_AX_ROLE_LIST_BOX ? p : -1;
  if (item.role != NB_AX_ROLE_RADIO_BUTTON && item.role != NB_AX_ROLE_TREE_ITEM) return -1;
  const uint32_t wanted = item.role == NB_AX_ROLE_TREE_ITEM ? NB_AX_ROLE_TREE : NB_AX_ROLE_RADIO_GROUP;
  int32_t g = p;
  while (g >= 0 && snap.nodes[static_cast<size_t>(g)].role != wanted) {
    g = snap.nodes[static_cast<size_t>(g)].parent;
  }
  return g;
}

// Every role from v2 on (11..36) states focusability and enablement through its own bits, including
// TabPanel, which has no choice pattern. The passive ones never carry FOCUSABLE.
bool nb_uses_focusable_bit(uint32_t role) { return role > NB_AX_ROLE_MAX_V1; }

// TabPanel and ListBox reuse row_index as the index of their selected Tab / expanded ComboBox.
bool nb_has_relation_role(uint32_t role) { return role == NB_AX_ROLE_TAB_PANEL || role == NB_AX_ROLE_LIST_BOX; }

// S_OK when the node takes an action of this kind, else what the client is told.
HRESULT nb_action_error(const NbAxNode &n, uint32_t kind) {
  if (kind == NB_AX_ACTION_SET_VALUE && !nb_is_settable(n)) return kNotSupported;
  if (nb_uses_focusable_bit(n.role)) {
    if ((n.flags & NB_AX_NODE_FLAG_ENABLED) == 0U) return kNotEnabled;
    if (kind == NB_AX_ACTION_FOCUS && (n.flags & NB_AX_NODE_FLAG_FOCUSABLE) == 0U) return kNotSupported;
  }
  if (kind == NB_AX_ACTION_PRESS && (n.flags & NB_AX_NODE_FLAG_PRESS) == 0U) return kNotSupported;
  if ((kind == NB_AX_ACTION_EXPAND || kind == NB_AX_ACTION_COLLAPSE) && !nb_ax_allows_expand(n.role, n.flags)) {
    // A leaf has the pattern but nothing to expand.
    return n.role == NB_AX_ROLE_TREE_ITEM ? kInvalidOperation : kNotSupported;
  }
  if (kind == NB_AX_ACTION_SET_RANGE && !nb_ax_allows_set_range(n.role, n.flags)) return kInvalidOperation;
  return S_OK;
}

std::string nb_wide_to_utf8(const wchar_t *w) {
  if (w == nullptr || w[0] == L'\0') return std::string();
  const int n = WideCharToMultiByte(CP_UTF8, 0, w, -1, nullptr, 0, nullptr, nullptr);
  if (n <= 1) return std::string();
  std::string s(static_cast<size_t>(n), '\0');
  WideCharToMultiByte(CP_UTF8, 0, w, -1, &s[0], n, nullptr, nullptr);
  s.resize(static_cast<size_t>(n - 1));
  return s;
}

// Value and RangeValue declare the same get_IsReadOnly, and a slider answers them differently.
// Each base gives its own a name the provider can override.
class NbValuePattern : public IValueProvider {
 public:
  STDMETHODIMP get_IsReadOnly(BOOL *pRetVal) final { return ValueIsReadOnly(pRetVal); }

 protected:
  virtual HRESULT ValueIsReadOnly(BOOL *pRetVal) = 0;
};
class NbRangeValuePattern : public IRangeValueProvider {
 public:
  STDMETHODIMP get_IsReadOnly(BOOL *pRetVal) final { return RangeIsReadOnly(pRetVal); }

 protected:
  virtual HRESULT RangeIsReadOnly(BOOL *pRetVal) = 0;
};

// One class for the fragment root (packed_id == 0) and every node wrapper.
class NbUiaProvider final : public IRawElementProviderSimple,
                            public IRawElementProviderFragment,
                            public IRawElementProviderFragmentRoot,
                            public IRawElementProviderHwndOverride,
                            public IInvokeProvider,
                            public NbValuePattern,
                            public IToggleProvider,
                            public ISelectionProvider,
                            public ISelectionItemProvider,
                            public IExpandCollapseProvider,
                            public IGridProvider,
                            public IGridItemProvider,
                            public ITableProvider,
                            public ITableItemProvider,
                            public NbRangeValuePattern, public ITextProvider2 {
  friend class NbUiaRange;
 public:
  NbUiaProvider(std::shared_ptr<NbAxShared> sh, uint32_t epoch, uint64_t packed_id,
                HWND child = nullptr, uint64_t instance = 0)
      : sh_(std::move(sh)), window_gen_(sh_->window_gen), epoch_(epoch), packed_id_(packed_id),
        child_(child), instance_(instance) {}

  bool is_root() const { return packed_id_ == 0ULL; }

  // IUnknown
  STDMETHODIMP QueryInterface(REFIID riid, void **ppv) override {
    if (ppv == nullptr) return E_INVALIDARG;
    *ppv = nullptr;
    if (IsEqualIID(riid, IID_IUnknown) || IsEqualIID(riid, __uuidof(IRawElementProviderSimple))) {
      *ppv = static_cast<IRawElementProviderSimple *>(this);
    } else if (IsEqualIID(riid, __uuidof(IRawElementProviderFragment))) {
      *ppv = static_cast<IRawElementProviderFragment *>(this);
    } else if (is_root() && IsEqualIID(riid, __uuidof(IRawElementProviderFragmentRoot))) {
      *ppv = static_cast<IRawElementProviderFragmentRoot *>(this);
    } else if (is_root() && IsEqualIID(riid, __uuidof(IRawElementProviderHwndOverride))) {
      *ppv = static_cast<IRawElementProviderHwndOverride *>(this);
    } else if (child_) {
      return E_NOINTERFACE;
    } else if (!is_root() && IsEqualIID(riid, __uuidof(IGridProvider))) {
      *ppv = static_cast<IGridProvider *>(this);
    } else if (!is_root() && IsEqualIID(riid, __uuidof(IGridItemProvider))) {
      *ppv = static_cast<IGridItemProvider *>(this);
    } else if (!is_root() && IsEqualIID(riid, __uuidof(ITableProvider))) {
      *ppv = static_cast<ITableProvider *>(this);
    } else if (!is_root() && IsEqualIID(riid, __uuidof(ITableItemProvider))) {
      *ppv = static_cast<ITableItemProvider *>(this);
    } else if (!is_root() && IsEqualIID(riid, __uuidof(IInvokeProvider))) {
      *ppv = static_cast<IInvokeProvider *>(this);
    } else if (!is_root() && (IsEqualIID(riid, __uuidof(ITextProvider)) || IsEqualIID(riid, __uuidof(ITextProvider2)))) {
      NbTextView v;
      if (!ReadText(v)) return E_NOINTERFACE;
      *ppv = static_cast<ITextProvider2 *>(this);
    } else if (!is_root() && IsEqualIID(riid, __uuidof(IValueProvider))) {
      NbAxNode n; NbSnapPtr snap;
      if (FAILED(Resolve(&snap, &n)) || n.password()) return E_NOINTERFACE;
      *ppv = static_cast<IValueProvider *>(this);
    } else if (!is_root() && IsEqualIID(riid, __uuidof(IToggleProvider))) {
      *ppv = static_cast<IToggleProvider *>(this);
    } else if (!is_root() && IsEqualIID(riid, __uuidof(ISelectionProvider))) {
      *ppv = static_cast<ISelectionProvider *>(this);
    } else if (!is_root() && IsEqualIID(riid, __uuidof(ISelectionItemProvider))) {
      *ppv = static_cast<ISelectionItemProvider *>(this);
    } else if (!is_root() && IsEqualIID(riid, __uuidof(IExpandCollapseProvider))) {
      *ppv = static_cast<IExpandCollapseProvider *>(this);
    } else if (!is_root() && IsEqualIID(riid, __uuidof(IRangeValueProvider))) {
      *ppv = static_cast<IRangeValueProvider *>(this);
    } else {
      return E_NOINTERFACE;
    }
    AddRef();
    return S_OK;
  }
  STDMETHODIMP_(ULONG) AddRef() override { return static_cast<ULONG>(++refs_); }
  STDMETHODIMP_(ULONG) Release() override {
    const long r = --refs_;
    if (r == 0) delete this;
    return static_cast<ULONG>(r);
  }

  STDMETHODIMP GetOverrideProviderForHwnd(HWND hwnd, IRawElementProviderSimple **out) override {
    if (!out) return E_INVALIDARG;
    *out = nullptr;
    NbSnapPtr snap;
    NbAxNode n;
    uint32_t epoch;
    HRESULT hr = Resolve(&snap, &n, 0, &epoch);
    if (FAILED(hr) || !snap) return hr;
    NbWinSrwReadGuard g(&sh_->lock);
    for (const auto &c : sh_->children) {
      if (hwnd == c.hwnd && !c.unlisted && snap->index.count(c.packed)) {
        *out = new NbUiaProvider(sh_, epoch, c.packed, hwnd, c.instance);
        break;
      }
    }
    return S_OK;
  }

  // IRawElementProviderSimple
  STDMETHODIMP get_ProviderOptions(ProviderOptions *pRetVal) override {
    if (pRetVal == nullptr) return E_INVALIDARG;
    *pRetVal = static_cast<ProviderOptions>(ProviderOptions_ServerSideProvider |
        ProviderOptions_UseComThreading | (child_ ? ProviderOptions_OverrideProvider : 0));
    return S_OK;
  }
  STDMETHODIMP GetPatternProvider(PATTERNID patternId, IUnknown **pRetVal) override {
    if (pRetVal == nullptr) return E_INVALIDARG;
    *pRetVal = nullptr;
    NbAxNode n;
    NbSnapPtr snap;
    const HRESULT hr = Resolve(&snap, &n);
    if (FAILED(hr)) return hr;
    if (child_ || is_root() || !nb_has_pattern(n, patternId)) return S_OK;
    switch (patternId) {
      case UIA_GridPatternId: *pRetVal = static_cast<IGridProvider *>(this); break;
      case UIA_GridItemPatternId: *pRetVal = static_cast<IGridItemProvider *>(this); break;
      case UIA_TablePatternId: *pRetVal = static_cast<ITableProvider *>(this); break;
      case UIA_TableItemPatternId: *pRetVal = static_cast<ITableItemProvider *>(this); break;
      case UIA_InvokePatternId: *pRetVal = static_cast<IInvokeProvider *>(this); break;
      case UIA_ValuePatternId: *pRetVal = static_cast<IValueProvider *>(this); break;
      case UIA_TextPatternId:
      case UIA_TextPattern2Id: *pRetVal = static_cast<ITextProvider2 *>(this); break;
      case UIA_TogglePatternId: *pRetVal = static_cast<IToggleProvider *>(this); break;
      case UIA_SelectionPatternId: *pRetVal = static_cast<ISelectionProvider *>(this); break;
      case UIA_SelectionItemPatternId: *pRetVal = static_cast<ISelectionItemProvider *>(this); break;
      case UIA_ExpandCollapsePatternId: *pRetVal = static_cast<IExpandCollapseProvider *>(this); break;
      case UIA_RangeValuePatternId: *pRetVal = static_cast<IRangeValueProvider *>(this); break;
      default: return S_OK;
    }
    AddRef();
    return S_OK;
  }
  STDMETHODIMP GetPropertyValue(PROPERTYID propertyId, VARIANT *pRetVal) override {
    if (pRetVal == nullptr) return E_INVALIDARG;
    VariantInit(pRetVal);
    NbAxNode n;
    NbSnapPtr snap;
    const HRESULT hr = Resolve(&snap, &n);
    if (FAILED(hr)) return hr;
    // VT_EMPTY delegates type, name and state to the HWND's system provider.
    if (child_) return S_OK;
    if (is_root()) {
      if (propertyId == UIA_FrameworkIdPropertyId) SetBstr(pRetVal, L"NativeBit", 9U);
      return S_OK;
    }
    switch (propertyId) {
      case UIA_IsPasswordPropertyId: SetBool(pRetVal, n.password()); break;
      case UIA_IsTextPatternAvailablePropertyId:
      case UIA_IsTextPattern2AvailablePropertyId: SetBool(pRetVal, nb_has_pattern(n, UIA_TextPatternId)); break;
      case UIA_PositionInSetPropertyId:
      case UIA_SizeOfSetPropertyId:
        if (n.state.position) {
          pRetVal->vt = VT_I4;
          pRetVal->lVal = propertyId == UIA_PositionInSetPropertyId ? n.state.position : n.state.size;
        }
        break;
      case UIA_AriaPropertiesPropertyId: {
        const wchar_t *values[] = {L"", L"current=page", L"current=step", L"current=date", L"current=true"};
        const auto value = values[(n.flags & NB_AX_NODE_CURRENT) >> 14];
        if (*value) SetBstr(pRetVal, value, static_cast<UINT>(wcslen(value)));
        break;
      }
      case UIA_ItemStatusPropertyId:
        if (n.role == NB_AX_ROLE_COLUMN_HEADER && n.value && !n.value->empty())
          SetBstr(pRetVal, reinterpret_cast<const wchar_t *>(n.value->data()), static_cast<UINT>(n.value->size()));
        break;
      case UIA_ControlTypePropertyId:
        pRetVal->vt = VT_I4;
        pRetVal->lVal = nb_control_type(n.role);
        break;
      case UIA_AcceleratorKeyPropertyId:
        if (!n.shortcut.empty())
          SetBstr(pRetVal, reinterpret_cast<const wchar_t *>(n.shortcut.data()), static_cast<UINT>(n.shortcut.size()));
        break;
      case UIA_NamePropertyId:
        SetBstr(pRetVal, reinterpret_cast<const wchar_t *>(n.label.data()), static_cast<UINT>(n.label.size()));
        break;
      case UIA_AutomationIdPropertyId: {
        wchar_t buf[40];
        swprintf(buf, 40, L"nb-%llx", static_cast<unsigned long long>(packed_id_));
        SetBstr(pRetVal, buf, static_cast<UINT>(wcslen(buf)));
        break;
      }
      case UIA_FrameworkIdPropertyId:
        SetBstr(pRetVal, L"NativeBit", 9U);
        break;
      case UIA_IsEnabledPropertyId:
        SetBool(pRetVal, (n.flags & NB_AX_NODE_FLAG_ENABLED) != 0U);
        break;
      case UIA_HasKeyboardFocusPropertyId:
        SetBool(pRetVal, snap->effective_focus_idx >= 0 &&
                             snap->nodes[static_cast<size_t>(snap->effective_focus_idx)].packed_id == packed_id_);
        break;
      case UIA_IsKeyboardFocusablePropertyId:
        if (n.flags & NB_AX_NODE_NAMED) SetBool(pRetVal, false);
        else if (nb_uses_focusable_bit(n.role)) {
          SetBool(pRetVal, (n.flags & NB_AX_NODE_FLAG_FOCUSABLE) != 0U);
        } else {
          SetBool(pRetVal, n.role == 2U || n.role == 3U || n.role == 4U || n.role == 7U || n.role == 9U ||
                               (n.flags & (NB_AX_NODE_FLAG_PRESS | NB_AX_NODE_FLAG_SETTABLE)) != 0U);
        }
        break;
      case UIA_IsControlElementPropertyId:
      case UIA_IsContentElementPropertyId:
        SetBool(pRetVal, true);
        break;
      case UIA_LabeledByPropertyId:
        // A TabPanel is labelled by its selected Tab, a ListBox by its expanded ComboBox. The list of
        // a text field has a label of its own.
        if (nb_has_relation_role(n.role) && n.row_index >= 0 &&
            !nb_ax_role_is_text(snap->nodes[static_cast<size_t>(n.row_index)].role)) {
          pRetVal->vt = VT_UNKNOWN;
          pRetVal->punkVal = static_cast<IRawElementProviderSimple *>(new NbUiaProvider(
              sh_, epoch_, snap->nodes[static_cast<size_t>(n.row_index)].packed_id));
        }
        break;
      case UIA_ControllerForPropertyId:
        if (n.role == NB_AX_ROLE_TAB || n.role == NB_AX_ROLE_COMBO_BOX || nb_ax_role_is_text(n.role)) {
          return ControllerFor(*snap, pRetVal);
        }
        break;
      // The owner of a Tooltip is described by it, and an invalid control by its first
      // ErrorMessage; each clears once the describing node, its relation or the INVALID bit goes.
      case UIA_DescribedByPropertyId: {
        const std::vector<uint64_t> described = nb_described_by(*snap, n);
        if (!described.empty()) {
          SAFEARRAY *sa = nullptr;
          const HRESULT ahr = ProviderArray(described, &sa);
          if (FAILED(ahr)) return ahr;
          pRetVal->vt = VT_UNKNOWN | VT_ARRAY;
          pRetVal->parray = sa;
        }
        break;
      }
      case UIA_HelpTextPropertyId: {
        const std::vector<uint16_t> help = nb_help_text(*snap, n);
        // A Tooltip relation supplies HelpText even when its label is empty.
        if (n.tooltip >= 0 || !help.empty()) {
          SetBstr(pRetVal, reinterpret_cast<const wchar_t *>(help.data()), static_cast<UINT>(help.size()));
        }
        break;
      }
      // aria-invalid: only a control whose value can be rejected reports validity.
      case UIA_IsDataValidForFormPropertyId:
        if (nb_ax_role_allows_invalid(n.role)) SetBool(pRetVal, !nb_is_invalid(n));
        break;
      case UIA_LiveSettingPropertyId:
        if (n.role == NB_AX_ROLE_STATUS) {
          pRetVal->vt = VT_I4;
          pRetVal->lVal = Polite;
        }
        break;
      case UIA_IsDialogPropertyId:
        if (n.role == NB_AX_ROLE_MODAL_DIALOG) SetBool(pRetVal, true);
        break;
      case UIA_HeadingLevelPropertyId:
      case UIA_LevelPropertyId:
        if (nb_level_property(n.role) == propertyId) {
          pRetVal->vt = VT_I4;
          pRetVal->lVal = nb_level(n);
        }
        break;
      default:
        break;
    }
    return S_OK;
  }
  STDMETHODIMP get_HostRawElementProvider(IRawElementProviderSimple **pRetVal) override {
    if (pRetVal == nullptr) return E_INVALIDARG;
    *pRetVal = nullptr;
    if (child_) {
      NbSnapPtr snap;
      NbAxNode n;
      HRESULT hr = Resolve(&snap, &n);
      if (FAILED(hr)) return hr;
      return UiaHostProviderFromHwnd(child_, pRetVal);
    }
    if (!is_root()) return S_OK;
    HWND hwnd = nullptr;
    {
      NbWinSrwReadGuard g(&sh_->lock);
      if (!sh_->alive) return kElementNotAvailable;
      hwnd = sh_->hwnd;
    }
    if (hwnd == nullptr) return S_OK;
    return UiaHostProviderFromHwnd(hwnd, pRetVal);
  }

  // IRawElementProviderFragment
  STDMETHODIMP Navigate(NavigateDirection direction, IRawElementProviderFragment **pRetVal) override {
    if (pRetVal == nullptr) return E_INVALIDARG;
    *pRetVal = nullptr;
    NbAxNode n;
    NbSnapPtr snap;
    uint32_t epoch = 0U;
    const HRESULT hr = Resolve(&snap, &n, 0, &epoch);
    if (FAILED(hr)) return hr;
    if (!snap) return S_OK;
    if (!is_root() && (child_ || direction == NavigateDirection_FirstChild ||
                       direction == NavigateDirection_LastChild)) {
      NbWinSrwReadGuard g(&sh_->lock);
      auto node = sh_->child(child_, instance_);
      if (child_ && !node) return kElementNotAvailable;
      if (node && direction == NavigateDirection_Parent) {
        *pRetVal = new NbUiaProvider(sh_, epoch, packed_id_, node->parent,
                                     node->parent ? instance_ : 0);
        return S_OK;
      }
      const bool sibling = direction == NavigateDirection_NextSibling ||
                           direction == NavigateDirection_PreviousSibling;
      const NbWinAxChild *next = nullptr;
      bool seen = false;
      for (const auto &c : sh_->children) {
        if (c.unlisted || c.packed != packed_id_ || c.parent != (sibling ? node->parent : child_)) continue;
        if (&c == node) {
          if (direction == NavigateDirection_PreviousSibling) break;
          seen = true;
          continue;
        }
        if (direction == NavigateDirection_NextSibling && !seen) continue;
        next = &c;
        if (direction != NavigateDirection_LastChild && direction != NavigateDirection_PreviousSibling) break;
      }
      if (next) *pRetVal = new NbUiaProvider(sh_, epoch, packed_id_, next->hwnd, next->instance);
      if (next || child_) return S_OK;
    }
    int32_t target = -2;  // -2 none, -1 root
    if (is_root()) {
      if (direction == NavigateDirection_FirstChild && !snap->roots.empty()) target = snap->roots.front();
      if (direction == NavigateDirection_LastChild && !snap->roots.empty()) target = snap->roots.back();
    } else {
      const int32_t self = snap->index.at(packed_id_);
      const std::vector<int32_t> &sibs =
          (n.parent >= 0) ? snap->nodes[static_cast<size_t>(n.parent)].children : snap->roots;
      size_t pos = 0U;
      while (pos < sibs.size() && sibs[pos] != self) pos++;
      switch (direction) {
        case NavigateDirection_Parent: target = n.parent; break;
        case NavigateDirection_NextSibling:
          if (pos + 1U < sibs.size()) target = sibs[pos + 1U];
          break;
        case NavigateDirection_PreviousSibling:
          if (pos > 0U && pos < sibs.size()) target = sibs[pos - 1U];
          break;
        case NavigateDirection_FirstChild:
          if (!n.children.empty()) target = n.children.front();
          break;
        case NavigateDirection_LastChild:
          if (!n.children.empty()) target = n.children.back();
          break;
        default: break;
      }
    }
    if (target == -2) return S_OK;
    const uint64_t pk = (target == -1) ? 0ULL : snap->nodes[static_cast<size_t>(target)].packed_id;
    *pRetVal = static_cast<IRawElementProviderFragment *>(new NbUiaProvider(sh_, epoch, pk));
    return S_OK;
  }
  STDMETHODIMP GetRuntimeId(SAFEARRAY **pRetVal) override {
    if (pRetVal == nullptr) return E_INVALIDARG;
    *pRetVal = nullptr;
    NbAxNode n;
    NbSnapPtr snap;
    const HRESULT hr = Resolve(&snap, &n);
    if (FAILED(hr)) return hr;
    if (is_root() || child_) return S_OK;
    const int ids[4] = {UiaAppendRuntimeId, static_cast<int>(window_gen_),
                        static_cast<int>(packed_id_ & 0xFFFFFFFFULL), static_cast<int>(packed_id_ >> 32)};
    SAFEARRAY *sa = SafeArrayCreateVector(VT_I4, 0, 4U);
    if (sa == nullptr) return E_OUTOFMEMORY;
    for (LONG i = 0; i < 4; i++) {
      int v = ids[i];
      (void)SafeArrayPutElement(sa, &i, &v);
    }
    *pRetVal = sa;
    return S_OK;
  }
  STDMETHODIMP get_BoundingRectangle(UiaRect *pRetVal) override {
    if (pRetVal == nullptr) return E_INVALIDARG;
    *pRetVal = UiaRect{0.0, 0.0, 0.0, 0.0};
    NbAxNode n;
    NbSnapPtr snap;
    const HRESULT hr = Resolve(&snap, &n);
    if (FAILED(hr) || is_root()) return hr;
    int32_t r[4];
    {
      NbWinSrwReadGuard g(&sh_->lock);
      if (child_) {
        auto c = sh_->child(child_, instance_);
        if (!c) return kElementNotAvailable;
        const RECT &b = c->rect;
        *pRetVal = UiaRect{double(sh_->accepted_origin_x + b.left), double(sh_->accepted_origin_y + b.top),
                           double(b.right - b.left), double(b.bottom - b.top)};
        return S_OK;
      }
      nb_scene_rect(sh_.get(), n, r);
    }
    *pRetVal = UiaRect{static_cast<double>(r[0]), static_cast<double>(r[1]),
                       static_cast<double>(r[2] - r[0]), static_cast<double>(r[3] - r[1])};
    return S_OK;
  }
  STDMETHODIMP GetEmbeddedFragmentRoots(SAFEARRAY **pRetVal) override {
    if (pRetVal != nullptr) *pRetVal = nullptr;
    return S_OK;
  }
  STDMETHODIMP SetFocus() override { return Enqueue(NB_AX_ACTION_FOCUS, nullptr); }
  STDMETHODIMP get_FragmentRoot(IRawElementProviderFragmentRoot **pRetVal) override {
    if (pRetVal == nullptr) return E_INVALIDARG;
    *pRetVal = nullptr;
    NbAxNode n;
    NbSnapPtr snap;
    const HRESULT hr = Resolve(&snap, &n);
    if (FAILED(hr)) return hr;
    *pRetVal = static_cast<IRawElementProviderFragmentRoot *>(new NbUiaProvider(sh_, epoch_, 0ULL));
    return S_OK;
  }

  // IRawElementProviderFragmentRoot
  STDMETHODIMP ElementProviderFromPoint(double x, double y, IRawElementProviderFragment **pRetVal) override {
    if (pRetVal == nullptr) return E_INVALIDARG;
    *pRetVal = nullptr;
    NbAxNode n;
    NbSnapPtr snap;
    uint32_t epoch = 0U;
    const HRESULT hr = Resolve(&snap, &n, 0, &epoch);
    if (FAILED(hr)) return hr;
    if (!snap) return S_OK;
    uint64_t hit = 0ULL;
    HWND host = nullptr;
    POINT pt{};
    {
      NbWinSrwReadGuard g(&sh_->lock);
      if (!sh_->children.empty()) host = sh_->hwnd;
      pt = {LONG(std::floor(x)) - sh_->accepted_origin_x, LONG(std::floor(y)) - sh_->accepted_origin_y};
    }
    // Never send to the window thread under the snapshot lock.
    DWORD_PTR recipient = 0;
    if (host) SendMessageTimeoutW(host, NB_AX_HIT, WPARAM(pt.x), LPARAM(pt.y),
                                  SMTO_ABORTIFHUNG | SMTO_BLOCK, 100, &recipient);
    {
      NbWinSrwReadGuard g(&sh_->lock);
      for (const auto &c : sh_->children) {
        if (c.hwnd == reinterpret_cast<HWND>(recipient) && snap->index.count(c.packed)) {
          *pRetVal = new NbUiaProvider(sh_, epoch, c.packed, c.hwnd, c.instance);
          return S_OK;
        }
      }
      // Later records paint above earlier ones: the last containing node wins.
      for (const NbAxNode &c : snap->nodes) {
        // Secondary actions borrow the owner's bounds but never cover its hit target.
        if (c.flags & NB_AX_NODE_NAMED) continue;
        int32_t r[4];
        nb_scene_rect(sh_.get(), c, r);
        if (x >= r[0] && x < r[2] && y >= r[1] && y < r[3]) hit = c.packed_id;
      }
    }
    if (hit != 0ULL) {
      *pRetVal = static_cast<IRawElementProviderFragment *>(new NbUiaProvider(sh_, epoch, hit));
    }
    return S_OK;
  }
  STDMETHODIMP GetFocus(IRawElementProviderFragment **pRetVal) override {
    if (pRetVal == nullptr) return E_INVALIDARG;
    *pRetVal = nullptr;
    NbAxNode n;
    NbSnapPtr snap;
    uint32_t epoch = 0U;
    const HRESULT hr = Resolve(&snap, &n, 0, &epoch);
    if (FAILED(hr)) return hr;
    if (snap && snap->effective_focus_idx >= 0) {
      const uint64_t pk = snap->nodes[static_cast<size_t>(snap->effective_focus_idx)].packed_id;
      NbWinSrwReadGuard g(&sh_->lock);
      for (const auto &c : sh_->children) {
        if (c.packed == pk && c.focused) {
          *pRetVal = new NbUiaProvider(sh_, epoch, pk, c.hwnd, c.instance);
          return S_OK;
        }
      }
      *pRetVal = static_cast<IRawElementProviderFragment *>(new NbUiaProvider(sh_, epoch, pk));
    }
    return S_OK;
  }

  // IInvokeProvider
  STDMETHODIMP Invoke() override { return Enqueue(NB_AX_ACTION_PRESS, nullptr, UIA_InvokePatternId); }

  // IValueProvider
  STDMETHODIMP SetValue(LPCWSTR val) override {
    const std::string utf8 = nb_wide_to_utf8(val);
    if (utf8.size() > kAxMaxSetValueUtf8) return E_INVALIDARG;
    return Enqueue(NB_AX_ACTION_SET_VALUE, &utf8, UIA_ValuePatternId);
  }
  STDMETHODIMP get_Value(BSTR *pRetVal) override {
    if (pRetVal == nullptr) return E_INVALIDARG;
    *pRetVal = nullptr;
    NbAxNode n;
    NbSnapPtr snap;
    const HRESULT hr = Resolve(&snap, &n, UIA_ValuePatternId);
    if (FAILED(hr)) return hr;
    if (n.value && !n.value->empty()) {
      *pRetVal = SysAllocStringLen(reinterpret_cast<const OLECHAR *>(n.value->data()),
                                   static_cast<UINT>(n.value->size()));
    } else {
      *pRetVal = SysAllocString(L"");
    }
    return S_OK;
  }
  HRESULT ValueIsReadOnly(BOOL *pRetVal) override {
    if (pRetVal == nullptr) return E_INVALIDARG;
    NbAxNode n;
    NbSnapPtr snap;
    const HRESULT hr = Resolve(&snap, &n, UIA_ValuePatternId);
    if (FAILED(hr)) return hr;
    *pRetVal = nb_is_settable(n) ? FALSE : TRUE;
    return S_OK;
  }

  HRESULT GridNumber(int *out, bool table, int (*read)(const NbAxNode &)) {
    if (!out) return E_INVALIDARG;
    NbAxNode n;
    NbSnapPtr snap;
    HRESULT hr = Resolve(&snap, &n, table ? UIA_GridPatternId : UIA_GridItemPatternId);
    if (FAILED(hr)) return hr;
    *out = read(n);
    return S_OK;
  }
  STDMETHODIMP get_RowCount(int *out) override { return GridNumber(out, true, [](const NbAxNode &n){return n.row_index;}); }
  STDMETHODIMP get_ColumnCount(int *out) override { return GridNumber(out, true, [](const NbAxNode &n){return n.row_count;}); }
  STDMETHODIMP get_Row(int *out) override { return GridNumber(out, false, [](const NbAxNode &n){return n.row_index-1;}); }
  STDMETHODIMP get_Column(int *out) override { return GridNumber(out, false, [](const NbAxNode &n){return n.row_count-1;}); }
  STDMETHODIMP get_RowSpan(int *out) override { return GridNumber(out, false, [](const NbAxNode &n){return n.state.rows;}); }
  STDMETHODIMP get_ColumnSpan(int *out) override { return GridNumber(out, false, [](const NbAxNode &n){return n.state.columns;}); }
  STDMETHODIMP get_ContainingGrid(IRawElementProviderSimple **out) override {
    if (!out) return E_INVALIDARG;
    *out = nullptr;
    NbAxNode n;
    NbSnapPtr snap;
    HRESULT hr = Resolve(&snap, &n, UIA_GridItemPatternId);
    if (FAILED(hr)) return hr;
    const auto &table = snap->nodes[snap->nodes[n.parent].parent];
    *out = new NbUiaProvider(sh_, epoch_, table.packed_id);
    return S_OK;
  }
  STDMETHODIMP GetItem(int row, int col, IRawElementProviderSimple **out) override {
    if (!out) return E_INVALIDARG;
    *out = nullptr;
    NbAxNode n;
    NbSnapPtr snap;
    HRESULT hr = Resolve(&snap, &n, UIA_GridPatternId);
    if (FAILED(hr)) return hr;
    if (row < 0 || row >= n.row_index || col < 0 || col >= n.row_count) return E_INVALIDARG;
    for (auto r : n.children) for (auto idx : snap->nodes[r].children) {
      const auto &c = snap->nodes[idx];
      if (c.state.rows && row >= c.row_index-1 && row-(c.row_index-1) < c.state.rows &&
          col >= c.row_count-1 && col-(c.row_count-1) < c.state.columns) {
        *out = new NbUiaProvider(sh_, epoch_, c.packed_id);
        return S_OK;
      }
    }
    return kElementNotAvailable;
  }
  STDMETHODIMP get_RowOrColumnMajor(RowOrColumnMajor *out) override {
    if (!out) return E_INVALIDARG;
    NbAxNode n;
    NbSnapPtr snap;
    HRESULT hr = Resolve(&snap, &n, UIA_TablePatternId);
    if (FAILED(hr)) return hr;
    *out = RowOrColumnMajor_RowMajor;
    return S_OK;
  }
  HRESULT Headers(SAFEARRAY **out, bool item, bool column) {
    if (!out) return E_INVALIDARG;
    *out = nullptr;
    NbAxNode n;
    NbSnapPtr snap;
    HRESULT hr = Resolve(&snap, &n, item ? UIA_TableItemPatternId : UIA_TablePatternId);
    if (FAILED(hr)) return hr;
    const auto &table = item ? snap->nodes[snap->nodes[n.parent].parent] : n;
    std::vector<uint64_t> ids;
    for (auto r : table.children) for (auto idx : snap->nodes[r].children) {
      const auto &h = snap->nodes[idx];
      if (h.role != (column ? NB_AX_ROLE_COLUMN_HEADER : NB_AX_ROLE_ROW_HEADER) || h.packed_id == packed_id_) continue;
      int delta = column ? n.row_count - h.row_count : n.row_index - h.row_index;
      if (!item || (delta < (column ? h.state.columns : h.state.rows) &&
                    -delta < (column ? n.state.columns : n.state.rows))) ids.push_back(h.packed_id);
    }
    return ProviderArray(ids,out);
  }
  STDMETHODIMP GetRowHeaders(SAFEARRAY **out) override { return Headers(out,false,false); }
  STDMETHODIMP GetColumnHeaders(SAFEARRAY **out) override { return Headers(out,false,true); }
  STDMETHODIMP GetRowHeaderItems(SAFEARRAY **out) override { return Headers(out,true,false); }
  STDMETHODIMP GetColumnHeaderItems(SAFEARRAY **out) override { return Headers(out,true,true); }

  // IRangeValueProvider (slider, progress bar), 0 to 100. Writable while the app takes a target.
  STDMETHODIMP SetValue(double val) override {
    if (!(val >= 0.0 && val <= 100.0)) return E_INVALIDARG;
    const std::string target = std::to_string(std::lround(val * 100.0));
    return Enqueue(NB_AX_ACTION_SET_RANGE, &target, UIA_RangeValuePatternId);
  }
  HRESULT RangeIsReadOnly(BOOL *pRetVal) override {
    if (pRetVal == nullptr) return E_INVALIDARG;
    NbAxNode n;
    NbSnapPtr snap;
    const HRESULT hr = Resolve(&snap, &n, UIA_RangeValuePatternId);
    if (FAILED(hr)) return hr;
    *pRetVal = nb_ax_allows_set_range(n.role, n.flags) ? FALSE : TRUE;
    return S_OK;
  }
  STDMETHODIMP get_Value(double *pRetVal) override {
    if (pRetVal == nullptr) return E_INVALIDARG;
    *pRetVal = 0.0;
    NbAxNode n;
    NbSnapPtr snap;
    const HRESULT hr = Resolve(&snap, &n, UIA_RangeValuePatternId);
    if (FAILED(hr)) return hr;
    *pRetVal = nb_range_value(n);
    return S_OK;
  }
  STDMETHODIMP get_Maximum(double *pRetVal) override {
    return RangeNumber(pRetVal, &NbAxState::max, [](const NbAxNode &) { return NB_AX_RANGE_MAX; });
  }
  STDMETHODIMP get_Minimum(double *pRetVal) override {
    return RangeNumber(pRetVal, &NbAxState::min, [](const NbAxNode &) { return 0; });
  }
  // The steps the app gave, 0 when it gave none.
  STDMETHODIMP get_LargeChange(double *pRetVal) override {
    return RangeNumber(pRetVal, &NbAxState::step, [](const NbAxNode &n) {
      return n.role == NB_AX_ROLE_SLIDER ? nb_ax_large_step(n.row_count) : 0;
    });
  }
  STDMETHODIMP get_SmallChange(double *pRetVal) override {
    return RangeNumber(pRetVal, &NbAxState::step, [](const NbAxNode &n) {
      return n.role == NB_AX_ROLE_SLIDER ? nb_ax_small_step(n.row_count) : 0;
    });
  }

  // IToggleProvider (check box, switch, toggle button)
  STDMETHODIMP Toggle() override {
    return Enqueue(NB_AX_ACTION_PRESS, nullptr, UIA_TogglePatternId);
  }
  STDMETHODIMP get_ToggleState(ToggleState *pRetVal) override {
    if (pRetVal == nullptr) return E_INVALIDARG;
    NbAxNode n;
    NbSnapPtr snap;
    const HRESULT hr = Resolve(&snap, &n, UIA_TogglePatternId);
    if (FAILED(hr)) return hr;
    *pRetVal = (n.flags & NB_AX_NODE_MIXED) ? ToggleState_Indeterminate : nb_is_checked(n) ? ToggleState_On : ToggleState_Off;
    return S_OK;
  }

  // ISelectionProvider (radio group, tab list, list box, tree): the selected items it contains.
  STDMETHODIMP GetSelection(SAFEARRAY **pRetVal) override {
    if (pRetVal == nullptr) return E_INVALIDARG;
    *pRetVal = nullptr;
    NbAxNode n;
    NbSnapPtr snap;
    const HRESULT hr = Resolve(&snap, &n);
    if (FAILED(hr)) return hr;
    if (nb_has_pattern(n, UIA_TextPatternId)) return TextRanges(false, pRetVal);
    if (!nb_has_pattern(n, UIA_SelectionPatternId)) return kNotSupported;
    const int32_t self = snap->index.at(packed_id_);
    std::vector<uint64_t> picked;
    for (size_t i = 0; i < snap->nodes.size(); i++) {
      const NbAxNode &c = snap->nodes[i];
      if (nb_is_selection_item_role(c.role) && nb_is_selected(c) &&
          nb_selection_container_of(*snap, static_cast<int32_t>(i)) == self) {
        picked.push_back(c.packed_id);
      }
    }
    return ProviderArray(picked, pRetVal);
  }
  STDMETHODIMP get_CanSelectMultiple(BOOL *pRetVal) override {
    if (pRetVal == nullptr) return E_INVALIDARG;
    *pRetVal = FALSE;
    NbAxNode n;
    NbSnapPtr snap;
    // NBAX does not carry the grid's selection mode.
    return Resolve(&snap, &n, UIA_SelectionPatternId);
  }
  STDMETHODIMP get_IsSelectionRequired(BOOL *pRetVal) override {
    if (pRetVal == nullptr) return E_INVALIDARG;
    *pRetVal = FALSE;
    NbAxNode n;
    NbSnapPtr snap;
    const HRESULT hr = Resolve(&snap, &n, UIA_SelectionPatternId);
    if (FAILED(hr)) return hr;
    *pRetVal = (n.role == NB_AX_ROLE_TAB_LIST) ? TRUE : FALSE;
    return S_OK;
  }

  // ISelectionItemProvider (radio button, tab, list option, tree item). Select is an idempotent Press;
  // nothing deselects an item.
  STDMETHODIMP Select() override {
    // The published selection can predate a queued Select on a sibling.
    return Enqueue(NB_AX_ACTION_PRESS, nullptr, UIA_SelectionItemPatternId);
  }
  STDMETHODIMP AddToSelection() override {
    NbAxNode n;
    NbSnapPtr snap;
    const HRESULT hr = Resolve(&snap, &n, UIA_SelectionItemPatternId);
    if (FAILED(hr)) return hr;
    return nb_is_selected(n) ? S_OK : kInvalidOperation;
  }
  STDMETHODIMP RemoveFromSelection() override {
    NbAxNode n;
    NbSnapPtr snap;
    const HRESULT hr = Resolve(&snap, &n, UIA_SelectionItemPatternId);
    if (FAILED(hr)) return hr;
    return !nb_is_selected(n) ? S_OK : kInvalidOperation;
  }
  STDMETHODIMP get_IsSelected(BOOL *pRetVal) override {
    if (pRetVal == nullptr) return E_INVALIDARG;
    NbAxNode n;
    NbSnapPtr snap;
    const HRESULT hr = Resolve(&snap, &n, UIA_SelectionItemPatternId);
    if (FAILED(hr)) return hr;
    *pRetVal = nb_is_selected(n) ? TRUE : FALSE;
    return S_OK;
  }
  STDMETHODIMP get_SelectionContainer(IRawElementProviderSimple **pRetVal) override {
    if (pRetVal == nullptr) return E_INVALIDARG;
    *pRetVal = nullptr;
    NbAxNode n;
    NbSnapPtr snap;
    const HRESULT hr = Resolve(&snap, &n, UIA_SelectionItemPatternId);
    if (FAILED(hr)) return hr;
    const int32_t group = nb_selection_container_of(*snap, snap->index.at(packed_id_));
    if (group >= 0) {
      *pRetVal = static_cast<IRawElementProviderSimple *>(
          new NbUiaProvider(sh_, epoch_, snap->nodes[static_cast<size_t>(group)].packed_id));
    }
    return S_OK;
  }

  // IExpandCollapseProvider (combo box, disclosure, tree item). Each call asks for its target state, so a repeated
  // Expand never closes the popup, even when the published state predates a queued action.
  STDMETHODIMP Expand() override {
    return Enqueue(NB_AX_ACTION_EXPAND, nullptr, UIA_ExpandCollapsePatternId);
  }
  STDMETHODIMP Collapse() override {
    return Enqueue(NB_AX_ACTION_COLLAPSE, nullptr, UIA_ExpandCollapsePatternId);
  }
  STDMETHODIMP get_ExpandCollapseState(ExpandCollapseState *pRetVal) override {
    if (pRetVal == nullptr) return E_INVALIDARG;
    NbAxNode n;
    NbSnapPtr snap;
    const HRESULT hr = Resolve(&snap, &n, UIA_ExpandCollapsePatternId);
    if (FAILED(hr)) return hr;
    *pRetVal = nb_expand_state(n);
    return S_OK;
  }

 private:
  STDMETHODIMP get_DocumentRange(ITextRangeProvider **out) override;
  STDMETHODIMP GetCaretRange(BOOL *active, ITextRangeProvider **out) override;
  STDMETHODIMP RangeFromPoint(UiaPoint point, ITextRangeProvider **out) override;
  STDMETHODIMP RangeFromChild(IRawElementProviderSimple *, ITextRangeProvider **out) override {
    if (out) *out = nullptr;
    return E_INVALIDARG;
  }
  STDMETHODIMP RangeFromAnnotation(IRawElementProviderSimple *child, ITextRangeProvider **out) override {
    return RangeFromChild(child, out);
  }
  STDMETHODIMP get_SupportedTextSelection(SupportedTextSelection *out) override {
    if (!out) return E_INVALIDARG;
    NbTextView v;
    if (!ReadText(v)) return kElementNotAvailable;
    *out = SupportedTextSelection_Single;
    return S_OK;
  }
  STDMETHODIMP GetVisibleRanges(SAFEARRAY **out) override { return TextRanges(true, out); }
  HRESULT TextRanges(bool visible, SAFEARRAY **out);
  bool ReadText(NbTextView &v) {
    {
      NbWinSrwReadGuard guard(&sh_->lock);
      if (child_ || !sh_->alive || epoch_ != sh_->epoch || window_gen_ != sh_->window_gen) return false;
      v.snap = sh_->committed;
      if (!v.snap) return false;
      auto it = v.snap->index.find(packed_id_);
      if (it == v.snap->index.end()) return false;
      v.node = &v.snap->nodes[it->second];
      nb_scene_map(sh_.get(), *v.node, v.x, v.y, v.scale);
    }
    nb_mark_queried(sh_);
    return nb_has_pattern(*v.node, UIA_TextPatternId);
  }
  ~NbUiaProvider() = default;

  // `basis_points` picks a number of the node, reported as a percentage.
  HRESULT RangeNumber(double *pRetVal, double NbAxState::*field, int32_t (*basis_points)(const NbAxNode &)) {
    if (pRetVal == nullptr) return E_INVALIDARG;
    *pRetVal = 0.0;
    NbAxNode n;
    NbSnapPtr snap;
    const HRESULT hr = Resolve(&snap, &n, UIA_RangeValuePatternId);
    if (FAILED(hr)) return hr;
    *pRetVal = n.role == NB_AX_ROLE_SPIN_BUTTON ? n.state.*field : static_cast<double>(basis_points(n)) / 100.0;
    return S_OK;
  }

  static void SetBstr(VARIANT *v, const wchar_t *s, UINT n) {
    v->vt = VT_BSTR;
    v->bstrVal = SysAllocStringLen(s, n);
  }
  static void SetBool(VARIANT *v, bool b) {
    v->vt = VT_BOOL;
    v->boolVal = b ? VARIANT_TRUE : VARIANT_FALSE;
  }

  HRESULT ProviderArray(const std::vector<uint64_t> &pks, SAFEARRAY **out) {
    SAFEARRAY *sa = SafeArrayCreateVector(VT_UNKNOWN, 0, static_cast<ULONG>(pks.size()));
    if (sa == nullptr) return E_OUTOFMEMORY;
    for (LONG i = 0; i < static_cast<LONG>(pks.size()); i++) {
      NbUiaProvider *p = new NbUiaProvider(sh_, epoch_, pks[static_cast<size_t>(i)]);
      (void)SafeArrayPutElement(sa, &i, static_cast<IUnknown *>(static_cast<IRawElementProviderSimple *>(p)));
      p->Release();  // SafeArrayPutElement holds its own reference.
    }
    *out = sa;
    return S_OK;
  }

  // The panels or popups whose relation names this Tab / ComboBox.
  HRESULT ControllerFor(const NbAxSnapshot &snap, VARIANT *out) {
    const int32_t self = snap.index.at(packed_id_);
    std::vector<uint64_t> targets;
    for (const NbAxNode &c : snap.nodes) {
      if (nb_has_relation_role(c.role) && c.row_index == self) targets.push_back(c.packed_id);
    }
    if (targets.empty()) return S_OK;
    SAFEARRAY *sa = nullptr;
    const HRESULT hr = ProviderArray(targets, &sa);
    if (FAILED(hr)) return hr;
    out->vt = VT_UNKNOWN | VT_ARRAY;
    out->parray = sa;
    return S_OK;
  }

  // Binds this wrapper to the COMMITTED snapshot; any mismatch => kElementNotAvailable. A node
  // wrapper that resolves has the current epoch in epoch_; the root takes it from `epoch`. Clients
  // may call one wrapper from several threads, so nothing is kept in the wrapper.
  HRESULT Resolve(NbSnapPtr *snap, NbAxNode *out, PATTERNID required = 0, uint32_t *epoch = nullptr) {
    bool stale = false;
    {
      NbWinSrwReadGuard g(&sh_->lock);
      // The per-window root survives AX invalidation; node wrappers die with their epoch.
      stale = !sh_->alive || sh_->window_gen != window_gen_ || (!is_root() && sh_->epoch != epoch_);
      if (child_ && !sh_->child(child_, instance_)) stale = true;
      if (epoch != nullptr) *epoch = sh_->epoch;
      if (!stale) {
        *snap = sh_->committed;
        if (!is_root()) {
          if (!*snap) {
            stale = true;
          } else {
            auto it = (*snap)->index.find(packed_id_);
            if (it == (*snap)->index.end()) {
              stale = true;
            } else {
              *out = (*snap)->nodes[static_cast<size_t>(it->second)];
            }
          }
        }
      }
    }
    if (stale) return kElementNotAvailable;
    // A client may keep a pattern after the node lost it.
    if (required != 0 && !nb_has_pattern(*out, required)) return kNotSupported;
    nb_mark_queried(sh_);
    return S_OK;
  }

  // The snapshot that allows the action is the one the action names, so the runtime can tell
  // whether the node still is what the client acted on.
  HRESULT Enqueue(uint32_t kind, const std::string *utf8, PATTERNID required = 0, uint32_t rev = 0) {
    if (is_root()) return kNotSupported;
    NbAxNode n;
    NbSnapPtr snap;
    HRESULT hr = Resolve(&snap, &n, required);
    if (rev && (FAILED(hr) || snap->rev != rev)) return kElementNotAvailable;
    if (SUCCEEDED(hr)) hr = nb_action_error(n, kind);
    if (FAILED(hr)) return hr;
    NbWinSrwReadGuard app_guard(&sh_->app_lock);
    NbWinAppContext *app = sh_->app;
    if (app == nullptr) return kElementNotAvailable;
    const bool queued = nb_win_ledger_push_ax_action(
        app, sh_->window_id, kind, snap->rev, packed_id_,
        (utf8 != nullptr) ? reinterpret_cast<const uint8_t *>(utf8->data()) : nullptr,
        (utf8 != nullptr) ? utf8->size() : 0U);
    return queued ? S_OK : kInvalidOperation;
  }

  std::atomic<long> refs_{1};
  std::shared_ptr<NbAxShared> sh_;
  uint32_t window_gen_;
  uint32_t epoch_;
  uint64_t packed_id_;
  HWND child_;
  uint64_t instance_;
};

// A range pins a content identity, never a shape handle. Scroll and selection
// commits reuse the value. A replacement supplies a different shared buffer.
class __declspec(uuid("7D544783-3186-444F-A223-526241F6E084")) NbUiaRange final : public ITextRangeProvider {
  std::atomic<ULONG> refs_{1};
  NbUiaProvider *owner_;
  std::shared_ptr<const std::vector<uint16_t>> value_;
  std::atomic<NbTextRange> span_;
  ~NbUiaRange() { owner_->Release(); }
  bool Read(NbTextView &v) const { return owner_->ReadText(v) && v.node->value == value_; }
  HRESULT Current() const { NbTextView v; return Read(v) ? S_OK : kElementNotAvailable; }
  HRESULT Other(ITextRangeProvider *range, NbTextRange &span) const {
    NbUiaRange *other = nullptr;
    if (!range || FAILED(range->QueryInterface(__uuidof(NbUiaRange), reinterpret_cast<void **>(&other)))) return E_INVALIDARG;
    const bool same = owner_->sh_ == other->owner_->sh_ && owner_->packed_id_ == other->owner_->packed_id_;
    const bool valid = value_ == other->value_;
    span = other->span_.load();
    other->Release();
    return !same ? E_INVALIDARG : valid ? Current() : kElementNotAvailable;
  }
  static int Unit(TextUnit u) {
    switch (u) {
      case TextUnit_Character: return NB_CHAR;
      case TextUnit_Format: case TextUnit_Word: return NB_WORD;
      case TextUnit_Line: return NB_LINE;
      case TextUnit_Paragraph: return NB_PARAGRAPH;
      case TextUnit_Page: case TextUnit_Document: return NB_DOCUMENT;
      default: return 0;
    }
  }
  using End = TextPatternRangeEndpoint;
  static bool Valid(End e) { return e == TextPatternRangeEndpoint_Start || e == TextPatternRangeEndpoint_End; }
  static int At(NbTextRange r, End e) { return e == TextPatternRangeEndpoint_Start ? r.start : r.end; }
  void Set(End e, int p) {
    auto r = span_.load();
    if (e == TextPatternRangeEndpoint_Start) span_.store({p, std::max(r.end,p)});
    else span_.store({std::min(r.start,p),p});
  }
  HRESULT Step(TextUnit u, int count, int *moved, bool whole, End e) {
    if (!moved || !Valid(e) || !Unit(u)) return E_INVALIDARG;
    *moved = 0;
    NbTextView v;
    if (!Read(v)) return kElementNotAvailable;
    NbText t = v.node->doc->text();
    auto r = span_.load();
    const bool expand = whole && r.start != r.end;
    int p = expand ? nb_text_unit(t, r.start, Unit(u)).start : At(r,e);
    while (*moved != count) {
      int q = nb_text_step(t,p,Unit(u),count);
      if (q == p || (expand && q == t.length)) break;
      p = q;
      *moved += count < 0 ? -1 : 1;
    }
    if (!whole) Set(e,p);
    else if (*moved) span_.store({p,expand ? nb_text_step(t,p,Unit(u),1) : p});
    return S_OK;
  }
  HRESULT Action(uint32_t kind, bool bottom) {
    NbTextView v;
    if (!Read(v)) return kElementNotAvailable;
    if (!(v.node->flags & NB_AX_NODE_FLAG_ENABLED)) return kNotEnabled;
    auto r = span_.load();
    if (bottom) r.start = r.end;
    char buf[32];
    std::snprintf(buf,sizeof(buf),"%07d%07d",r.start,r.end);
    std::string target(buf);
    return owner_->Enqueue(kind,&target,UIA_TextPatternId,v.snap->rev);
  }
 public:
  NbUiaRange(NbUiaProvider *owner, const NbTextView &v, NbTextRange r)
      : owner_(owner), value_(v.node->value), span_(r) { owner_->AddRef(); }
  STDMETHODIMP QueryInterface(REFIID iid, void **out) override {
    if (!out) return E_INVALIDARG;
    *out = nullptr;
    if (iid != IID_IUnknown && iid != __uuidof(ITextRangeProvider) && iid != __uuidof(NbUiaRange)) return E_NOINTERFACE;
    *out = static_cast<ITextRangeProvider *>(this);
    AddRef();
    return S_OK;
  }
  STDMETHODIMP_(ULONG) AddRef() override { return ++refs_; }
  STDMETHODIMP_(ULONG) Release() override {
    const ULONG n = --refs_;
    if (!n) delete this;
    return n;
  }
  STDMETHODIMP Clone(ITextRangeProvider **out) override {
    if (!out) return E_INVALIDARG;
    *out = nullptr;
    NbTextView v;
    if (!Read(v)) return kElementNotAvailable;
    *out = new NbUiaRange(owner_,v,span_.load());
    return S_OK;
  }
  STDMETHODIMP Compare(ITextRangeProvider *range, BOOL *out) override {
    if (!out) return E_INVALIDARG;
    NbTextRange other{};
    HRESULT hr = Other(range,other);
    auto r = span_.load();
    *out = SUCCEEDED(hr) && r.start == other.start && r.end == other.end;
    return hr;
  }
  STDMETHODIMP CompareEndpoints(End e, ITextRangeProvider *range, End target, int *out) override {
    if (!out || !Valid(e) || !Valid(target)) return E_INVALIDARG;
    NbTextRange other{};
    HRESULT hr = Other(range,other);
    if (SUCCEEDED(hr)) *out = At(span_.load(),e) - At(other,target);
    return hr;
  }
  STDMETHODIMP ExpandToEnclosingUnit(TextUnit u) override {
    if (!Unit(u)) return E_INVALIDARG;
    NbTextView v;
    if (!Read(v)) return kElementNotAvailable;
    span_.store(nb_text_unit(v.node->doc->text(),span_.load().start,Unit(u)));
    return S_OK;
  }
  STDMETHODIMP FindAttribute(TEXTATTRIBUTEID, VARIANT, BOOL, ITextRangeProvider **out) override {
    if (!out) return E_INVALIDARG;
    *out = nullptr;
    return Current();
  }
  STDMETHODIMP FindText(BSTR query, BOOL backward, BOOL ignoreCase, ITextRangeProvider **out) override {
    if (!out || !query) return E_INVALIDARG;
    *out = nullptr;
    NbTextView v;
    if (!Read(v)) return kElementNotAvailable;
    const UINT len = SysStringLen(query);
    auto r = span_.load();
    if (!len || len > static_cast<UINT>(r.end-r.start)) return S_OK;
    auto *s = reinterpret_cast<const wchar_t *>(value_->data());
    const auto &marks = v.node->doc->marks;
    const int last = r.end-static_cast<int>(len);
    for (int i=0; i<=last-r.start; ++i) {
      const int p = backward ? last-i : r.start+i;
      const int q = p+static_cast<int>(len);
      if ((marks[p]&marks[q]&NB_CHAR) && CompareStringOrdinal(s+p,q-p,query,q-p,ignoreCase)==CSTR_EQUAL) {
        *out = new NbUiaRange(owner_,v,{p,q});
        break;
      }
    }
    return S_OK;
  }
  STDMETHODIMP GetAttributeValue(TEXTATTRIBUTEID attr, VARIANT *out) override {
    if (!out) return E_INVALIDARG;
    VariantInit(out);
    NbTextView v;
    if (!Read(v)) return kElementNotAvailable;
    if (attr == UIA_IsReadOnlyAttributeId) {
      NbUiaProvider::SetBool(out,!nb_is_settable(*v.node));
      return S_OK;
    }
    out->vt = VT_UNKNOWN;
    return UiaGetReservedNotSupportedValue(&out->punkVal);
  }
  STDMETHODIMP GetBoundingRectangles(SAFEARRAY **out) override {
    if (!out) return E_INVALIDARG;
    *out = nullptr;
    NbTextView v;
    if (!Read(v)) return kElementNotAvailable;
    auto r = span_.load();
    std::vector<double> rects;
    if (r.start != r.end) for (const auto &b : v.node->doc->boxes) {
      if (b.start >= r.end || b.end <= r.start || b.start == b.end) continue;
      double x = v.x + b.x*v.scale, y = v.y + b.y*v.scale, right = x + b.w*v.scale;
      if (!rects.empty()) {
        auto *prev = rects.data()+rects.size()-4;
        if (y == prev[1] && x <= prev[0]+prev[2]+0.01 && right+0.01 >= prev[0]) {
          prev[2] = std::max(right,prev[0]+prev[2])-std::min(x,prev[0]);
          prev[0] = std::min(x,prev[0]);
          continue;
        }
      }
      rects.insert(rects.end(),{x,y,right-x,b.h*v.scale});
    }
    *out = SafeArrayCreateVector(VT_R8,0,static_cast<ULONG>(rects.size()));
    if (!*out) return E_OUTOFMEMORY;
    if (!rects.empty()) std::memcpy((*out)->pvData,rects.data(),rects.size()*sizeof(double));
    return S_OK;
  }
  STDMETHODIMP GetEnclosingElement(IRawElementProviderSimple **out) override {
    if (!out) return E_INVALIDARG;
    *out = nullptr;
    if (FAILED(Current())) return kElementNotAvailable;
    owner_->AddRef(); *out = owner_;
    return S_OK;
  }
  STDMETHODIMP GetText(int limit, BSTR *out) override {
    if (!out || limit < -1) return E_INVALIDARG;
    *out = nullptr;
    NbTextView v;
    if (!Read(v)) return kElementNotAvailable;
    auto r = span_.load();
    if (limit >= 0 && limit < r.end-r.start) {
      r.end = r.start+limit;
      while (r.end > r.start && !(v.node->doc->marks[r.end]&NB_CHAR)) --r.end;
    }
    *out = SysAllocStringLen(r.end==r.start ? L"" : reinterpret_cast<const wchar_t *>(value_->data()+r.start),
                             static_cast<UINT>(r.end-r.start));
    return *out ? S_OK : E_OUTOFMEMORY;
  }
  STDMETHODIMP Move(TextUnit u,int count,int *moved) override {
    return Step(u,count,moved,true,TextPatternRangeEndpoint_Start);
  }
  STDMETHODIMP MoveEndpointByUnit(End e,TextUnit u,int count,int *moved) override {
    return Step(u,count,moved,false,e);
  }
  STDMETHODIMP MoveEndpointByRange(End e,ITextRangeProvider *range,End target) override {
    if (!Valid(e) || !Valid(target)) return E_INVALIDARG;
    NbTextRange other{};
    HRESULT hr = Other(range,other);
    if (SUCCEEDED(hr)) Set(e,At(other,target));
    return hr;
  }
  STDMETHODIMP Select() override { return Action(9,false); }
  STDMETHODIMP AddToSelection() override { return FAILED(Current()) ? kElementNotAvailable : kInvalidOperation; }
  STDMETHODIMP RemoveFromSelection() override { return AddToSelection(); }
  STDMETHODIMP ScrollIntoView(BOOL top) override { return Action(10,!top); }
  STDMETHODIMP GetChildren(SAFEARRAY **out) override {
    if (!out) return E_INVALIDARG;
    *out = nullptr;
    if (FAILED(Current())) return kElementNotAvailable;
    *out = SafeArrayCreateVector(VT_UNKNOWN,0,0);
    return *out ? S_OK : E_OUTOFMEMORY;
  }
};

STDMETHODIMP NbUiaProvider::get_DocumentRange(ITextRangeProvider **out) {
  if (!out) return E_INVALIDARG;
  *out = nullptr;
  NbTextView v;
  if (!ReadText(v)) return kElementNotAvailable;
  *out = new NbUiaRange(this,v,{0,v.node->doc->text().length});
  return S_OK;
}

STDMETHODIMP NbUiaProvider::GetCaretRange(BOOL *active,ITextRangeProvider **out) {
  if (!out || !active) return E_INVALIDARG;
  *out = nullptr;
  NbTextView v;
  if (!ReadText(v)) return kElementNotAvailable;
  *active = (v.node->flags & NB_AX_NODE_FLAG_FOCUSED) != 0;
  int pos = v.node->doc->focus;
  *out = new NbUiaRange(this,v,{pos,pos});
  return S_OK;
}

STDMETHODIMP NbUiaProvider::RangeFromPoint(UiaPoint point,ITextRangeProvider **out) {
  if (!out || !std::isfinite(point.x) || !std::isfinite(point.y)) return E_INVALIDARG;
  *out = nullptr;
  NbTextView v;
  if (!ReadText(v)) return kElementNotAvailable;
  int pos = v.node->doc->focus;
  double best = HUGE_VAL;
  for (const auto &b : v.node->doc->boxes) {
    double x = (point.x-v.x)/v.scale, y = (point.y-v.y)/v.scale;
    double dist = std::hypot(x-b.caret,y-std::clamp(y,double(b.y),double(b.y)+b.h));
    if (dist < best) { best = dist; pos = b.start; }
  }
  *out = new NbUiaRange(this,v,{pos,pos});
  return S_OK;
}

HRESULT NbUiaProvider::TextRanges(bool visible, SAFEARRAY **out) {
  if (!out) return E_INVALIDARG;
  *out = nullptr;
  NbTextView v;
  if (!ReadText(v)) return kElementNotAvailable;
  std::vector<NbTextRange> spans;
  if (!visible) spans.push_back({v.node->sel_start,v.node->sel_start+v.node->sel_len});
  else for (const auto &b : v.node->doc->boxes) {
    if (spans.empty() || b.start > spans.back().end) spans.push_back({b.start,b.end});
    else spans.back().end = std::max(spans.back().end,b.end);
  }
  auto *sa = SafeArrayCreateVector(VT_UNKNOWN,0,static_cast<ULONG>(spans.size()));
  if (!sa) return E_OUTOFMEMORY;
  for (LONG i=0; i<static_cast<LONG>(spans.size()); ++i) {
    auto *range = new NbUiaRange(this,v,spans[i]);
    HRESULT hr = SafeArrayPutElement(sa,&i,static_cast<ITextRangeProvider *>(range));
    range->Release();
    if (FAILED(hr)) { SafeArrayDestroy(sa); return hr; }
  }
  *out = sa;
  return S_OK;
}

NbWinUiaState *nb_uia_of(int64_t window_handle) {
  NbWinWindowContext *win = reinterpret_cast<NbWinWindowContext *>(static_cast<uintptr_t>(window_handle));
  return (win != nullptr && win->alive) ? win->uia : nullptr;
}

// A property that is a number (VT_I4) or a yes or no (VT_BOOL) and changed.
struct NbStateChange {
  uint64_t packed_id;
  PROPERTYID property;
  VARTYPE type;
  LONG before;
  LONG after;
};

// A slider or progress bar that moved.
struct NbRangeChange {
  uint64_t packed_id;
  double before;
  double after;
};

// A ComboBox, slider or progress bar whose value text changed under the same packed ID.
struct NbValueChange {
  uint64_t packed_id;
  std::shared_ptr<const std::vector<uint16_t>> before;
  std::shared_ptr<const std::vector<uint16_t>> after;
};

// A node whose HelpText or DescribedBy targets changed while it kept its packed ID and role, e.g.
// a still-invalid field whose ErrorMessage was reworded or unlinked.
struct NbHelpChange {
  uint64_t packed_id;
  bool help_changed;
  std::vector<uint16_t> help_before;
  std::vector<uint16_t> help_after;
  bool described_changed;
  std::vector<uint64_t> described_after;
};

struct NbNotify {
  bool focus = false;
  bool structure = false;
  std::vector<NbStateChange> states;
  std::vector<std::pair<uint64_t, EVENTID>> text;
  std::vector<NbRangeChange> ranges;
  std::vector<NbValueChange> values;
  std::vector<NbHelpChange> helps;
  std::vector<uint64_t> statuses;
};

void nb_take_status_locked(NbAxShared *sh, NbNotify *out) {
  if (!sh->committed) return;
  for (const auto &s : sh->committed->nodes) {
    if (s.role != NB_AX_ROLE_STATUS || s.label.empty() || s.row_count <= 0) continue;
    const uint32_t serial = static_cast<uint32_t>(s.row_count);
    const uint32_t delta = (serial - sh->last_announcement) & 0x7fffffffU;
    if (sh->last_announcement && (!delta || delta >= 0x40000000U)) continue;
    sh->last_announcement = serial;
    out->statuses.push_back(s.packed_id);
  }
}

bool nb_same_value(const std::shared_ptr<const std::vector<uint16_t>> &a,
                   const std::shared_ptr<const std::vector<uint16_t>> &b) {
  const size_t na = a ? a->size() : 0U;
  const size_t nb = b ? b->size() : 0U;
  return na == nb && (na == 0U || a == b || *a == *b);
}

// The patterns that hold one state, and the property it is read from.
struct NbPatternState {
  PATTERNID pattern;
  PROPERTYID property;
  VARTYPE type;
  LONG (*read)(const NbAxNode &);
};
const NbPatternState kPatternStates[] = {
    {UIA_TogglePatternId, UIA_ToggleToggleStatePropertyId, VT_I4,
     [](const NbAxNode &n) -> LONG { return (n.flags & NB_AX_NODE_MIXED) ? ToggleState_Indeterminate : nb_is_checked(n) ? ToggleState_On : ToggleState_Off; }},
    {UIA_SelectionItemPatternId, UIA_SelectionItemIsSelectedPropertyId, VT_BOOL,
     [](const NbAxNode &n) -> LONG { return nb_is_selected(n) ? 1 : 0; }},
    {UIA_ExpandCollapsePatternId, UIA_ExpandCollapseExpandCollapseStatePropertyId, VT_I4,
     [](const NbAxNode &n) -> LONG { return nb_expand_state(n); }},
};

// The patterns a node can gain or lose while it keeps its role.
const std::pair<PATTERNID, PROPERTYID> kPatternAvailability[] = {
    {UIA_InvokePatternId, UIA_IsInvokePatternAvailablePropertyId},
    {UIA_ValuePatternId, UIA_IsValuePatternAvailablePropertyId},
    {UIA_TextPatternId, UIA_IsTextPatternAvailablePropertyId},
    {UIA_TextPattern2Id, UIA_IsTextPattern2AvailablePropertyId},
    {UIA_RangeValuePatternId, UIA_IsRangeValuePatternAvailablePropertyId},
};

// What changed on the nodes present in both snapshots with the same role: the state of a pattern,
// a slider's or progress bar's position, the value text of a ComboBox or range, validity, HelpText
// and DescribedBy targets, and from v6 on the patterns themselves and the level. A pattern that
// came or went is one event; its state is not reported as a change on top.
void nb_diff_states(const NbAxSnapshot *prev, const NbAxSnapshot &next, NbNotify *out) {
  if (prev == nullptr) return;
  for (const NbAxNode &b : next.nodes) {
    auto it = prev->index.find(b.packed_id);
    if (it == prev->index.end()) continue;
    const NbAxNode &a = prev->nodes[static_cast<size_t>(it->second)];
    if (a.role != b.role) continue;
    const auto changed = [out, &b](PROPERTYID property, VARTYPE type, LONG before, LONG after) {
      if (before != after) out->states.push_back(NbStateChange{b.packed_id, property, type, before, after});
    };
    if (nb_ax_role_allows_invalid(b.role)) {
      changed(UIA_IsDataValidForFormPropertyId, VT_BOOL, nb_is_invalid(a) ? 0 : 1, nb_is_invalid(b) ? 0 : 1);
    }
    {
      for (const auto &[pattern, property] : kPatternAvailability) {
        changed(property, VT_BOOL, nb_has_pattern(a, pattern) ? 1 : 0, nb_has_pattern(b, pattern) ? 1 : 0);
      }
      const PROPERTYID level = nb_level_property(b.role);
      if (level != 0) changed(level, VT_I4, nb_level(a), nb_level(b));
    }
    {
      std::vector<uint16_t> help_before = nb_help_text(*prev, a);
      std::vector<uint16_t> help_after = nb_help_text(next, b);
      std::vector<uint64_t> described_after = nb_described_by(next, b);
      const bool help_changed = help_before != help_after;
      const bool described_changed = nb_described_by(*prev, a) != described_after;
      if (help_changed || described_changed) {
        out->helps.push_back(NbHelpChange{b.packed_id, help_changed, std::move(help_before),
                                          std::move(help_after), described_changed,
                                          std::move(described_after)});
      }
    }
    const auto kept = [&a, &b](PATTERNID pattern) { return nb_has_pattern(a, pattern) && nb_has_pattern(b, pattern); };
    if (kept(UIA_TextPatternId)) {
      if (a.value != b.value) out->text.emplace_back(b.packed_id, UIA_Text_TextChangedEventId);
      if (a.sel_start != b.sel_start || a.sel_len != b.sel_len || a.doc->focus != b.doc->focus ||
          a.doc->upstream != b.doc->upstream) out->text.emplace_back(b.packed_id, UIA_Text_TextSelectionChangedEventId);
    }
    if ((b.doc || b.role == NB_AX_ROLE_COMBO_BOX || nb_is_range_role(b.role)) && kept(UIA_ValuePatternId) &&
        !nb_same_value(a.value, b.value)) {
      out->values.push_back(NbValueChange{b.packed_id, a.value, b.value});
    }
    if (kept(UIA_RangeValuePatternId) && nb_range_value(a) != nb_range_value(b)) {
      out->ranges.push_back(NbRangeChange{b.packed_id, nb_range_value(a), nb_range_value(b)});
    }
    for (const NbPatternState &state : kPatternStates) {
      if (kept(state.pattern)) changed(state.property, state.type, state.read(a), state.read(b));
    }
  }
}

// Candidate -> committed. Caller holds sh->lock exclusively; notifications are raised later.
void nb_commit_locked(NbAxShared *sh, NbNotify *out) {
  if (!sh->candidate) return;
  const NbSnapPtr prev = sh->committed;
  const NbSnapPtr next = sh->candidate;
  sh->candidate.reset();
  sh->committed = next;
  if (sh->doc_rev == next->rev) sh->docs.clear();
  if (sh->staged_rev != 0U && !nb_rev_is_newer(sh->staged_rev, next->rev)) {
    sh->staged_rev = 0U;
    sh->staged.clear();
    sh->staged_bytes = 0ULL;
  }
  const uint64_t prev_focus = (prev && prev->effective_focus_idx >= 0)
                                  ? prev->nodes[static_cast<size_t>(prev->effective_focus_idx)].packed_id
                                  : 0ULL;
  const uint64_t next_focus = (next->effective_focus_idx >= 0)
                                  ? next->nodes[static_cast<size_t>(next->effective_focus_idx)].packed_id
                                  : 0ULL;
  bool structure = !prev || prev->nodes.size() != next->nodes.size();
  if (!structure) {
    for (size_t i = 0; i < next->nodes.size(); i++) {
      const NbAxNode &a = prev->nodes[i];
      const NbAxNode &b = next->nodes[i];
      if (a.packed_id != b.packed_id || a.parent != b.parent || a.role != b.role) {
        structure = true;
        break;
      }
    }
  }
  bool focus = (prev_focus != next_focus);
  if (!focus && next_focus != 0ULL) {
    // The rows of a list are slots, so the active option goes by its entry too.
    const NbAxNode &a = prev->nodes[static_cast<size_t>(prev->effective_focus_idx)];
    const NbAxNode &b = next->nodes[static_cast<size_t>(next->effective_focus_idx)];
    focus = b.role == NB_AX_ROLE_LIST_OPTION && (a.state.position != b.state.position || a.label != b.label);
  }
  if (sh->in_live_sizing) {
    sh->pending_focus = sh->pending_focus || focus;
    sh->pending_structure = sh->pending_structure || structure;
    if (!sh->pending_state_armed) {
      sh->pending_state_armed = true;
      sh->pending_state_base = prev;
    }
    return;
  }
  out->focus = focus;
  out->structure = structure;
  nb_diff_states(prev.get(), *next, out);
  nb_take_status_locked(sh, out);
}

BSTR nb_value_bstr(const std::shared_ptr<const std::vector<uint16_t>> &v) {
  if (!v || v->empty()) return SysAllocString(L"");
  return SysAllocStringLen(reinterpret_cast<const OLECHAR *>(v->data()), static_cast<UINT>(v->size()));
}

void nb_raise(const std::shared_ptr<NbAxShared> &sh, NbUiaProvider *root, const NbNotify &n) {
  if (!n.focus && !n.structure && n.states.empty() && n.ranges.empty() && n.values.empty() &&
      n.helps.empty() && n.statuses.empty() && n.text.empty()) {
    return;
  }
  HWND hwnd = nullptr;
  uint64_t focus_pk = 0ULL;
  uint32_t epoch = 0U;
  {
    NbWinSrwWriteGuard g(&sh->lock);
    if (sh->test_status_log) sh->test_status_log->insert(sh->test_status_log->end(), n.statuses.begin(), n.statuses.end());
    sh->notifications_raised += (n.focus ? 1 : 0) + (n.structure ? 1 : 0) + static_cast<int32_t>(n.statuses.size()) +
                                static_cast<int32_t>(n.states.size() + n.ranges.size() + n.values.size() + n.text.size());
    for (const NbHelpChange &c : n.helps) {
      sh->notifications_raised += (c.help_changed ? 1 : 0) + (c.described_changed ? 1 : 0);
    }
    hwnd = sh->hwnd;
    epoch = sh->epoch;
    if (sh->committed && sh->committed->effective_focus_idx >= 0) {
      focus_pk = sh->committed->nodes[static_cast<size_t>(sh->committed->effective_focus_idx)].packed_id;
    }
  }
  if (hwnd == nullptr || root == nullptr || !UiaClientsAreListening()) return;
  for (const auto &[pk, event] : n.text) {
    auto *provider = new NbUiaProvider(sh, epoch, pk);
    (void)UiaRaiseAutomationEvent(provider, event);
    provider->Release();
  }
  if (n.structure) {
    (void)UiaRaiseStructureChangedEvent(
        static_cast<IRawElementProviderSimple *>(root), StructureChangeType_ChildrenInvalidated, nullptr, 0);
  }
  for (const NbStateChange &c : n.states) {
    NbUiaProvider *p = new NbUiaProvider(sh, epoch, c.packed_id);
    IRawElementProviderSimple *simple = static_cast<IRawElementProviderSimple *>(p);
    VARIANT before;
    VARIANT after;
    VariantInit(&before);
    VariantInit(&after);
    before.vt = after.vt = c.type;
    if (c.type == VT_BOOL) {
      before.boolVal = c.before != 0 ? VARIANT_TRUE : VARIANT_FALSE;
      after.boolVal = c.after != 0 ? VARIANT_TRUE : VARIANT_FALSE;
    } else {
      before.lVal = c.before;
      after.lVal = c.after;
    }
    (void)UiaRaiseAutomationPropertyChangedEvent(simple, c.property, before, after);
    if (c.property == UIA_SelectionItemIsSelectedPropertyId && c.after != 0) {
      (void)UiaRaiseAutomationEvent(simple, UIA_SelectionItem_ElementSelectedEventId);
    }
    p->Release();
  }
  for (const NbRangeChange &c : n.ranges) {
    NbUiaProvider *p = new NbUiaProvider(sh, epoch, c.packed_id);
    VARIANT before;
    VARIANT after;
    VariantInit(&before);
    VariantInit(&after);
    before.vt = after.vt = VT_R8;
    before.dblVal = c.before;
    after.dblVal = c.after;
    (void)UiaRaiseAutomationPropertyChangedEvent(
        static_cast<IRawElementProviderSimple *>(p), UIA_RangeValueValuePropertyId, before, after);
    p->Release();
  }
  for (const NbValueChange &c : n.values) {
    NbUiaProvider *p = new NbUiaProvider(sh, epoch, c.packed_id);
    VARIANT before;
    VARIANT after;
    VariantInit(&before);
    VariantInit(&after);
    before.vt = after.vt = VT_BSTR;
    before.bstrVal = nb_value_bstr(c.before);
    after.bstrVal = nb_value_bstr(c.after);
    (void)UiaRaiseAutomationPropertyChangedEvent(
        static_cast<IRawElementProviderSimple *>(p), UIA_ValueValuePropertyId, before, after);
    (void)VariantClear(&before);
    (void)VariantClear(&after);
    p->Release();
  }
  for (const NbHelpChange &c : n.helps) {
    NbUiaProvider *p = new NbUiaProvider(sh, epoch, c.packed_id);
    IRawElementProviderSimple *simple = static_cast<IRawElementProviderSimple *>(p);
    if (c.help_changed) {
      VARIANT before;
      VARIANT after;
      VariantInit(&before);
      VariantInit(&after);
      before.vt = after.vt = VT_BSTR;
      before.bstrVal = SysAllocStringLen(
          reinterpret_cast<const OLECHAR *>(c.help_before.data()), static_cast<UINT>(c.help_before.size()));
      after.bstrVal = SysAllocStringLen(
          reinterpret_cast<const OLECHAR *>(c.help_after.data()), static_cast<UINT>(c.help_after.size()));
      (void)UiaRaiseAutomationPropertyChangedEvent(simple, UIA_HelpTextPropertyId, before, after);
      (void)VariantClear(&before);
      (void)VariantClear(&after);
    }
    if (c.described_changed) {
      // The old targets may be gone; clients re-read the property from the new array.
      VARIANT before;
      VARIANT after;
      VariantInit(&before);
      VariantInit(&after);
      SAFEARRAY *sa = SafeArrayCreateVector(VT_UNKNOWN, 0, static_cast<ULONG>(c.described_after.size()));
      if (sa != nullptr) {
        for (LONG i = 0; i < static_cast<LONG>(c.described_after.size()); i++) {
          NbUiaProvider *t = new NbUiaProvider(sh, epoch, c.described_after[static_cast<size_t>(i)]);
          (void)SafeArrayPutElement(sa, &i, static_cast<IUnknown *>(static_cast<IRawElementProviderSimple *>(t)));
          t->Release();
        }
        after.vt = VT_UNKNOWN | VT_ARRAY;
        after.parray = sa;
      }
      (void)UiaRaiseAutomationPropertyChangedEvent(simple, UIA_DescribedByPropertyId, before, after);
      (void)VariantClear(&after);
    }
    p->Release();
  }
  for (auto status : n.statuses) {
    NbUiaProvider *p = new NbUiaProvider(sh, epoch, status);
    (void)UiaRaiseAutomationEvent(static_cast<IRawElementProviderSimple *>(p), UIA_LiveRegionChangedEventId);
    p->Release();
  }
  if (n.focus && focus_pk != 0ULL) {
    NbUiaProvider *p = new NbUiaProvider(sh, epoch, focus_pk);
    (void)UiaRaiseAutomationEvent(static_cast<IRawElementProviderSimple *>(p), UIA_AutomationFocusChangedEventId);
    p->Release();
  }
}

// The first active option whose ListBox popup belongs to the focused, expanded ComboBox or text field,
// or the first active item of the focused Tree.
int32_t nb_effective_focus(const NbAxSnapshot &snap) {
  const int32_t focused = snap.focused_idx;
  if (focused < 0) return focused;
  const NbAxNode &trigger = snap.nodes[static_cast<size_t>(focused)];
  const bool grid = trigger.role == NB_AX_ROLE_GRID;
  const bool tree = grid || trigger.role == NB_AX_ROLE_TREE;
  if (!tree && !nb_ax_role_is_text(trigger.role) &&
      (trigger.role != NB_AX_ROLE_COMBO_BOX || !nb_is_expanded(trigger))) return focused;
  const uint32_t item_role = grid ? NB_AX_ROLE_TABLE_ROW : tree ? NB_AX_ROLE_TREE_ITEM : NB_AX_ROLE_LIST_OPTION;
  for (size_t i = 0; i < snap.nodes.size(); i++) {
    const NbAxNode &item = snap.nodes[i];
    if (item.role != item_role || (item.flags & NB_AX_NODE_FLAG_ACTIVE) == 0U) continue;
    const int32_t list = nb_selection_container_of(snap, static_cast<int32_t>(i));
    if (list < 0) continue;
    if ((tree ? list : snap.nodes[static_cast<size_t>(list)].row_index) == focused) return static_cast<int32_t>(i);
  }
  return focused;
}

// Full NBAX v7 validation before any live state mutation. Returns nullptr on reject.
NbSnapPtr nb_validate(NbAxShared *sh, const uint8_t *bytes, int32_t byte_len) {
  if (bytes == nullptr || byte_len < static_cast<int32_t>(NB_AX_HEADER_BYTES) ||
      byte_len > static_cast<int32_t>(NB_AX_MAX_TOTAL_BYTES)) {
    return nullptr;
  }
  NbAxHeader hdr;
  std::memcpy(&hdr, bytes, sizeof(hdr));
  if (hdr.magic != NB_AX_MAGIC || !nb_ax_valid_version(hdr.version) || hdr.hdr_bytes != NB_AX_HEADER_BYTES ||
      hdr.node_count > NB_AX_MAX_NODES) {
    return nullptr;
  }
  const uint64_t pool_off =
      static_cast<uint64_t>(NB_AX_HEADER_BYTES) + static_cast<uint64_t>(hdr.node_count) * NB_AX_RECORD_BYTES;
  if (!nb_ax_extensions(bytes, static_cast<uint32_t>(byte_len), hdr)) return nullptr;
  const uint8_t *ext = bytes + pool_off;
  if (static_cast<uint64_t>(hdr.total_bytes) != static_cast<uint64_t>(static_cast<uint32_t>(byte_len)) ||
      hdr.total_bytes < hdr.str_pool_off) {
    return nullptr;
  }
  const uint32_t pool_bytes = hdr.total_bytes - hdr.str_pool_off;
  if (pool_bytes > NB_AX_STR_POOL_MAX_BYTES || (pool_bytes & 1U) != 0U) return nullptr;
  if (hdr.focused_idx < -1 || hdr.focused_idx >= static_cast<int32_t>(hdr.node_count)) return nullptr;
  const uint32_t rev = hdr.rev_flags & NB_AX_REV_MASK;
  if (!nb_rev_is_newer(rev, nb_latest_rev_locked(sh))) return nullptr;
  const NbAxSnapshot *baseline = sh->candidate ? sh->candidate.get() : sh->committed.get();
  const uint8_t *rec_base = bytes + NB_AX_HEADER_BYTES;
  const uint8_t *pool = bytes + hdr.str_pool_off;
  auto snap = std::make_shared<NbAxSnapshot>();
  snap->rev = rev;
  snap->focused_idx = hdr.focused_idx;
  snap->nodes.resize(hdr.node_count);
  snap->index.reserve(hdr.node_count);
  int32_t focused_count = 0;
  int32_t focused_at = -1;
  for (uint32_t i = 0U; i < hdr.node_count; i++) {
    NbAxNodeRecord rec;
    std::memcpy(&rec, rec_base + static_cast<size_t>(i) * sizeof(NbAxNodeRecord), sizeof(rec));
    if (rec.packed_id == 0ULL) return nullptr;
    if (!snap->index.emplace(rec.packed_id, static_cast<int32_t>(i)).second) return nullptr;
    if (rec.parent_idx < -1 || rec.parent_idx >= static_cast<int32_t>(i)) return nullptr;
    if (!nb_ax_valid_role_flags(hdr.version, rec.role, rec.flags)) return nullptr;
    const bool has_target = rec.row_index >= 0 && rec.row_index < static_cast<int32_t>(i);
    const NbAxNode *target = has_target ? &snap->nodes[static_cast<size_t>(rec.row_index)] : nullptr;
    if (!nb_ax_valid_relation(rec.role, rec.row_index, i, target ? target->role : 0U,
                              target ? target->flags : 0U) ||
        !nb_ax_valid_steps(rec.role, rec.row_count)) {
      return nullptr;
    }
    // One Tooltip per owner: like every host decoder, keep
    // the first and leave later duplicates as plain, unrelated nodes.
    if (rec.role == NB_AX_ROLE_TOOLTIP && rec.row_index >= 0) {
      NbAxNode &owner = snap->nodes[static_cast<size_t>(rec.row_index)];
      if (owner.tooltip < 0) owner.tooltip = static_cast<int32_t>(i);
    }
    // The relation check above guarantees an earlier invalid control. Duplicates are accepted;
    // only the first in packet order describes its control, as on macOS.
    if (rec.role == NB_AX_ROLE_ERROR_MESSAGE && rec.row_index >= 0) {
      NbAxNode &owner = snap->nodes[static_cast<size_t>(rec.row_index)];
      if (owner.error_message < 0) owner.error_message = static_cast<int32_t>(i);
    }
    if (!std::isfinite(rec.x) || !std::isfinite(rec.y) || !std::isfinite(rec.w) || !std::isfinite(rec.h) ||
        rec.w < 0.0f || rec.h < 0.0f) {
      return nullptr;
    }
    if ((rec.flags & NB_AX_NODE_FLAG_FOCUSED) != 0U) {
      focused_count += 1;
      focused_at = static_cast<int32_t>(i);
    }
    if (rec.label_cu > NB_AX_MAX_LABEL_CU || (rec.label_off & 1U) != 0U ||
        static_cast<uint64_t>(rec.label_off) + static_cast<uint64_t>(rec.label_cu) * 2ULL > pool_bytes) {
      return nullptr;
    }
    NbAxNode &n = snap->nodes[i];
    const uint32_t vmode = (rec.flags >> 4) & 3U;
    if (vmode == NB_AX_VALUE_MODE_EMPTY) {
      if (rec.value_off != 0U || rec.value_cu != 0U || rec.value_total_cu != 0U) return nullptr;
    } else if (vmode == NB_AX_VALUE_MODE_INLINE) {
      if ((rec.value_off & 1U) != 0U || rec.value_cu != rec.value_total_cu ||
          static_cast<uint64_t>(rec.value_cu) * 2ULL > NB_AX_MAX_INLINE_VALUE_BYTES ||
          static_cast<uint64_t>(rec.value_off) + static_cast<uint64_t>(rec.value_cu) * 2ULL > pool_bytes) {
        return nullptr;
      }
      n.value = std::make_shared<const std::vector<uint16_t>>(nb_decode_utf16(pool + rec.value_off, rec.value_cu));
    } else if (vmode == NB_AX_VALUE_MODE_UNCHANGED) {
      if (rec.value_off != 0U || rec.value_cu != 0U || rec.value_total_cu == 0U) return nullptr;
      if (baseline == nullptr) return nullptr;
      auto it = baseline->index.find(rec.packed_id);
      if (it == baseline->index.end()) return nullptr;
      const NbAxNode &old = baseline->nodes[static_cast<size_t>(it->second)];
      if (!old.value || old.value->size() != rec.value_total_cu) return nullptr;
      n.value = old.value;
    } else {
      if (rec.value_off != 0U || rec.value_cu != 0U || rec.value_total_cu == 0U) return nullptr;
      if (sh->staged_rev != rev) return nullptr;
      auto it = sh->staged.find(rec.packed_id);
      if (it == sh->staged.end() || it->second.total_cu != rec.value_total_cu ||
          it->second.received_cu != it->second.total_cu) {
        return nullptr;
      }
      n.value = std::make_shared<const std::vector<uint16_t>>(nb_decode_utf16(
          reinterpret_cast<const uint8_t *>(it->second.data.data()), it->second.total_cu));
    }
    if (rec.sel_start < 0 || rec.sel_len < 0 ||
        static_cast<uint64_t>(rec.sel_start) + static_cast<uint64_t>(rec.sel_len) > rec.value_total_cu) {
      return nullptr;
    }
    if (sh->doc_rev == rev && sh->docs.count(rec.packed_id)) {
      n.doc = sh->docs.at(rec.packed_id);
      if (n.password()) {
        if (rec.value_total_cu) return nullptr;
      } else {
        if (n.doc->marks.size() != rec.value_total_cu + 1ULL) return nullptr;
        if (!n.value && baseline && baseline->index.count(rec.packed_id)) {
          const auto &old = baseline->nodes[baseline->index.at(rec.packed_id)];
          if (old.value && old.value->empty()) n.value = old.value;
        }
        if (!n.value) n.value = std::make_shared<const std::vector<uint16_t>>();
      }
    }
    n.packed_id = rec.packed_id;
    n.parent = rec.parent_idx;
    n.role = rec.role;
    n.x = rec.x;
    n.y = rec.y;
    n.w = rec.w;
    n.h = rec.h;
    n.flags = rec.flags;
    n.sel_start = rec.sel_start;
    n.sel_len = rec.sel_len;
    if (!nb_ax_read_state(rec_base, &ext, rec, &n.state)) return nullptr;
    if (n.state.key_cu) n.shortcut = nb_decode_utf16(pool+n.state.key_off,n.state.key_cu);
    if (n.state.hint_cu) n.placeholder = nb_decode_utf16(pool+n.state.hint_off,n.state.hint_cu);
    n.row_index = rec.row_index;
    n.row_count = rec.row_count;
    n.label = nb_decode_utf16(pool + rec.label_off, rec.label_cu);
    if ((n.flags & NB_AX_NODE_NAMED) && n.parent >= 0) {
      const auto &owner = snap->nodes[static_cast<size_t>(n.parent)];
      n.x = owner.x; n.y = owner.y; n.w = owner.w; n.h = owner.h;
    }
    if (rec.parent_idx >= 0) {
      snap->nodes[static_cast<size_t>(rec.parent_idx)].children.push_back(static_cast<int32_t>(i));
    } else {
      snap->roots.push_back(static_cast<int32_t>(i));
    }
  }
  if (hdr.focused_idx == -1) {
    if (focused_count != 0) return nullptr;
  } else if (focused_count != 1 || focused_at != hdr.focused_idx) {
    return nullptr;
  }
  snap->effective_focus_idx = nb_effective_focus(*snap);
  return snap;
}

void nb_invalidate_locked(NbAxShared *sh) {
  sh->docs.clear(); sh->doc_rev = 0;
  sh->committed.reset();
  sh->candidate.reset();
  sh->staged.clear();
  sh->staged_rev = 0U;
  sh->staged_bytes = 0ULL;
  sh->pending_focus = false;
  sh->pending_structure = false;
  sh->pending_state_armed = false;
  sh->pending_state_base.reset();
  sh->active = false;
  sh->epoch += 1U;
  if (sh->epoch == 0U) sh->epoch = 1U;
}

}  // namespace

// ---------------------------------------------------------------------------
// Lane B private helpers (window.cpp / tests)
// ---------------------------------------------------------------------------

void nb_win_uia_on_submit_begin(NbWinWindowContext *win) {
  if (win == nullptr || win->uia == nullptr) return;
  NbWinSrwWriteGuard g(&win->uia->shared->lock);
  win->uia->shared->last_submit_accepted = false;
}

void nb_win_uia_on_window_moved(NbWinWindowContext *win) {
  if (win == nullptr || win->uia == nullptr) return;
  NbAxShared *sh = win->uia->shared.get();
  NbWinSrwWriteGuard g(&sh->lock);
  if (!sh->accepted_valid || std::fabs(sh->accepted_scale - win->scale_factor) > 1e-4f) return;
  sh->accepted_origin_x = win->client_origin_x_px;
  sh->accepted_origin_y = win->client_origin_y_px;
}

void nb_win_uia_on_live_sizing_end(NbWinWindowContext *win) {
  if (win == nullptr || win->uia == nullptr) return;
  NbNotify n;
  {
    NbAxShared *sh = win->uia->shared.get();
    NbWinSrwWriteGuard g(&sh->lock);
    sh->in_live_sizing = false;
    n.focus = sh->pending_focus;
    n.structure = sh->pending_structure;
    sh->pending_focus = false;
    sh->pending_structure = false;
    if (sh->pending_state_armed && sh->committed) {
      nb_diff_states(sh->pending_state_base.get(), *sh->committed, &n);
    }
    sh->pending_state_armed = false;
    sh->pending_state_base.reset();
    // Commits deferred by live sizing announce only the Status that is current when it ends.
    nb_take_status_locked(sh, &n);
  }
  nb_raise(win->uia->shared, win->uia->root, n);
}

// Test-only: the fragment root of a (logical) window, AddRef'd.
IRawElementProviderFragmentRoot *nb_win_uia_test_root(NbWinWindowContext *win) {
  if (win == nullptr || win->uia == nullptr || win->uia->root == nullptr) return nullptr;
  win->uia->root->AddRef();
  return static_cast<IRawElementProviderFragmentRoot *>(win->uia->root);
}

void nb_win_uia_test_status_log(NbWinWindowContext *win, std::vector<uint64_t> *log) {
  NbWinSrwWriteGuard g(&win->uia->shared->lock);
  win->uia->shared->test_status_log = log;
}

int32_t nb_win_uia_test_notification_count(NbWinWindowContext *win) {
  if (win == nullptr || win->uia == nullptr) return 0;
  NbWinSrwReadGuard g(&win->uia->shared->lock);
  return win->uia->shared->notifications_raised;
}

// ---------------------------------------------------------------------------
// nb_win_internal.h contract
// ---------------------------------------------------------------------------

void nb_win_uia_init_window(NbWinWindowContext *win) {
  if (win == nullptr || win->uia != nullptr) return;
  NbWinUiaState *st = new NbWinUiaState();
  st->shared = std::make_shared<NbAxShared>();
  st->shared->app = win->app;
  st->shared->window_id = win->window_id;
  st->shared->window_gen = win->window_gen;
  st->shared->hwnd = win->hwnd;
  st->root = new NbUiaProvider(st->shared, st->shared->epoch, 0ULL);
  win->uia = st;
}

void nb_win_uia_shutdown_window(NbWinWindowContext *win) {
  if (win == nullptr || win->uia == nullptr) return;
  NbWinUiaState *st = win->uia;
  win->uia = nullptr;
  HWND hwnd = nullptr;
  {
    NbWinSrwWriteGuard app_guard(&st->shared->app_lock);
    NbWinSrwWriteGuard g(&st->shared->lock);
    hwnd = st->shared->hwnd;
    nb_invalidate_locked(st->shared.get());
    st->shared->alive = false;
    st->shared->app = nullptr;
    st->shared->hwnd = nullptr;
  }
  if (hwnd != nullptr && st->root != nullptr) {
    (void)UiaReturnRawElementProvider(hwnd, 0, 0, nullptr);
    (void)UiaDisconnectProvider(static_cast<IRawElementProviderSimple *>(st->root));
  }
  if (st->root != nullptr) st->root->Release();
  delete st;
}

static bool nb_ax_refresh_children(NbAxShared *sh, std::vector<NbWinAxChild> children) {
  bool changed = children.size() != sh->children.size();
  for (size_t i = 0; !changed && i < children.size(); ++i) {
    const auto &a = children[i], &b = sh->children[i];
    changed = a.hwnd != b.hwnd || a.parent != b.parent || a.instance != b.instance;
  }
  sh->children = std::move(children);
  return changed;
}

void nb_win_uia_refresh_views(NbWinWindowContext *win) {
  if (!win->uia || !win->views) return;
  auto children = win->views->ax_children();
  auto sh = win->uia->shared;
  NbNotify n;
  {
    NbWinSrwWriteGuard g(&sh->lock);
    n.structure = nb_ax_refresh_children(sh.get(), std::move(children));
  }
  nb_raise(sh, win->uia->root, n);
}

void nb_win_uia_on_frame_accepted(NbWinWindowContext *win) {
  if (win == nullptr || win->uia == nullptr) return;
  auto children = win->views ? win->views->ax_children() : std::vector<NbWinAxChild>{};
  NbNotify n;
  {
    NbAxShared *sh = win->uia->shared.get();
    NbWinSrwWriteGuard g(&sh->lock);
    sh->last_submit_accepted = true;
    sh->accepted_valid = true;
    sh->accepted_origin_x = win->client_origin_x_px;
    sh->accepted_origin_y = win->client_origin_y_px;
    sh->planes = win->staged_planes;
    sh->accepted_scale = (win->scale_factor > 0.0f) ? win->scale_factor : 1.0f;
    sh->in_live_sizing = win->in_live_sizing;
    nb_commit_locked(sh, &n);
    if (win->views && nb_ax_refresh_children(sh, std::move(children))) n.structure = true;
  }
  nb_raise(win->uia->shared, win->uia->root, n);
}

bool nb_win_uia_handle_getobject(NbWinWindowContext *win, WPARAM wparam, LPARAM lparam, LRESULT *out_result, HWND target) {
  if (win == nullptr || win->uia == nullptr || out_result == nullptr || win->hwnd == nullptr) return false;
  if (static_cast<long>(lparam) != static_cast<long>(UiaRootObjectId)) return false;
  nb_mark_queried(win->uia->shared);
  *out_result = UiaReturnRawElementProvider(
      target ? target : win->hwnd, wparam, lparam, static_cast<IRawElementProviderSimple *>(win->uia->root));
  return true;
}

// ---------------------------------------------------------------------------
// Public C ABI
// ---------------------------------------------------------------------------

extern "C" {

int32_t nb_host_window_ax_is_active(int64_t window_handle) {
  NbWinUiaState *st = nb_uia_of(window_handle);
  if (st == nullptr) return 0;
  NbWinSrwReadGuard g(&st->shared->lock);
  return (st->shared->alive && st->shared->active) ? 1 : 0;
}

int32_t nb_host_window_ax_check_inactivity(int64_t window_handle, uint64_t now_ns) {
  NbWinUiaState *st = nb_uia_of(window_handle);
  if (st == nullptr) return 0;
  NbAxShared *sh = st->shared.get();
  {
    NbWinSrwReadGuard g(&sh->lock);
    if (!sh->alive || !sh->active) return 0;
  }
  BOOL screen_reader = FALSE;
  (void)SystemParametersInfoW(SPI_GETSCREENREADER, 0, &screen_reader, 0);
  if (screen_reader) return 0;
  NbWinAppContext *app = nullptr;
  uint32_t window_id = 0U;
  {
    NbWinSrwWriteGuard g(&sh->lock);
    if (!sh->active || now_ns < sh->last_query_ns || now_ns - sh->last_query_ns < kAxInactivityNs) return 0;
    nb_invalidate_locked(sh);
    app = sh->app;
    window_id = sh->window_id;
  }
  if (app != nullptr) nb_win_ledger_purge_ax_actions(app, window_id);
  return 1;
}

int32_t nb_host_window_ax_stage_value_chunk(
    int64_t window_handle, uint32_t rev, uint64_t packed_id, uint32_t offset_cu,
    const uint16_t *utf16_ptr, uint32_t len_cu, uint32_t total_cu) {
  const uint32_t clean_rev = rev & NB_AX_REV_MASK;
  if (clean_rev == 0U || packed_id == 0ULL || total_cu == 0U || (len_cu > 0U && utf16_ptr == nullptr)) {
    return 0;
  }
  if (static_cast<uint64_t>(offset_cu) + len_cu > total_cu) return 0;
  const uint64_t total_bytes = static_cast<uint64_t>(total_cu) * 2ULL;
  if (total_bytes > kAxMaxStagedValueBytes) return 0;
  NbWinUiaState *st = nb_uia_of(window_handle);
  if (st == nullptr) return 0;
  NbAxShared *sh = st->shared.get();
  NbWinSrwWriteGuard g(&sh->lock);
  if (!sh->alive || !nb_rev_is_newer(clean_rev, nb_latest_rev_locked(sh))) return 0;
  if (sh->staged_rev != 0U && clean_rev != sh->staged_rev) {
    if (!nb_rev_is_newer(clean_rev, sh->staged_rev)) return 0;
    sh->staged.clear();
    sh->staged_bytes = 0ULL;
    sh->staged_rev = clean_rev;
  } else if (sh->staged_rev == 0U) {
    sh->staged_rev = clean_rev;
  }
  auto it = sh->staged.find(packed_id);
  if (offset_cu == 0U) {
    if (it != sh->staged.end()) return 0;  // Duplicate start chunk.
    if (sh->staged_bytes + total_bytes > kAxMaxStagedWindowBytes) return 0;
    NbAxStaged v;
    v.total_cu = total_cu;
    v.data.reserve(total_cu);
    it = sh->staged.emplace(packed_id, std::move(v)).first;
    sh->staged_bytes += total_bytes;
  } else if (it == sh->staged.end() || it->second.total_cu != total_cu || it->second.received_cu != offset_cu) {
    return 0;  // Non-contiguous or mismatched total.
  }
  if (len_cu > 0U) {
    it->second.data.insert(it->second.data.end(), utf16_ptr, utf16_ptr + len_cu);
    it->second.received_cu += len_cu;
  }
  return 1;
}

int32_t nb_host_window_ax_text_v1(int64_t handle, uint32_t rev, uint64_t pk, const uint16_t *text,
    int n, int focus, int upstream, const uint8_t *marks, const int32_t *lines, int count,
    const int32_t *boxes, int words, int changed) {
  auto *st = nb_uia_of(handle);
  if (!st || !pk || n < 0 || n > 8388608 || focus > n || count < 0 || words < 0 || words%7) return 0;
  auto doc = std::make_shared<NbDocument>();
  doc->focus = focus; doc->upstream = upstream != 0;
  if (focus >= 0) {
    if (!marks || (n && !text) || (count && !lines) || (words && !boxes)) return 0;
    if (changed && n && !nb_host_window_ax_stage_value_chunk(handle, rev, pk, 0, text, n, n)) return 0;
    doc->marks.assign(marks, marks+n+1);
    if (count) doc->lines.assign(lines, lines+count);
    else for (int i=0; i<n; ++i) if (marks[i]&NB_PARAGRAPH) doc->lines.push_back(i);
    if (doc->lines.empty() || (n && text[n-1]=='\n' && doc->lines.back()!=n)) doc->lines.push_back(n);
    if (doc->lines.front()!=0 || doc->lines.back()>n || !std::is_sorted(doc->lines.begin(), doc->lines.end())) return 0;
    doc->boxes.resize(words/7);
    if (words) std::memcpy(doc->boxes.data(), boxes, words*sizeof(int32_t));
    for (const auto &b : doc->boxes) if (b.start<0 || b.start>b.end || b.end>n) return 0;
  }
  auto sh = st->shared;
  NbWinSrwWriteGuard g(&sh->lock);
  if (!sh->alive || !sh->active || !nb_rev_is_newer(rev, nb_latest_rev_locked(sh.get()))) return 0;
  if (rev != sh->doc_rev) { sh->docs.clear(); sh->doc_rev = rev; }
  sh->docs[pk] = doc;
  return 1;
}

int32_t nb_host_window_publish_ax_snapshot(int64_t window_handle, const uint8_t *bytes, int32_t byte_len) {
  NbWinUiaState *st = nb_uia_of(window_handle);
  if (st == nullptr) return 0;
  NbNotify n;
  {
    NbAxShared *sh = st->shared.get();
    NbWinSrwWriteGuard g(&sh->lock);
    if (!sh->alive) return 0;
    NbSnapPtr snap = nb_validate(sh, bytes, byte_len);
    if (!snap) return 0;
    sh->candidate = snap;
    // A snapshot published right after an Accepted frame describes that frame.
    if (sh->last_submit_accepted) nb_commit_locked(sh, &n);
  }
  nb_raise(st->shared, st->root, n);
  return 1;
}

int32_t nb_win_test_query_uia_node_screen_rect(
    int64_t window_handle, uint64_t packed_id, int32_t *out_ltrb4, uint32_t *out_rev) {
  NbWinUiaState *st = nb_uia_of(window_handle);
  if (st == nullptr || out_ltrb4 == nullptr || packed_id == 0ULL) return 0;
  NbAxShared *sh = st->shared.get();
  NbWinSrwReadGuard g(&sh->lock);
  if (!sh->committed || !sh->accepted_valid) return 0;
  auto it = sh->committed->index.find(packed_id);
  if (it == sh->committed->index.end()) return 0;
  nb_scene_rect(sh, sh->committed->nodes[static_cast<size_t>(it->second)], out_ltrb4);
  if (out_rev != nullptr) *out_rev = sh->committed->rev;
  return 1;
}

}  // extern "C"
