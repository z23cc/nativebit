///|
/// Which cursor the pointer has: one rule for every host.

///|
pub using @host {type CursorKind}

///|
/// Where the pointer is for `SceneDriver::bind_cursor`: `x` and `y` are in the coordinates the node
/// was laid out in, like its box `rect`, at any zoom (`DragEvent` has the same). `dragging` is
/// whether a drag that began on the node is open.
#derive(Eq, Debug)
pub(all) struct CursorPoint {
  x : Float
  y : Float
  rect : @nb.Rect
  dragging : Bool
}

///|
/// The nodes with a cursor of their own, reachable only through `SceneDriver::bind_cursor`: an app
/// that binds none links none of it.
priv struct CursorHook {
  nodes : Map[UInt64, (CursorPoint) -> CursorKind?]
  /// The inline links (`mark_link`), which are part of the text around them.
  links : Map[UInt64, Unit]
  /// Takes the driver as an argument, since one it held would hold it back.
  resolve : (SceneDriver) -> CursorKind?
}

///|
fn resolve_cursor(
  driver : SceneDriver,
  nodes : Map[UInt64, (CursorPoint) -> CursorKind?],
) -> CursorKind? {
  let scene = driver.scene
  let mut drag = None
  let (top, x, y) = match driver.pointer {
    Some({ drag: Some(s), click, .. }) => {
      drag = Some(s)
      // The press is a click until its drag is claimed.
      let from = if click.is_present() && !s.claimed { click } else { s.id }
      (from, s.window_x, s.window_y)
    }
    _ => {
      guard driver.pointer_at is Some((x, y)) else { return None }
      (driver.hit_accepted(x, y, false), x, y)
    }
  }
  guard top.is_present() else { return None }
  let mut kind : CursorKind? = None
  let mut found = false
  scene.ax_live_is_hidden(top, p => {
    let id = engine_unpack(p)
    let flags = scene.control_flags_of(id)
    if (flags & @engine.ctrl_disabled) != 0U {
      // Nothing in a disabled box has a cursor, so the walk goes on to the last one.
      kind = None
      found = true
    } else if !found {
      if nodes.get(pack_id(id)) is Some(f) &&
        scene.accepted_node(id) is Some(at) {
        let (x, y) = at.map.unmap_point(x, y)
        kind = f({
          x,
          y,
          rect: at.layout_rect,
          dragging: drag is Some(s) && s.id == id,
        })
      }
      if kind is None &&
        (flags & (@engine.ctrl_text_input | @engine.ctrl_editable_text)) != 0U {
        kind = Some(IBeam)
      }
      found = kind is Some(_) || scene.action_ref(id) is Some(_)
    }
    false
  })
  |> ignore
  kind
}

///|
/// Gives `node` and what is in it a cursor. `cursor` says which one for where the pointer is, and
/// `None` leaves it to the nodes around. The closest node decides: one bound here, a text field with
/// its I-beam, or a control that can be clicked, which has the platform's own. A drag keeps to the
/// node it began on until it ends, wherever the pointer goes, and to the control that a release
/// would still click before `claim_drag`. In a disabled box nothing has a cursor of its own.
///
/// `cursor` runs after input and after each frame while the pointer is there, so it only reads. The
/// binding goes with the node's `Scope`, and a second one replaces it. Returns `false` for a node of
/// another window or one already released.
pub fn SceneDriver::bind_cursor(
  self : SceneDriver,
  node : NodeHandle,
  cursor : (CursorPoint) -> CursorKind?,
) -> Bool {
  guard physical_equal(node.scene(), self.scene) && node.is_alive() else {
    return false
  }
  let hook = match self.cursor_hook {
    Some(h) => h
    None => {
      let nodes : Map[UInt64, (CursorPoint) -> CursorKind?] = Map([])
      let h : CursorHook = {
        nodes,
        links: Map([]),
        resolve: d => resolve_cursor(d, nodes),
      }
      self.cursor_hook = Some(h)
      h
    }
  }
  let key = pack_id(node.id())
  if !hook.nodes.contains(key) {
    node.scope().on_cleanup(() => hook.nodes.remove(key))
  }
  hook.nodes[key] = cursor
  true
}

///|
/// Makes `node` an inline link, which has a pointing hand on every host. What it does when pressed
/// is `on_action`'s.
pub fn SceneDriver::mark_link(self : SceneDriver, node : NodeHandle) -> Bool {
  guard self.bind_cursor(node, _ => Some(PointingHand)) &&
    self.cursor_hook is Some(h) else {
    return false
  }
  let key = pack_id(node.id())
  h.links[key] = ()
  node.scope().on_cleanup(() => h.links.remove(key))
  true
}

///|
/// The cursor the window has to show now for what is under the pointer, `None` where nothing asks
/// for one. A host reads it after input and after each frame.
pub fn SceneDriver::cursor(self : SceneDriver) -> CursorKind? {
  if self.pointer is Some({ text: Some(_), .. }) {
    return Some(IBeam)
  }
  if self.cursor_hook is Some(h) {
    return (h.resolve)(self)
  }
  if (
      self.scene.control_flags_of(self.scene.hovered_id()) &
      @engine.ctrl_text_input
    ) !=
    0U {
    Some(IBeam)
  } else {
    None
  }
}
