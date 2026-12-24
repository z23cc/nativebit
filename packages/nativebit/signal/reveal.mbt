///|
/// Made by the first `on_reveal`.
priv struct RevealHook {
  nodes : Map[UInt64, (@nb.Rect) -> @nb.Rect]
  /// The moving end of a text selection was just brought into view. It says more exactly what the
  /// user looks at than the focused node around it, which must not be brought back over it.
  mut selection_shown : Bool
}

///|
/// Tells whoever moves the content of `node` about, a zoomed viewport say, what has to come into
/// view in it: a node inside that keyboard focus went to, and the caret while the user types or
/// moves it by key. A pointer that presses or selects text never moves what is under it.
///
/// `handler` gets the rectangle where the accepted frame shows it, in points of `node` from its top
/// left corner, and answers where it will be once the handler has moved the content. The innermost
/// node is asked first and the next one out gets its answer. The handler goes with the node's
/// `Scope`.
pub fn SceneDriver::on_reveal(
  self : SceneDriver,
  node : NodeHandle,
  handler : (@nb.Rect) -> @nb.Rect,
) -> Bool {
  guard physical_equal(node.scene(), self.scene) && node.is_alive() else {
    return false
  }
  let ctl = self.watch_ctl()
  let nodes = match ctl.reveal {
    Some(h) => h.nodes
    None => {
      let h : RevealHook = { nodes: Map([]), selection_shown: false, }
      ctl.reveal = Some(h)
      ctl.focuses.push(self.reveal_watch(h))
      h.nodes
    }
  }
  let key = pack_id(node.id())
  if !nodes.contains(key) {
    node.scope().on_cleanup(() => nodes.remove(key))
  }
  nodes[key] = handler
  true
}

///|
/// Runs with the focus readers. What moved is looked up in the first accepted frame that shows it.
fn SceneDriver::reveal_watch(
  self : SceneDriver,
  hook : RevealHook,
) -> () -> Bool {
  let caret_key = () => {
    self
    .focused_overlay_edit()
    .map(at => (self.ime_session, at.revision, at.edit.focus))
  }
  let mut focus = self.owner_focus()
  let mut caret = caret_key()
  // The frame to wait for, by `accepted`.
  let mut focus_at : Int32? = None
  let mut caret_at : Int32? = None
  let mut presses = self.presses
  () => {
    let now = self.owner_focus()
    let typed = caret_key()
    // A press that began and ended since the last look counts as well.
    let by_pointer = self.pointer is Some(_) || presses != self.presses
    if self.pointer is None {
      presses = self.presses
    }
    if by_pointer {
      focus_at = None
      caret_at = None
    } else {
      if now != focus {
        focus_at = if now.is_present() && self.scene.is_focus_visible() {
          let stale = self.scene.dirty_flags() != 0U ||
            self.scene.needs_layout()
          Some(self.accepted + (if stale { 1 } else { 0 }))
        } else {
          None
        }
      }
      if typed != caret {
        caret_at = typed.map(_ => self.accepted + 1)
      }
    }
    if hook.selection_shown {
      hook.selection_shown = false
      focus_at = None
    }
    focus = now
    caret = typed
    if focus_at is Some(n) && self.accepted >= n {
      focus_at = None
      if self.scene.accepted_node(now) is Some(n) &&
        self.reveal_in(hook, now, n.window_rect) &&
        caret_at is Some(_) {
        // The caret went along: where it is now is only in the next frame.
        caret_at = Some(self.accepted + 1)
      }
    }
    if caret_at is Some(n) && self.accepted >= n {
      caret_at = None
      if self.accepted_caret is Some((_, shown)) {
        self.reveal_in(hook, now, shown.rect_pt) |> ignore
      }
    }
    false
  }
}

///|
/// Hands the window rectangle `r`, on or in `id`, to the handlers around `id`. Whether one moved
/// it.
fn SceneDriver::reveal_in(
  self : SceneDriver,
  hook : RevealHook,
  id : @engine.StableId,
  from : @nb.Rect,
) -> Bool {
  let around = []
  self.scene.ax_live_is_hidden(id, p => {
    let at = engine_unpack(p)
    if at != id && hook.nodes.contains(pack_id(at)) {
      around.push(at)
    }
    false
  })
  |> ignore
  let mut r = from
  for at in around {
    guard self.reveal_at(hook, at, r) is Some(moved) else { break }
    r = moved
  }
  (r.x - from.x).abs() > 0.01 || (r.y - from.y).abs() > 0.01
}

///|
/// Hands the window rectangle `r` to the handler of `at`, `None` without one. The answer is where
/// `r` will be in the window.
fn SceneDriver::reveal_at(
  self : SceneDriver,
  hook : RevealHook,
  at : @engine.StableId,
  r : @nb.Rect,
) -> @nb.Rect? {
  guard hook.nodes.get(pack_id(at)) is Some(handler) &&
    self.scene.accepted_node(at) is Some(view) else {
    return None
  }
  let sx = Float::from_double(view.map.sx)
  let sy = Float::from_double(view.map.sy)
  let (x, y) = view.local_point(r.x, r.y)
  let to = handler(@nb.Rect::new(x, y, r.w / sx, r.h / sy))
  Some(
    @nb.Rect::new(
      view.window_rect.x + to.x * sx,
      view.window_rect.y + to.y * sy,
      to.w * sx,
      to.h * sy,
    ),
  )
}
