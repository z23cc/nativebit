///|
pub using @host {
  type AxPosition,
  type AxCell,
  type AxRange,
  type AxCurrent,
  type AxCheck,
  type AxSort,
}

///|
/// NBAX v7 for the fine-grained frontend: the accessibility tree of the
/// last accepted frame, encoded straight from the `Scene`, the driver's managed
/// fields and accepted action table, and an annotation table — with no
/// `element::Runtime`.
///
/// The wire format is `packages/nativebit/host/ax_packet.mbt`'s, byte for byte: a 32 B
/// header, 72 B records, role extensions and a UTF-16LE string pool; packed ids are the
/// engine's `(gen << 32) | idx`. Only the desktop Text v1 sink stages external values.
///
/// A secret field is published as a text field whose value is its mask;
/// its plaintext never reaches the packet. NBAX has no "protected" bit.

///|
/// One item of a `Tree`. `level` is 1-based; `expanded` is `None` for a leaf.
#derive(Eq, Debug)
pub(all) struct AxTreeItem {
  position : AxPosition?
  level : Int32
  selected : Bool
  active : Bool
  expanded : Bool?
}

///|
/// Roles and their associated NBAX v7 state.
#derive(Eq, Debug)
pub(all) enum AxRole {
  Group
  Button
  TextField
  TextArea
  StaticText
  List
  Row
  Menu
  MenuItem
  /// Non-modal dialog (NBAX v1).
  Dialog
  /// Checked.
  CheckBox(Bool)
  MixedCheckBox
  RadioGroup
  /// Checked.
  RadioButton(Bool)
  /// On.
  Switch(Bool)
  TabList
  /// Selected.
  Tab(Bool)
  /// Names its tab through `set_ax_owner`; published while that tab is selected.
  TabPanel
  /// Expanded.
  ComboBox(Bool)
  /// Names its combo box through `set_ax_owner`; published while it is expanded.
  ListBox
  /// Selected, active.
  ListOption(Bool, Bool)
  Status
  /// Error text naming its invalid control (`set_ax_error_message`).
  ErrorMessage
  Tooltip
  ModalDialog
  Link
  /// Pressed.
  ToggleButton(Bool)
  /// Open. A button that shows or hides content; answers `on_ax_expand`, `on_action` or both.
  Disclosure(Bool)
  RequiredDisclosure
  GridRow(Int32, Bool, Bool)
  /// Position, `0.0` to `1.0`; the value annotation says it in words. Answers
  /// `on_ax_step` and `on_ax_set_range`.
  Slider(Float)
  /// Position, `0.0` to `1.0`, or `None` while it is not known.
  ProgressBar(Float?)
  Separator
  Toolbar
  MenuBar
  Image
  /// Level, 1-based.
  Heading(Int32)
  Tree
  TreeItem(AxTreeItem)
  ListItem(AxPosition)
  MenuEntry(AxPosition)
  TabItem(Bool, AxPosition)
  NavItem(Bool, AxPosition)
  CalendarDay(Bool, Bool, AxPosition, Bool)
  OptionItem(Bool, Bool, AxPosition)
  CurrentLink(AxCurrent)
  CurrentButton(AxCurrent)
  CurrentText(AxCurrent)
  Grid(Int32, Int32)
  Table(Int32, Int32)
  TableRow(Int32, Bool)
  ColumnHeader(AxCell, AxSort)
  RowHeader(AxCell)
  Cell(AxCell, Bool)
  MenuCheck(AxCheck, AxPosition)
  MenuRadio(Bool, AxPosition)
  SpinButton(AxRange)
}

///|
fn AxRole::code(self : AxRole) -> UInt32 {
  match self {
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
    CheckBox(_) | MixedCheckBox => 11U
    RadioGroup => 12U
    RadioButton(_) => 13U
    Switch(_) => 14U
    TabList => 15U
    Tab(_) => 16U
    TabPanel => 17U
    ComboBox(_) => 18U
    ListBox => 19U
    ListOption(_, _) => 20U
    Status => 22U
    ErrorMessage => 24U
    Tooltip => 21U
    ModalDialog => 23U
    Link => 25U
    ToggleButton(_) => 26U
    Disclosure(_) | RequiredDisclosure => 27U
    Slider(_) => 28U
    ProgressBar(_) => 29U
    Separator => 30U
    Toolbar => 31U
    MenuBar => 32U
    Image => 33U
    Heading(_) => 34U
    Tree => 35U
    TreeItem(_) => 36U
    ListItem(_) => 7U
    MenuEntry(_) => 9U
    NavItem(_, _) | TabItem(_, _) => 16U
    CalendarDay(_, _, _, _) | OptionItem(_, _, _) => 20U
    CurrentLink(_) => 25U
    CurrentButton(_) => 2U
    CurrentText(_) => 5U
    Grid(_, _) => @host.AX_ROLE_GRID
    Table(_, _) => @host.AX_ROLE_TABLE
    GridRow(_, _, _) | TableRow(_, _) => @host.AX_ROLE_TABLE_ROW
    ColumnHeader(_, _) => @host.AX_ROLE_COLUMN_HEADER
    RowHeader(_) => @host.AX_ROLE_ROW_HEADER
    Cell(_, _) => @host.AX_ROLE_CELL
    MenuCheck(_, _) => @host.AX_ROLE_MENU_CHECK
    MenuRadio(_, _) => @host.AX_ROLE_MENU_RADIO
    SpinButton(_) => @host.AX_ROLE_SPIN_BUTTON
  }
}

