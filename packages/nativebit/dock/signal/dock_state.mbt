///|
pub using @layout {
  type Edge,
  type EdgeDock,
  type Placement,
  type DockNode,
  type DockLayout,
  type SplitAxis,
  type DockError,
  min_ratio,
  max_ratio,
}

///|
pub(all) struct DropTarget {
  group : String
  slot : Int32
}

///|
priv struct TabDrag {
  tab : String
  target : Placement?
}

///|
pub(all) enum DockEvent {
  Select(String)
  Resize(String, Double)
  MoveTab(String, String, Int32)
  DragTab(String, @sg.DragEvent, DropTarget?)
}

///|
/// Transient view state. Persist its layout, then initialize a fresh state on restore.
struct DockState {
  layout : DockLayout
  drag : TabDrag?
  zoomed : String?
  selected : String?
}

///|
pub fn DockState::new(layout : DockLayout) -> DockState {
  { layout, drag: None, zoomed: None, selected: None, }
}

///|
pub fn DockState::layout(self : DockState) -> DockLayout {
  self.layout
}

///|
fn is_tab_drag(ev : @sg.DragEvent) -> Bool {
  let dx = (ev.x - ev.start_x).abs()
  let dy = (ev.y - ev.start_y).abs()
  dx >= 5.0 || dy >= 5.0
}

///|
pub fn DockState::zoom(self : DockState, group : String?) -> DockState {
  let mut zoomed = None
  if group is Some(g) {
    for t in self.layout.trees() {
      t.visit((id, _, a) => if id == g && a is Some(_) { zoomed = group })
    }
  }
  { ..self, zoomed, drag: None, }
}

///|
pub fn DockState::with_layout(
  self : DockState,
  layout : DockLayout,
) -> DockState {
  { ..self, layout, }.zoom(self.zoomed)
}

///|
fn DockNode::visit(
  self : DockNode,
  f : (String, Array[String], String?) -> Unit,
) -> Unit {
  match self {
    Tabs(id, tabs, active) => f(id, tabs, active)
    Split(_, _, _, a, b) => {
      a.visit(f)
      b.visit(f)
    }
  }
}

///|
let edges : Array[(Edge, String)] = [
  (Left, "Left"),
  (Right, "Right"),
  (Bottom, "Bottom"),
]

///|
fn DockLayout::trees(self : DockLayout) -> Array[DockNode] {
  let out = [self.root()]
  for (k, _) in edges {
    if self.edge(k) is Some(v) {
      out.push(v.root)
    }
  }
  out
}

///|
/// Preview an external tab drag without moving the panel.
pub fn DockState::preview_drop(
  self : DockState,
  tab : String,
  target : Placement?,
) -> DockState {
  { ..self, drag: Some({ tab, target, }), }
}

///|
/// Insertion slots count tabs before the source is removed.
fn DockState::drag_tab(
  self : DockState,
  tab : String,
  ev : @sg.DragEvent,
  target : Placement?,
) -> DockState {
  let clear = { ..self, drag: None, }
  if !is_tab_drag(ev) && self.drag is None {
    return clear
  }
  match ev.phase {
    Down | Cancel => clear
    Move => self.preview_drop(tab, target)
    Up => {
      guard target is Some(place) else { return clear }
      clear.place(tab, place)
    }
  }
}

///|
fn DockState::place(
  self : DockState,
  tab : String,
  place : Placement,
) -> DockState {
  let mut dest = place
  if place is At(group, slot) {
    for t in self.layout.trees() {
      t.visit((id, tabs, _) => {
        if id == group && tabs.search(tab) is Some(i) && i < slot {
          dest = At(group, slot - 1)
        }
      })
    }
  }
  let layout = self.layout.drop_tab(tab, dest) catch { _ => return self }
  if physical_equal(layout, self.layout) {
    return self
  }
  let zoom = if dest is At(_, _) { self.zoomed } else { None }
  { ..self, layout, selected: Some(tab), }.zoom(zoom)
}

///|
pub fn DockState::update(self : DockState, event : DockEvent) -> DockState {
  try {
    match event {
      Select(tab) =>
        { ..self, layout: self.layout.select(tab), selected: Some(tab), }
      Resize(split, ratio) =>
        { ..self, layout: self.layout.resize(split, ratio), }
      MoveTab(tab, group, index) =>
        self.with_layout(self.layout.move_tab(tab, group, index))
      DragTab(tab, ev, target) =>
        self.drag_tab(tab, ev, target.map(t => At(t.group, t.slot)))
    }
  } catch {
    _ => { ..self, drag: None, }
  }
}

///|
let tab_bar_height : Float = 34.0

///|
fn tab_rects(bounds : @nb.Rect) -> (@nb.Rect, @nb.Rect) {
  let { x, y, w, h, } = bounds
  let strip = h.min(tab_bar_height)
  (@nb.Rect::new(x, y, w, strip), @nb.Rect::new(x, y + strip, w, h - strip))
}

///|
fn DockNode::content_bounds(
  self : DockNode,
  tab : String,
  bounds : @nb.Rect,
) -> @nb.Rect? {
  match self {
    Tabs(_, _, Some(active)) if active == tab => {
      let (_, body) = tab_rects(bounds)
      Some(body)
    }
    Tabs(_, _, _) => None
    Split(_, axis, ratio, first, second) => {
      let (a, _, b) = split_rects(bounds, axis, ratio)
      if first.content_bounds(tab, a) is Some(body) {
        Some(body)
      } else {
        second.content_bounds(tab, b)
      }
    }
  }
}

///|
/// Return the active tab's content rectangle in window points.
pub fn DockState::content_bounds(
  self : DockState,
  tab : String,
  bounds : @nb.Rect,
) -> @nb.Rect? {
  self
  .display(bounds.sanitize(), false, _ => false)
  .content_bounds(tab, bounds.sanitize())
}
