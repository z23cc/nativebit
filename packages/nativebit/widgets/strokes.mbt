///|
/// The box of a `Ui::strokes`, and which of its lines is where.
struct StrokeLayer {
  node : @signal.NodeHandle
  driver : @signal.SceneDriver
  strokes : () -> Array[@engine.Stroke]
}

///|
pub fn StrokeLayer::node(self : StrokeLayer) -> @signal.NodeHandle {
  self.node
}

///|
/// The index of the stroke at `(x, y)`, in points from the box's corner as `SceneDriver::watch_pointer`
/// has them; the one on top where several are. It is measured from the curve that is drawn, and
/// `reach` more points around it count, on the screen, at any zoom. `None` when there is none, and
/// before the first frame.
pub fn StrokeLayer::hit(
  self : StrokeLayer,
  x : Double,
  y : Double,
  reach~ : Double = 4.0,
) -> Int32? {
  let scene = self.driver.scene()
  guard scene.accepted_node(self.node.id()) is Some(at) else { return None }
  let strokes = self.node.scope().graph().untrack(self.strokes)
  let scale = at.map.sx.min(at.map.sy)
  @engine.hit_strokes(strokes, x, y, reach=reach / scale)
}

///|
/// `hit` for a point of the window, such as `window_x` and `window_y` of a `DragEvent`. A line a clip
/// has cut off there is not hit.
pub fn StrokeLayer::hit_window(
  self : StrokeLayer,
  x : Float,
  y : Float,
  reach~ : Double = 4.0,
) -> Int32? {
  guard self.driver.scene().accepted_node(self.node.id()) is Some(at) else {
    return None
  }
  let clip = at.window_clip
  guard x >= clip.x && x < clip.x + clip.w && y >= clip.y && y < clip.y + clip.h else {
    return None
  }
  let (x, y) = at.local_point(x, y)
  self.hit(x.to_double(), y.to_double(), reach~)
}

///|
/// A box with lines and curves in it: a chart, a sketch, the connections of a diagram. `strokes` is a
/// tracked read of them, in points from the box's top left corner and in the order they are drawn
/// (`@engine.Stroke`); call it with colours of the palette and they follow the theme. They may reach
/// outside the box. They have no size of their own, so `layout` gives the box one.
///
/// The box takes no press. One on it goes to the handlers of the nodes around it, which ask
/// `StrokeLayer::hit_window` which line was meant, and leave it alone when it was none. What lies
/// over the lines goes into the box: its children are drawn above them.
///
/// `alt` says what the lines show, for assistive technology.
pub fn Ui::strokes(
  self : Ui,
  sc : @signal.Scope,
  parent : @signal.NodeHandle,
  strokes : () -> Array[@engine.Stroke],
  alt~ : String = "",
  key~ : UInt64 = 0UL,
  layout~ : @engine.LayoutStyle = @engine.LayoutStyle::default(),
) -> StrokeLayer {
  let driver = self.driver
  let node = self.add_box(sc, parent, key, layout~)
  let lines = sc.memo(strokes)
  driver.bind_strokes(node, () => lines.get()) |> ignore
  if alt != "" {
    driver.set_ax_role(node, Some(Image)) |> ignore
    driver.set_ax_label(node, alt) |> ignore
  }
  { node, driver, strokes: () => lines.get(), }
}