///|
/// Roles that carry only the enabled bit and, for a `ProgressBar`, a value.
fn AxRole::is_passive(self : AxRole) -> Bool {
  self
  is (Status
  | ErrorMessage
  | Tooltip
  | Dialog
  | ModalDialog
  | ProgressBar(_)
  | Separator
  | Toolbar
  | MenuBar
  | Image
  | Heading(_))
}

///|
/// A `0.0` to `1.0` position in the wire's basis points; NaN is the start.
fn ax_basis_points(v : Float) -> Int32 {
  if v >= 1.0 {
    10000
  } else if v > 0.0 {
    (v * 10000.0 + 0.5).to_int()
  } else {
    0
  }
}

///|
/// Controls whose value can be rejected: the invalid bit and an error
/// message owner are meaningful only on these.
fn AxRole::allows_invalid(self : AxRole) -> Bool {
  self
  is (SpinButton(_)
  | TextField
  | TextArea
  | CheckBox(_)
  | MixedCheckBox
  | RadioButton(_)
  | Switch(_)
  | ComboBox(_))
}

///|
/// The state bits a role carries on the wire.
fn AxRole::state_flags(self : AxRole, enabled : Bool) -> UInt32 {
  match self {
    CheckBox(true) | RadioButton(true) | Switch(true) | ToggleButton(true) =>
      FLAG_CHECKED
    CurrentLink(c) | CurrentButton(c) | CurrentText(c) => c.flags()
    MixedCheckBox | MenuCheck(Mixed, _) => @host.AX_NODE_MIXED
    MenuCheck(On, _) | MenuRadio(true, _) => FLAG_CHECKED
    NavItem(true, _) => FLAG_SELECTED | 0x4000U
    CalendarDay(sel, active, _, today) =>
      ListOption(sel, active).state_flags(enabled) |
      (if today { 0xC000U } else { 0U })
    OptionItem(selected, active, _) =>
      ListOption(selected, active).state_flags(enabled)
    Tab(true) | TabItem(true, _) | TableRow(_, true) | Cell(_, true) =>
      FLAG_SELECTED
    GridRow(_, sel, active) => ListOption(sel, active).state_flags(enabled)
    ComboBox(true) | Disclosure(true) | RequiredDisclosure => FLAG_EXPANDED
    ListOption(selected, active) =>
      (if selected { FLAG_SELECTED } else { 0U }) |
      (if active && enabled { FLAG_ACTIVE } else { 0U })
    TreeItem({ selected, active, expanded, .. }) =>
      ListOption(selected, active).state_flags(enabled) |
      (match expanded {
        Some(true) => FLAG_EXPANDABLE | FLAG_EXPANDED
        Some(false) => FLAG_EXPANDABLE
        None => 0U
      })
    _ => 0U
  }
}

///|
/// Roles that publish the focusable bit while enabled.
fn AxRole::publishes_focusable(self : AxRole) -> Bool {
  self
  is (CheckBox(_)
  | MixedCheckBox
  | RadioGroup
  | RadioButton(_)
  | Switch(_)
  | Tab(_)
  | NavItem(_, _)
  | TabItem(_, _)
  | CurrentLink(_)
  | Grid(_, _)
  | GridRow(_, _, _)
  | TableRow(_, _)
  | ColumnHeader(_, _)
  | Cell(_, _)
  | MenuCheck(_, _)
  | MenuRadio(_, _)
  | SpinButton(_)
  | ComboBox(_)
  | Link
  | ToggleButton(_)
  | Disclosure(_)
  | Slider(_)
  | Tree
  | TreeItem(_))
}

///|
/// Roles whose `row_index` names the earlier node `set_ax_owner` chose.
fn AxRole::links_owner(self : AxRole) -> Bool {
  self is (ErrorMessage | TabPanel | ListBox | Tooltip)
}

///|
/// What the host declared about one node.
priv struct AxNote {
  mut named : (() -> Bool)?
  mut actions : Bool
  mut shortcut : String
  mut placeholder : String
  mut announced : String
  mut serial : Int32
  mut role : AxRole?
  mut label : String
  /// The value of a node that is not a field, a combo box's choice say.
  mut value : String
  mut invalid : Bool
  /// Engine-packed id of the control an `ErrorMessage` describes, `0` for
  /// none.
  mut owner : UInt64
  /// Left out of the AX tree, with its subtree, while input still reaches it.
  mut ax_hidden : Bool
}

///|
const NBAX_MAGIC : UInt32 = 0x5841424EU

///|
const NBAX_VERSION_V7 : Int32 = 7

///|
const NBAX_HEADER_BYTES : Int32 = 32

///|
const NBAX_RECORD_BYTES : Int32 = 72

///|
const NBAX_REV_MASK : UInt32 = 0x3FFFFFFFU

///|
const NBAX_REV_TREE_TRUNCATED : UInt32 = 0x80000000U

///|
const NBAX_REV_STR_TRUNCATED : UInt32 = 0x40000000U

///|
const NBAX_MAX_NODES : Int32 = 174_761

///|
const NBAX_MAX_LABEL_CU : Int32 = 256

///|
const NBAX_LABEL_BUDGET_BYTES : Int32 = 2_097_152

///|
const NBAX_POOL_MAX_BYTES : Int32 = 4_194_304

///|
const NBAX_MAX_INLINE_VALUE_BYTES : Int32 = 65_536

///|
const FLAG_ENABLED : UInt32 = 1U

///|
const FLAG_FOCUSED : UInt32 = 2U

///|
const FLAG_PRESS : UInt32 = 4U

///|
const FLAG_SETTABLE : UInt32 = 8U

///|
const VALUE_MODE_INLINE : UInt32 = 1U

///|
const FLAG_CHECKED : UInt32 = 64U

