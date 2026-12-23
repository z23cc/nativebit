///|
fn box_path(x : Double, y : Double, w : Double, h : Double) -> @vector.Path {
  let p = @vector.Path::new()
  p.rect({ x, y, w, h, })
  p
}

///|
fn check_dirty(c : @vector.Canvas, expected : @vector.VectorRect) -> Unit raise {
  let r = c.dirty_rect().unwrap()
  assert_eq(r.x, expected.x)
  assert_eq(r.y, expected.y)
  assert_eq(r.w, expected.w)
  assert_eq(r.h, expected.h)
}

///|
test "nested clips intersect, restore protects opacity and transforms, dirty bounds accumulate" {
  let c = surface(8, 6)
  let all = box_path(0, 0, 8, 6)
  c.save()
  c.clip_path(box_path(1, 1, 5, 4))
  c.save()
  c.transform(@vector.Affine::translate(3, 2))
  c.clip_path(all)
  c.set_opacity(0.5)
  assert_true(c.dirty_rect() is None)
  c.fill(all, white())
  check_dirty(c, { x: 3, y: 2, w: 3, h: 3, })
  inspect(
    alpha_grid(c.bitmap),
    content="........\n........\n...+++..\n...+++..\n...+++..\n........",
  )
  c.restore()
  c.fill(box_path(0, 0, 3, 6), white())
  check_dirty(c, { x: 1, y: 1, w: 5, h: 4, })
  c.restore()
  c.fill(box_path(7, 0, 1, 1), white())
  inspect(
    alpha_grid(c.bitmap),
    content=".......#\n.##.....\n.##+++..\n.##+++..\n.##+++..\n........",
  )
  check_dirty(c, { x: 1, y: 0, w: 7, h: 5, })
  c.clear()
  assert_true(c.dirty_rect() is None)
  assert_eq(area(c.bitmap), 0.0)
}

///|
test "source over combines paint alpha with opacity in premultiplied BGRA" {
  let c = surface(1, 1)
  let p = box_path(0, 0, 1, 1)
  c.set_opacity(0)
  c.fill(p, white())
  assert_true(c.dirty_rect() is None)
  c.set_opacity(0.5)
  c.fill(p, Solid(@nb.Color::rgba(255, 0, 0, 128)))
  check_color(c.bitmap, 0, 0, @nb.Color::rgba(64, 0, 0, 64))
  c.fill(p, Solid(@nb.Color::rgb(0, 0, 255)))
  check_color(c.bitmap, 0, 0, @nb.Color::rgba(32, 0, 128, 160))
}

///|
test "closed rectangle stroke joins through the starting point with no end caps" {
  let p = box_path(3, 3, 10, 8)
  for cap in [@vector.Cap::Butt, Square, Round] {
    let c = surface(16, 14)
    c.stroke(p, white(), @vector.StrokeStyle::new(4, cap~, join=Miter))
    assert_eq(area(c.bitmap), 14.0 * 12 - 6 * 4)
    assert_eq(alpha(c.bitmap, 1, 1), 255)
    assert_eq(alpha(c.bitmap, 5, 5), 0)
  }
}

///|
test "zero length round capped segment paints a disk" {
  let p = @vector.Path::new()
  p.move_to(10, 10)
  p.line_to(10, 10)
  let c = surface(20, 20)
  c.stroke(p, white(), @vector.StrokeStyle::new(16, cap=Butt))
  assert_eq(area(c.bitmap), 0.0)
  c.stroke(p, white(), @vector.StrokeStyle::new(16, cap=Round))
  assert_eq(alpha(c.bitmap, 10, 10), 255)
  assert_eq(alpha(c.bitmap, 2, 2), 0)
  let disk = 3.141592653589793 * 8 * 8
  near(area(c.bitmap), disk, disk * 0.01)
}

///|
test "extreme and nonfinite coordinates stay finite and clipped to the device" {
  let inf = 1.0 / 0.0
  let nan = 0.0 / 0.0
  for bound in [1.0e300, inf] {
    let p = @vector.Path::new()
    p.move_to(-bound, -bound)
    p.line_to(bound, -bound)
    p.line_to(bound, bound)
    p.line_to(-bound, bound)
    p.close()
    p.move_to(nan, nan)
    for contour in p.flatten(0.1) {
      for v in contour.points {
        assert_true(!v.x.is_inf() && !v.x.is_nan())
        assert_true(!v.y.is_inf() && !v.y.is_nan())
      }
    }
    let c = surface(4, 3)
    c.fill(p, white())
    assert_eq(area(c.bitmap), 12.0)
    check_dirty(c, { x: 0, y: 0, w: 4, h: 3, })
  }
}
