///|
/// Questions about laid out text, and nodes placed over it.

///|
/// Handlers that follow the layout, reachable only through `SceneDriver::on_layout`: other apps only
/// see a `None` hook.
priv struct LayoutHook {
  mut remeasure : Bool
  insets : Map[UInt64, Double]
  handlers : Map[UInt64, (Bool) -> Bool]
  /// Calls every handler, and says whether one of them asks for another layout.
  run : (Bool) -> Bool
}

///|
fn SceneDriver::layout_hook(self : SceneDriver) -> LayoutHook {
  match self.layout_hook {
    Some(h) => h
    None => {
      let handlers : Map[UInt64, (Bool) -> Bool] = Map([])
      let run = laid_out => {
        let mut again = false
        for k in handlers.keys().to_array() {
          if handlers.get(k) is Some(f) && f(laid_out) {
            again = true
          }
        }
        again
      }
      let h : LayoutHook = { handlers, run, remeasure: false, insets: Map([]), }
      self.layout_hook = Some(h)
      h
    }
  }
}

///|
/// Calls `handler` before the window draws, to place nodes over what `node` laid out with
/// `Scene::set_layout_rect`. Its argument is `true` after a layout, and `false` in a frame that
/// needed none, where only what the handler itself depends on can have changed. It returns `true`
/// when it added or removed nodes, and the layout runs once more. The handler belongs to the
/// node's `Scope`.
pub fn SceneDriver::on_layout(
  self : SceneDriver,
  node : NodeHandle,
  handler : (Bool) -> Bool,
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
/// Whether `node` or a box around it is disabled. The engine asks each node for its own flag only,
/// so parts that a box places inside itself follow that box with this.
pub fn SceneDriver::is_disabled_within(
  self : SceneDriver,
  node : NodeHandle,
) -> Bool {
  physical_equal(node.scene(), self.scene) &&
  self.scene.ax_live_is_hidden(node.id(), p => {
    (self.scene.control_flags_of(engine_unpack(p)) & @engine.ctrl_disabled) !=
    0U
  })
}

///|
/// `Scene::text_position_at` for `node`, `None` before the first frame and for a node of another
/// window.
pub fn SceneDriver::text_position_at(
  self : SceneDriver,
  node : NodeHandle,
  x_pt : Float,
  y_pt : Float,
) -> Int32? {
  guard self.text_shaper is Some(shaper) &&
    physical_equal(node.scene(), self.scene) else {
    return None
  }
  self.scene.text_position_at(shaper, node.id(), x_pt, y_pt)
}

///|
/// `Scene::text_range_rects` for `node`, empty before the first frame and for a node of another
/// window.
pub fn SceneDriver::text_range_rects(
  self : SceneDriver,
  node : NodeHandle,
  start : Int32,
  end : Int32,
) -> Array[@nb.Rect] {
  guard self.text_shaper is Some(shaper) &&
    physical_equal(node.scene(), self.scene) else {
    return []
  }
  self.scene.text_range_rects(shaper, node.id(), start, end)
}

///|
/// A box that lies on the inline box at offset `at` of `text` and follows it. What it holds shows in
/// the line of text. Append it to `text`: it takes no room there, and scrolls and is cut with it.
///
/// It is as large as the inline box. While there is none at `at`, a tracked read, or the text hides it,
/// its content does not show and gets no input.
pub fn SceneDriver::inline_box_place(
  self : SceneDriver,
  sc : Scope,
  text : NodeHandle,
  at : () -> Int32,
) -> NodeHandle {
  let scene = self.scene
  // Without a size and clipped it shows nothing, wherever its content would be.
  let closed : @engine.LayoutStyle = {
    ..@engine.LayoutStyle::default().with_w(Pt(0.0)).with_h(Pt(0.0)),
    overflow: Clip,
  }
  let node = NodeHandle::box(sc, scene, 0UL, layout=closed)
  self.set_hidden(node, true) |> ignore
  let mut layout = closed
  let mut placed = -1
  let mut now = -1
  sc.effect(() => {
    now = at()
    scene.mark_dirty(@engine.dirty_paint)
  })
  self.on_layout(node, laid_out => {
    guard laid_out || now != placed else { return false }
    let rect = match self.text_shaper {
      Some(shaper) => scene.inline_box_rect(shaper, text.id(), now)
      None => None
    }
    placed = now
    let next = match rect {
      Some({ w, h, .. }) =>
        @engine.LayoutStyle::default().with_w(Pt(w)).with_h(Pt(h))
      None => closed
    }
    let resized = next != layout
    if resized {
      layout = next
      self.set_hidden(node, rect is None) |> ignore
      scene.set_layout(node.id(), next) |> ignore
    }
    // Where it was tells where the text starts under any scroll offset.
    if rect is Some(r) &&
      scene.abs_rect(node.id()) is Some(from) &&
      scene.layout_rect(node.id()) is Some(own) {
      let (x, y) = (r.x - from.x + own.x, r.y - from.y + own.y)
      scene.set_layout_rect(node.id(), { ..own, x, y, })
    }
    resized
  })
  |> ignore
  node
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
