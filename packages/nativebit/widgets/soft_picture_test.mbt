///|
/// Red at the top left, blue at the bottom right.
fn two_corners() -> @widgets.SoftPicture {
  Mesh([
    { x: 0, y: 0, color: @nb.Color::rgb(255, 0, 0), },
    { x: 1, y: 1, color: @nb.Color::rgb(0, 0, 255), },
  ])
}

///|
fn soft_window(
  reduced~ : () -> Bool = () => false,
) -> (Fx, @engine.MockPixelPort) {
  let f = fx()
  let port = @engine.MockPixelPort::new()
  f.driver.set_surface_host(
    Some(@signal.SurfaceHost::new(port, reduced_motion=reduced)),
  )
  (f, port)
}

///|
fn soft_frame(f : Fx) -> Unit raise {
  let out = f.driver.begin_frame_ext(
    480,
    640,
    1,
    @nb.Color::rgb(0, 0, 0),
    @engine.DeterministicMetricsShaper::new(),
  )
  assert_true(out is (Staged(_) | Unchanged))
  if out is Staged(_) {
    f.driver.on_submit_result_ext(Accepted)
  }
}

///|
fn soft_box(
  f : Fx,
  picture : (@widgets.Palette) -> @widgets.SoftPicture,
  loop_ms~ : UInt64 = 0UL,
  w~ : Float = 200,
  h~ : Float = 100,
) -> @signal.NodeHandle {
  f.ui.soft_picture(
    f.scope,
    f.root,
    picture,
    loop_ms~,
    key=2UL,
    layout=@engine.LayoutStyle::default().with_w(Pt(w)).with_h(Pt(h)),
  )
}

///|
/// Every pixel of the picture, as `(blue, green, red, alpha)`.
fn soft_pixels(
  f : Fx,
  port : @engine.MockPixelPort,
  node : @signal.NodeHandle,
) -> Array[(Byte, Byte, Byte, Byte)] raise {
  guard f.scene().node_surface(node.id()) is Some({ surface, .. }) else {
    fail("no picture")
  }
  assert_eq(@engine.SurfacePort::size_px(port, surface), Some((64, 64)))
  Array::makei(64 * 64, i => port.pixel(surface, i % 64, i / 64).unwrap())
}

///|
test "a mesh has each colour at its point, whatever the size of the box" {
  let mut first = None
  for size in [(200.0, 100.0), (31.0, 300.0)] {
    let (f, port) = soft_window()
    let node = soft_box(
      f,
      _ => two_corners(),
      w=Float::from_double(size.0),
      h=Float::from_double(size.1),
    )
    soft_frame(f)
    let px = soft_pixels(f, port, node)
    let (b, g, r, a) = px[0]
    assert_true(r > b'\xF0' && b < b'\x10' && g == b'\x00' && a == b'\xFF')
    let (b, _, r, _) = px[64 * 64 - 1]
    assert_true(b > b'\xF0' && r < b'\x10')
    let (b, _, r, _) = px[63]
    assert_true((b.to_int() - r.to_int()).abs() <= 1)
    match first {
      None => first = Some(px)
      Some(other) => assert_eq(px, other)
    }
  }
}

///|
test "the noise of one seed never changes, and another seed is another picture" {
  let colors = ["#102030", "#e0a050", "#4080ff"].map(c => {
    @widgets.parse_color(c).unwrap()
  })
  let draw = (seed : UInt32, scale : Float) => {
    let (f, port) = soft_window()
    let node = soft_box(f, _ => Noise(colors, scale~, seed~))
    soft_frame(f)
    soft_pixels(f, port, node)
  }
  let px = draw(7, 3)
  assert_eq(px, draw(7, 3))
  assert_true(px != draw(8, 3))
  assert_true(px != draw(7, 5))
  // Out of range is the nearest end.
  assert_eq(draw(7, 0), draw(7, 1))
  assert_eq(draw(7, (0.0 : Float) / 0.0), draw(7, 1))
  assert_eq(draw(7, 900), draw(7, 8))
  // Pinned: a catalog picture depends on them.
  let level = (at : Int32) => {
    let (b, g, r, a) = px[at]
    (b.to_int(), g.to_int(), r.to_int(), a.to_int())
  }
  debug_inspect(
    [level(0), level(1000), level(2080), level(4095)],
    content=(
      #|[
      #|  (79, 157, 220, 255),
      #|  (72, 127, 171, 255),
      #|  (75, 139, 190, 255),
      #|  (157, 146, 154, 255),
      #|]
    ),
  )
  // Without edges: no step between neighbours is large.
  for i in 0..<(64 * 63) {
    if i % 64 != 63 {
      let (_, g, _, _) = px[i]
      let (_, right, _, _) = px[i + 1]
      let (_, below, _, _) = px[i + 64]
      assert_true((g.to_int() - right.to_int()).abs() < 40)
      assert_true((g.to_int() - below.to_int()).abs() < 40)
    }
  }
}

