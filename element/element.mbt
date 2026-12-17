///|
/// Per-node controlled TextInput callbacks and rendering configuration kept strictly in `element`
/// (never stored in `engine::Scene`, upholding R1/R2/R3).
pub(all) struct TextInputAction[Msg] {
  value : @engine.TextEditState
  on_edit : (@engine.TextEditState) -> Msg
  on_edit_op : ((@engine.TextEditState, @engine.EditOp) -> Msg)?
  filter : ((@engine.TextEditState, @engine.TextEditState) -> @engine.TextEditState)?
  on_submit : ((String) -> Msg)?
  overlay_style : @engine.TextOverlayStyle
  multiline : Bool
  tab_inserts : Bool
}

///|
/// Per-node controlled ActiveDescendant keyboard navigation metadata kept strictly in `element`
/// (never stored in `engine::Scene`, upholding R1/R2/R3).
/// Used both on focused `VirtualList` (`target_key == 0UL`) and on Combobox `text_input`
/// (`target_key == list_key`, resolved via `Scene::find_by_key`).
pub(all) struct ActiveDescendantAction[Msg] {
  target_key : UInt64
  active_row : Int32
  total_rows : Int32
  row_h : Double
  on_active : (Int32) -> Msg
  on_activate : ((Int32) -> Msg)?
}

///|
/// Per-node controlled variable-height VirtualList metadata kept strictly in `element`
/// (never stored in `engine::Scene`, upholding R1/R2/R3; `docs/phase3-spec.md` §3.2).
pub(all) struct VarVirtualListAction[Msg] {
  list_key : UInt64
  total_rows : Int32
  viewport_h_pt : Double
  window_start : Int32
  window_end : Int32
  on_window : (Int32, Int32) -> Msg
  edit_log : @engine.VarListEditLog
  initial_est_pt : Double
  overscan_pt : Double
  anchor_mode : @engine.VarListAnchorMode
  row_key : ((Int32) -> UInt64)?
}

///|
/// Composable optional-field action entry (eliminates enum product explosion across Click,
/// ScrollSettled, TextInput, ScrollBucket, ActiveDescendant, Keymap Command, and Dismiss).
pub(all) struct ActionEntry[Msg] {
  click : Msg?
  scroll_settled : ((Float, Float) -> Msg)?
  text_input : TextInputAction[Msg]?
  scroll_bucket : ((Int32) -> Msg)?
  var_vl : VarVirtualListAction[Msg]?
  active_descendant : ActiveDescendantAction[Msg]?
  command : ((UInt32) -> Msg)?
  dismiss : Msg?
  overlay_dismiss : ((DismissReason) -> Msg)?
  overlay_exit_done : Msg?
  context_menu : ((Float, Float, UInt32) -> Msg)?
  drag : ((DragEvent) -> Msg)?
}

///|
pub fn[Msg] ActionEntry::empty() -> ActionEntry[Msg] {
  {
    click: None,
    scroll_settled: None,
    text_input: None,
    scroll_bucket: None,
    var_vl: None,
    active_descendant: None,
    command: None,
    dismiss: None,
    overlay_dismiss: None,
    overlay_exit_done: None,
    context_menu: None,
    drag: None,
  }
}

///|
/// Unified pure functional application entry contract (`docs/phase1-spec.md` §2.1).
pub(all) struct App[State, Msg] {
  update : (State, Msg) -> State
  view : (State) -> Element[Msg]
  on_host : (@engine.HostSignal) -> Msg?
}

///|
/// Render the current state through `view` and immediately seal the returned root (S1).
pub fn[State, Msg] App::render(
  self : App[State, Msg],
  state : State,
) -> Element[Msg] {
  let root = (self.view)(state)
  root.seal()
  root
}

///|
priv enum NodeKind[Msg] {
  Box(Array[Element[Msg]])
  Text(String, @engine.TextStyle, Array[@engine.TextSpan]?)
}

///|
/// Pure declarative UI tree node with runtime seal bit (S1/S2/S3)
/// and immutable, fully scalarized `@engine.LayoutStyle` in logical `pt`.
pub struct Element[Msg] {
  priv kind : NodeKind[Msg]
  priv mut is_frozen : Bool
  priv mut key : UInt64
  priv mut layout : @engine.LayoutStyle
  priv mut paint : @engine.PaintStyle?
  priv mut control_flags : UInt32
  priv state_deltas : Array[@engine.StateDelta]
  priv mut action : ActionEntry[Msg]?
  // Index into `Box(kids)` identifying the single inner editable Text leaf for `text_input` (-1 = none).
  priv text_child_index : Int32
  priv reveal_selection : UInt64?
  // Optional P2.3 fixed-row-height VirtualList metadata `(row_h, total_rows, first_row, bucket_h, rendered_bucket, viewport_h_f)`.
  priv vl_meta : (Double, Int32, Int32, Double, Int32, Float)?
  // P2.7 pure-integer focus scope, roving focus group, and pre-normalized keymap bindings.
  priv mut focus_scope_flags : UInt32
  priv mut focus_group_mode : UInt32
  priv keymap_bindings : Array[(UInt32, UInt32)]
  // P2.8 ordered overlay stack root & per-layer pure value metadata.
  priv is_layer_stack_root : Bool
  priv overlay_meta : (UInt32, UInt64, @engine.AnchorSpec)?
  // P2.10 cold presentation transforms & closed-form spring declarations.
  priv mut transform : @engine.TransformStyle?
  priv transform_deltas : Array[@engine.TransformDelta]
  priv springs : Array[@engine.SpringSpec]
  // P2.11 cold declarative R8 icon source & tint.
  priv icon_source : @engine.IconSource?
  priv icon_tint : @nb.Color
  priv surface_spec : @engine.SurfaceSpec?
  // P3.5 pure `element/` AX metadata (never stored in engine::FrameArena or ActionTable).
  priv mut ax_role_flags : UInt32
  priv mut ax_label : String
  priv mut ax_extra : (UInt64, String)?
}

///|
fn[Msg] Element::assert_unsealed(self : Element[Msg]) -> Unit {
  if self.is_frozen {
    abort(
      "Element is sealed (already attached, returned, or mapped); mutation is forbidden",
    )
  }
}

///|
fn[Msg] Element::current_paint(self : Element[Msg]) -> @engine.PaintStyle {
  match self.paint {
    Some(p) => p
    None => @engine.PaintStyle::default()
  }
}

///|
pub fn[Msg] Element::is_sealed(self : Element[Msg]) -> Bool {
  self.is_frozen
}

///|
pub fn[Msg] Element::seal(self : Element[Msg]) -> Unit {
  self.is_frozen = true
}

///|
pub fn[Msg] div() -> Element[Msg] {
  {
    kind: Box([]),
    is_frozen: false,
    key: 0UL,
    layout: @engine.LayoutStyle::default(),
    paint: None,
    control_flags: @engine.ctrl_none,
    state_deltas: [],
    action: None,
    text_child_index: -1,
    reveal_selection: None,
    vl_meta: None,
    focus_scope_flags: 0U,
    focus_group_mode: @engine.focus_group_none,
    keymap_bindings: [],
    is_layer_stack_root: false,
    overlay_meta: None,
    transform: None,
    transform_deltas: [],
    springs: [],
    icon_source: None,
    icon_tint: @nb.Color::transparent(),
    surface_spec: None,
    ax_role_flags: 0U,
    ax_label: "",
    ax_extra: None,
  }
}

