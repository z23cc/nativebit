///|
/// Frozen Wave 3 · P3.5 `NBAX` v1 binary protocol & accessibility model (`docs/phase3-spec.md` §4.1).
/// Defined in `host/` (zero impact on `examples/web_preview.wasm`).
pub let nbax_magic : UInt32 = 0x5841424EU

///|
pub let nbax_version : UInt16 = (1 : UInt16)

///|
/// `NBAX` v2 adds checkable roles 11..14 and the `ax_node_flag_checked` bit; record layout is unchanged.
pub let nbax_version_v2 : UInt16 = (2 : UInt16)

///|
/// `NBAX` v3 adds tab and list-box roles 15..20, the selected/expanded/active bits and
/// row_index relationships on `TabPanel`/`ListBox`; record layout is unchanged.
pub let nbax_version_v3 : UInt16 = (3 : UInt16)

///|
/// `NBAX` v4 adds the non-interactive roles 21..23 (`Tooltip`, `Status`, `ModalDialog`), which
/// carry only the enabled bit, and the `Tooltip` row_index owner relationship; record layout is
/// unchanged.
pub let nbax_version_v4 : UInt16 = (4 : UInt16)

///|
/// `NBAX` v5 adds the non-interactive role 24 (`ErrorMessage`), which carries only the enabled
/// bit and names its invalid owner through row_index, plus the `ax_node_flag_invalid` bit on the
/// controls that can be invalid; record layout is unchanged.
pub let nbax_version_v5 : UInt16 = (5 : UInt16)

///|
/// `NBAX` v6 adds roles 25..36 and the `ax_node_flag_expandable` and `ax_node_flag_steppable`
/// bits. On them row_index is a 1-based level (`Heading`, `TreeItem`), a position in basis points
/// (`Slider`, `ProgressBar`, where -1 is indeterminate) or -1, and a `Slider` holds its step
/// sizes in row_count; record layout is unchanged.
pub let nbax_version_v6 : UInt16 = (6 : UInt16)

///|
pub let ax_role_max_v1 : UInt32 = 10U

///|
pub let ax_role_max_v2 : UInt32 = 14U

///|
pub let ax_role_max_v3 : UInt32 = 20U

///|
pub let ax_role_max_v4 : UInt32 = 23U

///|
pub let ax_role_max_v5 : UInt32 = 24U

///|
pub let ax_role_max_v6 : UInt32 = 36U

///|
pub let ax_node_mask_v1 : UInt32 = 63U

///|
pub let ax_node_mask_v2 : UInt32 = 0x27FU

///|
pub let ax_node_mask_v3 : UInt32 = 0x7FFU

///|
pub let ax_node_mask_v4 : UInt32 = 0x7FFU

///|
pub let ax_node_mask_v5 : UInt32 = 0xFFFU

///|
pub let ax_node_mask_v6 : UInt32 = 0x3FFFU

///|
pub let ax_node_flag_focusable : UInt32 = 1U << 9

///|
/// From v2; valid solely on `CheckBox`, `RadioButton`, `Switch` and v6 `ToggleButton` records.
pub let ax_node_flag_checked : UInt32 = 64U

///|
/// From v3; valid solely on `Tab`, `ListOption` and v6 `TreeItem` records.
pub let ax_node_flag_selected : UInt32 = 1U << 7

///|
/// From v3; valid solely on `ComboBox`, v6 `Disclosure` and expandable v6 `TreeItem` records.
pub let ax_node_flag_expanded : UInt32 = 1U << 8

///|
/// From v3; valid solely on enabled `ListOption` and v6 `TreeItem` records.
pub let ax_node_flag_active : UInt32 = 1U << 10

///|
/// From v5; valid solely on the roles `ax_role_allows_invalid` accepts.
pub let ax_node_flag_invalid : UInt32 = 1U << 11

///|
/// v6 only; valid solely on `TreeItem` records. A leaf has it clear.
pub let ax_node_flag_expandable : UInt32 = 1U << 12

///|
/// v6 only; valid solely on enabled `Slider` records: they take Increment and Decrement.
/// `ax_node_flag_settable` on a `Slider` means it takes SetRange.
pub let ax_node_flag_steppable : UInt32 = 1U << 13

///|
pub let ax_action_expand : UInt32 = 4U

///|
pub let ax_action_collapse : UInt32 = 5U

///|
pub let ax_action_increment : UInt32 = 6U

///|
pub let ax_action_decrement : UInt32 = 7U

///|
/// The value text is the target position in basis points, in decimal.
pub let ax_action_set_range : UInt32 = 8U

///|
/// `Slider` and `ProgressBar` row_index at the end of the range, in basis points. A `Slider`'s
/// row_count holds its small step in the low 16 bits and its large step above, `0` when unknown.
pub let ax_range_max : Int32 = 10000

///|
let ax_role_text_field : UInt32 = 3U

///|
let ax_role_text_area : UInt32 = 4U

///|
let ax_role_check_box : UInt32 = 11U

///|
let ax_role_radio_group : UInt32 = 12U

///|
let ax_role_radio_button : UInt32 = 13U

///|
let ax_role_switch : UInt32 = 14U

///|
let ax_role_tab_list : UInt32 = 15U

///|
let ax_role_tab : UInt32 = 16U

///|
let ax_role_tab_panel : UInt32 = 17U

///|
pub let ax_role_combo_box : UInt32 = 18U

///|
let ax_role_list_box : UInt32 = 19U

///|
let ax_role_list_option : UInt32 = 20U

///|
pub let ax_role_tooltip : UInt32 = 21U

///|
pub let ax_role_status : UInt32 = 22U

///|
pub let ax_role_modal_dialog : UInt32 = 23U

///|
pub let ax_role_error_message : UInt32 = 24U

///|
let ax_role_link : UInt32 = 25U

///|
let ax_role_toggle_button : UInt32 = 26U

///|
let ax_role_disclosure : UInt32 = 27U

///|
let ax_role_slider : UInt32 = 28U

///|
let ax_role_progress_bar : UInt32 = 29U

///|
let ax_role_separator : UInt32 = 30U

///|
let ax_role_toolbar : UInt32 = 31U

///|
let ax_role_menu_bar : UInt32 = 32U

///|
let ax_role_image : UInt32 = 33U

///|
let ax_role_heading : UInt32 = 34U

///|
let ax_role_tree : UInt32 = 35U

///|
let ax_role_tree_item : UInt32 = 36U

///|
/// The v5 controls whose value can be rejected, so `ax_node_flag_invalid` and an
/// `ErrorMessage` owner relationship are meaningful on them (`aria-invalid` parity).
pub fn ax_role_allows_invalid(role : UInt32) -> Bool {
  role == ax_role_text_field ||
  role == ax_role_text_area ||
  role == ax_role_check_box ||
  role == ax_role_radio_button ||
  role == ax_role_switch ||
  role == ax_role_combo_box
}

///|
/// Element-side role states stored next to the role code in `AxMeta::role_flags`; never on the wire.
let ax_flag_checked_state : UInt32 = 1U << 17

///|
let ax_flag_selected_state : UInt32 = 1U << 18

///|
let ax_flag_expanded_state : UInt32 = 1U << 19

///|
let ax_flag_active_state : UInt32 = 1U << 20

///|
/// Invalid control state; lowered to the wire `ax_node_flag_invalid` only from v5.
pub let ax_flag_invalid_state : UInt32 = 1U << 21

///|
let ax_flag_expandable_state : UInt32 = 1U << 22

///|
pub let nbax_header_bytes : Int32 = 32

///|
pub let nbax_record_bytes : Int32 = 72

///|
pub let nbax_rev_flag_tree_truncated : UInt32 = 0x80000000U

///|
pub let nbax_rev_flag_str_truncated : UInt32 = 0x40000000U

///|
pub let nbax_rev_mask : UInt32 = 0x3FFFFFFFU

///|
pub let ax_flag_hidden : UInt32 = 1U << 16

///|
pub let ax_node_flag_enabled : UInt32 = 1U << 0

///|
pub let ax_node_flag_focused : UInt32 = 1U << 1

///|
pub let ax_node_flag_press : UInt32 = 1U << 2

///|
pub let ax_node_flag_settable : UInt32 = 1U << 3

///|
pub let ax_value_mode_empty : UInt32 = 0U

///|
pub let ax_value_mode_inline : UInt32 = 1U

///|
pub let ax_value_mode_unchanged : UInt32 = 2U

///|
pub let ax_value_mode_external : UInt32 = 3U

///|
/// Algebraic 16 MiB wire budget (`32 + 174,761 * 72 + 4,194,304 = 16,777,128 <= 16,777,216 B`).
pub let nbax_max_nodes : Int32 = 174_761

///|
pub let nbax_str_pool_max_bytes : Int32 = 4_194_304

///|
pub let nbax_label_subbudget_bytes : Int32 = 2_097_152

