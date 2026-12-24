///|
/// Widths are in points. Each edge owns the wedge from its outer corners to its inner corners.
#derive(Eq, Debug)
pub struct Border {
  top : (Float, @nb.Color)
  right : (Float, @nb.Color)
  bottom : (Float, @nb.Color)
  left : (Float, @nb.Color)
  pattern : BorderPattern
}

///|
pub fn Border::new(
  top~ : (Float, @nb.Color) = (0, @nb.Color::transparent()),
  right~ : (Float, @nb.Color) = (0, @nb.Color::transparent()),
  bottom~ : (Float, @nb.Color) = (0, @nb.Color::transparent()),
  left~ : (Float, @nb.Color) = (0, @nb.Color::transparent()),
) -> Border {
  let clean = (p : (Float, @nb.Color)) => (@nb.sanitize_float(p.0).max(0), p.1)
  {
    top: clean(top),
    right: clean(right),
    bottom: clean(bottom),
    left: clean(left),
    pattern: Solid,
  }
}

///|
pub fn Border::all(width_pt : Float, color : @nb.Color) -> Border {
  let edge = (width_pt, color)
  Border::new(top=edge, right=edge, bottom=edge, left=edge)
}

///|
fn Border::inner(self : Border, r : @nb.Corners) -> @nb.Corners {
  let inset = (x : Float, a : Float, b : Float) => {
    (@nb.sanitize_float(x) - a.max(b)).max(0)
  }
  {
    tl: inset(r.tl, self.left.0, self.top.0),
    tr: inset(r.tr, self.top.0, self.right.0),
    br: inset(r.br, self.right.0, self.bottom.0),
    bl: inset(r.bl, self.bottom.0, self.left.0),
  }
}

///|
/// The returned box owns focus, hit testing, background and shadows. Put the contents in
/// the box passed to `content`. Equal solid sides use a plain surface, with no second node.
/// Widths, pattern and uniformity are fixed at build time. Colors follow the palette.
pub fn Ui::bordered(
  self : Ui,
  sc : @signal.Scope,
  parent : @signal.NodeHandle,
  border : (Palette) -> Border,
  content~ : (@signal.NodeHandle) -> Unit = _ => (),
  layout~ : @engine.LayoutStyle = @engine.LayoutStyle::default(),
  paint~ : (Palette) -> @engine.PaintStyle = _ => @engine.PaintStyle::default(),
  key~ : UInt64 = 0UL,
) -> @signal.NodeHandle {
  let initial = border(self.palette.peek())
  let { top, right, bottom, left, pattern, } = initial
  if pattern is Solid && top == right && top == bottom && top == left {
    let box = self.surface(
      sc,
      parent,
      key~,
      layout={ ..layout, border_width: top.0, },
      paint=p => { ..paint(p), border_color: border(p).top.1, },
    )
    content(box)
    return box
  }
  let outer = self.surface(
    sc,
    parent,
    key~,
    layout={
      ..layout,
      border_width: 0,
      pad_l: left.0,
      pad_t: top.0,
      pad_r: right.0,
      pad_b: bottom.0,
      direction: Column,
      grid: @engine.LayoutStyle::default().grid,
      align_items: Stretch,
      justify_content: Start,
      flex_wrap: false,
      gap: 0,
    },
    paint~,
  )
  let inner = p => initial.inner(paint(p).radius)
  self.driver.bind_canvas(
    outer,
    size => {
      let p = self.palette.get()
      initial.draw(size, inner(p), border(p))
    },
    keep=false,
  )
  let body = self.surface(
    sc,
    outer,
    layout={
      ..@engine.LayoutStyle::default(),
      flex_grow: 1,
      overflow: Clip,
      pad_l: layout.pad_l,
      pad_r: layout.pad_r,
      pad_t: layout.pad_t,
      pad_b: layout.pad_b,
      direction: layout.direction,
      grid: layout.grid,
      align_items: layout.align_items,
      justify_content: layout.justify_content,
      flex_wrap: layout.flex_wrap,
      gap: layout.gap,
    },
    paint=p => { ..@engine.PaintStyle::default(), radius: inner(p), },
  )
  self.scene().set_control_flags(body.id(), @engine.ctrl_clip_rounded) |> ignore
  content(body)
  outer
}

