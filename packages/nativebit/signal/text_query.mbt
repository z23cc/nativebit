///|
/// Questions about laid out text, and nodes placed over it.

///|
/// Handlers that follow the layout and the inline links of the window, reachable only through
/// `SceneDriver::on_layout` and `SceneDriver::mark_link`: other apps only see a `None` hook.
priv struct LayoutHook {
  handlers : Map[UInt64, () -> Bool]
  links : Map[UInt64, Unit]
  /// Calls every handler, and says whether one of them asks for another layout.
  run : () -> Bool
}

///|
fn SceneDriver::layout_hook(self : SceneDriver) -> LayoutHook {
  match self.layout_hook {
    Some(h) => h
    None => {
      let handlers : Map[UInt64, () -> Bool] = Map([])
      let run = () => {
        let mut again = false
        for k in handlers.keys().to_array() {
          if handlers.get(k) is Some(f) && f() {
            again = true
          }
        }
        again
      }
      let h : LayoutHook = { handlers, links: Map([]), run, }
      self.layout_hook = Some(h)
      h
    }
  }
}

///|
/// Calls `handler` after every layout of the window, to place nodes over what `node` laid out with
/// `Scene::set_layout_rect`. It returns `true` when it added or removed nodes, and the layout runs
/// once more. The handler belongs to the node's `Scope`.
pub fn SceneDriver::on_layout(
  self : SceneDriver,
  node : NodeHandle,
  handler : () -> Bool,
) -> Bool {
  guard physical_equal(node.scene(), self.scene) && node.is_alive() else {
    return false
  }
  let hook = self.layout_hook()
  let key = pack_id(node.id())
  hook.handlers[key] = handler
  node.scope().on_cleanup(() => hook.handlers.remove(key))
  true
}

///|
/// Makes `node` an inline link for the hosts, which show a pointing hand over it. What it does when
/// pressed is `on_action`'s.
pub fn SceneDriver::mark_link(self : SceneDriver, node : NodeHandle) -> Bool {
  guard physical_equal(node.scene(), self.scene) && node.is_alive() else {
    return false
  }
  let hook = self.layout_hook()
  let key = pack_id(node.id())
  hook.links[key] = ()
  node.scope().on_cleanup(() => hook.links.remove(key))
  true
}

///|
/// Whether the pointer is over an inline link.
pub fn SceneDriver::is_over_link(self : SceneDriver) -> Bool {
  self.layout_hook is Some(h) &&
  h.links.contains(pack_id(self.scene.hovered_id()))
}

///|
/// `Scene::text_position_at` for `node`, `None` before the first frame.
pub fn SceneDriver::text_position_at(
  self : SceneDriver,
  node : NodeHandle,
  x_pt : Float,
  y_pt : Float,
) -> Int32? {
  guard self.text_shaper is Some(shaper) else { return None }
  self.scene.text_position_at(shaper, node.id(), x_pt, y_pt)
}

///|
/// `Scene::text_range_rects` for `node`, empty before the first frame.
pub fn SceneDriver::text_range_rects(
  self : SceneDriver,
  node : NodeHandle,
  start : Int32,
  end : Int32,
) -> Array[@nb.Rect] {
  guard self.text_shaper is Some(shaper) else { return [] }
  self.scene.text_range_rects(shaper, node.id(), start, end)
}

///|
/// The word at offset `pos` of the text of this node. See `Scene::text_range_at`.
pub fn NodeHandle::text_word_at(
  self : NodeHandle,
  pos : Int32,
) -> (Int32, Int32)? {
  self.scene.text_range_at(self.id, pos)
}

///|
/// The visual line that holds offset `pos` of the text of this node.
pub fn NodeHandle::text_line_at(
  self : NodeHandle,
  pos : Int32,
) -> (Int32, Int32)? {
  self.scene.text_range_at(self.id, pos, line=true)
}

///|
/// Whether this node hides some of its text. See `Scene::is_text_truncated`.
pub fn NodeHandle::is_text_truncated(self : NodeHandle) -> Bool {
  self.scene.is_text_truncated(self.id)
}