///|
pub let nbax_max_label_cu : Int32 = 256

///|
pub let nbax_max_inline_value_bytes : Int32 = 65_536

///|
pub let nbax_max_total_bytes : Int32 = 16_777_216

///|
/// Host ExternalStore staging caps aligned 1:1 with `NB_AX_MAX_STAGED_VALUE_BYTES` (16 MiB)
/// and `NB_AX_MAX_STAGED_WINDOW_BYTES` (64 MiB) so an oversize text field deterministically
/// truncates on a UTF-16 scalar boundary with `str_truncated` instead of bricking the tree.
pub let nbax_max_external_value_cu : Int32 = 8_388_608

///|
pub let nbax_max_external_window_cu : Int32 = 33_554_432

///|
#derive(Eq, Debug)
pub(all) enum AxRole {
  None
  Group
  Button
  TextField
  TextArea
  StaticText
  List
  Row
  Menu
  MenuItem
  Dialog
  CheckBox(Bool)
  RadioGroup
  RadioButton(Bool)
  Switch(Bool)
  TabList
  /// Selected.
  Tab(Bool)
  TabPanel
  /// Expanded.
  ComboBox(Bool)
  ListBox
  /// Selected, active.
  ListOption(Bool, Bool)
  Tooltip
  Status
  ModalDialog
  /// v5 error text owned by the invalid control named through row_index.
  ErrorMessage
  /// v6 roles. row_index is the level of a `Heading` or `TreeItem` and the position of a
  /// `Slider` or `ProgressBar`.
  Link
  /// Pressed.
  ToggleButton(Bool)
  /// Expanded.
  Disclosure(Bool)
  Slider
  ProgressBar
  Separator
  Toolbar
  MenuBar
  Image
  Heading
  Tree
  /// `expanded` is `None` for a leaf.
  TreeItem(selected~ : Bool, active~ : Bool, expanded~ : Bool?)
}

///|
pub fn AxRole::to_u32(self : AxRole) -> UInt32 {
  match self {
    None => 0U
    Group => 1U
    Button => 2U
    TextField => 3U
    TextArea => 4U
    StaticText => 5U
    List => 6U
    Row => 7U
    Menu => 8U
    MenuItem => 9U
    Dialog => 10U
    CheckBox(_) => ax_role_check_box
    RadioGroup => ax_role_radio_group
    RadioButton(_) => ax_role_radio_button
    Switch(_) => ax_role_switch
    TabList => ax_role_tab_list
    Tab(_) => ax_role_tab
    TabPanel => ax_role_tab_panel
    ComboBox(_) => ax_role_combo_box
    ListBox => ax_role_list_box
    ListOption(_, _) => ax_role_list_option
    Tooltip => ax_role_tooltip
    Status => ax_role_status
    ModalDialog => ax_role_modal_dialog
    ErrorMessage => ax_role_error_message
    Link => ax_role_link
    ToggleButton(_) => ax_role_toggle_button
    Disclosure(_) => ax_role_disclosure
    Slider => ax_role_slider
    ProgressBar => ax_role_progress_bar
    Separator => ax_role_separator
    Toolbar => ax_role_toolbar
    MenuBar => ax_role_menu_bar
    Image => ax_role_image
    Heading => ax_role_heading
    Tree => ax_role_tree
    TreeItem(..) => ax_role_tree_item
  }
}

///|
/// Checked state of a checkable role (`CheckBox`, `RadioButton`, `Switch`, `ToggleButton`),
/// `None` otherwise.
pub fn AxRole::checked(self : AxRole) -> Bool? {
  match self {
    CheckBox(c) | RadioButton(c) | Switch(c) | ToggleButton(c) => Some(c)
    _ => None
  }
}

///|
/// Rebuilds the role payload from state bits laid out either as wire node flags
/// (`ax_node_flag_*`) or as `AxMeta` side bits (`ax_flag_*_state`).
fn AxRole::with_states(
  self : AxRole,
  bits : UInt32,
  checked_bit : UInt32,
  selected_bit : UInt32,
  expanded_bit : UInt32,
  active_bit : UInt32,
  expandable_bit : UInt32,
) -> AxRole {
  let checked = (bits & checked_bit) != 0U
  let selected = (bits & selected_bit) != 0U
  match self {
    CheckBox(_) => CheckBox(checked)
    RadioButton(_) => RadioButton(checked)
    Switch(_) => Switch(checked)
    Tab(_) => Tab(selected)
    ComboBox(_) => ComboBox((bits & expanded_bit) != 0U)
    ListOption(_, _) => ListOption(selected, (bits & active_bit) != 0U)
    ToggleButton(_) => ToggleButton(checked)
    Disclosure(_) => Disclosure((bits & expanded_bit) != 0U)
    TreeItem(..) =>
      TreeItem(
        selected~,
        active=(bits & active_bit) != 0U,
        expanded=if (bits & expandable_bit) != 0U {
          Some((bits & expanded_bit) != 0U)
        } else {
          None
        },
      )
    r => r
  }
}

///|
/// Role state as wire node flags, before the encoder's enabled/version gating.
fn AxRole::wire_state_flags(self : AxRole) -> UInt32 {
  match self {
    CheckBox(true) | RadioButton(true) | Switch(true) | ToggleButton(true) =>
      ax_node_flag_checked
    Tab(true) => ax_node_flag_selected
    ComboBox(true) | Disclosure(true) => ax_node_flag_expanded
    ListOption(selected, active) =>
      (if selected { ax_node_flag_selected } else { 0U }) |
      (if active { ax_node_flag_active } else { 0U })
    TreeItem(selected~, active~, expanded~) =>
      (if selected { ax_node_flag_selected } else { 0U }) |
      (if active { ax_node_flag_active } else { 0U }) |
      (match expanded {
        Some(true) => ax_node_flag_expandable | ax_node_flag_expanded
        Some(false) => ax_node_flag_expandable
        None => 0U
      })
    _ => 0U
  }
}

///|
pub fn AxRole::from_u32(v : UInt32) -> AxRole? {
  match v {
    0U => Some(None)
    1U => Some(Group)
    2U => Some(Button)
    3U => Some(TextField)
    4U => Some(TextArea)
    5U => Some(StaticText)
    6U => Some(List)
    7U => Some(Row)
    8U => Some(Menu)
    9U => Some(MenuItem)
    10U => Some(Dialog)
    11U => Some(CheckBox(false))
    12U => Some(RadioGroup)
    13U => Some(RadioButton(false))
    14U => Some(Switch(false))
    15U => Some(TabList)
    16U => Some(Tab(false))
    17U => Some(TabPanel)
    18U => Some(ComboBox(false))
    19U => Some(ListBox)
    20U => Some(ListOption(false, false))
    21U => Some(Tooltip)
    22U => Some(Status)
    23U => Some(ModalDialog)
    24U => Some(ErrorMessage)
    25U => Some(Link)
    26U => Some(ToggleButton(false))
    27U => Some(Disclosure(false))
    28U => Some(Slider)
    29U => Some(ProgressBar)
    30U => Some(Separator)
    31U => Some(Toolbar)
    32U => Some(MenuBar)
    33U => Some(Image)
    34U => Some(Heading)
    35U => Some(Tree)
    36U => Some(TreeItem(selected=false, active=false, expanded=None))
    _ => None
  }
}

///|
/// Per-node declarative accessibility metadata lowered into a temporary `Map[Int32, AxMeta]`
/// (never stored in `engine::FrameArena`, `SceneColdState`, or `ActionTable`).
#derive(Eq, Debug)
pub(all) struct AxMeta {
  role_flags : UInt32
  label : String
}

///|
pub fn AxMeta::role(self : AxMeta) -> AxRole {
  match AxRole::from_u32(self.role_flags & 0xFFFFU) {
    Some(r) =>
      r.with_states(
        self.role_flags,
        ax_flag_checked_state,
        ax_flag_selected_state,
        ax_flag_expanded_state,
        ax_flag_active_state,
        ax_flag_expandable_state,
      )
    None => None
  }
}

///|
/// Role code plus the element-side state bits, as stored in `AxMeta::role_flags`.
pub fn AxRole::meta_bits(self : AxRole) -> UInt32 {
  let state = self.wire_state_flags()
  let mut bits = self.to_u32() & 0xFFFFU
  if (state & ax_node_flag_checked) != 0U {
    bits = bits | ax_flag_checked_state
  }
  if (state & ax_node_flag_selected) != 0U {
    bits = bits | ax_flag_selected_state
  }
  if (state & ax_node_flag_expanded) != 0U {
    bits = bits | ax_flag_expanded_state
  }
  if (state & ax_node_flag_active) != 0U {
    bits = bits | ax_flag_active_state
  }
  if (state & ax_node_flag_expandable) != 0U {
    bits = bits | ax_flag_expandable_state
  }
  bits
}