///|
const FLAG_SELECTED : UInt32 = 128U

///|
const FLAG_EXPANDED : UInt32 = 256U

///|
const FLAG_ACTIVE : UInt32 = 1024U

///|
const FLAG_FOCUSABLE : UInt32 = 512U

///|
const FLAG_INVALID : UInt32 = 2048U

///|
const FLAG_EXPANDABLE : UInt32 = 4096U

///|
const FLAG_STEPPABLE : UInt32 = 8192U

///|
/// The annotation of `node`, created on first use and dropped with the
/// node's scope. Refused for a dead node or a node of another scene.
fn SceneDriver::ax_note(self : SceneDriver, node : NodeHandle) -> AxNote? {
  guard self.owns_node(node) else { return None }
  let k = engine_pack(node.id())
  match self.ax_notes.get(k) {
    Some(n) => Some(n)
    None => {
      let n : AxNote = {
        named: None,
        actions: false,
        shortcut: "",
        placeholder: "",
        announced: "",
        serial: 0,
        role: None,
        label: "",
        value: "",
        invalid: false,
        owner: 0UL,
        ax_hidden: false,
      }
      self.ax_notes[k] = n
      node
      .scope()
      .on_cleanup(() => {
        if self.ax_notes.contains(k) {
          self.ax_notes.remove(k)
          self.ax_revision = self.ax_revision + 1
        }
      })
      Some(n)
    }
  }
}

///|
/// Overrides the inferred role of `node`; `None` restores inference.
pub fn SceneDriver::set_ax_role(
  self : SceneDriver,
  node : NodeHandle,
  role : AxRole?,
) -> Bool {
  guard self.ax_note(node) is Some(n) else { return false }
  if n.role != role {
    n.announced = ""
    n.serial = 0
    n.role = role
    self.ax_revision = self.ax_revision + 1
  }
  true
}

///|
/// The accessible name of `node`, in place of the one inferred from text.
pub fn SceneDriver::set_ax_label(
  self : SceneDriver,
  node : NodeHandle,
  label : String,
) -> Bool {
  guard self.ax_note(node) is Some(n) else { return false }
  if n.label != label {
    n.label = label
    self.ax_revision = self.ax_revision + 1
  }
  true
}

///|
/// Marks the value of `node` rejected (`aria-invalid`). Published only on a
/// text field, text area or check box.
pub fn SceneDriver::set_ax_invalid(
  self : SceneDriver,
  node : NodeHandle,
  invalid : Bool,
) -> Bool {
  guard self.ax_note(node) is Some(n) else { return false }
  if n.invalid != invalid {
    n.invalid = invalid
    self.ax_revision = self.ax_revision + 1
  }
  true
}

///|
/// Makes `error_node` the error message of `owner` (`aria-errormessage`).
/// The relation is published while `owner` is invalid and precedes
/// `error_node` in the tree. `None` turns `error_node` back into what its
/// content makes it.
pub fn SceneDriver::set_ax_error_message(
  self : SceneDriver,
  error_node : NodeHandle,
  owner : NodeHandle?,
) -> Bool {
  let owner_pk = match owner {
    Some(o) => {
      guard self.owns_node(o) else { return false }
      engine_pack(o.id())
    }
    None => 0UL
  }
  guard self.ax_note(error_node) is Some(n) else { return false }
  let role : AxRole? = if owner_pk == 0UL { None } else { Some(ErrorMessage) }
  if n.role != role || n.owner != owner_pk {
    n.role = role
    n.owner = owner_pk
    self.ax_revision = self.ax_revision + 1
  }
  true
}

///|
/// The hint is a separate AX property. Only its painted copy follows the empty state.
pub fn SceneDriver::field_hint(
  self : SceneDriver,
  node : NodeHandle,
  hint : String,
) -> String {
  guard self.owns_node(node) else { return "" }
  let visible = match self.fields.get(pack_id(node.id())) {
    Some(Plain(b, _)) => b.display().is_empty() && !b.is_composing()
    Some(Secret(b, _)) => b.masked_display().is_empty()
    _ => return ""
  }
  if self.ax_note(node) is Some(n) && n.placeholder != hint {
    n.placeholder = hint
    self.ax_revision += 1
  }
  if visible {
    hint
  } else {
    ""
  }
}

///|
/// Moves on every effective annotation change, so a host can republish a
/// tree whose scene did not change.
pub fn SceneDriver::ax_revision(self : SceneDriver) -> Int32 {
  self.ax_revision
}

///|
/// A malformed table declaration must not invalidate the window.
fn settle_table_role(
  out : Array[AxRec],
  parent : Int32,
  role : AxRole,
  text : Bool,
) -> AxRole {
  let fallback : AxRole = if text { StaticText } else { Group }
  match role {
    TableRow(index, _) | GridRow(index, _, _) => {
      guard parent >= 0 &&
        out[parent].role is (Table(_, _) | Grid(_, _)) &&
        index > 0 &&
        index <= out[parent].row_index else {
        return fallback
      }
      role
    }
    ColumnHeader(c, _) | RowHeader(c) | Cell(c, _) => {
      guard parent >= 0 &&
        out[parent].role is (TableRow(_, _) | GridRow(_, _, _)) &&
        out[parent].row_index == c.row else {
        return fallback
      }
      let table = out[out[parent].parent_idx]
      if c.rows - 1 <= table.row_index - c.row &&
        c.columns - 1 <= table.row_count - c.column {
        role
      } else {
        fallback
      }
    }
    _ => role
  }
}