///|
/// Declarative R8 icon element (`docs/phase2-p211-inspector-spec.md` §4.1).
/// Uses a `Box` node with cold `IconSource` + tint transported into `text_styles[slot].color`
/// so `.state(Hover, patch().text_color(...))`, Theme swaps, and `SpringProp::TextColor` unify.
pub fn[Msg] icon(
  source : @engine.IconSource,
  size_pt~ : Float = 16.0,
  color~ : @nb.Color = @nb.Color::rgb(255, 255, 255),
) -> Element[Msg] {
  let clean_sz = @nb.sanitize_float(size_pt)
  let sz : Float = if clean_sz > 0.0 { clean_sz } else { 16.0 }
  {
    kind: Box([]),
    is_frozen: false,
    key: 0UL,
    layout: {
      ..@engine.LayoutStyle::default()
      .with_w(@engine.Dim::Pt(sz))
      .with_h(@engine.Dim::Pt(sz)),
      flex_shrink: 0.0,
    },
    paint: None,
    control_flags: @engine.ctrl_none,
    state_deltas: [],
    action: None,
    text_child_index: -1,
    reveal_selection: None,
    vl_meta: None,
    focus_scope_flags: 0U,
    focus_group_mode: @engine.focus_group_none,
    keymap_bindings: [],
    is_layer_stack_root: false,
    overlay_meta: None,
    transform: None,
    transform_deltas: [],
    springs: [],
    icon_source: Some(source),
    icon_tint: color,
    surface_spec: None,
    ax_role_flags: 0U,
    ax_label: "",
    ax_extra: None,
  }
}

///|
/// Declarative controlled host offscreen surface element (`docs/phase3-spec.md` §3.3.1).
/// Enforces `border = 0` and `shadow = none`; placeholder `bg` defaults to transparent
/// (never culled by `PacketEncoder::push_surface_quad`) and serves as fallback when the
/// surface is destroyed, unpublished, or uncovered under `TopLeft1to1`.
pub fn[Msg] surface(
  ref_ : @engine.SurfaceRef,
  w_pt : Float,
  h_pt : Float,
  fit~ : @engine.SurfaceFit = TopLeft1to1,
  straight_alpha~ : Bool = false,
  bg~ : @nb.Color = @nb.Color::transparent(),
) -> Element[Msg] {
  let clean_w = @nb.sanitize_float(w_pt)
  let clean_h = @nb.sanitize_float(h_pt)
  let w : Float = if clean_w > 0.0 { clean_w } else { 0.0 }
  let h : Float = if clean_h > 0.0 { clean_h } else { 0.0 }
  let paint : @engine.PaintStyle? = if bg.a() != 0 {
    Some({ ..@engine.PaintStyle::default(), bg, })
  } else {
    None
  }
  {
    kind: Box([]),
    is_frozen: false,
    key: 0UL,
    layout: {
      ..@engine.LayoutStyle::default()
      .with_w(@engine.Dim::Pt(w))
      .with_h(@engine.Dim::Pt(h)),
      flex_shrink: 0.0,
      border_width: 0.0,
    },
    paint,
    control_flags: @engine.ctrl_none,
    state_deltas: [],
    action: None,
    text_child_index: -1,
    reveal_selection: None,
    vl_meta: None,
    focus_scope_flags: 0U,
    focus_group_mode: @engine.focus_group_none,
    keymap_bindings: [],
    is_layer_stack_root: false,
    overlay_meta: None,
    transform: None,
    transform_deltas: [],
    springs: [],
    icon_source: None,
    icon_tint: @nb.Color::transparent(),
    surface_spec: Some({ surface: ref_, fit, straight_alpha, }),
    ax_role_flags: 0U,
    ax_label: "",
    ax_extra: None,
  }
}

///|
/// Declare explicit accessibility role and optional label (`docs/phase3-spec.md` §4.1.1).
/// owner_key links panels, popups, tooltips and error messages to their tab, trigger or control.
/// Tooltip, Status, ModalDialog and ErrorMessage are passive. Put actions on their controls.
/// A non-editable combo box exposes the current selection via value.
pub fn[Msg] Element::ax(
  self : Element[Msg],
  role~ : AxRole = None,
  owner_key~ : UInt64 = 0UL,
  value~ : String = "",
  label~ : String = "",
) -> Element[Msg] {
  self.assert_unsealed()
  if !(role is None) {
    let keep = self.ax_role_flags &
      (ax_flag_hidden | @host_protocol.ax_flag_invalid_state)
    self.ax_role_flags = keep | role.meta_bits()
    self.ax_extra = None
  }
  if owner_key != 0UL || !value.is_empty() {
    self.ax_extra = Some((owner_key, value))
  }
  if label.length() > 0 {
    self.ax_label = label
  }
  self
}

///|
/// Set explicit accessibility label on this element (`docs/phase3-spec.md` §4.1.1).
pub fn[Msg] Element::ax_label(
  self : Element[Msg],
  label : String,
) -> Element[Msg] {
  self.assert_unsealed()
  self.ax_label = label
  self
}

///|
/// Mark this control's current value as rejected (`NBAX` v5, `aria-invalid` parity).
/// It reaches assistive technology only on a control that can be invalid: a text field or area,
/// a check box, a radio button, a switch, or a combo box. Pair it with an `ax_error_for` node
/// naming this control, so the error text is read out with the invalid state.
pub fn[Msg] Element::ax_invalid(
  self : Element[Msg],
  invalid : Bool,
) -> Element[Msg] {
  self.assert_unsealed()
  self.ax_role_flags = if invalid {
    self.ax_role_flags | @host_protocol.ax_flag_invalid_state
  } else {
    self.ax_role_flags & @host_protocol.ax_flag_invalid_state.lnot()
  }
  self
}

///|
/// Declare this element as the `ErrorMessage` text of the control keyed `owner_key`
/// (`NBAX` v5), symmetric to how a v4 `Tooltip` names its anchor. The relationship is published
/// only while that control is marked `ax_invalid(true)`; otherwise it degrades to no owner.
/// The error text is taken from this node's own text when no explicit `ax_label` is set.
pub fn[Msg] Element::ax_error_for(
  self : Element[Msg],
  owner_key : UInt64,
) -> Element[Msg] {
  self.ax(role=ErrorMessage, owner_key~)
}

///|
/// Exclude this element and its subtree from the exported accessibility tree.
pub fn[Msg] Element::ax_hidden(self : Element[Msg]) -> Element[Msg] {
  self.assert_unsealed()
  self.ax_role_flags = self.ax_role_flags | ax_flag_hidden
  self
}

///|
/// Opt-in rounded SDF clipping (`docs/phase2-p211-inspector-spec.md` §3.1):
/// sets `Overflow::Clip` and `ctrl_clip_rounded` so GPU, hit-test, and SVG clip to the
/// node's rounded inner boundary (gracefully degrading to rectangular on base-only hosts).
pub fn[Msg] Element::clip_rounded(self : Element[Msg]) -> Element[Msg] {
  self.assert_unsealed()
  self.layout = { ..self.layout, overflow: @engine.Overflow::Clip, }
  self.control_flags = self.control_flags | @engine.ctrl_clip_rounded
  self
}