///|
pub fn AxMeta::is_hidden(self : AxMeta) -> Bool {
  (self.role_flags & ax_flag_hidden) != 0U
}

///|
/// Declared through `Element::ax_invalid`; published as `ax_node_flag_invalid` on the roles
/// `ax_role_allows_invalid` accepts, and only in `NBAX` v5 and later packets.
pub fn AxMeta::is_invalid(self : AxMeta) -> Bool {
  (self.role_flags & ax_flag_invalid_state) != 0U
}

///|
/// Out-of-band accessibility action delivered through the app-level sequenced dispatch ledger
/// (`docs/phase3-spec.md` §4.1.4). Zero synchronous MoonBit callbacks from AppKit AX handlers.
#derive(Eq, Debug)
pub(all) enum AxAction {
  Press(UInt64)
  Focus(UInt64)
  SetValue(UInt64, String)
  /// v3 `ax_action_expand`; always targets the explicit packed ID, with empty text.
  Expand(UInt64)
  /// v3 `ax_action_collapse`; always targets the explicit packed ID, with empty text.
  Collapse(UInt64)
  /// v6 `ax_action_increment`; always targets the explicit packed ID, with empty text.
  Increment(UInt64)
  /// v6 `ax_action_decrement`; always targets the explicit packed ID, with empty text.
  Decrement(UInt64)
  /// v6 `ax_action_set_range`: the target position, `0.0` to `1.0`.
  SetRange(UInt64, Float)
}

///|
/// The action a native host queued as `kind` with its value `text`; `None` for a kind or a
/// target this reader does not know.
pub fn AxAction::from_wire(
  kind : UInt32,
  packed_id : UInt64,
  text : String,
) -> AxAction? {
  match kind {
    1U => Some(Press(packed_id))
    2U => Some(Focus(packed_id))
    3U => Some(SetValue(packed_id, text))
    4U => Some(Expand(packed_id))
    5U => Some(Collapse(packed_id))
    6U => Some(Increment(packed_id))
    7U => Some(Decrement(packed_id))
    8U => {
      guard text.length() is (1..<=5) else { return None }
      let mut position = 0
      for i in 0..<text.length() {
        let digit = text.code_unit_at(i).to_int() - '0'.to_int()
        guard digit >= 0 && digit <= 9 else { return None }
        position = position * 10 + digit
      }
      guard position <= ax_range_max else { return None }
      Some(SetRange(packed_id, Float::from_int(position) / 10000.0))
    }
    _ => None
  }
}

///|
/// Mirrors `nb_ax_valid_version` in `platform/common/nb_ax_wire.h`.
fn nbax_valid_version(version : UInt16) -> Bool {
  version == nbax_version ||
  version == nbax_version_v2 ||
  version == nbax_version_v3 ||
  version == nbax_version_v4 ||
  version == nbax_version_v5 ||
  version == nbax_version_v6
}

///|
/// Mirrors `nb_ax_v6_role_mask` in `platform/common/nb_ax_wire.h`: every node flag a v6 role
/// 25..36 may carry, value mode bits included; 0 for any other role.
fn ax_v6_role_mask(role : UInt32) -> UInt32 {
  let value_mode = 3U << 4
  let control = ax_node_flag_enabled |
    ax_node_flag_focused |
    ax_node_flag_focusable |
    value_mode
  if role == ax_role_link {
    control | ax_node_flag_press
  } else if role == ax_role_toggle_button {
    control | ax_node_flag_press | ax_node_flag_checked
  } else if role == ax_role_disclosure {
    control | ax_node_flag_press | ax_node_flag_expanded
  } else if role == ax_role_slider {
    control | ax_node_flag_settable | ax_node_flag_steppable
  } else if role == ax_role_tree {
    control
  } else if role == ax_role_tree_item {
    control |
    ax_node_flag_press |
    ax_node_flag_selected |
    ax_node_flag_active |
    ax_node_flag_expanded |
    ax_node_flag_expandable
  } else if role == ax_role_progress_bar {
    // Passive, but its readable value ("42%") travels in the value string.
    ax_node_flag_enabled | value_mode
  } else if role > ax_role_max_v5 && role <= ax_role_max_v6 {
    ax_node_flag_enabled
  } else {
    0U
  }
}

///|
/// Mirrors `nb_ax_valid_role_flags` in `platform/common/nb_ax_wire.h`.
fn nbax_valid_role_flags(
  version : UInt16,
  role : UInt32,
  flags : UInt32,
) -> Bool {
  if role == 0U {
    return false
  }
  if version == nbax_version_v6 {
    if role <= ax_role_max_v5 {
      return nbax_valid_role_flags(nbax_version_v5, role, flags)
    }
    if role > ax_role_max_v6 || (flags & ax_v6_role_mask(role).lnot()) != 0U {
      return false
    }
    let needs_enabled = ax_node_flag_focusable |
      ax_node_flag_active |
      ax_node_flag_settable |
      ax_node_flag_steppable
    if (flags & needs_enabled) != 0U && (flags & ax_node_flag_enabled) == 0U {
      return false
    }
    return role != ax_role_tree_item ||
      (flags & ax_node_flag_expanded) == 0U ||
      (flags & ax_node_flag_expandable) != 0U
  }
  if version == nbax_version {
    return role <= ax_role_max_v1 && (flags & ax_node_mask_v1.lnot()) == 0U
  }
  if version == nbax_version_v2 {
    if role > ax_role_max_v2 || (flags & ax_node_mask_v2.lnot()) != 0U {
      return false
    }
  } else if version == nbax_version_v3 ||
    version == nbax_version_v4 ||
    version == nbax_version_v5 {
    let is_v5 = version == nbax_version_v5
    if (version == nbax_version_v4 || is_v5) && role > ax_role_max_v3 {
      let role_max = if is_v5 { ax_role_max_v5 } else { ax_role_max_v4 }
      return role <= role_max && (flags & ax_node_flag_enabled.lnot()) == 0U
    }
    let node_mask = if is_v5 { ax_node_mask_v5 } else { ax_node_mask_v3 }
    if role > ax_role_max_v3 || (flags & node_mask.lnot()) != 0U {
      return false
    }
    if (flags & ax_node_flag_invalid) != 0U && !ax_role_allows_invalid(role) {
      return false
    }
    if (flags & ax_node_flag_selected) != 0U &&
      role != ax_role_tab &&
      role != ax_role_list_option {
      return false
    }
    if (flags & ax_node_flag_expanded) != 0U && role != ax_role_combo_box {
      return false
    }
    if (flags & ax_node_flag_active) != 0U &&
      (role != ax_role_list_option || (flags & ax_node_flag_enabled) == 0U) {
      return false
    }
    if (flags & ax_node_flag_focusable) != 0U &&
      role > ax_role_max_v2 &&
      role != ax_role_tab &&
      role != ax_role_combo_box {
      return false
    }
  } else {
    return false
  }
  if (flags & ax_node_flag_focusable) != 0U &&
    (role <= ax_role_max_v1 || (flags & ax_node_flag_enabled) == 0U) {
    return false
  }
  (flags & ax_node_flag_checked) == 0U ||
  role == ax_role_check_box ||
  role == ax_role_radio_button ||
  role == ax_role_switch
}

///|
/// Mirrors `nb_ax_valid_relation` in `platform/common/nb_ax_wire.h`: on `TabPanel`/`ListBox`
/// `row_index` is -1 or an earlier selected `Tab` / expanded `ComboBox`; on a v4 `Tooltip` it is
/// -1 or any earlier node of role 1..20 or 25..36; on a v5 `ErrorMessage` it is -1 or an earlier
/// invalid control (`aria-errormessage` is only honored while `aria-invalid` holds). On the v6
/// roles row_index is a 1-based level, a position in basis points (-1 for an indeterminate
/// `ProgressBar`) or -1. Callers pass 0/0 for the target unless `0 <= idx < current`.
fn nbax_valid_relation(
  role : UInt32,
  idx : Int32,
  current : Int32,
  target_role : UInt32,
  target_flags : UInt32,
) -> Bool {
  if role > ax_role_max_v5 {
    return if role == ax_role_heading || role == ax_role_tree_item {
      idx >= 1
    } else if role == ax_role_slider {
      idx >= 0 && idx <= ax_range_max
    } else {
      idx == -1 ||
      (role == ax_role_progress_bar && idx >= 0 && idx <= ax_range_max)
    }
  }
  if role != ax_role_tab_panel &&
    role != ax_role_list_box &&
    role != ax_role_tooltip &&
    role != ax_role_error_message {
    return true
  }
  if idx == -1 {
    return true
  }
  if idx < 0 || idx >= current {
    return false
  }
  if role == ax_role_tooltip {
    return target_role > 0U &&
      (target_role <= ax_role_max_v3 || target_role > ax_role_max_v5)
  }
  if role == ax_role_error_message {
    return ax_role_allows_invalid(target_role) &&
      (target_flags & ax_node_flag_invalid) != 0U
  }
  if role == ax_role_tab_panel {
    target_role == ax_role_tab && (target_flags & ax_node_flag_selected) != 0U
  } else {
    target_role == ax_role_combo_box &&
    (target_flags & ax_node_flag_expanded) != 0U
  }
}