///|
/// One exported record before encoding.
priv struct AxRec {
  mut name_span : (UInt32, UInt32)
  mut value_span : (UInt32, UInt32)
  shortcut : String
  mut key_span : (UInt32, UInt32)?
  placeholder : String
  mut hint : (UInt32, UInt32)?
  packed_id : UInt64
  parent_idx : Int32
  role : AxRole
  rect : @nb.Rect
  label : String
  value : String
  sel_start : Int32
  sel_len : Int32
  mut flags : UInt32
  row_index : Int32
  mut row_count : Int32
  /// What the node can do (`ax_abilities`).
  can : UInt32
}

///|
/// Joins descendant text. Past the wire's label limit it stops growing; the
/// encoder cuts it and flags `str_truncated`.
fn ax_join_label(acc : String, piece : String) -> String {
  if piece.is_empty() || acc.length() > NBAX_MAX_LABEL_CU {
    return acc
  }
  if acc.is_empty() {
    piece
  } else {
    acc + " " + piece
  }
}

///|
/// The accessibility tree of the last accepted frame. `None` before the
/// first accepted frame, or once the scene or its sources moved on since it
/// was accepted (a field edited by input that landed on accept, say): only an
/// accepted tree is ever described. `lower` turns a role into the one the
/// packet's version can carry.
fn SceneDriver::ax_records(
  self : SceneDriver,
  visible_bounds~ : Bool = false,
) -> (Array[AxRec], Int32, Bool)? {
  let scene = self.scene
  guard scene.accepted_frame_id() > 0U &&
    !scene.is_mutated_since_accept() &&
    self.graph.pending_effects() == 0 &&
    self.pending_input.is_empty() else {
    return None
  }
  let raw = scene.collect_ax_scene_nodes(visible_bounds~)
  let m = raw.length()
  let fid = scene.focused_id()
  let focused_pk = if fid.is_present() { engine_pack(fid) } else { 0UL }
  let hidden = FixedArray::make(m, false)
  let pks = FixedArray::make(m, 0UL)
  let vl_row_idx = FixedArray::make(m, -1)
  let vl_row_cnt = FixedArray::make(m, 0)
  let vl_child_ord = FixedArray::make(m, 0)
  let is_field = FixedArray::make(m, false)
  // 1. Packed ids, hidden subtrees and list row positions.
  for i in 0..<m {
    let nd = raw[i]
    let pk = engine_pack(nd.id)
    pks[i] = pk
    is_field[i] = self.fields.contains(pack_id(nd.id))
    let p = nd.parent_idx
    let parent_ok = p >= 0 && p < i
    hidden[i] = nd.exiting ||
      nd.inert ||
      (parent_ok && hidden[p]) ||
      self.hidden.get(pk) == Some(true) ||
      self.ax_notes.get(pk) is Some({ ax_hidden: true, .. })
    // Every child of a list advances the ordinal, hidden ones included, so
    // the rows after them keep their absolute index.
    if parent_ok && (raw[p].control_flags & @engine.ctrl_virtual_list) != 0U {
      let ord = vl_child_ord[p]
      vl_child_ord[p] = ord + 1
      if !hidden[i] {
        vl_row_idx[i] = raw[p].vl_first_row + ord
        vl_row_cnt[i] = raw[p].vl_total_rows
      }
    }
  }
  // 2. The focused ancestor chain survives even at zero area.
  let focused_chain = FixedArray::make(m, false)
  if focused_pk != 0UL {
    for i in 0..<m {
      if !hidden[i] && pks[i] == focused_pk {
        let mut cur = i
        while cur >= 0 && cur < m && !focused_chain[cur] {
          focused_chain[cur] = true
          let p = raw[cur].parent_idx
          cur = if p < cur { p } else { -1 }
        }
        break
      }
    }
  }
  // 3. Descendant text, for controls labelled by their content. A field's
  // text is its value, never a label.
  let desc_text = FixedArray::make(m, "")
  for i = m - 1; i >= 0; i = i - 1 {
    if hidden[i] ||
      is_field[i] ||
      self.ax_notes.get(pks[i]) is Some({ named: Some(_), .. }) {
      continue
    }
    let own = match self.ax_notes.get(pks[i]) {
      Some(n) if !n.label.is_empty() => n.label
      _ => ax_join_label(raw[i].text, desc_text[i])
    }
    let p = raw[i].parent_idx
    if p >= 0 && p < i && !own.is_empty() {
      desc_text[p] = ax_join_label(own, desc_text[p])
    }
  }
  // 4. Export semantic nodes in DFS order; plain layout boxes are flattened.
  let export_of = FixedArray::make(m, -1)
  let in_list_box = FixedArray::make(m, false)
  let exported : Map[UInt64, Int32] = Map([])
  let out : Array[AxRec] = []
  let mut focused_idx = -1
  for i in 0..<m {
    if hidden[i] {
      continue
    }
    let nd = raw[i]
    let pk = pks[i]
    let p = nd.parent_idx
    let mut parent_export = if p >= 0 && p < i { export_of[p] } else { -1 }
    let note = self.ax_notes.get(pk)
    let field = self.fields.get(pack_id(nd.id))
    let has_click = self.accepted_actions.contains(pack_id(nd.id))
    let focusable = (nd.control_flags & @engine.ctrl_focusable) != 0U
    let is_vl = (nd.control_flags & @engine.ctrl_virtual_list) != 0U
    let is_row = vl_row_idx[i] >= 0
    let is_root = p < 0
    let source = self.ax_role_for_note(pk, note)
    let label_note = match note {
      Some(n) => n.label
      None => ""
    }
    let carries_input = has_click || focusable || pk == focused_pk
    // The grid and its scrolling body share one keyboard stop. Route actions to its owner.
    if is_vl && parent_export >= 0 && out[parent_export].role is Grid(_, _) {
      let grid = out[parent_export]
      let enabled = (nd.control_flags & @engine.ctrl_disabled) == 0U
      let can = self.ax_abilities(nd.id, source, enabled, has_click)
      let mut flags = if enabled { FLAG_ENABLED } else { 0U }
      if enabled && focusable {
        flags = flags | FLAG_FOCUSABLE
      }
      if ax_can(can, AX_PRESS) {
        flags = flags | FLAG_PRESS
      }
      if pk == focused_pk {
        flags = flags | FLAG_FOCUSED
        focused_idx = parent_export
      }
      if carries_input && (grid.flags & FLAG_FOCUSED) == 0U {
        out[parent_export] = { ..grid, packed_id: pk, flags, can, }
      }
      exported[pk] = parent_export
      export_of[i] = parent_export
      continue
    }
    let in_box = parent_export >= 0 && out[parent_export].role is ListBox
    let role : AxRole? = match source {
      // A row of a list that says so is only a box, and what is in it stands for itself.
      Some(Group) if is_row && label_note.is_empty() && !carries_input => None
      Some(r) => Some(r)
      None =>
        if field is Some(_) {
          Some(TextField)
        } else if is_vl && in_box && !carries_input {
          in_list_box[i] = true
          None
        } else if is_row && in_list_box[p] && !carries_input {
          None
        } else if is_vl {
          Some(List)
        } else if is_row {
          Some(Row)
        } else if has_click || focusable {
          Some(Button)
        } else if nd.kind is Text {
          // A plain glyph run already supplies the cell name. Keep explicit nodes and controls.
          if note is None &&
            parent_export >= 0 &&
            out[parent_export].role is (Cell(_, _) | ColumnHeader(_, _)) &&
            out[parent_export].label == nd.text &&
            pk != focused_pk {
            None
          } else {
            Some(StaticText)
          }
        } else if is_root ||
          !label_note.is_empty() ||
          note is Some({ actions: true, .. }) {
          Some(Group)
        } else {
          None
        }
    }
    guard role is Some(role) else {
      export_of[i] = parent_export
      continue
    }
    if role is (Cell(_, _) | RowHeader(_) | ColumnHeader(_, _)) &&
      note is Some(n) &&
      n.owner != 0UL {
      parent_export = exported.get(n.owner).unwrap_or(parent_export)
    }
    let role = settle_table_role(out, parent_export, role, nd.kind is Text)
    let mut r = nd.presented_rect
    if role is TableRow(_, _) && out[parent_export].role is Table(_, _) {
      let table = out[parent_export].rect
      r = { ..r, x: table.x, w: table.w, }
    }
    // A scrollable code field's editable text grows to its full content height
    // inside a clipped scroll box; export the visible box, not the overflowing text.
    if p >= 0 && p < i && self.code is Some(h) {
      for cf in h.fields {
        if cf.id == nd.id && cf.box == raw[p].id {
          r = raw[p].presented_rect
          break
        }
      }
    }
    let keep_zero_area = focused_chain[i] ||
      is_root ||
      source is Some(_) ||
      !label_note.is_empty()
    if !(r.w > 0.0 && r.h > 0.0) && !keep_zero_area {
      export_of[i] = parent_export
      continue
    }
    let enabled = (nd.control_flags & @engine.ctrl_disabled) == 0U &&
      (
        !(note is Some({ named: Some(_), .. })) ||
        (parent_export >= 0 && (out[parent_export].flags & FLAG_ENABLED) != 0U)
      )
    let is_focused = focused_pk != 0UL && pk == focused_pk
    let raw_label = if !label_note.is_empty() {
      label_note
    } else {
      match role {
        StaticText => nd.text
        // A list item with semantic children gets its name from them on the host.
        ListItem(_) => if nd.kind is Text { nd.text } else { "" }
        Button
        | MenuEntry(_)
        | TabItem(_, _)
        | OptionItem(_, _, _)
        | CurrentText(_)
        | CurrentLink(_)
        | CurrentButton(_)
        | ColumnHeader(_, _)
        | RowHeader(_)
        | Cell(_, _)
        | MenuCheck(_, _)
        | MenuRadio(_, _)
        | Row
        | MenuItem
        | CheckBox(_)
        | MixedCheckBox
        | RadioButton(_)
        | Switch(_)
        | Tab(_)
        | ListOption(_, _)
        | ErrorMessage
        | Status
        | Link
        | ToggleButton(_)
        | RequiredDisclosure
        | Disclosure(_)
        | Heading(_)
        | TreeItem(_) => if nd.kind is Text { nd.text } else { desc_text[i] }
        _ => ""
      }
    }
    let label = raw_label
    let label_value = match note {
      Some(n) => n.value
      None => ""
    }
    let (value, sel_start, sel_len) = match field {
      Some(Plain(b, _)) => {
        let st = b.state()
        let (s, e) = st.selection_range()
        (st.text, s, e - s)
      }
      Some(Secret(s, _)) =>
        (self.graph.untrack(() => s.masked_display()), s.caret(), 0)
      Some(Doc(t, _)) => {
        let { text, selection: (from, to), .. } = (t.read)()
        (text, from, to - from)
      }
      None => (label_value, 0, 0)
    }
    let mut flags = 0U
    if enabled {
      flags = flags | FLAG_ENABLED
    }
    let can = self.ax_abilities(nd.id, source, enabled, has_click)
    if !role.is_passive() {
      if is_focused {
        flags = flags | FLAG_FOCUSED
      }
      if ax_can(can, AX_PRESS) {
        flags = flags | FLAG_PRESS
      }
      if ax_can(can, AX_SET_VALUE) {
        flags = flags | FLAG_SETTABLE
      }
      // One flag a role cannot carry makes the host refuse the whole packet: an older packet has
      // no slider to put these on.
      if role is (Slider(_) | SpinButton(_)) {
        if ax_can(can, AX_SET_RANGE) {
          flags = flags | FLAG_SETTABLE
        }
        if ax_can(can, AX_INCREMENT) {
          flags = flags | FLAG_STEPPABLE
        }
      }
      if field is Some(Secret(_, _)) && role is TextField {
        flags = flags | @host.AX_NODE_SECURE
      }
      flags = flags | role.state_flags(enabled)
      if role.publishes_focusable() && enabled && focusable {
        flags = flags | FLAG_FOCUSABLE
      }
      if role.allows_invalid() && note is Some({ invalid: true, .. }) {
        flags = flags | FLAG_INVALID
      }
    }
    if role is RequiredDisclosure {
      flags = flags & (FLAG_FOCUSED | FLAG_EXPANDED)
    }
    let (row_index, row_count) = match role {
      ErrorMessage => {
        let owner = match note {
          Some(n) => exported.get(n.owner).unwrap_or(-1)
          None => -1
        }
        let ok = owner >= 0 &&
          out[owner].role.allows_invalid() &&
          (out[owner].flags & FLAG_INVALID) != 0U
        (if ok { owner } else { -1 }, 0)
      }
      TabPanel | ListBox => {
        let owner = match note {
          Some(n) => exported.get(n.owner).unwrap_or(-1)
          None => -1
        }
        let ok = owner >= 0 &&
          (
            (
              role is TabPanel &&
              out[owner].role
              is (Tab(true) | TabItem(true, _) | NavItem(true, _))
            ) ||
            (
              role is ListBox &&
              out[owner].role is (ComboBox(true) | TextField | TextArea)
            )
          )
        (if ok { owner } else { -1 }, 0)
      }
      // A tooltip names the control it describes: an earlier node that is no overlay (21..24).
      Tooltip => {
        let owner = match note {
          Some(n) => exported.get(n.owner).unwrap_or(-1)
          None => -1
        }
        let ok = owner >= 0 &&
          ({
            let code = out[owner].role.code()
            code <= 20U || code > 24U
          })
        (if ok { owner } else { -1 }, 0)
      }
      Slider(v) => {
        let steps = match self.native {
          Some(h) => h.step_sizes.get(pack_id(nd.id)).unwrap_or(0)
          None => 0
        }
        (ax_basis_points(v), steps)
      }
      ProgressBar(Some(v)) => (ax_basis_points(v), 0)
      Heading(level) | TreeItem({ level, .. }) => (level.max(1), 0)
      List => (-1, nd.vl_total_rows)
      Row | ListOption(_, _) if is_row => (vl_row_idx[i] + 1, vl_row_cnt[i])
      Row | MenuItem | Tab(_) | ListOption(_, _) => (0, 0)
      NavItem(_, pos)
      | CalendarDay(_, _, pos, _)
      | ListItem(pos)
      | MenuEntry(pos)
      | TabItem(_, pos)
      | OptionItem(_, _, pos)
      | MenuCheck(_, pos)
      | MenuRadio(_, pos) => (pos.index, pos.size)
      SpinButton(range) => (-1, range.missing_bounds)
      Grid(rows, cols) | Table(rows, cols) => (rows.max(0), cols.max(1))
      GridRow(row, _, _) | TableRow(row, _) => (row, 0)
      ColumnHeader(c, _) | RowHeader(c) | Cell(c, _) => (c.row, c.column)
      _ => (-1, 0)
    }
    let idx = out.length()
    // Readers take a static text for a leaf, so what lies on it follows it.
    let leaf = nd.kind is Text && role is StaticText
    export_of[i] = if leaf { parent_export } else { idx }
    exported[pk] = idx
    if is_focused && !role.is_passive() {
      focused_idx = idx
    }
    out.push({
      packed_id: pk,
      name_span: (0U, 0U),
      value_span: (0U, 0U),
      placeholder: match note {
        Some(n) if role is (TextField | TextArea) => n.placeholder
        _ => ""
      },
      hint: None,
      shortcut: if note is Some(n) && enabled {
        n.shortcut
      } else {
        ""
      },
      key_span: None,
      parent_idx: parent_export,
      role,
      rect: r,
      label,
      // A named chart announces its selected datum without exposing its children.
      value: if role.is_passive() &&
        !(role is ProgressBar(_)) &&
        !(role is Image && !label.is_empty()) {
        ""
      } else {
        value
      },
      sel_start,
      sel_len,
      flags: if note is Some({ named: Some(_), .. }) {
        flags | @host.AX_NODE_NAMED
      } else {
        flags
      },
      row_index,
      row_count,
      can,
    })
  }
  Some(ax_cap_nodes(out, focused_idx))
}