///|
/// Pass code=[] for monospace, or supply sorted UTF-16 foreground spans.
pub fn[Msg] text(
  content : String,
  code? : Array[@engine.TextSpan],
  size_pt~ : Float = 14.0,
  color~ : @nb.Color = @nb.Color::rgb(255, 255, 255),
  wrap~ : Bool = true,
) -> Element[Msg] {
  {
    kind: Text(content, { font_size_pt: size_pt, color, wrap, }, code),
    is_frozen: false,
    key: 0UL,
    layout: @engine.LayoutStyle::default(),
    paint: None,
    control_flags: @engine.ctrl_none,
    state_deltas: [],
    action: None,
    text_child_index: -1,
    reveal_selection: None,
    vl_meta: None,
    focus_scope_flags: 0U,
    focus_group_mode: @engine.focus_group_none,
    keymap_bindings: [],
    is_layer_stack_root: false,
    overlay_meta: None,
    transform: None,
    transform_deltas: [],
    springs: [],
    icon_source: None,
    icon_tint: @nb.Color::transparent(),
    surface_spec: None,
    ax_role_flags: 0U,
    ax_label: "",
    ax_extra: None,
  }
}

///|
/// Controlled scrollable TextInput builder (`docs/phase2-spec.md` §2):
/// Outer box owns `ctrl_focusable | ctrl_text_input`, scrolling (`Overflow::Clip`), pointer capture,
/// and `ActionEntry.text_input`; the editable `Text` leaf holds `value.text` + `ctrl_editable_text`
/// and renders pure-data `TextOverlay` in 4-layer paint order (zero closures in `Scene`).
/// In multiline mode, `line_number_color` enables a line-number gutter.
/// Changing `reveal_selection` to a nonzero token reveals the selection focus after layout.
pub fn[Msg] text_input(
  value : @engine.TextEditState,
  on_edit : (@engine.TextEditState) -> Msg,
  code? : Array[@engine.TextSpan],
  size_pt~ : Float = 14.0,
  color~ : @nb.Color = @nb.Color::rgb(241, 245, 249),
  multiline~ : Bool = false,
  line_number_color? : @nb.Color,
  reveal_selection? : UInt64,
  tab_inserts~ : Bool = false,
  overlay_style~ : @engine.TextOverlayStyle = @engine.TextOverlayStyle::default(),
  filter? : (@engine.TextEditState, @engine.TextEditState) -> @engine.TextEditState,
  on_submit? : (String) -> Msg,
  on_edit_op? : (@engine.TextEditState, @engine.EditOp) -> Msg,
) -> Element[Msg] {
  let inner_text : Element[Msg] = {
    kind: Text(
      value.text,
      { font_size_pt: size_pt, color, wrap: multiline, },
      code,
    ),
    is_frozen: true,
    key: 0UL,
    layout: { ..@engine.LayoutStyle::default(), flex_shrink: 0.0, },
    paint: None,
    control_flags: @engine.ctrl_editable_text,
    state_deltas: [],
    action: None,
    text_child_index: -1,
    reveal_selection: None,
    vl_meta: None,
    focus_scope_flags: 0U,
    focus_group_mode: @engine.focus_group_none,
    keymap_bindings: [],
    is_layer_stack_root: false,
    overlay_meta: None,
    transform: None,
    transform_deltas: [],
    springs: [],
    icon_source: None,
    icon_tint: @nb.Color::transparent(),
    surface_spec: None,
    ax_role_flags: 0U,
    ax_label: "",
    ax_extra: None,
  }
  let children = match line_number_color {
    Some(number_color) if multiline => {
      let (numbers, digits) = text_input_line_numbers(value.text)
      let width = size_pt * Float::from_int(digits) + 12.0
      let gutter = text(
          numbers,
          code=[],
          size_pt~,
          color=number_color,
          wrap=false,
        )
        .w_pt(width)
        .h_pt(0.0)
        .flex_shrink(0.0)
        .ax_hidden()
      gutter.control_flags = @engine.ctrl_text_line_numbers
      inner_text.layout = { ..inner_text.layout, pad_l: width, }
      [gutter, inner_text]
    }
    _ => [inner_text]
  }
  let flags = @engine.ctrl_focusable | @engine.ctrl_text_input
  let act : TextInputAction[Msg] = {
    value: value.normalized(),
    on_edit,
    on_edit_op,
    filter,
    on_submit,
    overlay_style,
    multiline,
    tab_inserts,
  }
  let outer_layout : @engine.LayoutStyle = if multiline {
    {
      ..@engine.LayoutStyle::default(),
      direction: Column,
      align_items: Stretch,
      overflow: Clip,
    }
  } else {
    {
      ..@engine.LayoutStyle::default(),
      direction: Row,
      align_items: Center,
      overflow: Clip,
    }
  }
  {
    kind: Box(children),
    is_frozen: false,
    key: 0UL,
    layout: outer_layout,
    paint: None,
    control_flags: flags,
    state_deltas: [],
    action: Some({ ..ActionEntry::empty(), text_input: Some(act), }),
    text_child_index: children.length() - 1,
    reveal_selection,
    vl_meta: None,
    focus_scope_flags: 0U,
    focus_group_mode: @engine.focus_group_none,
    keymap_bindings: [],
    is_layer_stack_root: false,
    overlay_meta: None,
    transform: None,
    transform_deltas: [],
    springs: [],
    icon_source: None,
    icon_tint: @nb.Color::transparent(),
    surface_spec: None,
    ax_role_flags: 0U,
    ax_label: "",
    ax_extra: None,
  }
}

///|
fn text_input_line_numbers(source : String) -> (String, Int32) {
  let mut line = 1
  let numbers = StringBuilder()
  numbers.write_char('1')
  for i in 0..<source.length() {
    if source[i] == 0x0A {
      line += 1
      numbers.write_char('\n')
      numbers.write_string(line.to_string())
    }
  }
  (numbers.to_string(), line.to_string().length())
}

///|
/// Deterministic FNV-1a 64-bit hash over UTF-16 code units; never returns 0 (reserved for unkeyed).
pub fn hash_key_str(s : String) -> UInt64 {
  let mut h : UInt64 = 0xcbf29ce484222325UL
  let prime : UInt64 = 0x100000001b3UL
  for i = 0; i < s.length(); i = i + 1 {
    let cu = s.code_unit_at(i).to_int().to_uint64()
    h = (h ^ (cu & 0xFFUL)) * prime
    h = (h ^ ((cu >> 8) & 0xFFUL)) * prime
  }
  if h == 0UL {
    1UL
  } else {
    h
  }
}

///|
pub fn[Msg] Element::key(self : Element[Msg], id : UInt64) -> Element[Msg] {
  self.assert_unsealed()
  self.key = id
  self
}

///|
pub fn[Msg] Element::key_str(self : Element[Msg], id : String) -> Element[Msg] {
  self.assert_unsealed()
  self.key = hash_key_str(id)
  self
}

///|
/// Attach one child element and seal it immediately (S1).
/// Rejects self-attachment (`physical_equal(self, child)`) to prevent reference cycles.
pub fn[Msg] Element::child(
  self : Element[Msg],
  child : Element[Msg],
) -> Element[Msg] {
  self.assert_unsealed()
  if physical_equal(self, child) {
    abort("cannot attach an Element as a child of itself")
  }
  child.seal()
  match self.kind {
    Box(kids) => kids.push(child)
    Text(_, _, _) => abort("Text element cannot accept children")
  }
  self
}