///|
/// Mirrors `nb_ax_valid_steps` in `platform/common/nb_ax_wire.h`.
fn nbax_valid_steps(role : UInt32, row_count : Int32) -> Bool {
  let steps = row_count.reinterpret_as_uint()
  let most = ax_range_max.reinterpret_as_uint()
  role != ax_role_slider || ((steps & 0xFFFFU) <= most && steps >> 16 <= most)
}

///|
#derive(Eq, Debug)
pub(all) struct AxSnapshotNode {
  packed_id : UInt64
  parent_idx : Int32
  role : AxRole
  rect : @nb.Rect
  label : String
  value : String
  sel_start : Int32
  sel_len : Int32
  enabled : Bool
  focused : Bool
  pressable : Bool
  settable : Bool
  row_index : Int32
  row_count : Int32
}

///|
#derive(Eq, Debug)
pub(all) struct AxSnapshot {
  frame_id : UInt32
  focused_idx : Int32
  nodes : Array[AxSnapshotNode]
  tree_truncated : Bool
}

///|
pub fn AxSnapshot::clone(self : AxSnapshot) -> AxSnapshot {
  { ..self, nodes: self.nodes.copy(), }
}

///|
/// Result of encoding an `AxSnapshot` into frozen 72B `NBAX` v1 wire bytes plus any values
/// spilled to the host's out-of-band `stage_value_chunk` store and the candidate baseline map
/// to commit strictly upon `publish_ax_snapshot` success.
pub(all) struct AxEncodedPacket {
  bytes : FixedArray[Byte]
  rev : UInt32
  external_values : Array[(UInt64, String)]
  next_published_values : Map[UInt64, String]
  tree_truncated : Bool
  str_truncated : Bool
}

///|
#derive(Eq, Debug)
pub(all) struct DecodedNbaxNode {
  packed_id : UInt64
  parent_idx : Int32
  role : AxRole
  rect : @nb.Rect
  label : String
  value_mode : UInt32
  inline_value : String
  value_total_cu : UInt32
  sel_start : Int32
  sel_len : Int32
  flags : UInt32
  row_index : Int32
  row_count : Int32
}

///|
#derive(Eq, Debug)
pub(all) struct DecodedNbax {
  frame_id : UInt32
  focused_idx : Int32
  rev : UInt32
  tree_truncated : Bool
  str_truncated : Bool
  nodes : Array[DecodedNbaxNode]
}

///|
/// Truncate `s` on a Unicode scalar boundary to at most `max_cu` UTF-16 code units
/// (never splitting a surrogate pair). Returns `(truncated_string, did_truncate)`.
pub fn ax_truncate_utf16(s : String, max_cu : Int32) -> (String, Bool) {
  if max_cu <= 0 {
    return ("", s.length() > 0)
  }
  if s.length() <= max_cu {
    return (s, false)
  }
  let buf = StringBuilder()
  let mut used = 0
  for ch in s {
    let cu = if ch.to_int() > 0xFFFF { 2 } else { 1 }
    if used + cu > max_cu {
      break
    }
    buf.write_char(ch)
    used = used + cu
  }
  (buf.to_string(), true)
}

///|
fn nbax_write_u16_le(buf : FixedArray[Byte], off : Int32, v : UInt16) -> Unit {
  let u = v.to_uint()
  buf[off + 0] = (u & 0xFFU).to_byte()
  buf[off + 1] = ((u >> 8) & 0xFFU).to_byte()
}

///|
fn nbax_write_u32_le(buf : FixedArray[Byte], off : Int32, v : UInt32) -> Unit {
  buf[off + 0] = (v & 0xFFU).to_byte()
  buf[off + 1] = ((v >> 8) & 0xFFU).to_byte()
  buf[off + 2] = ((v >> 16) & 0xFFU).to_byte()
  buf[off + 3] = ((v >> 24) & 0xFFU).to_byte()
}

///|
fn nbax_write_i32_le(buf : FixedArray[Byte], off : Int32, v : Int32) -> Unit {
  nbax_write_u32_le(buf, off, v.reinterpret_as_uint())
}

///|
fn nbax_write_u64_le(buf : FixedArray[Byte], off : Int32, v : UInt64) -> Unit {
  nbax_write_u32_le(buf, off, (v & 0xFFFF_FFFFUL).to_uint())
  nbax_write_u32_le(buf, off + 4, ((v >> 32) & 0xFFFF_FFFFUL).to_uint())
}

///|
fn nbax_write_f32_le(buf : FixedArray[Byte], off : Int32, v : Float) -> Unit {
  let clean = @nb.sanitize_float(v)
  nbax_write_u32_le(buf, off, clean.reinterpret_as_uint())
}

///|
fn nbax_read_u16_le(buf : FixedArray[Byte], off : Int32) -> UInt16 {
  let b0 = buf[off + 0].to_uint()
  let b1 = buf[off + 1].to_uint()
  (b0 | (b1 << 8)).to_uint16()
}

///|
fn nbax_read_u32_le(buf : FixedArray[Byte], off : Int32) -> UInt32 {
  let b0 = buf[off + 0].to_uint()
  let b1 = buf[off + 1].to_uint()
  let b2 = buf[off + 2].to_uint()
  let b3 = buf[off + 3].to_uint()
  b0 | (b1 << 8) | (b2 << 16) | (b3 << 24)
}

///|
fn nbax_read_i32_le(buf : FixedArray[Byte], off : Int32) -> Int32 {
  nbax_read_u32_le(buf, off).reinterpret_as_int()
}

///|
fn nbax_read_u64_le(buf : FixedArray[Byte], off : Int32) -> UInt64 {
  let lo = nbax_read_u32_le(buf, off).to_uint64()
  let hi = nbax_read_u32_le(buf, off + 4).to_uint64()
  lo | (hi << 32)
}

///|
fn nbax_read_f32_le(buf : FixedArray[Byte], off : Int32) -> Float {
  Float::reinterpret_from_uint(nbax_read_u32_le(buf, off))
}

///|
fn nbax_push_utf16_le(pool : Array[Byte], s : String) -> (UInt32, UInt32) {
  let start_off = pool.length().reinterpret_as_uint()
  let cu_len = s.length()
  for i = 0; i < cu_len; i = i + 1 {
    let cu = s.code_unit_at(i).to_uint()
    pool.push((cu & 0xFFU).to_byte())
    pool.push(((cu >> 8) & 0xFFU).to_byte())
  }
  (start_off, cu_len.reinterpret_as_uint())
}

///|
fn nbax_decode_utf16_le(
  buf : FixedArray[Byte],
  byte_off : Int32,
  cu_len : Int32,
) -> String {
  if cu_len <= 0 {
    return ""
  }
  let sb = StringBuilder()
  let mut i = 0
  while i < cu_len {
    let u0 = nbax_read_u16_le(buf, byte_off + i * 2).to_int()
    if u0 >= 0xD800 && u0 <= 0xDBFF && i + 1 < cu_len {
      let u1 = nbax_read_u16_le(buf, byte_off + (i + 1) * 2).to_int()
      if u1 >= 0xDC00 && u1 <= 0xDFFF {
        let cp = 0x10000 + ((u0 - 0xD800) << 10) + (u1 - 0xDC00)
        sb.write_char(cp.unsafe_to_char())
        i = i + 2
        continue
      }
    }
    if u0 >= 0xD800 && u0 <= 0xDFFF {
      sb.write_char('\u{FFFD}')
    } else {
      sb.write_char(u0.unsafe_to_char())
    }
    i = i + 1
  }
  sb.to_string()
}