///|
test "a soft picture moves without a jump at the end of its loop" {
  let colors = [@nb.Color::rgb(0, 0, 0), @nb.Color::rgb(255, 255, 255)]
  for picture in [two_corners(), @widgets.Noise(colors, scale=3, seed=1)] {
    let (f, port) = soft_window()
    let node = soft_box(f, _ => picture, loop_ms=10_000UL)
    let at = (ms : UInt64) => {
      f.driver.set_frame_time_ns(ms * 1_000_000UL)
      soft_frame(f)
      soft_pixels(f, port, node)
    }
    let apart = (
      a : Array[(Byte, Byte, Byte, Byte)],
      b : Array[(Byte, Byte, Byte, Byte)],
    ) => {
      let mut most = 0
      for i in 0..<a.length() {
        most = most.max((a[i].2.to_int() - b[i].2.to_int()).abs())
      }
      most
    }
    let start = at(10_020UL)
    assert_true(apart(start, at(15_020UL)) > 20)
    let end = at(19_980UL)
    assert_true(apart(end, at(20_020UL)) <= 6)
    assert_eq(apart(start, at(20_020UL)), 0)
  }
}

///|
test "a soft picture sleeps unless it moves, and reduced motion shows the still one" {
  let reduced = Ref(false)
  let (still, port) = soft_window()
  let node = soft_box(still, _ => two_corners())
  still.driver.set_frame_time_ns(3_000_000_000UL)
  soft_frame(still)
  let picture = soft_pixels(still, port, node)
  assert_eq(still.driver.picture_wait_ms(-1), -1)
  assert_false(still.driver.ext_needs_frame())
  let (f, port) = soft_window(reduced=() => reduced.val)
  let node = soft_box(f, _ => two_corners(), loop_ms=10_000UL)
  f.driver.set_frame_time_ns(3_000_000_000UL)
  soft_frame(f)
  assert_true(soft_pixels(f, port, node) != picture)
  assert_true(f.driver.picture_wait_ms(-1) > 0)
  reduced.val = true
  assert_true(f.driver.ext_needs_frame())
  soft_frame(f)
  assert_eq(soft_pixels(f, port, node), picture)
  assert_eq(f.driver.picture_wait_ms(-1), -1)
  assert_false(f.driver.ext_needs_frame())
}

///|
test "a soft picture follows the theme and stands on the mean of its colours" {
  let (f, port) = soft_window()
  let node = soft_box(f, p => {
    Mesh([{ x: 0, y: 0, color: p.accent, }, { x: 1, y: 0, color: p.accent, }])
  })
  soft_frame(f)
  let light = @widgets.Palette::light().accent
  let color = (c : @nb.Color) => {
    (c.b().to_byte(), c.g().to_byte(), c.r().to_byte(), b'\xFF')
  }
  assert_eq(soft_pixels(f, port, node)[99], color(light))
  assert_eq(f.scene().resolved_paint(node.id()).unwrap().bg, light)
  let dark = @widgets.Palette::dark().accent
  f.ui.set_palette(@widgets.Palette::dark())
  soft_frame(f)
  assert_eq(soft_pixels(f, port, node)[99], color(dark))
  assert_eq(f.scene().resolved_paint(node.id()).unwrap().bg, dark)
}

///|
test "a tile repeats at the size it has, and grain is even and the same every time" {
  let tile = @widgets.grain(amount=0.1, seed=7)
  let (f, port) = soft_window()
  let layout = @engine.LayoutStyle::default()
  let node = f.ui.tiled(
    f.scope,
    f.root,
    _ => tile,
    key=2UL,
    layout=layout.with_w(Pt(300)).with_h(Pt(200)),
  )
  soft_frame(f)
  guard f.scene().node_surface(node.id()) is Some(spec) else { fail("no tile") }
  assert_eq(spec.fit, Tile)
  assert_eq(
    @engine.SurfacePort::size_px(port, spec.surface),
    Some((tile.width_px, tile.height_px)),
  )
  let count = tile.pixels.length() / 4
  let mut light = 0
  let mut dark = 0
  for i in 0..<count {
    let a = tile.pixels[4 * i + 3].to_int()
    let c = tile.pixels[4 * i].to_int()
    assert_true(a <= 26 && (c == (a + 1) / 2 || c == 0))
    if c > 0 {
      light += 1
    } else if a > 0 {
      dark += 1
    }
  }
  // As many light as dark ones, give or take three deviations.
  assert_true((light - dark).abs() < 3 * 128 && light + dark > count * 9 / 10)
  assert_eq(@widgets.grain(amount=0.1, seed=7).pixels, tile.pixels)
  assert_not_eq(@widgets.grain(amount=0.1, seed=8).pixels, tile.pixels)
  for amount in ([0, -1, 0.0 / 0.0] : Array[Float]) {
    assert_true(@widgets.grain(amount~).pixels.iter().all(b => b == b'\x00'))
  }
}