///|
/// Enforces the wire's node limit: the focused ancestor chain first, then
/// DFS order, never keeping a node whose parent was dropped.
fn ax_cap_nodes(
  nodes : Array[AxRec],
  focused : Int32,
) -> (Array[AxRec], Int32, Bool) {
  let n = nodes.length()
  let mut limit = NBAX_MAX_NODES
  if n > 112_347 {
    let mut cost = NBAX_HEADER_BYTES + NBAX_POOL_MAX_BYTES
    for node in nodes {
      cost += NBAX_RECORD_BYTES + @host.ax_extension_size(node.role.code())
      if !node.shortcut.is_empty() {
        cost += 8
      }
      if !node.placeholder.is_empty() {
        cost += 8
      }
    }
    if cost > 16_777_216 {
      limit = 112_347
    }
  }
  if n <= limit {
    return (nodes, focused, false)
  }
  let keep = FixedArray::make(n, false)
  let mut kept = 0
  let mut cur = focused
  while cur >= 0 && cur < n && !keep[cur] {
    keep[cur] = true
    kept = kept + 1
    let p = nodes[cur].parent_idx
    cur = if p < cur { p } else { -1 }
  }
  for i in 0..<n {
    if kept >= limit {
      break
    }
    let p = nodes[i].parent_idx
    if !keep[i] && (p < 0 || (p < i && keep[p])) {
      keep[i] = true
      kept = kept + 1
    }
  }
  let remap = FixedArray::make(n, -1)
  let out : Array[AxRec] = []
  for i in 0..<n {
    if !keep[i] {
      continue
    }
    let old = nodes[i]
    let parent_idx = if old.parent_idx >= 0 {
      remap[old.parent_idx]
    } else {
      -1
    }
    let row_index = if old.role.links_owner() && old.row_index >= 0 {
      remap[old.row_index]
    } else {
      old.row_index
    }
    remap[i] = out.length()
    out.push({ ..old, parent_idx, row_index, })
  }
  (out, if focused >= 0 { remap[focused] } else { -1 }, true)
}