///|
/// Enforce the `nbax_max_nodes` (`174,761`) structural limit deterministically:
/// always retain the entire focused ancestor chain, then fill remaining budget in DFS order,
/// preserving strict `parent_idx < own_idx` DAG order.
pub fn truncate_ax_snapshot_nodes(
  snap : AxSnapshot,
  max_nodes~ : Int32 = nbax_max_nodes,
) -> AxSnapshot {
  let n = snap.nodes.length()
  if n <= max_nodes || max_nodes <= 0 {
    return snap
  }
  let keep = FixedArray::make(n, false)
  let mut kept = 0
  // 1. Always preserve the focused ancestor chain first.
  if snap.focused_idx >= 0 && snap.focused_idx < n {
    let mut cur = snap.focused_idx
    let mut steps = 0
    while cur >= 0 && cur < n && steps < n {
      if !keep[cur] {
        keep[cur] = true
        kept = kept + 1
      }
      let p = snap.nodes[cur].parent_idx
      if p >= cur {
        break
      }
      cur = p
      steps = steps + 1
    }
  }
  // 2. Fill remaining budget in DFS order (only keeping nodes whose parent is kept or -1).
  for i = 0; i < n && kept < max_nodes; i = i + 1 {
    if keep[i] {
      continue
    }
    let p = snap.nodes[i].parent_idx
    if p < 0 || (p < i && keep[p]) {
      keep[i] = true
      kept = kept + 1
    }
  }
  let remap = FixedArray::make(n, -1)
  let out : Array[AxSnapshotNode] = []
  for i = 0; i < n; i = i + 1 {
    if !keep[i] {
      continue
    }
    let old = snap.nodes[i]
    let new_parent = if old.parent_idx >= 0 && old.parent_idx < i {
      remap[old.parent_idx]
    } else {
      -1
    }
    // `TabPanel`/`ListBox`/`Tooltip`/`ErrorMessage` reuse row_index as an earlier-node
    // relationship; a dropped target degrades to -1 (no relationship).
    let row_index = match old.role {
      TabPanel | ListBox | Tooltip | ErrorMessage =>
        if old.row_index >= 0 && old.row_index < i {
          remap[old.row_index]
        } else {
          -1
        }
      _ => old.row_index
    }
    remap[i] = out.length()
    out.push({ ..old, parent_idx: new_parent, row_index, })
  }
  let new_focused = if snap.focused_idx >= 0 && snap.focused_idx < n {
    remap[snap.focused_idx]
  } else {
    -1
  }
  {
    frame_id: snap.frame_id,
    focused_idx: new_focused,
    nodes: out,
    tree_truncated: true,
  }
}

///|
/// Encode an `AxSnapshot` into frozen 72B `NBAX` v1 wire bytes (`docs/phase3-spec.md` §4.1.3).
/// - Strict algebraic cap: `<= 16 MiB` (`32B header + <= 12 MiB-64B records + <= 4 MiB pool`).
/// - Label sub-budget `<= 2 MiB`: focused ancestor chain allocated first, then DFS order;
///   overflow labels deterministically truncated on UTF-16 scalar boundaries with `str_truncated`.
/// - Value budget `>= 2 MiB` (all remaining pool bytes up to `4 MiB`):
///   `Empty (0)` | `Unchanged (2)` against `last_published_values` | `Inline (1)` (`<= 64 KiB`
///   and fits remaining pool) | `ExternalStore (3)` returned in `external_values`.
/// Aborts if an emitted (post-truncation) node holds a v2-only role: a v1 host never receives
/// roles 11..14 or the checked bit. A v5 `ErrorMessage` degrades to `StaticText` with no owner.
pub fn encode_nbax_v1(
  snap : AxSnapshot,
  rev : UInt32,
  last_published_values : Map[UInt64, String],
  label_subbudget_bytes~ : Int32 = nbax_label_subbudget_bytes,
  str_pool_max_bytes~ : Int32 = nbax_str_pool_max_bytes,
  max_inline_value_bytes~ : Int32 = nbax_max_inline_value_bytes,
) -> AxEncodedPacket {
  encode_nbax(
    snap, rev, last_published_values, nbax_version, label_subbudget_bytes, str_pool_max_bytes,
    max_inline_value_bytes,
  )
}

///|
/// Encode an `AxSnapshot` into `NBAX` v2 wire bytes: v1 layout plus checkable roles 11..14 and
/// `ax_node_flag_checked`. Only for hosts that advertise `shell_cap_nbax_v2`.
/// `is_focusable` supplies the accepted control flags by packed ID, independently of Press.
/// Aborts if an emitted node holds a v3-only role (15..20). A v5 `ErrorMessage` degrades to
/// `StaticText` with no owner.
pub fn encode_nbax_v2(
  snap : AxSnapshot,
  rev : UInt32,
  last_published_values : Map[UInt64, String],
  is_focusable~ : (UInt64) -> Bool = _ => false,
  label_subbudget_bytes~ : Int32 = nbax_label_subbudget_bytes,
  str_pool_max_bytes~ : Int32 = nbax_str_pool_max_bytes,
  max_inline_value_bytes~ : Int32 = nbax_max_inline_value_bytes,
) -> AxEncodedPacket {
  encode_nbax(
    snap,
    rev,
    last_published_values,
    nbax_version_v2,
    label_subbudget_bytes,
    str_pool_max_bytes,
    max_inline_value_bytes,
    is_focusable~,
  )
}

///|
/// Encode an `AxSnapshot` into `NBAX` v3 wire bytes: v2 plus roles 15..20, the
/// selected/expanded/active bits, and `TabPanel`/`ListBox` row_index relationships (an
/// earlier selected `Tab` / expanded `ComboBox`, else -1). Only for hosts that advertise
/// `shell_cap_nbax_v3`. `ax_node_flag_focusable` is emitted only on enabled roles 11..14, 16, 18
/// and `ax_node_flag_active` only on enabled `ListOption`s. A v5 `ErrorMessage` degrades to
/// `StaticText` with no owner.
pub fn encode_nbax_v3(
  snap : AxSnapshot,
  rev : UInt32,
  last_published_values : Map[UInt64, String],
  is_focusable~ : (UInt64) -> Bool = _ => false,
  label_subbudget_bytes~ : Int32 = nbax_label_subbudget_bytes,
  str_pool_max_bytes~ : Int32 = nbax_str_pool_max_bytes,
  max_inline_value_bytes~ : Int32 = nbax_max_inline_value_bytes,
) -> AxEncodedPacket {
  encode_nbax(
    snap,
    rev,
    last_published_values,
    nbax_version_v3,
    label_subbudget_bytes,
    str_pool_max_bytes,
    max_inline_value_bytes,
    is_focusable~,
  )
}

///|
/// Encode an `AxSnapshot` into `NBAX` v4 wire bytes: v3 plus the non-interactive roles
/// `Tooltip`, `Status` and `ModalDialog`, and the `Tooltip` row_index owner relationship (any
/// earlier node of role 1..20, else -1). Only for hosts that advertise `shell_cap_nbax_v4`.
/// Roles 21..23 are published with the enabled bit only: their value, press and settable
/// fields are dropped. Aborts if such a node is focused. A v5 `ErrorMessage` degrades to
/// `StaticText` with no owner, so a v4 host keeps the tree it had before v5.
pub fn encode_nbax_v4(
  snap : AxSnapshot,
  rev : UInt32,
  last_published_values : Map[UInt64, String],
  is_focusable~ : (UInt64) -> Bool = _ => false,
  label_subbudget_bytes~ : Int32 = nbax_label_subbudget_bytes,
  str_pool_max_bytes~ : Int32 = nbax_str_pool_max_bytes,
  max_inline_value_bytes~ : Int32 = nbax_max_inline_value_bytes,
) -> AxEncodedPacket {
  encode_nbax(
    snap,
    rev,
    last_published_values,
    nbax_version_v4,
    label_subbudget_bytes,
    str_pool_max_bytes,
    max_inline_value_bytes,
    is_focusable~,
  )
}

///|
/// Encode an `AxSnapshot` into `NBAX` v5 wire bytes: v4 plus the passive `ErrorMessage` role and
/// the `ax_node_flag_invalid` bit. Only for hosts that advertise `shell_cap_nbax_v5`.
/// `is_invalid` supplies the declared invalid controls by packed ID, outside `AxSnapshotNode`;
/// the bit is emitted only on the roles `ax_role_allows_invalid` accepts. An `ErrorMessage`
/// row_index naming anything but an earlier invalid control is published as -1.
pub fn encode_nbax_v5(
  snap : AxSnapshot,
  rev : UInt32,
  last_published_values : Map[UInt64, String],
  is_focusable~ : (UInt64) -> Bool = _ => false,
  is_invalid~ : (UInt64) -> Bool = _ => false,
  label_subbudget_bytes~ : Int32 = nbax_label_subbudget_bytes,
  str_pool_max_bytes~ : Int32 = nbax_str_pool_max_bytes,
  max_inline_value_bytes~ : Int32 = nbax_max_inline_value_bytes,
) -> AxEncodedPacket {
  encode_nbax(
    snap,
    rev,
    last_published_values,
    nbax_version_v5,
    label_subbudget_bytes,
    str_pool_max_bytes,
    max_inline_value_bytes,
    is_focusable~,
    is_invalid~,
  )
}