///|
test "a soft picture without colours or with clear ones has no ground" {
  for
    picture in (
      [
        Mesh([]),
        Noise([], scale=2, seed=0),
        Mesh([{ x: 0, y: 0, color: @nb.Color::rgba(200, 100, 50, 0), }]),
      ] : Array[@widgets.SoftPicture]) {
    let (f, port) = soft_window()
    let node = soft_box(f, _ => picture)
    soft_frame(f)
    for px in soft_pixels(f, port, node) {
      assert_eq(px, (b'\x00', b'\x00', b'\x00', b'\x00'))
    }
    assert_eq(
      f.scene().resolved_paint(node.id()).unwrap().bg,
      @nb.Color::transparent(),
    )
  }
  // One colour is a ramp of one.
  let (f, port) = soft_window()
  let node = soft_box(f, _ => {
    Noise([@nb.Color::rgba(255, 0, 0, 128)], scale=2, seed=0)
  })
  soft_frame(f)
  assert_eq(
    soft_pixels(f, port, node)[77],
    (b'\x00', b'\x00', b'\x80', b'\x80'),
  )
}

///|
/// Frames for a second of a 60 Hz display, wherever the window asks for one.
fn soft_second(f : Fx, from_ms : UInt64) -> Unit raise {
  for i in 0UL..<61UL {
    f.driver.set_frame_time_ns((from_ms + i * 1000UL / 60UL) * 1_000_000UL)
    for _ in 0..<4 {
      if !f.driver.ext_needs_frame() && !f.driver.needs_frame() {
        break
      }
      soft_frame(f)
    }
  }
}

///|
test "a soft picture of one colour does not move, and moves again with a second one" {
  let red = @nb.Color::rgb(255, 0, 0)
  let blue = @nb.Color::rgb(0, 0, 255)
  let clear = (level : Int32) => @nb.Color::rgba(level, 9, 9, 0)
  let mesh = (colors : Array[@nb.Color]) => {
    @widgets.Mesh(
      colors.mapi((i, color) => {
        x: Float::from_int(i),
        y: Float::from_int(i),
        color,
      }),
    )
  }
  let noise = (colors : Array[@nb.Color]) => {
    @widgets.Noise(colors, scale=3, seed=1)
  }
  for picture in [mesh, noise] {
    let (f, port) = soft_window()
    let colors = f.scope.signal([red, blue])
    let node = soft_box(f, _ => picture(colors.get()), loop_ms=5000UL)
    let mut at = 1000UL
    for still in [[], [red], [red, red, red], [clear(0), clear(200)]] {
      let before = port.upload_count()
      soft_second(f, at)
      assert_true(port.upload_count() - before >= 30)
      assert_true(f.driver.picture_wait_ms(-1) > 0)
      // The colours change while it runs.
      colors.set(still)
      let before = port.upload_count()
      soft_second(f, at + 2000UL)
      assert_eq(port.upload_count(), before + 1)
      assert_eq(f.driver.picture_wait_ms(-1), -1)
      colors.set([red, blue])
      at += 4000UL
    }
    // It goes on where the clock is.
    soft_second(f, at)
    let moved = soft_pixels(f, port, node)
    let (g, other) = soft_window()
    let twin = soft_box(g, _ => picture([red, blue]), loop_ms=5000UL)
    soft_second(g, at)
    assert_eq(soft_pixels(g, other, twin), moved)
  }
}

///|
test "a soft picture and a tile may lie over a box longer than any surface" {
  let layout = {
    ..@engine.LayoutStyle::default().with_h(Pt(20000)).with_w(Pt(100)),
    flex_shrink: 0,
  }
  let film = @widgets.grain()
  for tiled in [false, true] {
    let (f, port) = soft_window()
    let node = if tiled {
      f.ui.tiled(f.scope, f.root, _ => film, layout~)
    } else {
      f.ui.soft_picture(f.scope, f.root, _ => two_corners(), layout~)
    }
    soft_frame(f)
    let height = f.scene().abs_rect(node.id()).unwrap().h.to_int()
    assert_true(height > @engine.PixelPort::max_size(port))
    guard f.scene().node_surface(node.id()) is Some({ surface, .. }) else {
      fail("no picture")
    }
    let side = if tiled { film.width_px } else { 64 }
    assert_eq(@engine.SurfacePort::size_px(port, surface), Some((side, side)))
  }
}

///|
test "a soft picture shows colours written into the array it was given" {
  let red = @nb.Color::rgb(255, 0, 0)
  let blue = @nb.Color::rgb(0, 0, 255)
  let (f, port) = soft_window()
  let colors = f.scope.signal([red])
  let at = color => @widgets.MeshPoint::{ x: 0, y: 0, color, }
  let points = f.scope.signal([at(red)])
  let mesh = f.scope.signal(false)
  let node = soft_box(f, _ => {
    if mesh.get() {
      Mesh(points.get())
    } else {
      Noise(colors.get(), scale=1, seed=0)
    }
  })
  let shows = (c : @nb.Color) => {
    soft_frame(f)
    assert_eq(f.scene().resolved_paint(node.id()).unwrap().bg, c)
    assert_eq(
      soft_pixels(f, port, node)[7],
      (c.b().to_byte(), b'\x00', c.r().to_byte(), b'\xFF'),
    )
  }
  shows(red)
  let given = colors.get()
  given[0] = blue
  colors.set(given)
  shows(blue)
  mesh.set(true)
  shows(red)
  let given = points.get()
  given[0] = at(blue)
  points.set(given)
  shows(blue)
}
