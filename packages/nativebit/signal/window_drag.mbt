///|
#derive(Eq, @debug.Debug)
pub(all) struct TitlebarInsets {
  height : Float
  safe_left : Float
  safe_right : Float
}

///|
/// 在绑定或 effect 中读取当前窗口的标题栏安全边距（pt）。Web 返回全零。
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
/// 标记节点为窗口拖动区域，随节点作用域销毁。交互控件由宿主自动扣除。
pub fn SceneDriver::window_drag_region(
  self : SceneDriver,
  node : NodeHandle,
) -> Bool {
  guard physical_equal(node.scene(), self.scene) &&
    node.is_alive() &&
    !node.scope().is_disposed() &&
    !self.graph.is_write_gate_closed() else {
    return false
  }
  let ids = match self.drag_regions {
    Some(ids) => ids
    None => {
      let ids = Map([])
      self.drag_regions = Some(ids)
      ids
    }
  }
  let key = pack_id(node.id())
  if !ids.contains(key) {
    ids[key] = true
    self.scene.mark_dirty(@engine.dirty_paint)
    node.scope().on_cleanup(() => ids.remove(key))
  }
  true
}

///|
pub fn SceneDriver::window_drag_rects(self : SceneDriver) -> Array[@nb.Rect]? {
  guard self.drag_regions is Some(ids) else { return None }
  let bar = self.titlebar_insets()
  let left = if bar.safe_left > 4.0 { bar.safe_left } else { 4.0 }
  let right = if bar.safe_right > 4.0 { bar.safe_right } else { 4.0 }
  let bounds = @nb.Rect::new(4, 4, self.vw - 8, self.vh - 8)
  let caption = @nb.Rect::new(left, 0, self.vw - left - right, bar.height)
  Some(
    self.scene.window_drag_rects(
      bounds,
      caption,
      id => ids.contains(pack_id(id)),
      id => {
        let k = pack_id(id)
        (self.drag_hook is Some(d) && d.handlers.contains(k)) ||
        (self.context_hook is Some(c) && c.handlers.contains(k))
      },
    ),
  )
}