///|
/// Encode an `AxSnapshot` into `NBAX` v6 wire bytes: v5 plus roles 25..36. Only for hosts that
/// advertise `shell_cap_nbax_v6`. Press, settable and focusable are dropped from a new role that
/// cannot carry them and its row_index is clamped to the range the role gives it. Aborts if a
/// passive node is focused. Below v6 each new role is published as the v1 role it falls back to.
pub fn encode_nbax_v6(
  snap : AxSnapshot,
  rev : UInt32,
  last_published_values : Map[UInt64, String],
  is_focusable~ : (UInt64) -> Bool = _ => false,
  is_invalid~ : (UInt64) -> Bool = _ => false,
  label_subbudget_bytes~ : Int32 = nbax_label_subbudget_bytes,
  str_pool_max_bytes~ : Int32 = nbax_str_pool_max_bytes,
  max_inline_value_bytes~ : Int32 = nbax_max_inline_value_bytes,
) -> AxEncodedPacket {
  encode_nbax(
    snap,
    rev,
    last_published_values,
    nbax_version_v6,
    label_subbudget_bytes,
    str_pool_max_bytes,
    max_inline_value_bytes,
    is_focusable~,
    is_invalid~,
  )
}

///|
/// Roles that publish no more than the enabled bit and, for `ProgressBar`, a value.
fn ax_role_is_passive(role : UInt32) -> Bool {
  (role > ax_role_max_v3 && role <= ax_role_max_v5) ||
  (role >= ax_role_progress_bar && role <= ax_role_heading)
}

///|
/// The v1 role that stands in for a v6 one in older packets, `None` for every older role.
fn AxRole::before_v6(self : AxRole) -> AxRole? {
  match self {
    Link | ToggleButton(_) | Disclosure(_) => Some(Button)
    Slider | ProgressBar | Separator | Toolbar | MenuBar | Image => Some(Group)
    Heading => Some(StaticText)
    Tree => Some(List)
    TreeItem(..) => Some(Row)
    _ => None
  }
}

///|
fn AxSnapshotNode::before_v6(self : AxSnapshotNode) -> AxSnapshotNode {
  guard self.role.before_v6() is Some(role) else { return self }
  let passive = ax_role_is_passive(self.role.to_u32())
  {
    ..self,
    role,
    row_index: -1,
    pressable: self.pressable && !passive,
    settable: false,
  }
}

///|
/// The row_index a v6 role publishes for a declared one.
fn ax_v6_row_index(role : UInt32, declared : Int32) -> Int32 {
  if role == ax_role_heading || role == ax_role_tree_item {
    declared.max(1)
  } else if role == ax_role_slider {
    declared.clamp(min=0, max=ax_range_max)
  } else if role == ax_role_progress_bar {
    declared.clamp(min=-1, max=ax_range_max)
  } else {
    -1
  }
}

///|
/// Roles whose row_index names an earlier related node instead of a position.
fn ax_role_row_is_link(role : UInt32) -> Bool {
  role == ax_role_tab_panel ||
  role == ax_role_list_box ||
  role == ax_role_tooltip ||
  role == ax_role_error_message
}

///|
pub fn ax_can_report_focus(role : UInt32) -> Bool {
  (role > ax_role_max_v1 && role <= ax_role_max_v2) ||
  role == ax_role_tab ||
  role == ax_role_combo_box ||
  (ax_v6_role_mask(role) & ax_node_flag_focusable) != 0U
}

