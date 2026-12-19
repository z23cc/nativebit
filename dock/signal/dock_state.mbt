///|
pub using @layout {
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
  target : DropTarget?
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
}

///|
pub fn DockState::new(layout : DockLayout) -> DockState {
  { layout, drag: None, }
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
fn DockNode::drop_index(
  self : DockNode,
  target : DropTarget,
  tab : String,
) -> Int32? {
  match self {
    Tabs(id, tabs, _) if id == target.group =>
      Some(
        match tabs.search(tab) {
          Some(index) if index < target.slot => target.slot - 1
          _ => target.slot
        },
      )
    Tabs(_, _, _) => None
    Split(_, _, _, first, second) =>
      if first.drop_index(target, tab) is Some(index) {
        Some(index)
      } else {
        second.drop_index(target, tab)
      }
  }
}

///|
pub fn DockState::update(self : DockState, event : DockEvent) -> DockState {
  try {
    match event {
      Select(tab) => { ..self, layout: self.layout.select(tab), }
      Resize(split, ratio) =>
        { ..self, layout: self.layout.resize(split, ratio), }
      MoveTab(tab, group, index) =>
        { ..self, layout: self.layout.move_tab(tab, group, index), }
      DragTab(tab, ev, target) =>
        match ev.phase {
          Down => { ..self, drag: None, }
          Move => {
            let drag = if is_tab_drag(ev) || self.drag is Some(_) {
              Some({ tab, target, })
            } else {
              None
            }
            { ..self, drag, }
          }
          Cancel => { ..self, drag: None, }
          Up => {
            let cleared = { ..self, drag: None, }
            if (is_tab_drag(ev) || self.drag is Some(_)) &&
              target is Some(target) &&
              self.layout.root().drop_index(target, tab) is Some(index) {
              {
                ..cleared,
                layout: self.layout.move_tab(tab, target.group, index),
              }
            } else {
              cleared
            }
          }
        }
    }
  } catch {
    _ => { ..self, drag: None, }
  }
}

///|
let tab_bar_height : Float = 34.0

///|
fn tab_rects(bounds : @nb.Rect) -> (@nb.Rect, @nb.Rect, @nb.Rect) {
  let { x, y, w, h, } = bounds
  let strip = h.min(tab_bar_height)
  let toolbar = (h - strip).min(28.0)
  let body = h - strip - toolbar
  (
    @nb.Rect::new(x, y, w, strip),
    @nb.Rect::new(x, y + strip, w, body),
    @nb.Rect::new(x, y + strip + body, w, toolbar),
  )
}

///|
fn DockNode::content_bounds(
  self : DockNode,
  tab : String,
  bounds : @nb.Rect,
) -> @nb.Rect? {
  match self {
    Tabs(_, _, Some(active)) if active == tab => {
      let (_, body, _) = tab_rects(bounds)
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
  self.layout.root().content_bounds(tab, bounds.sanitize())
}

///|
fn tab_width(width : Float, count : Int32) -> Float {
  (width / Float::from_int(count.max(1))).min(176.0)
}
