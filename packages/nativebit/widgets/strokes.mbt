///|
/// The box of a `Ui::strokes`, and which of its lines is where.
struct StrokeLayer {
  node : @signal.NodeHandle
  driver : @signal.SceneDriver
}

///|
pub fn StrokeLayer::node(self : StrokeLayer) -> @signal.NodeHandle {
  self.node
}

///|
/// The index of the stroke at `(x, y)`, in points from the box's corner as `SceneDriver::watch_pointer`
/// has them; `hit_window` for that point.
pub fn StrokeLayer::hit(
  self : StrokeLayer,
  x : Double,
  y : Double,
  reach~ : Double = 4.0,
) -> Int32? {
  guard self.driver.scene().accepted_node(self.node.id()) is Some(at) else {
    return None
  }
  self.hit_window(
    at.window_rect.x + Float::from_double(x * at.map.sx),
    at.window_rect.y + Float::from_double(y * at.map.sy),
    reach~,
  )
}

///|
/// The index of the stroke at a point of the window, such as `window_x` and `window_y` of a
/// `DragEvent`: the nearest one, of equal ones the one on top. It is measured from what is drawn, and
/// `reach` more points around it count, on the screen, at any zoom. `None` when there is none, where a
/// clip has cut the line off, and before the first frame.
///
/// It answers for what the user sees: the last frame the host accepted, with the list as it was then.
pub fn StrokeLayer::hit_window(
  self : StrokeLayer,
  x : Float,
  y : Float,
  reach~ : Double = 4.0,
) -> Int32? {
  self.driver.scene().stroke_at(self.node.id(), x, y, reach~)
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
  { node, driver, }
}