///|
fn encode_nbax(
  snap : AxSnapshot,
  rev : UInt32,
  last_published_values : Map[UInt64, String],
  version : UInt16,
  label_subbudget_bytes : Int32,
  str_pool_max_bytes : Int32,
  max_inline_value_bytes : Int32,
  is_focusable~ : (UInt64) -> Bool = _ => false,
  is_invalid~ : (UInt64) -> Bool = _ => false,
) -> AxEncodedPacket {
  let clean_rev : UInt32 = {
    let masked = rev & nbax_rev_mask
    if masked == 0U {
      1U
    } else {
      masked
    }
  }
  let capped = {
    let capped = truncate_ax_snapshot_nodes(snap)
    if version >= nbax_version_v6 {
      capped
    } else {
      { ..capped, nodes: capped.nodes.map(AxSnapshotNode::before_v6), }
    }
  }
  let n = capped.nodes.length()
  let mut str_truncated = false

  // Build focused ancestor chain priority flags for label allocation.
  let is_focused_chain = FixedArray::make(n, false)
  if capped.focused_idx >= 0 && capped.focused_idx < n {
    let mut cur = capped.focused_idx
    let mut steps = 0
    while cur >= 0 && cur < n && steps < n {
      is_focused_chain[cur] = true
      let p = capped.nodes[cur].parent_idx
      if p >= cur {
        break
      }
      cur = p
      steps = steps + 1
    }
  }

  let pool : Array[Byte] = []
  let label_offs = FixedArray::make(n, 0U)
  let label_cus = FixedArray::make(n, 0U)
  let mut label_bytes_used : Int32 = 0
  let max_lbl_bytes = if label_subbudget_bytes > str_pool_max_bytes {
    str_pool_max_bytes
  } else if label_subbudget_bytes < 0 {
    0
  } else {
    label_subbudget_bytes
  }

  // Pass 1a: allocate labels for focused ancestor chain first.
  for pass = 0; pass < 2; pass = pass + 1 {
    for i = 0; i < n; i = i + 1 {
      let in_chain = is_focused_chain[i]
      if (pass == 0 && !in_chain) || (pass == 1 && in_chain) {
        continue
      }
      let raw_lbl = capped.nodes[i].label
      if raw_lbl.length() == 0 {
        continue
      }
      let (clamped, did_clamp) = ax_truncate_utf16(raw_lbl, nbax_max_label_cu)
      if did_clamp {
        str_truncated = true
      }
      let rem_bytes = max_lbl_bytes - label_bytes_used
      let rem_cu = if rem_bytes > 0 { rem_bytes / 2 } else { 0 }
      let (fitted, did_fit_trunc) = ax_truncate_utf16(clamped, rem_cu)
      if did_fit_trunc {
        str_truncated = true
      }
      if fitted.length() > 0 {
        let (off, cu) = nbax_push_utf16_le(pool, fitted)
        label_offs[i] = off
        label_cus[i] = cu
        label_bytes_used = label_bytes_used + fitted.length() * 2
      }
    }
  }

  // Pass 2: allocate values against last_published_values baseline and remaining pool budget.
  let val_modes = FixedArray::make(n, ax_value_mode_empty)
  let val_offs = FixedArray::make(n, 0U)
  let val_cus = FixedArray::make(n, 0U)
  let val_totals = FixedArray::make(n, 0U)
  let external_values : Array[(UInt64, String)] = []
  let next_published_values : Map[UInt64, String] = Map([])
  let mut external_cu_used : Int64 = 0L

  for i = 0; i < n; i = i + 1 {
    let nd = capped.nodes[i]
    let raw_vlen = nd.value.length()
    let role_code = nd.role.to_u32()
    if raw_vlen == 0 ||
      (ax_role_is_passive(role_code) && role_code != ax_role_progress_bar) {
      val_modes[i] = ax_value_mode_empty
      val_totals[i] = 0U
      continue
    }
    // Enforce per-field ExternalStore cap (16 MiB = 8,388,608 CU) before baseline comparison
    // so unchanged oversize fields still hit Unchanged consistently across frames.
    let (eff_val, did_field_trunc) = if raw_vlen > nbax_max_external_value_cu {
      ax_truncate_utf16(nd.value, nbax_max_external_value_cu)
    } else {
      (nd.value, false)
    }
    if did_field_trunc {
      str_truncated = true
    }
    let vlen = eff_val.length()
    if vlen == 0 {
      val_modes[i] = ax_value_mode_empty
      val_totals[i] = 0U
      continue
    }
    match last_published_values.get(nd.packed_id) {
      Some(prev_v) if prev_v == eff_val => {
        val_modes[i] = ax_value_mode_unchanged
        val_totals[i] = vlen.reinterpret_as_uint()
        next_published_values[nd.packed_id] = eff_val
        continue
      }
      _ => ()
    }
    let vbytes = vlen * 2
    if vbytes <= max_inline_value_bytes &&
      pool.length() + vbytes <= str_pool_max_bytes {
      let (off, cu) = nbax_push_utf16_le(pool, eff_val)
      val_modes[i] = ax_value_mode_inline
      val_offs[i] = off
      val_cus[i] = cu
      val_totals[i] = vlen.reinterpret_as_uint()
      next_published_values[nd.packed_id] = eff_val
    } else {
      let rem_win_cu = nbax_max_external_window_cu.to_int64() - external_cu_used
      if rem_win_cu <= 0L {
        // Window staging budget exhausted: degrade this field cleanly to Empty + str_truncated
        // so the rest of the accessible tree publishes cleanly.
        val_modes[i] = ax_value_mode_empty
        val_totals[i] = 0U
        str_truncated = true
      } else {
        let cap_cu = if rem_win_cu < vlen.to_int64() {
          rem_win_cu.to_int()
        } else {
          vlen
        }
        let (staged_val, did_win_trunc) = ax_truncate_utf16(eff_val, cap_cu)
        if did_win_trunc {
          str_truncated = true
        }
        let slen = staged_val.length()
        if slen == 0 {
          val_modes[i] = ax_value_mode_empty
          val_totals[i] = 0U
        } else {
          val_modes[i] = ax_value_mode_external
          val_totals[i] = slen.reinterpret_as_uint()
          external_cu_used = external_cu_used + slen.to_int64()
          external_values.push((nd.packed_id, staged_val))
          next_published_values[nd.packed_id] = staged_val
        }
      }
    }
  }

  let str_pool_off = nbax_header_bytes + n * nbax_record_bytes
  let total_bytes = str_pool_off + pool.length()
  let out = FixedArray::make(total_bytes, b'\x00')

  // 32B Header (LE)
  nbax_write_u32_le(out, 0, nbax_magic)
  nbax_write_u16_le(out, 4, version)
  nbax_write_u16_le(out, 6, nbax_header_bytes.to_uint16())
  nbax_write_u32_le(out, 8, capped.frame_id)
  nbax_write_i32_le(out, 12, capped.focused_idx)
  nbax_write_u32_le(out, 16, n.reinterpret_as_uint())
  nbax_write_u32_le(out, 20, str_pool_off.reinterpret_as_uint())
  nbax_write_u32_le(out, 24, total_bytes.reinterpret_as_uint())
  let mut rev_flags = clean_rev
  if capped.tree_truncated {
    rev_flags = rev_flags | nbax_rev_flag_tree_truncated
  }
  if str_truncated {
    rev_flags = rev_flags | nbax_rev_flag_str_truncated
  }
  nbax_write_u32_le(out, 28, rev_flags)

  // N x 72B Node Records (LE)
  let wire_roles = FixedArray::make(n, 0U)
  let wire_flags = FixedArray::make(n, 0U)
  for i = 0; i < n; i = i + 1 {
    let nd = capped.nodes[i]
    let base = nbax_header_bytes + i * nbax_record_bytes
    let declared_role = match nd.role {
      None => AxRole::Group.to_u32()
      r => r.to_u32()
    }
    // Below v5 an error message is published as the static text it already was: neither its owner
    // relationship nor the invalid bit can be expressed, so a v1..v4 host sees byte for byte the
    // tree it saw before NBAX v5 existed, instead of a tree this encoder refuses to produce.
    let degrade_error = declared_role == ax_role_error_message &&
      version < nbax_version_v5
    let role_u32 = if degrade_error {
      AxRole::StaticText.to_u32()
    } else {
      declared_role
    }
    let rx = @nb.sanitize_float(nd.rect.x)
    let ry = @nb.sanitize_float(nd.rect.y)
    let rw_raw = @nb.sanitize_float(nd.rect.w)
    let rh_raw = @nb.sanitize_float(nd.rect.h)
    let rw : Float = if rw_raw < 0.0 { 0.0 } else { rw_raw }
    let rh : Float = if rh_raw < 0.0 { 0.0 } else { rh_raw }

    let total_cu_i = val_totals[i].reinterpret_as_int()
    let safe_sel_s = if nd.sel_start < 0 {
      0
    } else if nd.sel_start > total_cu_i {
      total_cu_i
    } else {
      nd.sel_start
    }
    let safe_sel_l = if nd.sel_len < 0 {
      0
    } else if safe_sel_s + nd.sel_len > total_cu_i {
      total_cu_i - safe_sel_s
    } else {
      nd.sel_len
    }

    let mut flags : UInt32 = (val_modes[i] & 3U) << 4
    if nd.enabled {
      flags = flags | ax_node_flag_enabled
    }
    if nd.focused {
      flags = flags | ax_node_flag_focused
    }
    // Read from the declared role so a degraded error message stays as passive as it is under v5.
    let passive = ax_role_is_passive(declared_role)
    if nd.pressable && !passive {
      flags = flags | ax_node_flag_press
    }
    if nd.settable && !passive && (nd.enabled || role_u32 <= ax_role_max_v5) {
      flags = flags | ax_node_flag_settable
    }
    let mut state = nd.role.wire_state_flags()
    if !nd.enabled {
      state = state & ax_node_flag_active.lnot()
    }
    flags = flags | state
    if ax_can_report_focus(role_u32) && nd.enabled && is_focusable(nd.packed_id) {
      flags = flags | ax_node_flag_focusable
    }
    // Only v5 and later carry the invalid bit, and only on a role that can be invalid: a declaration
    // left on any other node is dropped instead of aborting the whole tree.
    if version >= nbax_version_v5 &&
      ax_role_allows_invalid(role_u32) &&
      is_invalid(nd.packed_id) {
      flags = flags | ax_node_flag_invalid
    }
    // Focus is kept: the header still names this node, so dropping the bit would contradict it.
    if role_u32 > ax_role_max_v5 {
      flags = flags & (ax_v6_role_mask(role_u32) | ax_node_flag_focused)
    }
    if !nbax_valid_role_flags(version, role_u32, flags) {
      abort(
        "nbax: role \{role_u32} with flags \{flags} is not valid for NBAX v\{version}",
      )
    }
    // `TabPanel`/`ListBox`/`Tooltip`/`ErrorMessage` carry a relationship, never a positional row
    // index; an unusable target (dropped, later, wrong role, or no longer
    // selected/expanded/invalid) is published as -1.
    let row_index = if degrade_error {
      -1
    } else if ax_role_row_is_link(role_u32) {
      let idx = nd.row_index
      let (target_role, target_flags) = if idx >= 0 && idx < i {
        (wire_roles[idx], wire_flags[idx])
      } else {
        (0U, 0U)
      }
      if nbax_valid_relation(role_u32, idx, i, target_role, target_flags) {
        idx
      } else {
        -1
      }
    } else if role_u32 > ax_role_max_v5 {
      ax_v6_row_index(role_u32, nd.row_index)
    } else {
      nd.row_index
    }
    wire_roles[i] = role_u32
    wire_flags[i] = flags

    nbax_write_u64_le(out, base + 0, nd.packed_id)
    nbax_write_i32_le(out, base + 8, nd.parent_idx)
    nbax_write_u32_le(out, base + 12, role_u32)
    nbax_write_f32_le(out, base + 16, rx)
    nbax_write_f32_le(out, base + 20, ry)
    nbax_write_f32_le(out, base + 24, rw)
    nbax_write_f32_le(out, base + 28, rh)
    nbax_write_u32_le(out, base + 32, label_offs[i])
    nbax_write_u32_le(out, base + 36, label_cus[i])
    nbax_write_u32_le(out, base + 40, val_offs[i])
    nbax_write_u32_le(out, base + 44, val_cus[i])
    nbax_write_i32_le(out, base + 48, safe_sel_s)
    nbax_write_i32_le(out, base + 52, safe_sel_l)
    nbax_write_u32_le(out, base + 56, flags)
    nbax_write_i32_le(out, base + 60, row_index)
    // Step sizes out of range are unknown ones.
    let row_count = if nbax_valid_steps(role_u32, nd.row_count) {
      nd.row_count
    } else {
      0
    }
    nbax_write_i32_le(out, base + 64, row_count)
    nbax_write_u32_le(out, base + 68, val_totals[i])
  }

  for j = 0; j < pool.length(); j = j + 1 {
    out[str_pool_off + j] = pool[j]
  }

  {
    bytes: out,
    rev: clean_rev,
    external_values,
    next_published_values,
    tree_truncated: capped.tree_truncated,
    str_truncated,
  }
}

///|
/// Strict `NBAX` v1 decoder/validator bijectively matching native `nb_host_window_publish_ax_snapshot`.
pub fn decode_nbax_v1(bytes : FixedArray[Byte]) -> Result[DecodedNbax, String] {
  decode_nbax(bytes, nbax_version)
}

///|
/// Strict `NBAX` v2 decoder: accepts only version 2, roles 1..14, node flags within
/// `ax_node_mask_v2`, and `ax_node_flag_checked` only on `CheckBox`/`RadioButton`/`Switch`.
pub fn decode_nbax_v2(bytes : FixedArray[Byte]) -> Result[DecodedNbax, String] {
  decode_nbax(bytes, nbax_version_v2)
}

///|
/// Strict `NBAX` v3 decoder: accepts only version 3, roles 1..20 and node flags matching
/// `nb_ax_valid_role_flags`, and requires every `TabPanel`/`ListBox` row_index to be -1 or an
/// earlier selected `Tab` / expanded `ComboBox` (`nb_ax_valid_relation`).
pub fn decode_nbax_v3(bytes : FixedArray[Byte]) -> Result[DecodedNbax, String] {
  decode_nbax(bytes, nbax_version_v3)
}

///|
/// Strict `NBAX` v4 decoder: v3 rules plus roles 21..23 with node flags 0 or 1 only, and every
/// `Tooltip` row_index -1 or an earlier node of role 1..20 (`nb_ax_valid_relation`).
pub fn decode_nbax_v4(bytes : FixedArray[Byte]) -> Result[DecodedNbax, String] {
  decode_nbax(bytes, nbax_version_v4)
}