///|
/// Attach an optional child element; seals it when present (S1).
pub fn[Msg] Element::child_opt(
  self : Element[Msg],
  child : Element[Msg]?,
) -> Element[Msg] {
  self.assert_unsealed()
  match child {
    Some(c) => self.child(c)
    None => self
  }
}

///|
/// Copy child references into internal array and seal every child (S1/S3).
/// Rejects self-attachment to prevent reference cycles.
pub fn[Msg] Element::children(
  self : Element[Msg],
  xs : Array[Element[Msg]],
) -> Element[Msg] {
  self.assert_unsealed()
  match self.kind {
    Box(kids) =>
      for i = 0; i < xs.length(); i = i + 1 {
        let c = xs[i]
        if physical_equal(self, c) {
          abort("cannot attach an Element as a child of itself")
        }
        c.seal()
        kids.push(c)
      }
    Text(_, _, _) => abort("Text element cannot accept children")
  }
  self
}

///|
pub fn[Msg] Element::w(self : Element[Msg], d : @engine.Dim) -> Element[Msg] {
  self.assert_unsealed()
  self.layout = self.layout.with_w(d)
  self
}

///|
pub fn[Msg] Element::h(self : Element[Msg], d : @engine.Dim) -> Element[Msg] {
  self.assert_unsealed()
  self.layout = self.layout.with_h(d)
  self
}

///|
pub fn[Msg] Element::w_pt(self : Element[Msg], pt : Float) -> Element[Msg] {
  self.w(Pt(pt))
}

///|
pub fn[Msg] Element::h_pt(self : Element[Msg], pt : Float) -> Element[Msg] {
  self.h(Pt(pt))
}

///|
pub fn[Msg] Element::flex_grow(self : Element[Msg], g : Float) -> Element[Msg] {
  self.assert_unsealed()
  self.layout = { ..self.layout, flex_grow: g, }
  self
}

///|
pub fn[Msg] Element::flex_shrink(
  self : Element[Msg],
  s : Float,
) -> Element[Msg] {
  self.assert_unsealed()
  self.layout = { ..self.layout, flex_shrink: s, }
  self
}

///|
pub fn[Msg] Element::gap(self : Element[Msg], g : Float) -> Element[Msg] {
  self.assert_unsealed()
  self.layout = { ..self.layout, gap: g, }
  self
}

///|
pub fn[Msg] Element::row(self : Element[Msg]) -> Element[Msg] {
  self.assert_unsealed()
  self.layout = { ..self.layout, direction: Row, }
  self
}

///|
pub fn[Msg] Element::col(self : Element[Msg]) -> Element[Msg] {
  self.assert_unsealed()
  self.layout = { ..self.layout, direction: Column, }
  self
}

///|
pub fn[Msg] Element::align_items(
  self : Element[Msg],
  a : @engine.AlignItems,
) -> Element[Msg] {
  self.assert_unsealed()
  self.layout = { ..self.layout, align_items: a, }
  self
}

///|
pub fn[Msg] Element::justify_content(
  self : Element[Msg],
  j : @engine.JustifyContent,
) -> Element[Msg] {
  self.assert_unsealed()
  self.layout = { ..self.layout, justify_content: j, }
  self
}

///|
pub fn[Msg] Element::overflow(
  self : Element[Msg],
  o : @engine.Overflow,
) -> Element[Msg] {
  self.assert_unsealed()
  self.layout = { ..self.layout, overflow: o, }
  self
}

///|
/// Set horizontal (`x`, left/right) and vertical (`y`, top/bottom) padding separately.
pub fn[Msg] Element::padding_xy(
  self : Element[Msg],
  x : Float,
  y : Float,
) -> Element[Msg] {
  self.assert_unsealed()
  self.layout = { ..self.layout, pad_t: y, pad_r: x, pad_b: y, pad_l: x, }
  self
}

///|
pub fn[Msg] Element::padding(self : Element[Msg], all : Float) -> Element[Msg] {
  self.assert_unsealed()
  self.layout = {
    ..self.layout,
    pad_t: all,
    pad_r: all,
    pad_b: all,
    pad_l: all,
  }
  self
}

///|
pub fn[Msg] Element::margin(self : Element[Msg], all : Float) -> Element[Msg] {
  self.assert_unsealed()
  self.layout = {
    ..self.layout,
    margin_t: all,
    margin_r: all,
    margin_b: all,
    margin_l: all,
  }
  self
}

///|
pub fn[Msg] Element::bg(self : Element[Msg], color : @nb.Color) -> Element[Msg] {
  self.assert_unsealed()
  self.paint = Some({ ..self.current_paint(), bg: color, })
  self
}

///|
pub fn[Msg] Element::border(
  self : Element[Msg],
  width_pt : Float,
  color : @nb.Color,
) -> Element[Msg] {
  self.assert_unsealed()
  self.layout = { ..self.layout, border_width: width_pt, }
  self.paint = Some({ ..self.current_paint(), border_color: color, })
  self
}

///|
pub fn[Msg] Element::radius(
  self : Element[Msg],
  radius_pt : Float,
) -> Element[Msg] {
  self.assert_unsealed()
  self.paint = Some({
    ..self.current_paint(),
    radius: @nb.Corners::all(radius_pt),
  })
  self
}

///|
pub fn[Msg] Element::shadow(
  self : Element[Msg],
  color : @nb.Color,
  blur_pt : Float,
  offset_x_pt~ : Float = 0.0,
  offset_y_pt~ : Float = 0.0,
) -> Element[Msg] {
  self.assert_unsealed()
  self.paint = Some({
    ..self.current_paint(),
    shadow_color: color,
    shadow_blur_pt: blur_pt,
    shadow_offset_x_pt: offset_x_pt,
    shadow_offset_y_pt: offset_y_pt,
  })
  self
}

///|
pub fn[Msg] Element::opacity(self : Element[Msg], v : Float) -> Element[Msg] {
  self.assert_unsealed()
  self.paint = Some({ ..self.current_paint(), opacity: v, })
  self
}

///|
/// Ergonomic re-export of `@engine.patch()` for `.state(mask, patch().bg(c))`.
pub fn patch() -> @engine.PaintPatch {
  @engine.patch()
}

///|
/// Ergonomic re-export of `@engine.transform_patch()` for `.state_transform(mask, transform_patch()...)`.
pub fn transform_patch() -> @engine.TransformPatch {
  @engine.transform_patch()
}

///|
fn[Msg] Element::current_transform(
  self : Element[Msg],
) -> @engine.TransformStyle {
  match self.transform {
    Some(xf) => xf
    None => @engine.TransformStyle::default()
  }
}

///|
/// Pure presentation-layer translation (zero relayout; strictly cold in `FrameArena`).
pub fn[Msg] Element::translate(
  self : Element[Msg],
  x : Float,
  y : Float,
) -> Element[Msg] {
  self.assert_unsealed()
  self.transform = Some({
    ..self.current_transform(),
    translate_x_pt: x,
    translate_y_pt: y,
  })
  self
}

///|
/// Pure presentation-layer non-uniform scale around pivot (zero relayout; local floor `>= 0.001`).
pub fn[Msg] Element::scale(
  self : Element[Msg],
  sx : Float,
  sy : Float,
) -> Element[Msg] {
  self.assert_unsealed()
  self.transform = Some({
    ..self.current_transform(),
    scale_x: sx,
    scale_y: sy,
  })
  self
}

