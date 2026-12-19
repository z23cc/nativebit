///|
struct DropTarget {
  group : String
  slot : Int32
}

///|
priv struct TabDrag {
  tab : String
  target : DropTarget?
}

///|
pub enum DockEvent {
  Select(String)
  Resize(String, Double)
  MoveTab(String, String, Int32)
  DragTab(String, @element.DragEvent, DropTarget?)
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
fn is_tab_drag(ev : @element.DragEvent) -> Bool {
  let dx = (ev.x_pt - ev.start_x_pt).abs()
  let dy = (ev.y_pt - ev.start_y_pt).abs()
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
