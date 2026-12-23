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
  let mut reduced : @engine.PixelBuffer? = None
  ui.canvas(
    sc,
    parent,
    size => {
      let width = size.width_px()
      let height = size.height_px()
      let (w, h) = @vector.Bitmap::fit_size(width, height)
      let pixels = if w == width && h == height {
        reduced = None
        size.buffer()
      } else if reduced is Some(old) && old.width_px == w && old.height_px == h {
        old.clear()
        old
      } else {
        guard @engine.PixelBuffer::new(w, h) is Some(buf) else {
          return size.buffer()
        }
        reduced = Some(buf)
        buf
      }
      let bitmap = @vector.Bitmap::from_bytes(w, h, pixels.pixels) catch {
        _ => return pixels
      }
      let scale = size.scale().to_double()
      let sx = w.to_double() / width.to_double()
      let sy = h.to_double() / height.to_double()
      let canvas = @vector.Canvas::new(bitmap, scale=scale * sx)
      if sx != sy {
        canvas.transform(@vector.Affine::scale(1, sy / sx))
      }
      draw(canvas, width.to_double() / scale, height.to_double() / scale)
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
