///|
/// Draw in points. The canvas borrows the node's pixels for this call only.
pub fn drawing(
  ui : @widgets.Ui,
  sc : @signal.Scope,
  parent : @signal.NodeHandle,
  draw : (@vector.Canvas, Double, Double) -> Unit,
  alt~ : String,
  key~ : UInt64 = 0UL,
  layout~ : @engine.LayoutStyle = @engine.LayoutStyle::default(),
) -> @signal.NodeHandle {
  ui.canvas(
    sc,
    parent,
    size => {
      let pixels = size.buffer()
      let bitmap = try! @vector.Bitmap::from_bytes(
        pixels.width_px,
        pixels.height_px,
        pixels.pixels,
      )
      let scale = size.scale().to_double()
      draw(
        @vector.Canvas::new(bitmap, scale~),
        pixels.width_px.to_double() / scale,
        pixels.height_px.to_double() / scale,
      )
      pixels
    },
    alt~,
    key~,
    layout~,
  )
}

///|
/// Render the current viewBox and resolve currentColor against the theme.
pub fn svg(
  ui : @widgets.Ui,
  sc : @signal.Scope,
  parent : @signal.NodeHandle,
  source : () -> @vector.Svg,
  color? : () -> @nb.Color,
  alt~ : String,
  key~ : UInt64 = 0UL,
  layout~ : @engine.LayoutStyle = @engine.LayoutStyle::default(),
) -> @signal.NodeHandle {
  drawing(
    ui,
    sc,
    parent,
    (canvas, w, h) => {
      let ink = match color {
        Some(f) => f()
        None => ui.palette.get().text_primary
      }
      if !source().render(canvas, { x: 0, y: 0, w, h, }, ink) {
        canvas.clear()
      }
    },
    alt~,
    key~,
    layout~,
  )
}

///|
/// Add children to the returned box. Paint coordinates are in points.
pub fn gradient_box(
  ui : @widgets.Ui,
  sc : @signal.Scope,
  parent : @signal.NodeHandle,
  paint : (Double, Double) -> @vector.Paint,
  key~ : UInt64 = 0UL,
  layout~ : @engine.LayoutStyle = @engine.LayoutStyle::default(),
) -> @signal.NodeHandle {
  drawing(
    ui,
    sc,
    parent,
    (canvas, w, h) => {
      let path = @vector.Path::new()
      path.rect({ x: 0, y: 0, w, h, })
      canvas.fill(path, paint(w, h))
    },
    alt="",
    key~,
    layout~,
  )
}