///|
fn ax_put_u32(buf : FixedArray[Byte], off : Int32, v : UInt32) -> Unit {
  buf[off] = (v & 0xFFU).to_byte()
  buf[off + 1] = ((v >> 8) & 0xFFU).to_byte()
  buf[off + 2] = ((v >> 16) & 0xFFU).to_byte()
  buf[off + 3] = ((v >> 24) & 0xFFU).to_byte()
}

///|
fn ax_put_i32(buf : FixedArray[Byte], off : Int32, v : Int32) -> Unit {
  ax_put_u32(buf, off, v.reinterpret_as_uint())
}

///|
fn ax_put_f32(buf : FixedArray[Byte], off : Int32, v : Float) -> Unit {
  ax_put_u32(buf, off, @nb.sanitize_float(v).reinterpret_as_uint())
}

///|
priv struct AxPool {
  bytes : Array[Byte]
  mut truncated : Bool
}

///|
fn AxPool::push(
  self : AxPool,
  s : String,
  limit : Int32,
  budget : Int32,
) -> (UInt32, UInt32) {
  let pool = self.bytes
  let off = pool.length()
  let room = limit.min((budget - off) / 2)
  let len = if s.length() <= room {
    s.length()
  } else {
    self.truncated = true
    @engine.align_utf16_down(s, room)
  }
  if len == 0 {
    return (0U, 0U)
  }
  for i in 0..<len {
    let cu = s.code_unit_at(i).to_uint()
    pool.push((cu & 0xFFU).to_byte())
    pool.push(((cu >> 8) & 0xFFU).to_byte())
  }
  (off.reinterpret_as_uint(), len.reinterpret_as_uint())
}

