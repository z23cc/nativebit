///|
/// Extensible user action enum (M1.1 `Click(Msg)`, M1.2 adds `ScrollSettled`).
pub(all) enum ActionEntry[Msg] {
  Click(Msg)
  ScrollSettled((Float, Float) -> Msg)
  ClickAndScrollSettled(Msg, (Float, Float) -> Msg)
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
  Text(String, @engine.TextStyle)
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
  }
}

///|
pub fn[Msg] text(
  content : String,
  size_pt~ : Float = 14.0,
  color~ : @nb.Color = @nb.Color::rgb(255, 255, 255),
) -> Element[Msg] {
  {
    kind: Text(content, { font_size_pt: size_pt, color, }),
    is_frozen: false,
    key: 0UL,
    layout: @engine.LayoutStyle::default(),
    paint: None,
    control_flags: @engine.ctrl_none,
    state_deltas: [],
    action: None,
  }
}

///|
/// Deterministic FNV-1a 64-bit hash over UTF-16 code units; never returns 0 (reserved for unkeyed).
fn hash_key_str(s : String) -> UInt64 {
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
    Text(_, _) => abort("Text element cannot accept children")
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
    Text(_, _) => abort("Text element cannot accept children")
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
pub fn[Msg] Element::on_click(self : Element[Msg], msg : Msg) -> Element[Msg] {
  self.assert_unsealed()
  self.action = match self.action {
    Some(ScrollSettled(h)) | Some(ClickAndScrollSettled(_, h)) =>
      Some(ClickAndScrollSettled(msg, h))
    _ => Some(Click(msg))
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
    Some(Click(m)) | Some(ClickAndScrollSettled(m, _)) =>
      Some(ClickAndScrollSettled(m, handler))
    _ => Some(ScrollSettled(handler))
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
      let out_kids : Array[Element[Out]] = []
      for i = 0; i < kids.length(); i = i + 1 {
        let mk = kids[i].map(f)
        mk.seal()
        out_kids.push(mk)
      }
      Box(out_kids)
    }
    Text(s, st) => Text(s, st)
  }
  let mapped_action : ActionEntry[Out]? = match self.action {
    Some(Click(m)) => Some(Click(f(m)))
    Some(ScrollSettled(h)) => Some(ScrollSettled(fn(sx, sy) { f(h(sx, sy)) }))
    Some(ClickAndScrollSettled(m, h)) =>
      Some(ClickAndScrollSettled(f(m), fn(sx, sy) { f(h(sx, sy)) }))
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
  }
}

///|
/// Per-state-frame action table replaced wholesale on each `lower()`.
/// Keeps all `Msg` values outside `engine::Scene` (enforcing R1 & R2).
pub struct ActionTable[Msg] {
  priv entries : Array[ActionEntry[Msg]]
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
  match self.entries[slot] {
    Click(msg) | ClickAndScrollSettled(msg, _) => Some(msg)
    ScrollSettled(_) => None
  }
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
  match self.entries[slot] {
    ScrollSettled(h) | ClickAndScrollSettled(_, h) => Some(h(sx, sy))
    Click(_) => None
  }
}

///|
/// Erase `Msg` generic boundary: seals `root`, clears `arena`, lowers the tree
/// into `@engine.FrameArena` SoA, and returns the frame's `ActionTable[Msg]`.
pub fn[Msg] lower(
  root : Element[Msg],
  arena : @engine.FrameArena,
) -> ActionTable[Msg] {
  root.seal()
  arena.clear()
  let entries : Array[ActionEntry[Msg]] = []
  let root_idx = lower_node(root, -1, arena, entries)
  arena.set_root(root_idx)
  { entries, }
}

///|
fn[Msg] lower_node(
  el : Element[Msg],
  parent : Int32,
  arena : @engine.FrameArena,
  entries : Array[ActionEntry[Msg]],
) -> Int32 {
  el.seal()
  let mut flags = el.control_flags
  let (scope, slot) = match el.action {
    Some(act) => {
      if act is ScrollSettled(_) {
        flags = flags | @engine.ctrl_scroll_only
      }
      let s = entries.length()
      entries.push(act)
      (0, s)
    }
    None => (-1, -1)
  }
  match el.kind {
    Box(kids) => {
      let idx = arena.push_box(
        parent,
        el.key,
        el.layout,
        el.paint,
        scope,
        slot,
        control_flags=flags,
        state_deltas=el.state_deltas,
      )
      for i = 0; i < kids.length(); i = i + 1 {
        let _ = lower_node(kids[i], idx, arena, entries)
      }
      idx
    }
    Text(content, style) =>
      arena.push_text(
        parent,
        el.key,
        el.layout,
        el.paint,
        content,
        style,
        scope,
        slot,
        control_flags=flags,
        state_deltas=el.state_deltas,
      )
  }
}