///|
/// Strict `NBAX` v5 decoder: v4 rules plus role 24 with node flags 0 or 1 only,
/// `ax_node_flag_invalid` solely on the roles `ax_role_allows_invalid` accepts, and every
/// `ErrorMessage` row_index -1 or an earlier invalid control (`nb_ax_valid_relation`).
pub fn decode_nbax_v5(bytes : FixedArray[Byte]) -> Result[DecodedNbax, String] {
  decode_nbax(bytes, nbax_version_v5)
}

///|
/// Strict `NBAX` v6 decoder: v5 rules plus roles 25..36 with the node flags and row_index range
/// each one allows, and `ax_node_flag_expandable` solely on `TreeItem`.
pub fn decode_nbax_v6(bytes : FixedArray[Byte]) -> Result[DecodedNbax, String] {
  decode_nbax(bytes, nbax_version_v6)
}

///|
fn decode_nbax(
  bytes : FixedArray[Byte],
  expected_version : UInt16,
) -> Result[DecodedNbax, String] {
  if !nbax_valid_version(expected_version) {
    abort("nbax: unknown expected version \{expected_version}")
  }
  let len = bytes.length()
  if len < nbax_header_bytes || len > nbax_max_total_bytes {
    return Err("nbax: invalid packet length")
  }
  let magic = nbax_read_u32_le(bytes, 0)
  if magic != nbax_magic {
    return Err("nbax: bad magic")
  }
  let version = nbax_read_u16_le(bytes, 4)
  if version != expected_version {
    return Err("nbax: unsupported version")
  }
  let hdr_bytes = nbax_read_u16_le(bytes, 6).to_int()
  if hdr_bytes != nbax_header_bytes {
    return Err("nbax: bad header size")
  }
  let frame_id = nbax_read_u32_le(bytes, 8)
  let focused_idx = nbax_read_i32_le(bytes, 12)
  let node_count_u = nbax_read_u32_le(bytes, 16)
  let str_pool_off_u = nbax_read_u32_le(bytes, 20)
  let total_bytes_u = nbax_read_u32_le(bytes, 24)
  let rev_flags = nbax_read_u32_le(bytes, 28)

  if node_count_u > nbax_max_nodes.reinterpret_as_uint() {
    return Err("nbax: node_count exceeds 174,761")
  }
  let node_count = node_count_u.reinterpret_as_int()
  let expected_pool_off = nbax_header_bytes.to_int64() +
    node_count.to_int64() * nbax_record_bytes.to_int64()
  if str_pool_off_u.to_int64() != expected_pool_off ||
    (str_pool_off_u & 7U) != 0U {
    return Err("nbax: invalid str_pool_off")
  }
  if total_bytes_u.to_int64() != len.to_int64() ||
    total_bytes_u < str_pool_off_u {
    return Err("nbax: invalid total_bytes")
  }
  let pool_bytes = (total_bytes_u - str_pool_off_u).reinterpret_as_int()
  if pool_bytes > nbax_str_pool_max_bytes || (pool_bytes & 1) != 0 {
    return Err("nbax: invalid string pool length")
  }
  if focused_idx < -1 || focused_idx >= node_count {
    return Err("nbax: focused_idx out of range")
  }
  let rev = rev_flags & nbax_rev_mask
  if rev == 0U {
    return Err("nbax: zero snapshot revision")
  }

  let pool_base = str_pool_off_u.reinterpret_as_int()
  let seen_ids : Map[UInt64, Bool] = Map([])
  let nodes : Array[DecodedNbaxNode] = []
  let mut focused_flag_count = 0
  let mut focused_flag_idx = -1
  for i = 0; i < node_count; i = i + 1 {
    let base = nbax_header_bytes + i * nbax_record_bytes
    let packed_id = nbax_read_u64_le(bytes, base + 0)
    if packed_id == 0UL || seen_ids.contains(packed_id) {
      return Err("nbax: zero or duplicate packed_id")
    }
    seen_ids[packed_id] = true
    let parent_idx = nbax_read_i32_le(bytes, base + 8)
    if parent_idx < -1 || parent_idx >= i {
      return Err("nbax: parent_idx violates DAG order")
    }
    let role_u = nbax_read_u32_le(bytes, base + 12)
    let x = nbax_read_f32_le(bytes, base + 16)
    let y = nbax_read_f32_le(bytes, base + 20)
    let w = nbax_read_f32_le(bytes, base + 24)
    let h = nbax_read_f32_le(bytes, base + 28)
    if x != x ||
      y != y ||
      w != w ||
      h != h ||
      x.is_inf() ||
      y.is_inf() ||
      w.is_inf() ||
      h.is_inf() ||
      w < 0.0 ||
      h < 0.0 {
      return Err("nbax: non-finite or negative rect")
    }
    let label_off = nbax_read_u32_le(bytes, base + 32)
    let label_cu = nbax_read_u32_le(bytes, base + 36)
    let value_off = nbax_read_u32_le(bytes, base + 40)
    let value_cu = nbax_read_u32_le(bytes, base + 44)
    let sel_start = nbax_read_i32_le(bytes, base + 48)
    let sel_len = nbax_read_i32_le(bytes, base + 52)
    let flags = nbax_read_u32_le(bytes, base + 56)
    let row_index = nbax_read_i32_le(bytes, base + 60)
    let row_count = nbax_read_i32_le(bytes, base + 64)
    let value_total_cu = nbax_read_u32_le(bytes, base + 68)

    if !nbax_valid_role_flags(expected_version, role_u, flags) {
      return Err("nbax: invalid role or node flags")
    }
    let role = match AxRole::from_u32(role_u) {
      Some(r) =>
        r.with_states(
          flags, ax_node_flag_checked, ax_node_flag_selected, ax_node_flag_expanded,
          ax_node_flag_active, ax_node_flag_expandable,
        )
      None => return Err("nbax: invalid role")
    }
    let (target_role, target_flags) = if row_index >= 0 && row_index < i {
      (nodes[row_index].role.to_u32(), nodes[row_index].flags)
    } else {
      (0U, 0U)
    }
    if !nbax_valid_relation(role_u, row_index, i, target_role, target_flags) {
      return Err("nbax: invalid row_index relationship")
    }
    if !nbax_valid_steps(role_u, row_count) {
      return Err("nbax: invalid slider steps")
    }
    if (flags & ax_node_flag_focused) != 0U {
      focused_flag_count = focused_flag_count + 1
      focused_flag_idx = i
    }
    if label_cu > nbax_max_label_cu.reinterpret_as_uint() ||
      (label_off & 1U) != 0U ||
      label_off.to_int64() + label_cu.to_int64() * 2L > pool_bytes.to_int64() {
      return Err("nbax: label out of bounds")
    }
    let value_mode = (flags >> 4) & 3U
    let inline_value = if value_mode == ax_value_mode_empty {
      if value_off != 0U || value_cu != 0U || value_total_cu != 0U {
        return Err("nbax: non-zero fields for Empty value")
      }
      ""
    } else if value_mode == ax_value_mode_inline {
      if (value_off & 1U) != 0U ||
        value_cu != value_total_cu ||
        value_cu.to_int64() * 2L > nbax_max_inline_value_bytes.to_int64() ||
        value_off.to_int64() + value_cu.to_int64() * 2L > pool_bytes.to_int64() {
        return Err("nbax: inline value out of bounds")
      }
      nbax_decode_utf16_le(
        bytes,
        pool_base + value_off.reinterpret_as_int(),
        value_cu.reinterpret_as_int(),
      )
    } else {
      if value_off != 0U || value_cu != 0U || value_total_cu == 0U {
        return Err("nbax: invalid Unchanged/ExternalStore value fields")
      }
      ""
    }
    if sel_start < 0 ||
      sel_len < 0 ||
      sel_start.to_int64() + sel_len.to_int64() > value_total_cu.to_int64() {
      return Err("nbax: selection out of bounds")
    }
    let label = nbax_decode_utf16_le(
      bytes,
      pool_base + label_off.reinterpret_as_int(),
      label_cu.reinterpret_as_int(),
    )
    nodes.push({
      packed_id,
      parent_idx,
      role,
      rect: @nb.Rect::new(x, y, w, h),
      label,
      value_mode,
      inline_value,
      value_total_cu,
      sel_start,
      sel_len,
      flags,
      row_index,
      row_count,
    })
  }

  if focused_idx == -1 {
    if focused_flag_count != 0 {
      return Err("nbax: focused node flag set when header focused_idx == -1")
    }
  } else if focused_flag_count != 1 || focused_flag_idx != focused_idx {
    return Err("nbax: header focused_idx mismatches node focused flags")
  }

  Ok({
    frame_id,
    focused_idx,
    rev,
    tree_truncated: (rev_flags & nbax_rev_flag_tree_truncated) != 0U,
    str_truncated: (rev_flags & nbax_rev_flag_str_truncated) != 0U,
    nodes,
  })
}