///|
/// Pure presentation-layer uniform scale around pivot.
pub fn[Msg] Element::scale_uniform(
  self : Element[Msg],
  s : Float,
) -> Element[Msg] {
  self.scale(s, s)
}

///|
/// Normalized scale pivot in `[0.0, 1.0]` relative to the node's layout box (default center `0.5, 0.5`).
pub fn[Msg] Element::pivot(
  self : Element[Msg],
  px : Float,
  py : Float,
) -> Element[Msg] {
  self.assert_unsealed()
  self.transform = Some({
    ..self.current_transform(),
    pivot_x: px,
    pivot_y: py,
  })
  self
}

///|
/// Attach a pure-value presentation transform override rule for interaction states (zero closures,
/// never modifies `PaintStyle` / `PaintPatch`).
pub fn[Msg] Element::state_transform(
  self : Element[Msg],
  mask : @engine.StateMask,
  patch : @engine.TransformPatch,
) -> Element[Msg] {
  self.assert_unsealed()
  self.transform_deltas.push({ mask, patch, })
  self
}

///|
/// Opt a visual or transform property on this node into closed-form analytic spring animation (P2.10).
/// Repeated declarations for the same `prop` on one node follow last-wins semantics.
pub fn[Msg] Element::spring(
  self : Element[Msg],
  prop : @engine.SpringProp,
  config~ : @engine.SpringConfig = @engine.SpringConfig::snappy(),
  initial~ : @engine.SpringInitial = @engine.SpringInitial::None,
) -> Element[Msg] {
  self.assert_unsealed()
  self.springs.push(@engine.SpringSpec::new(prop, config, initial~))
  self
}

///|
/// Attach a pure-value visual override rule for interaction states (M1.2 4B API, zero closures).
/// Multiple `.state` rules on the same node resolve per-property in declaration order (first match wins).
pub fn[Msg] Element::state(
  self : Element[Msg],
  mask : @engine.StateMask,
  patch : @engine.PaintPatch,
) -> Element[Msg] {
  self.assert_unsealed()
  self.state_deltas.push({ mask, patch, })
  self
}

///|
/// Syntactic sugar 1/3: instantaneous hover background override (zero `view` rerun).
pub fn[Msg] Element::hover_bg(
  self : Element[Msg],
  color : @nb.Color,
) -> Element[Msg] {
  self.state(@engine.StateMask::hover(), @engine.patch().bg(color))
}

///|
/// Syntactic sugar 2/3: instantaneous active/pressed background override (zero `view` rerun).
pub fn[Msg] Element::active_bg(
  self : Element[Msg],
  color : @nb.Color,
) -> Element[Msg] {
  self.state(@engine.StateMask::active(), @engine.patch().bg(color))
}

///|
/// Syntactic sugar 3/3: non-layout focus-visible outline ring (expands outward without affecting layout).
pub fn[Msg] Element::focus_outline(
  self : Element[Msg],
  width_pt : Float,
  color : @nb.Color,
  offset_pt~ : Float = 2.0,
) -> Element[Msg] {
  self.state(
    @engine.StateMask::focus_visible(),
    @engine.patch().outline(width_pt, color, offset_pt~),
  )
}

///|
/// Opt this node into keyboard `Tab` / `Shift+Tab` focus traversal and pointer focus.
pub fn[Msg] Element::focusable(
  self : Element[Msg],
  enabled~ : Bool = true,
) -> Element[Msg] {
  self.assert_unsealed()
  if enabled {
    self.control_flags = self.control_flags | @engine.ctrl_focusable
  } else {
    self.control_flags = self.control_flags & @engine.ctrl_focusable.lnot()
  }
  self
}

///|
/// Behavior gate (`ControlFlags::DISABLED`): suppresses Hover, Active, Focus, and event dispatch.
pub fn[Msg] Element::disabled(
  self : Element[Msg],
  enabled~ : Bool = true,
) -> Element[Msg] {
  self.assert_unsealed()
  if enabled {
    self.control_flags = self.control_flags | @engine.ctrl_disabled
  } else {
    self.control_flags = self.control_flags & @engine.ctrl_disabled.lnot()
  }
  self
}

///|
/// Primary-button click handler. Note: `text_input` nodes own primary-pointer down/drag
/// for focus and caret/selection placement, so `on_click` is not dispatched on `text_input`.
pub fn[Msg] Element::on_click(self : Element[Msg], msg : Msg) -> Element[Msg] {
  self.assert_unsealed()
  self.action = match self.action {
    Some(a) => Some({ ..a, click: Some(msg), })
    None => Some({ ..ActionEntry::empty(), click: Some(msg), })
  }
  self
}

///|
/// Secondary-button context-menu trigger handler (`docs/phase3-spec.md` §2.2.1).
/// Receives `(x_pt, y_pt, trigger_seq_id)` in logical window points on `Pointer(Down, Secondary)`
/// hit against `accepted_hits`. Context-menu-only nodes automatically receive `ctrl_scroll_only`
/// during `lower` so they never swallow primary clicks or hover.
pub fn[Msg] Element::on_context_menu(
  self : Element[Msg],
  handler : (Float, Float, UInt32) -> Msg,
) -> Element[Msg] {
  self.assert_unsealed()
  self.action = match self.action {
    Some(a) => Some({ ..a, context_menu: Some(handler), })
    None => Some({ ..ActionEntry::empty(), context_menu: Some(handler), })
  }
  self
}

///|
/// Optional M1.2 callback invoked once uncontrolled scrolling settles to rest `(scroll_x_pt, scroll_y_pt)`.
pub fn[Msg] Element::on_scroll_settled(
  self : Element[Msg],
  handler : (Float, Float) -> Msg,
) -> Element[Msg] {
  self.assert_unsealed()
  self.action = match self.action {
    Some(a) => Some({ ..a, scroll_settled: Some(handler), })
    None => Some({ ..ActionEntry::empty(), scroll_settled: Some(handler), })
  }
  self
}

///|
/// Configure P2.7 focus scope flags (`trap`, `restore`, `autofocus`) on this container.
/// Use `.on_dismiss(msg)` to enable `scope_dismissible` with a paired dismiss handler.
pub fn[Msg] Element::focus_scope(
  self : Element[Msg],
  trap~ : Bool = false,
  restore~ : Bool = false,
  autofocus~ : Bool = false,
) -> Element[Msg] {
  self.assert_unsealed()
  if trap {
    self.focus_scope_flags = self.focus_scope_flags | @engine.scope_trap
  }
  if restore {
    self.focus_scope_flags = self.focus_scope_flags | @engine.scope_restore
  }
  if autofocus {
    self.focus_scope_flags = self.focus_scope_flags | @engine.scope_autofocus
  }
  self
}

///|
/// Mark this container as a Roving Tabindex focus group (`focus_group_roving_h/v/both`).
pub fn[Msg] Element::focus_group(
  self : Element[Msg],
  mode : UInt32,
) -> Element[Msg] {
  self.assert_unsealed()
  self.focus_group_mode = mode
  self
}

///|
/// Within a focus group, activate this member when an arrow, Home or End
/// moves focus to it. Tab prefers the selected member without activating it.
/// Set focusability and the click message separately.
pub fn[Msg] Element::roving_choice(
  self : Element[Msg],
  selected : Bool,
) -> Element[Msg] {
  self.assert_unsealed()
  self.control_flags = self.control_flags | @engine.ctrl_roving_choice
  if selected {
    self.control_flags = self.control_flags | @engine.ctrl_roving_selected
  } else {
    self.control_flags = self.control_flags &
      @engine.ctrl_roving_selected.lnot()
  }
  self
}