///|
/// The NBAX v7 packet of the last accepted frame, stamped `rev` (masked to
/// 30 bits; `0` becomes `1`). `None` when there is no accepted tree to
/// describe: before the first accepted frame, or once the scene changed since
/// it was accepted, which a frame the window did not take leaves it at.
pub fn SceneDriver::encode_ax_packet_v7(
  self : SceneDriver,
  rev : UInt32,
) -> FixedArray[Byte]? {
  self.ax_read_packet(self.encode_ax(rev))
}

///|
/// A caller that reads the bytes itself has no refusal to report: its packet is the published one.
fn SceneDriver::ax_read_packet(
  self : SceneDriver,
  packet : (FixedArray[Byte], UInt32)?,
) -> FixedArray[Byte]? {
  guard packet is Some((bytes, _)) else { return None }
  self.ax_published()
  Some(bytes)
}

///|
/// Encodes the accepted frame for a host AX publisher. Signal values are inline.
pub fn SceneDriver::encode_ax_publish_packet_v7(
  self : SceneDriver,
  rev : UInt32,
  baseline~ : Bool = false,
  visible_bounds~ : Bool = false,
  inline_edits~ : Bool = false,
) -> @host.AxEncodedPacket? {
  if !inline_edits {
    return ax_publish_packet(self.encode_ax(rev, baseline~, visible_bounds~))
  }
  ax_publish_packet(
    self.encode_ax(rev, baseline~, visible_bounds~, prepare=node => {
      if self.fields.get(pack_id(engine_unpack(node.packed_id)))
        is Some(Plain(_, _)) {
        self.ax_staged.nodes[node.packed_id].inline_value = Some(node.value)
      }
      0
    }),
  )
}

///|
fn ax_publish_packet(
  packet : (FixedArray[Byte], UInt32)?,
) -> @host.AxEncodedPacket? {
  guard packet is Some((bytes, rev_flags)) else { return None }
  Some({
    bytes,
    rev: rev_flags & NBAX_REV_MASK,
    external_values: [],
    next_published_values: {},
    tree_truncated: (rev_flags & NBAX_REV_TREE_TRUNCATED) != 0U,
    str_truncated: (rev_flags & NBAX_REV_STR_TRUNCATED) != 0U,
  })
}