///|
/// The host clips the outside to the box. Draw just the ring, skipping spans inside the hole.
fn Border::draw(
  self : Border,
  size : @signal.CanvasSize,
  inner : @nb.Corners,
  colors : Border,
) -> @engine.PixelBuffer {
  let buffer = size.buffer()
  let scale = size.scale().to_double()
  let w = buffer.width_px.to_double()
  let h = buffer.height_px.to_double()
  let l = self.left.0.to_double() * scale
  let r = self.right.0.to_double() * scale
  let t = self.top.0.to_double() * scale
  let b = self.bottom.0.to_double() * scale
  let half = ((w - l - r).min(h - t - b) * 0.5).max(0)
  let radius = (v : Float) => (v.to_double() * scale).min(half)
  let tl = radius(inner.tl)
  let tr = radius(inner.tr)
  let br = radius(inner.br)
  let bl = radius(inner.bl)
  let covered = self.pattern.mask(scale, w, h, l, t, r, b, tl, tr, br, bl)
  let paint = (x : Double, y : Double) => {
    // A tie in normalized distance is exactly the diagonal join, even for unequal widths.
    let mut distance = 1.0e100
    let mut edge = 0
    if l > 0 {
      distance = x / l
      edge = 3
    }
    if r > 0 && (w - x) / r < distance {
      distance = (w - x) / r
      edge = 1
    }
    if t > 0 && y / t < distance {
      distance = y / t
      edge = 0
    }
    if b > 0 && (h - y) / b < distance {
      distance = (h - y) / b
      edge = 2
    }
    if distance >= 1 {
      let a = x - l
      let c = w - r - x
      let u = y - t
      let v = h - b - y
      let rad = if a < c {
        if u < v {
          tl
        } else {
          bl
        }
      } else if u < v {
        tr
      } else {
        br
      }
      let dx = (rad - a.min(c)).max(0)
      let dy = (rad - u.min(v)).max(0)
      if dx * dx + dy * dy <= rad * rad {
        return @nb.Color::transparent()
      }
    }
    if !covered(x, y, edge) {
      return @nb.Color::transparent()
    }
    match edge {
      0 => colors.top.1
      1 => colors.right.1
      2 => colors.bottom.1
      _ => colors.left.1
    }
  }
  for j in 0..<buffer.height_px {
    let y = j.to_double()
    let full = y < t || y + 1 > h - b
    let skip_from = if full {
      w
    } else {
      l + (if y < t + tl { tl } else if y + 1 > h - b - bl { bl } else { 0 })
    }
    let skip_to = w -
      r -
      (if y < t + tr { tr } else if y + 1 > h - b - br { br } else { 0 })
    let mut i = 0
    while i < buffer.width_px {
      let x = i.to_double()
      if x >= skip_from && x + 1 <= skip_to {
        i = skip_to.to_int()
        continue
      }
      let mut alpha = 0
      let mut red = 0
      let mut green = 0
      let mut blue = 0
      for k in 0..<4 {
        let color = paint(
          x + (if k % 2 == 0 { 0.25 } else { 0.75 }),
          y + (if k < 2 { 0.25 } else { 0.75 }),
        )
        let a = color.a()
        alpha += a
        red += color.r() * a
        green += color.g() * a
        blue += color.b() * a
      }
      if alpha > 0 {
        buffer.set(
          i,
          j,
          @nb.Color::rgba(
            red / alpha,
            green / alpha,
            blue / alpha,
            (alpha + 2) / 4,
          ),
        )
      }
      i += 1
    }
  }
  buffer
}