///|
/// Attach pre-normalized `(chord, command_id)` keymap bindings and command handler onto this node.
/// Keymap-only nodes automatically receive `ctrl_scroll_only` during `lower` so they never
/// swallow pointer clicks or hover.
pub fn[Msg] Element::keymap(
  self : Element[Msg],
  bindings : Array[(UInt32, UInt32)],
  on_command : (UInt32) -> Msg,
) -> Element[Msg] {
  self.assert_unsealed()
  self.keymap_bindings.clear()
  for b in bindings {
    self.keymap_bindings.push(b)
  }
  self.action = match self.action {
    Some(a) => Some({ ..a, command: Some(on_command), })
    None => Some({ ..ActionEntry::empty(), command: Some(on_command), })
  }
  self
}

///|
/// Mark this node `scope_dismissible` and bind its L3 Cancel (`Esc` / `Cmd+.`) dismiss message.
pub fn[Msg] Element::on_dismiss(self : Element[Msg], msg : Msg) -> Element[Msg] {
  self.assert_unsealed()
  self.focus_scope_flags = self.focus_scope_flags | @engine.scope_dismissible
  self.action = match self.action {
    Some(a) => Some({ ..a, dismiss: Some(msg), })
    None => Some({ ..ActionEntry::empty(), dismiss: Some(msg), })
  }
  self
}

///|
/// Attach generalized ActiveDescendant navigation (e.g. on a Combobox `text_input` pointing
/// to a keyed `VirtualList`, or on a focusable container with `target_key == 0UL`).
pub fn[Msg] Element::active_descendant(
  self : Element[Msg],
  target_key : UInt64,
  total_rows : Int32,
  active_row : Int32,
  row_h : Double,
  on_active : (Int32) -> Msg,
  on_activate? : (Int32) -> Msg,
) -> Element[Msg] {
  self.assert_unsealed()
  let safe_total = if total_rows > 0 { total_rows } else { 0 }
  let safe_row_h = if row_h.is_nan() || row_h.is_inf() || row_h < 0.0 {
    20.0
  } else {
    row_h
  }
  let ad : ActiveDescendantAction[Msg] = {
    target_key,
    active_row,
    total_rows: safe_total,
    row_h: safe_row_h,
    on_active,
    on_activate,
  }
  self.action = match self.action {
    Some(a) => Some({ ..a, active_descendant: Some(ad), })
    None => Some({ ..ActionEntry::empty(), active_descendant: Some(ad), })
  }
  self
}

///|
/// Transform message type and seal the source subtree (S1).
/// `LayoutStyle`, `PaintStyle`, and `StateDelta` are pure value structs and can be shared safely.
pub fn[Msg, Out] Element::map(
  self : Element[Msg],
  f : (Msg) -> Out,
) -> Element[Out] {
  self.seal()
  let mapped_kind : NodeKind[Out] = match self.kind {
    Box(kids) => {
      let out_kids : Array[Element[Out]] = Array(capacity=kids.length())
      for kid in kids {
        let mk = kid.map(f)
        mk.seal()
        out_kids.push(mk)
      }
      Box(out_kids)
    }
    Text(s, st, code) => Text(s, st, code)
  }
  let mapped_action : ActionEntry[Out]? = match self.action {
    Some(a) => {
      let mapped_click = match a.click {
        Some(m) => Some(f(m))
        None => None
      }
      let mapped_scroll = match a.scroll_settled {
        Some(h) => Some(fn(sx, sy) { f(h(sx, sy)) })
        None => None
      }
      let mapped_ti : TextInputAction[Out]? = match a.text_input {
        Some(ti) =>
          Some({
            value: ti.value,
            on_edit: fn(es) { f((ti.on_edit)(es)) },
            on_edit_op: match ti.on_edit_op {
              Some(h) => Some(fn(es, op) { f(h(es, op)) })
              None => None
            },
            filter: ti.filter,
            on_submit: match ti.on_submit {
              Some(sub) => Some(fn(s) { f(sub(s)) })
              None => None
            },
            overlay_style: ti.overlay_style,
            multiline: ti.multiline,
            tab_inserts: ti.tab_inserts,
          })
        None => None
      }
      let mapped_bucket = match a.scroll_bucket {
        Some(h) => Some(fn(b) { f(h(b)) })
        None => None
      }
      let mapped_var_vl : VarVirtualListAction[Out]? = match a.var_vl {
        Some(v) =>
          Some({
            list_key: v.list_key,
            total_rows: v.total_rows,
            viewport_h_pt: v.viewport_h_pt,
            window_start: v.window_start,
            window_end: v.window_end,
            on_window: fn(s, e) { f((v.on_window)(s, e)) },
            edit_log: v.edit_log,
            initial_est_pt: v.initial_est_pt,
            overscan_pt: v.overscan_pt,
            anchor_mode: v.anchor_mode,
            row_key: v.row_key,
          })
        None => None
      }
      let mapped_ad : ActiveDescendantAction[Out]? = match a.active_descendant {
        Some(ad) =>
          Some({
            target_key: ad.target_key,
            active_row: ad.active_row,
            total_rows: ad.total_rows,
            row_h: ad.row_h,
            on_active: fn(row) { f((ad.on_active)(row)) },
            on_activate: match ad.on_activate {
              Some(act_fn) => Some(fn(row) { f(act_fn(row)) })
              None => None
            },
          })
        None => None
      }
      let mapped_cmd = match a.command {
        Some(h) => Some(fn(cmd_id) { f(h(cmd_id)) })
        None => None
      }
      let mapped_dismiss = match a.dismiss {
        Some(m) => Some(f(m))
        None => None
      }
      let mapped_overlay_dismiss = match a.overlay_dismiss {
        Some(h) => Some(fn(reason) { f(h(reason)) })
        None => None
      }
      let mapped_overlay_exit_done = match a.overlay_exit_done {
        Some(m) => Some(f(m))
        None => None
      }
      let mapped_context_menu = match a.context_menu {
        Some(h) => Some(fn(x, y, seq_id) { f(h(x, y, seq_id)) })
        None => None
      }
      let mapped_drag = match a.drag {
        Some(h) => Some(fn(ev) { f(h(ev)) })
        None => None
      }
      Some({
        click: mapped_click,
        scroll_settled: mapped_scroll,
        text_input: mapped_ti,
        scroll_bucket: mapped_bucket,
        var_vl: mapped_var_vl,
        active_descendant: mapped_ad,
        command: mapped_cmd,
        dismiss: mapped_dismiss,
        overlay_dismiss: mapped_overlay_dismiss,
        overlay_exit_done: mapped_overlay_exit_done,
        context_menu: mapped_context_menu,
        drag: mapped_drag,
      })
    }
    None => None
  }
  {
    kind: mapped_kind,
    is_frozen: false,
    key: self.key,
    layout: self.layout,
    paint: self.paint,
    control_flags: self.control_flags,
    state_deltas: self.state_deltas.copy(),
    action: mapped_action,
    text_child_index: self.text_child_index,
    reveal_selection: self.reveal_selection,
    vl_meta: self.vl_meta,
    focus_scope_flags: self.focus_scope_flags,
    focus_group_mode: self.focus_group_mode,
    keymap_bindings: self.keymap_bindings.copy(),
    is_layer_stack_root: self.is_layer_stack_root,
    overlay_meta: self.overlay_meta,
    transform: self.transform,
    transform_deltas: self.transform_deltas.copy(),
    springs: self.springs.copy(),
    icon_source: self.icon_source,
    icon_tint: self.icon_tint,
    surface_spec: self.surface_spec,
    ax_role_flags: self.ax_role_flags,
    ax_label: self.ax_label,
    ax_extra: self.ax_extra,
  }
}