///|
fn SceneDriver::encode_ax(
  self : SceneDriver,
  rev : UInt32,
  baseline~ : Bool = false,
  visible_bounds~ : Bool = false,
  prepare? : (AxRec) -> Int32,
) -> (FixedArray[Byte], UInt32)? {
  guard self.ax_records(visible_bounds~)
    is Some((nodes, focused_idx, tree_truncated)) else {
    return None
  }
  let n = nodes.length()
  let masked = rev & NBAX_REV_MASK
  let stamp = if masked == 0U { 1U } else { masked }
  self.stage_ax_offers(stamp, nodes, baseline)
  let strings : AxPool = { bytes: [], truncated: false, }
  let pool = strings.bytes
  let mut ext = NBAX_HEADER_BYTES + n * NBAX_RECORD_BYTES
  let mut pool_off = ext
  for node in nodes {
    pool_off += @host.ax_extension_size(node.role.code())
    node.name_span = strings.push(
      node.label,
      NBAX_MAX_LABEL_CU,
      NBAX_LABEL_BUDGET_BYTES,
    )
  }
  for node in nodes {
    if !node.placeholder.is_empty() {
      node.flags = node.flags | @host.AX_NODE_PLACEHOLDER
      node.hint = Some(
        strings.push(node.placeholder, NBAX_MAX_LABEL_CU, NBAX_POOL_MAX_BYTES),
      )
      pool_off += 8
    }
    if !node.shortcut.is_empty() {
      node.flags = node.flags | @host.AX_NODE_SHORTCUT
      node.key_span = Some(
        strings.push(node.shortcut, NBAX_MAX_LABEL_CU, NBAX_POOL_MAX_BYTES),
      )
      pool_off += 8
    }
    if prepare is Some(stage) {
      let mode = stage(node)
      if mode < 0 {
        return None
      }
      if mode > 0 {
        if mode > 1 {
          node.flags = node.flags | (mode.reinterpret_as_uint() << 4)
        }
        continue
      }
    }
    node.value_span = strings.push(
      node.value,
      NBAX_MAX_INLINE_VALUE_BYTES / 2,
      NBAX_POOL_MAX_BYTES,
    )
  }
  let total = pool_off + pool.length()
  let out = FixedArray::make(total, b'\x00')
  let mut rev_flags = stamp
  if tree_truncated {
    rev_flags = rev_flags | NBAX_REV_TREE_TRUNCATED
  }
  if strings.truncated {
    rev_flags = rev_flags | NBAX_REV_STR_TRUNCATED
  }
  ax_put_u32(out, 0, NBAX_MAGIC)
  out[4] = NBAX_VERSION_V7.to_byte()
  out[6] = NBAX_HEADER_BYTES.to_byte()
  ax_put_u32(out, 8, self.scene.accepted_frame_id())
  ax_put_i32(out, 12, focused_idx)
  ax_put_i32(out, 16, n)
  ax_put_i32(out, 20, pool_off)
  ax_put_i32(out, 24, total)
  ax_put_u32(out, 28, rev_flags)
  for i in 0..<n {
    let nd = nodes[i]
    let base = NBAX_HEADER_BYTES + i * NBAX_RECORD_BYTES
    let total_cu = if (nd.flags & 48U) != 0U {
      nd.value.length()
    } else {
      nd.value_span.1.reinterpret_as_int()
    }
    let sel_start = nd.sel_start.clamp(min=0, max=total_cu)
    let sel_len = nd.sel_len.clamp(min=0, max=total_cu - sel_start)
    let mode = if nd.value_span.1 > 0U { VALUE_MODE_INLINE } else { 0U }
    let w = @nb.sanitize_float(nd.rect.w)
    let h = @nb.sanitize_float(nd.rect.h)
    let w : Float = if w < 0.0 { 0.0 } else { w }
    let h : Float = if h < 0.0 { 0.0 } else { h }
    ax_put_u32(out, base, (nd.packed_id & 0xFFFF_FFFFUL).to_uint())
    ax_put_u32(out, base + 4, (nd.packed_id >> 32).to_uint())
    ax_put_i32(out, base + 8, nd.parent_idx)
    ax_put_u32(out, base + 12, nd.role.code())
    ax_put_f32(out, base + 16, nd.rect.x)
    ax_put_f32(out, base + 20, nd.rect.y)
    ax_put_f32(out, base + 24, w)
    ax_put_f32(out, base + 28, h)
    ax_put_u32(out, base + 32, nd.name_span.0)
    ax_put_u32(out, base + 36, nd.name_span.1)
    ax_put_u32(out, base + 40, nd.value_span.0)
    ax_put_u32(out, base + 44, nd.value_span.1)
    ax_put_i32(out, base + 48, sel_start)
    ax_put_i32(out, base + 52, sel_len)
    if nd.hint is Some((off, len)) {
      ax_put_u32(out, ext, off)
      ax_put_u32(out, ext + 4, len)
      ext += 8
    }
    if nd.key_span is Some((off, len)) {
      ax_put_u32(out, ext, off)
      ax_put_u32(out, ext + 4, len)
      ext += 8
    }
    ax_put_u32(out, base + 56, nd.flags | (mode << 4))
    ax_put_i32(out, base + 60, nd.row_index)
    ax_put_i32(out, base + 64, nd.row_count)
    ax_put_i32(out, base + 68, total_cu)
    ext = match nd.role {
      TreeItem(t) => @host.AxExtension::Siblings(t.position).write(out, ext)
      ColumnHeader(c, s) => @host.AxExtension::Span(c, Some(s)).write(out, ext)
      RowHeader(c) | Cell(c, _) => {
        ax_put_i32(out, ext, c.rows)
        ax_put_i32(out, ext + 4, c.columns)
        ext + 8
      }
      SpinButton(r) => @host.AxExtension::Range(r).write(out, ext)
      _ => ext
    }
  }
  for j in 0..<pool.length() {
    out[pool_off + j] = pool[j]
  }
  Some((out, rev_flags))
}
