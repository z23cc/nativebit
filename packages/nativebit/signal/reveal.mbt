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
      if self.scene.accepted_node(now) is Some({ map, layout_rect, }) &&
        self.reveal_in(hook, now, { map, rect: layout_rect, }) &&
        caret_at is Some(_) {
        // The caret went along: where it is now is only in the next frame.
        caret_at = Some(self.accepted + 1)
      }
    }
    if caret_at is Some(n) && self.accepted >= n {
      caret_at = None
      if self.accepted_caret is Some(_) &&
        self.scene.drawn_caret(now) is Some((text, rect)) &&
        self.scene.accepted_node(text) is Some({ map, .. }) {
        self.reveal_in(hook, now, { map, rect, }) |> ignore
      }
    }
    false
  }
}

///|
/// A rectangle where a node laid it out, and how that node is shown. It goes from node to node in
/// place of the window's, which of a turned one is larger each time it is turned back.
priv struct LaidRect {
  map : @engine.NodeMap
  rect : @nb.Rect
}

///|
/// Hands `r`, on or in `id`, to the handlers around `id`. Whether one moved it.
fn SceneDriver::reveal_in(
  self : SceneDriver,
  hook : RevealHook,
  id : @engine.StableId,
  from : LaidRect,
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
  let mut moved = false
  for at in around {
    guard self.reveal_at(hook, at, r) is Some((to, by)) else { break }
    r = to
    moved = moved || by
  }
  moved
}

///|
/// Hands `r` to the handler of `at`, `None` without one. The answer is where it will be, and whether
/// that is somewhere else.
fn SceneDriver::reveal_at(
  self : SceneDriver,
  hook : RevealHook,
  at : @engine.StableId,
  r : LaidRect,
) -> (LaidRect, Bool)? {
  guard hook.nodes.get(pack_id(at)) is Some(handler) &&
    self.scene.accepted_node(at) is Some(view) else {
    return None
  }
  let { map, layout_rect: box, } = view
  let was = map.unmap_from(r.map, r.rect)
  let to = handler(@nb.Rect::new(was.x - box.x, was.y - box.y, was.w, was.h))
  let rect = @nb.Rect::new(to.x + box.x, to.y + box.y, to.w, to.h)
  Some(
    (
      { map, rect, },
      (rect.x - was.x).abs() > 0.01 || (rect.y - was.y).abs() > 0.01,
    ),
  )
}