///|
/// Per-state-frame action table replaced wholesale on each `lower()`.
/// Keeps all `Msg` values outside `engine::Scene` (enforcing R1 & R2).
pub struct ActionTable[Msg] {
  priv entries : Array[ActionEntry[Msg]]
  priv has_var_vl : Bool
  priv reveal_targets : Array[(Int32, UInt64)]
}

///|
pub fn[Msg] ActionTable::length(self : ActionTable[Msg]) -> Int32 {
  self.entries.length()
}

///|
pub fn[Msg] ActionTable::dispatch_click(
  self : ActionTable[Msg],
  scope : Int32,
  slot : Int32,
) -> Msg? {
  if scope != 0 || slot < 0 || slot >= self.entries.length() {
    return None
  }
  self.entries[slot].click
}

///|
pub fn[Msg] ActionTable::dispatch_scroll_settled(
  self : ActionTable[Msg],
  scope : Int32,
  slot : Int32,
  sx : Float,
  sy : Float,
) -> Msg? {
  if scope != 0 || slot < 0 || slot >= self.entries.length() {
    return None
  }
  match self.entries[slot].scroll_settled {
    Some(h) => Some(h(sx, sy))
    None => None
  }
}

///|
fn[Msg] ActionTable::get_text_input(
  self : ActionTable[Msg],
  scope : Int32,
  slot : Int32,
) -> TextInputAction[Msg]? {
  if scope != 0 || slot < 0 || slot >= self.entries.length() {
    return None
  }
  self.entries[slot].text_input
}

///|
pub fn[Msg] ActionTable::dispatch_scroll_bucket(
  self : ActionTable[Msg],
  scope : Int32,
  slot : Int32,
  bucket : Int32,
) -> Msg? {
  if scope != 0 || slot < 0 || slot >= self.entries.length() {
    return None
  }
  match self.entries[slot].scroll_bucket {
    Some(h) => Some(h(bucket))
    None => None
  }
}

///|
fn[Msg] ActionTable::get_var_vl(
  self : ActionTable[Msg],
  scope : Int32,
  slot : Int32,
) -> VarVirtualListAction[Msg]? {
  if scope != 0 || slot < 0 || slot >= self.entries.length() {
    return None
  }
  self.entries[slot].var_vl
}

///|
fn[Msg] ActionTable::get_active_descendant(
  self : ActionTable[Msg],
  scope : Int32,
  slot : Int32,
) -> ActiveDescendantAction[Msg]? {
  if scope != 0 || slot < 0 || slot >= self.entries.length() {
    return None
  }
  self.entries[slot].active_descendant
}

///|
pub fn[Msg] ActionTable::dispatch_command(
  self : ActionTable[Msg],
  scope : Int32,
  slot : Int32,
  cmd_id : UInt32,
) -> Msg? {
  if scope != 0 || slot < 0 || slot >= self.entries.length() {
    return None
  }
  match self.entries[slot].command {
    Some(h) => Some(h(cmd_id))
    None => None
  }
}

///|
pub fn[Msg] ActionTable::dispatch_dismiss(
  self : ActionTable[Msg],
  scope : Int32,
  slot : Int32,
) -> Msg? {
  if scope != 0 || slot < 0 || slot >= self.entries.length() {
    return None
  }
  match self.entries[slot].overlay_dismiss {
    Some(h) => Some(h(Cancel))
    None => self.entries[slot].dismiss
  }
}

///|
pub fn[Msg] ActionTable::dispatch_overlay_dismiss(
  self : ActionTable[Msg],
  scope : Int32,
  slot : Int32,
  reason : DismissReason,
) -> Msg? {
  if scope != 0 || slot < 0 || slot >= self.entries.length() {
    return None
  }
  match self.entries[slot].overlay_dismiss {
    Some(h) => Some(h(reason))
    None => if reason is Cancel { self.entries[slot].dismiss } else { None }
  }
}

///|
pub fn[Msg] ActionTable::dispatch_overlay_exit_done(
  self : ActionTable[Msg],
  scope : Int32,
  slot : Int32,
) -> Msg? {
  if scope != 0 || slot < 0 || slot >= self.entries.length() {
    return None
  }
  self.entries[slot].overlay_exit_done
}

///|
pub fn[Msg] ActionTable::dispatch_context_menu(
  self : ActionTable[Msg],
  scope : Int32,
  slot : Int32,
  x_pt : Float,
  y_pt : Float,
  seq_id : UInt32,
) -> Msg? {
  if scope != 0 || slot < 0 || slot >= self.entries.length() {
    return None
  }
  match self.entries[slot].context_menu {
    Some(h) => Some(h(x_pt, y_pt, seq_id))
    None => None
  }
}

///|
/// Erase `Msg` generic boundary: seals `root`, clears `arena`, lowers the tree
/// into `@engine.FrameArena` SoA, and returns the frame's `ActionTable[Msg]`.
pub fn[Msg] lower(
  root : Element[Msg],
  arena : @engine.FrameArena,
) -> ActionTable[Msg] {
  let (actions, _) = lower_with_ax_data(root, arena)
  actions
}

///|
/// Lower `root` into `@engine.FrameArena` SoA and also return a temporary `arena_idx -> AxMeta`
/// map strictly inside `element/` (`docs/phase3-spec.md` §4.1.1 — never stored in `ActionTable`
/// or `FrameArena`).
pub fn[Msg] lower_with_ax(
  root : Element[Msg],
  arena : @engine.FrameArena,
) -> (ActionTable[Msg], Map[Int32, AxMeta]) {
  let (actions, data) = lower_with_ax_data(root, arena)
  let metas : Map[Int32, AxMeta] = Map([])
  for i, entry in data {
    metas[i] = entry.meta
  }
  (actions, metas)
}

///|
/// Keep runtime-only ownership and live key bindings out of the public AxMeta record.
priv struct AxData {
  meta : AxMeta
  key : UInt64
  owner_key : UInt64
  value : String
  bindings : Array[(UInt32, UInt32)]
}

///|
fn[Msg] lower_with_ax_data(
  root : Element[Msg],
  arena : @engine.FrameArena,
) -> (ActionTable[Msg], Map[Int32, AxData]) {
  root.seal()
  arena.clear()
  let entries : Array[ActionEntry[Msg]] = []
  let ax_map : Map[Int32, AxData] = Map([])
  let reveal_targets = []
  let root_idx = lower_node(root, -1, arena, entries, ax_map, reveal_targets)
  arena.set_root(root_idx)
  let mut has_var_vl = false
  for e in entries {
    if e.var_vl is Some(_) {
      has_var_vl = true
      break
    }
  }
  ({ entries, has_var_vl, reveal_targets, }, ax_map)
}

