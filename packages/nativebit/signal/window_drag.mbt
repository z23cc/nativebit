///|
#derive(Eq, Debug)
pub(all) struct TitlebarInsets {
  height : Float
  safe_left : Float
  safe_right : Float
}

///|
/// The room the system takes in the title bar of this window, in points; a reactive read. All
/// zero on the web.
pub fn SceneDriver::titlebar_insets(self : SceneDriver) -> TitlebarInsets {
  let bar = match self.titlebar {
    Some(value) => value
    None => {
      let value : Signal[TitlebarInsets] = self.root_scope.signal({
        height: 0.0,
        safe_left: 0.0,
        safe_right: 0.0,
      })
      self.titlebar = Some(value)
      value
    }
  }
  bar.get()
}

///|
pub fn SceneDriver::set_titlebar_insets(
  self : SceneDriver,
  value : TitlebarInsets,
) -> Unit {
  match self.titlebar {
    Some(s) => ignore(s.set_if_changed(value))
    None => self.titlebar = Some(self.root_scope.signal(value))
  }
}

///|
/// Makes `node` an area that drags the window, until its scope is disposed. Controls inside it
/// keep their clicks: the host takes them out of the area.
pub fn SceneDriver::window_drag_region(
  self : SceneDriver,
  node : NodeHandle,
) -> Bool {
  self.mark_window_region(node, Drag)
}

///|
#derive(Eq, Debug)
pub(all) enum WindowControl {
  Minimize
  Maximize
  Close
}

///|
priv enum WindowRegion {
  Drag
  Control(WindowControl)
}

///|
/// Marks `node` as a window button that the app draws, for the system to hit test. The click
/// handler of the node does the action itself.
pub fn SceneDriver::window_control(
  self : SceneDriver,
  node : NodeHandle,
  control : WindowControl,
) -> Bool {
  self.mark_window_region(node, Control(control))
}

///|
fn SceneDriver::mark_window_region(
  self : SceneDriver,
  node : NodeHandle,
  region : WindowRegion,
) -> Bool {
  guard physical_equal(node.scene(), self.scene) &&
    node.is_alive() &&
    !node.scope().is_disposed() &&
    !self.graph.is_write_gate_closed() else {
    return false
  }
  let ids = match self.window_regions {
    Some(ids) => ids
    None => {
      let ids = Map([])
      self.window_regions = Some(ids)
      ids
    }
  }
  let key = pack_id(node.id())
  if !ids.contains(key) {
    node.scope().on_cleanup(() => ids.remove(key))
  } else if region is Drag {
    return true
  }
  ids[key] = region
  self.scene.mark_dirty(@engine.dirty_paint)
  true
}

///|
pub fn SceneDriver::window_drag_rects(self : SceneDriver) -> Array[@nb.Rect]? {
  self.window_hit_regions().map(pair => pair.0)
}

///|
pub fn SceneDriver::window_hit_regions(
  self : SceneDriver,
) -> (Array[@nb.Rect], Array[(WindowControl, @nb.Rect)])? {
  guard self.window_regions is Some(ids) else { return None }
  let bar = self.titlebar_insets()
  let left = if bar.safe_left > 4.0 { bar.safe_left } else { 4.0 }
  let right = if bar.safe_right > 4.0 { bar.safe_right } else { 4.0 }
  let bounds = @nb.Rect::new(4, 4, self.vw - 8, self.vh - 8)
  let caption = @nb.Rect::new(left, 0, self.vw - left - right, bar.height)
  let hits = self.scene.window_regions(
    bounds,
    caption,
    id => ids.get(pack_id(id)),
    id => self.takes_pointer(id, observers=false),
  )
  let drag = []
  let buttons = []
  for (kind, r) in hits {
    match kind {
      Drag => drag.push(r)
      Control(button) => buttons.push((button, r))
    }
  }
  Some((drag, buttons))
}

///|
/// Whether the app has to draw the window buttons on this host. The host sets it before the app
/// mounts.
pub fn SceneDriver::draws_window_controls(self : SceneDriver) -> Bool {
  self.draws_controls
}

///|
pub fn SceneDriver::set_draws_window_controls(
  self : SceneDriver,
  value : Bool,
) -> Unit {
  self.draws_controls = value
}

///|
pub fn SceneDriver::set_window_action(
  self : SceneDriver,
  action : ((WindowControl) -> Bool)?,
) -> Unit {
  self.window_action = action
}

///|
pub fn SceneDriver::minimize_window(self : SceneDriver) -> Bool {
  self.window_action is Some(run) && run(Minimize)
}

///|
pub fn SceneDriver::toggle_maximize_window(self : SceneDriver) -> Bool {
  self.window_action is Some(run) && run(Maximize)
}

///|
pub fn SceneDriver::close_window(self : SceneDriver) -> Bool {
  self.window_action is Some(run) && run(Close)
}

///|
pub fn SceneDriver::window_maximized(self : SceneDriver) -> Bool {
  if self.maximized is Some(state) {
    return state.get()
  }
  let state = self.root_scope.signal(false)
  self.maximized = Some(state)
  state.get()
}

///|
pub fn SceneDriver::set_window_maximized(
  self : SceneDriver,
  value : Bool,
) -> Unit {
  if self.maximized is Some(state) {
    ignore(state.set_if_changed(value))
  } else if value {
    self.maximized = Some(self.root_scope.signal(true))
  }
}

///|
fn SceneDriver::takes_pointer(
  self : SceneDriver,
  id : @engine.StableId,
  observers~ : Bool,
) -> Bool {
  let k = pack_id(id)
  (self.drag_hook is Some(d) && d.handlers.contains(k)) ||
  (self.context_hook is Some(c) && c.handlers.contains(k)) ||
  (
    observers &&
    self.watch_ctl is Some(w) &&
    w.pointers is Some(nodes) &&
    nodes.contains(k)
  )
}
