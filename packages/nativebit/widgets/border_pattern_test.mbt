///|
test "dashes keep their phase around a corner and leave the center clear" {
  let (f, p) = picture_fx()
  let red = @nb.Color::rgb(255, 0, 0)
  // Centerline dimensions 55 x 35, exactly 15 periods of length 12.
  let outer = f.ui.bordered(
    f.scope,
    f.root,
    _ => @widgets.Border::all(4, red).dashed(6, 6),
    layout=@engine.LayoutStyle::default().with_w(Pt(59)).with_h(Pt(39)),
  )
  f.picture_frames()
  let id = f.scene().node_surface(outer.id()).unwrap().surface
  let at = (x, y) => p.pixel(id, x, y).unwrap().3.to_int()
  assert_eq(at(2, 2), 255)
  assert_eq(at(8, 2), 0)
  assert_eq(at(14, 2), 255)
  assert_eq(at(56, 2), 0)
  assert_eq(at(56, 7), 255)
  assert_eq(at(30, 20), 0)
}

///|
test "dots are round, the color and width of their edge and separated by the gap" {
  let (f, p) = picture_fx()
  let color = @nb.Color::rgba(255, 0, 0, 200)
  let outer = f.ui.bordered(
    f.scope,
    f.root,
    _ => @widgets.Border::all(6, color).dotted(6),
    layout=@engine.LayoutStyle::default().with_w(Pt(66)).with_h(Pt(42)),
  )
  f.picture_frames()
  let id = f.scene().node_surface(outer.id()).unwrap().surface
  let at = (x, y) => p.pixel(id, x, y).unwrap().3.to_int()
  assert_eq(at(15, 3), 200)
  assert_eq(at(15, 0), 200)
  assert_eq(at(12, 0), 0)
  assert_eq(at(9, 3), 0)
  assert_eq(at(63, 15), 200)
  let plain = @widgets.Border::all(5, color)
  assert_eq(plain.dashed(-1, 2), plain)
  assert_eq(plain.dotted(0.0 / 0.0), plain)
}

///|
test "a rounded dash crosses the top tangent without restarting" {
  let (f, p) = picture_fx()
  let red = @nb.Color::rgb(255, 0, 0)
  let outer = f.ui.bordered(
    f.scope,
    f.root,
    _ => @widgets.Border::all(4, red).dashed(8, 8),
    layout=@engine.LayoutStyle::default().with_w(Pt(80)).with_h(Pt(56)),
    paint=_ => {
      ..@engine.PaintStyle::default(),
      radius: @nb.Corners::all(16),
    },
  )
  f.picture_frames()
  let id = f.scene().node_surface(outer.id()).unwrap().surface
  let at = (x, y) => p.pixel(id, x, y).unwrap().3.to_int()
  assert_eq(at(13, 2), 255)
  assert_eq(at(17, 2), 255)
  assert_eq(at(9, 3), 0)
  assert_eq(at(23, 2), 0)
}