///|
fn[Msg] lower_node(
  el : Element[Msg],
  parent : Int32,
  arena : @engine.FrameArena,
  entries : Array[ActionEntry[Msg]],
  ax_map : Map[Int32, AxData],
  reveal_targets : Array[(Int32, UInt64)],
) -> Int32 {
  el.seal()
  let mut flags = el.control_flags
  let role = el.ax_role_flags & 0xFFFFU
  let passive = role == @host_protocol.ax_role_tooltip ||
    role == @host_protocol.ax_role_status ||
    role == @host_protocol.ax_role_modal_dialog ||
    role == @host_protocol.ax_role_error_message
  if passive {
    flags = flags & (@engine.ctrl_focusable | @engine.ctrl_text_input).lnot()
  }
  let (scope, slot) = match el.action {
    Some(act) if !passive => {
      // Any action-bearing node without click/text_input/drag (e.g. scroll, keymap, dismiss, AD)
      // sets ctrl_scroll_only so it never swallows pointer clicks or hover behind it.
      if act.click is None && act.text_input is None && act.drag is None {
        flags = flags | @engine.ctrl_scroll_only
      }
      let s = entries.length()
      entries.push(act)
      (0, s)
    }
    _ => (-1, -1)
  }
  let idx = match el.kind {
    Box(kids) => {
      // Enforce strict M1/M2 VirtualList container geometry contract at lowering boundary
      // so caller styling can never violate `padding=0, border=0, Column, Start, gap=0, Clip`,
      // and lock container height to `viewport_h_pt` (single source of truth with mounted window).
      let eff_layout = match el.vl_meta {
        Some((_, _, _, _, _, vh_f)) => {
          let base = el.layout
            .with_h(Pt(vh_f))
            .with_min_h(Pt(vh_f))
            .with_max_h(Pt(vh_f))
          {
            ..base,
            direction: Column,
            justify_content: Start,
            overflow: Clip,
            flex_grow: 0.0,
            flex_shrink: 0.0,
            gap: 0.0,
            pad_l: 0.0,
            pad_r: 0.0,
            pad_t: 0.0,
            pad_b: 0.0,
            border_width: 0.0,
          }
        }
        None =>
          match el.action {
            Some({ var_vl: Some(vact), .. }) => {
              let vh_f = Float::from_double(vact.viewport_h_pt)
              let base = el.layout
                .with_h(Pt(vh_f))
                .with_min_h(Pt(vh_f))
                .with_max_h(Pt(vh_f))
              {
                ..base,
                direction: Column,
                justify_content: Start,
                overflow: Clip,
                flex_grow: 0.0,
                flex_shrink: 0.0,
                gap: 0.0,
                pad_l: 0.0,
                pad_r: 0.0,
                pad_t: 0.0,
                pad_b: 0.0,
                border_width: 0.0,
              }
            }
            _ => el.layout
          }
      }
      let eff_layout = if el.surface_spec is Some(_) {
        { ..eff_layout, border_width: 0.0, }
      } else {
        eff_layout
      }
      let eff_paint = match (el.surface_spec, el.paint) {
        (Some(_), Some(p)) =>
          Some({
            ..p,
            border_color: @nb.Color::transparent(),
            shadow_blur_pt: 0.0,
            shadow_color: @nb.Color::transparent(),
            shadow_offset_x_pt: 0.0,
            shadow_offset_y_pt: 0.0,
          })
        _ => el.paint
      }
      let idx = arena.push_box(
        parent,
        el.key,
        eff_layout,
        eff_paint,
        scope,
        slot,
        control_flags=flags,
        state_deltas=el.state_deltas,
      )
      if el.focus_scope_flags != 0U {
        arena.set_focus_scope(idx, el.focus_scope_flags)
      }
      if el.focus_group_mode != @engine.focus_group_none {
        arena.set_focus_group(idx, el.focus_group_mode)
      }
      if el.is_layer_stack_root {
        arena.set_layer_stack_root(idx)
      }
      match el.overlay_meta {
        Some((lflags, lp_key, anchor)) =>
          arena.set_overlay_layer(idx, lflags, lp_key, anchor)
        None => ()
      }
      if el.transform is Some(_) || !el.transform_deltas.is_empty() {
        let base_xf = match el.transform {
          Some(xf) => xf
          None => @engine.TransformStyle::default()
        }
        arena.set_transform(idx, base_xf, el.transform_deltas)
      }
      if !el.springs.is_empty() {
        arena.set_springs(idx, el.springs)
      }
      match el.icon_source {
        Some(src) => arena.set_icon(idx, src, el.icon_tint)
        None => ()
      }
      match el.surface_spec {
        Some(spec) => arena.set_surface(idx, spec)
        None => ()
      }
      match el.vl_meta {
        Some((row_h, total_rows, first_row, bucket_h, rendered_bucket, _)) =>
          arena.set_virtual_list(
            idx, row_h, total_rows, first_row, bucket_h, rendered_bucket,
          )
        None => ()
      }
      for i = 0; i < kids.length(); i = i + 1 {
        let child_arena_idx = lower_node(
          kids[i],
          idx,
          arena,
          entries,
          ax_map,
          reveal_targets,
        )
        if el.text_child_index == i {
          arena.set_text_target(idx, child_arena_idx)
        }
      }
      idx
    }
    Text(content, style, code) => {
      let idx = arena.push_text(
        parent,
        el.key,
        el.layout,
        el.paint,
        content,
        style,
        scope,
        slot,
        code?,
        control_flags=flags,
        state_deltas=el.state_deltas,
      )
      if el.focus_scope_flags != 0U {
        arena.set_focus_scope(idx, el.focus_scope_flags)
      }
      if el.focus_group_mode != @engine.focus_group_none {
        arena.set_focus_group(idx, el.focus_group_mode)
      }
      if el.is_layer_stack_root {
        arena.set_layer_stack_root(idx)
      }
      match el.overlay_meta {
        Some((lflags, lp_key, anchor)) =>
          arena.set_overlay_layer(idx, lflags, lp_key, anchor)
        None => ()
      }
      if el.transform is Some(_) || !el.transform_deltas.is_empty() {
        let base_xf = match el.transform {
          Some(xf) => xf
          None => @engine.TransformStyle::default()
        }
        arena.set_transform(idx, base_xf, el.transform_deltas)
      }
      if !el.springs.is_empty() {
        arena.set_springs(idx, el.springs)
      }
      match el.icon_source {
        Some(src) => arena.set_icon(idx, src, el.icon_tint)
        None => ()
      }
      match el.surface_spec {
        Some(spec) => arena.set_surface(idx, spec)
        None => ()
      }
      idx
    }
  }
  if slot >= 0 && el.reveal_selection is Some(token) {
    reveal_targets.push((idx, token))
  }
  // A ComboBox changes its Esc/Tab bindings as it opens and closes. Resolve
  // these from the live control at L2.5, never twice against the frozen map.
  if !passive &&
    !el.keymap_bindings.is_empty() &&
    role != @host_protocol.ax_role_combo_box {
    arena.set_keymap_bindings(idx, el.keymap_bindings)
  }
  if el.ax_role_flags != 0U || !el.ax_label.is_empty() {
    let (owner_key, value) = el.ax_extra.unwrap_or((0UL, ""))
    ax_map[idx] = {
      meta: { role_flags: el.ax_role_flags, label: el.ax_label, },
      key: el.key,
      owner_key,
      value,
      bindings: el.keymap_bindings,
    }
  }
  idx
}
