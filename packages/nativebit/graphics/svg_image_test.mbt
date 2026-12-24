///|
/// Every letter is a square of half its size that stands on the base line.
fn squares(
  text : String,
  _ : String,
  spans : FixedArray[Double],
  _ : Bool,
) -> FixedArray[Double] {
  let n = text.length()
  let size = spans[2]
  let h = size / 2
  let out = [n.to_double() * size, size, 0, 0, 0, 0, 0, 0, 0, n.to_double()]
  for i in 0..<n {
    out.append([i.to_double(), i.to_double() * size, 0, 0])
    out.append([5, 0, 0, 0, 1, h, 0, 1, h, -h, 1, 0, -h, 4])
  }
  FixedArray::from_array(out)
}

///|
priv struct SvgWindow {
  ui : @widgets.Ui
  root : @signal.NodeHandle
  pixels : @engine.MockPixelPort
  images : @engine.MockImagePort
  shaper : @engine.DeterministicMetricsShaper
}

///|
fn svg_window(
  install~ : Bool = true,
  outlines~ : @signal.Outlines = squares,
) -> SvgWindow {
  let driver = @signal.SceneDriver::new(@signal.Graph::new())
  let root = driver.mount_root(1UL).unwrap()
  let pixels = @engine.MockPixelPort::new()
  let images = @engine.MockImagePort::new()
  if install {
    ignore(@graphics.install_svg(driver))
  }
  driver.set_surface_host(
    Some(@signal.SurfaceHost::new(pixels, images~, outlines~)),
  )
  let ui = @widgets.Ui::new(
    driver,
    root.scope(),
    palette=@widgets.Palette::light(),
  )
  let shaper = @engine.DeterministicMetricsShaper::new()
  { ui, root, pixels, images, shaper, }
}

///|
/// Frames until nothing is on its way. How many there were.
fn SvgWindow::settle(self : SvgWindow, scale~ : Float = 1) -> Int32 raise {
  for i in 0..<5000 {
    draw_frame(self.ui, scale~, shaper=self.shaper)
    if !self.ui.driver.pictures_pending() && !self.ui.driver.ext_needs_frame() {
      return i + 1
    }
  }
  fail("still drawing")
}

///|
fn SvgWindow::show(
  self : SvgWindow,
  key : UInt64,
  source : () -> @signal.ImageSource,
  size : () -> (Float, Float),
) -> (@signal.NodeHandle, () -> @signal.ImageStatus) {
  let node = @signal.NodeHandle::box(
    self.root.scope().child(),
    self.ui.driver.scene(),
    key,
  )
  ignore(self.root.append(node))
  node.bind_layout(() => {
    let (w, h) = size()
    @engine.LayoutStyle::default().with_w(Pt(w)).with_h(Pt(h))
  })
  (node, self.ui.driver.bind_image(node, source))
}

///|
fn SvgWindow::surface(
  self : SvgWindow,
  node : @signal.NodeHandle,
) -> @engine.SurfaceRef? {
  self.ui.driver.scene().node_surface(node.id()).map(s => s.surface)
}

///|
fn data(key : String, svg : String) -> @signal.ImageSource {
  Data(key, @utf8.encode(svg))
}

///|
const RedAndBlue = "<svg xmlns='http://www.w3.org/2000/svg' viewBox='0 0 20 10'><path fill='red' d='M0 0h10v10H0z'/><path fill='blue' d='M10 0h10v10H10z'/></svg>"

///|
test "without install_svg an SVG says what to do" {
  let w = svg_window(install=false)
  let (_, status) = w.show(2, () => data("a", RedAndBlue), () => (40, 20))
  ignore(w.settle())
  guard status() is Failed(NotLoaded(message)) else { fail("no message") }
  assert_true(message.contains("@graphics.install_svg(ui.driver)"))
  // The port of the host never saw it, and the call helps an image that is there already.
  assert_eq(w.images.open_count(), 0)
  assert_true(@graphics.install_svg(w.ui.driver))
  assert_false(@graphics.install_svg(w.ui.driver))
  w.ui.driver.image_cache().reload("a")
  ignore(w.settle())
  assert_true(status() is Shown(_))
}

///|
test "an SVG in a window with a host view is drawn too" {
  let w = svg_window()
  let ext = @signal.WorkbenchExt::new(
    w.ui.driver,
    host_caps=@engine.host_cap_all,
  )
  let views = ext.install_host_views(session=5, window=7).unwrap()
  let factory : @signal.HostViewFactory = {
    create: _ => Ready(true),
    suspend: (_, _) => (),
    enter: (_, _) => (),
    destroy: _ => (),
    give_up: _ => (),
  }
  let layout = @engine.LayoutStyle::default().with_w(Pt(40)).with_h(Pt(20))
  ignore(
    views.host_view(w.root.scope(), w.root, 3, factory, label="Map", layout~),
  )
  let (node, status) = w.show(2, () => data("a", RedAndBlue), () => (40, 20))
  ignore(w.settle())
  assert_true(status() is Shown(_))
  assert_true(w.surface(node) is Some(_))
  assert_eq(views.accepted().unwrap().placements.length(), 1)
}

///|
test "an SVG is as sharp as its node, and the old picture stays until the new one is there" {
  let w = svg_window()
  let size = w.root.scope().signal((40.0F, 20.0F))
  let (node, status) = w.show(2, () => data("a", RedAndBlue), () => size.get())
  let (twin, _) = w.show(3, () => data("a", RedAndBlue), () => (40, 20))
  ignore(w.settle())
  assert_eq(status(), Shown({ width_px: 20, height_px: 10, frames: 1, }))
  let old = w.surface(node).unwrap()
  assert_eq(w.surface(twin), Some(old))
  let port = w.pixels as &@engine.SurfacePort
  assert_eq(port.size_px(old), Some((40, 20)))
  assert_eq(
    w.pixels.pixel(old, 19, 10),
    Some((b'\x00', b'\x00', b'\xff', b'\xff')),
  )
  assert_eq(
    w.pixels.pixel(old, 20, 10),
    Some((b'\xff', b'\x00', b'\x00', b'\xff')),
  )
  size.set((80, 40))
  for _ in 0..<50 {
    draw_frame(w.ui)
    let now = w.surface(node).unwrap()
    assert_true(status() is Shown(_))
    assert_true(port.is_alive(now))
    if now != old {
      break
    }
  }
  ignore(w.settle())
  assert_eq(port.size_px(w.surface(node).unwrap()), Some((80, 40)))
  assert_eq(w.surface(twin), Some(old))
  // While the size changes in every frame nothing new is drawn.
  let made = w.pixels.create_count()
  for i in 0..<20 {
    size.set((81 + Float::from_int(i), 40))
    draw_frame(w.ui)
  }
  assert_eq(w.pixels.create_count(), made)
  size.set((40, 20))
  ignore(w.settle())
  assert_eq(w.surface(node), Some(old))
  assert_eq(w.pixels.live_count(), 1)
  // Zoomed in.
  let zoom = (k : Float) => {
    let style = { ..@engine.TransformStyle::default(), scale_x: k, scale_y: k, }
    ignore(w.ui.driver.scene().set_node_transform(w.root.id(), style, []))
    ignore(w.settle())
  }
  zoom(2)
  assert_eq(port.size_px(w.surface(node).unwrap()), Some((80, 40)))
  zoom(1)
  // More pixels to a point.
  ignore(w.settle(scale=2))
  assert_eq(port.size_px(w.surface(node).unwrap()), Some((80, 40)))
}

///|
test "a file given up while it is drawn leaves nothing, and another takes its place" {
  let w = svg_window()
  let slow = "<svg viewBox='0 0 100 100'><filter id='f'><feGaussianBlur stdDeviation='9 7'/></filter>" +
    "<rect width='90' height='90' filter='url(#f)'/>".repeat(60) +
    "</svg>"
  let shown = w.root.scope().signal(data("slow", slow))
  let (node, status) = w.show(2, () => shown.get(), () => (160, 100))
  for _ in 0..<3 {
    draw_frame(w.ui)
  }
  shown.set(data("a", RedAndBlue))
  ignore(w.settle())
  assert_eq(status(), Shown({ width_px: 20, height_px: 10, frames: 1, }))
  shown.set(data("slow", slow.replace(old="9 7", new="8")))
  for _ in 0..<3 {
    draw_frame(w.ui)
  }
  node.scope().dispose()
  ignore(w.settle())
  // Another file for the key of an SVG.
  let (_, status) = w.show(3, () => Key("k"), () => (40, 20))
  let cache = w.ui.driver.image_cache()
  cache.put("k", @utf8.encode(RedAndBlue))
  ignore(w.settle())
  assert_true(status() is Shown({ width_px: 20, .. }))
  cache.put("k", small_png(8, 4))
  ignore(w.settle())
  assert_eq(status(), Shown({ width_px: 8, height_px: 4, frames: 1, }))
  cache.put("k", @utf8.encode(RedAndBlue))
  ignore(w.settle())
  assert_true(status() is Shown({ width_px: 20, .. }))
}

///|
fn small_png(w : Int32, h : Int32) -> Bytes {
  let head = b"\x89PNG\x0d\x0a\x1a\x0a\x00\x00\x00\x0dIHDR"
  Bytes::makei(33, i => {
    match i {
      18 => (w >> 8).to_byte()
      19 => w.to_byte()
      22 => (h >> 8).to_byte()
      23 => h.to_byte()
      _ => if i < head.length() { head[i] } else { b'\x00' }
    }
  })
}

///|
test "hostile SVG files end, with an error or a picture" {
  let laughs = "<svg xmlns:xlink='http://www.w3.org/1999/xlink'><path id='a0' d='M0 0h9v9z'/>" +
    Array::makei(12, i => {
      "<g id='a\{i + 1}'>" + "<use xlink:href='#a\{i}'/>".repeat(10) + "</g>"
    }).join("") +
    "</svg>"
  let filter = "<svg viewBox='0 0 10 10'><filter id='f' filterUnits='userSpaceOnUse' x='-1e9' y='-1e9' width='2e9' height='2e9'><feGaussianBlur stdDeviation='3'/></filter><rect width='9' height='9' filter='url(#f)'/></svg>"
  let nested = "<svg viewBox='0 0 20 10'><image width='20' height='10' href='data:image/svg+xml,%3Csvg/%3E'/><path fill='red' d='M0 0h10v10z'/></svg>"
  let script = "<svg viewBox='0 0 20 10' onload='x()'><script>x()</script><image href='http://127.0.0.1/a.png' width='9' height='9'/></svg>"
  let end = (svg : String) => {
    let w = svg_window()
    let (_, status) = w.show(2, () => data("a", svg), () => (160, 100))
    let frames = w.settle()
    assert_eq(w.images.open_count(), 0)
    (status(), frames)
  }
  let (status, frames) = end(laughs)
  assert_true(status is Failed(TooComplex(_)))
  // In pieces, and none of them again and again.
  assert_true(frames > 3)
  assert_true(
    end("<svg viewBox='0 0 1e30 1e30'><rect width='1e30' height='1'/></svg>").0
    is (Shown(_) | Failed(_)),
  )
  assert_true(
    end("<svg width='1e30' height='1e-30'/>").0 is (Shown(_) | Failed(_)),
  )
  assert_true(end(filter).0 is (Shown(_) | Failed(TooComplex(_))))
  assert_true(end(nested).0 is Shown(_))
  assert_true(end(script).0 is Shown(_))
  assert_eq(end("<svg><g></svg>").0, Failed(Corrupt))
}

///|
test "a picture inside of an SVG is decoded by the host" {
  let w = svg_window()
  let png = @base64.encode(small_png(8, 4))
  let svg = "<svg viewBox='0 0 20 10'><image width='20' height='10' href='data:image/png;base64,\{png}'/></svg>"
  w.images.hold()
  let (node, status) = w.show(2, () => data("a", svg), () => (40, 20))
  for _ in 0..<6 {
    draw_frame(w.ui)
  }
  assert_true(status() is Loading(Some({ width_px: 20, .. })))
  assert_eq(w.images.open_count(), 1)
  w.images.finish()
  ignore(w.settle())
  assert_true(status() is Shown(_))
  assert_eq(w.images.open_count(), 0)
  assert_eq(
    w.pixels.pixel(w.surface(node).unwrap(), 20, 10).unwrap().3,
    b'\xff',
  )
  // One that goes away before that gives its decode back.
  w.images.hold()
  let (node, _) = w.show(3, () => data("b", svg + " "), () => (40, 20))
  for _ in 0..<6 {
    draw_frame(w.ui)
  }
  assert_eq(w.images.open_count(), 1)
  node.scope().dispose()
  w.ui.driver.image_cache().remove("b")
  ignore(w.settle())
  assert_eq(w.images.open_count(), 0)
}

///|
fn with_png(w : Int32, h : Int32, box : String, place : String) -> String {
  let png = @base64.encode(small_png(w, h))
  "<svg viewBox='0 0 \{box}'><image \{place} href='data:image/png;base64,\{png}'/></svg>"
}

///|
test "other bytes for a key end all that was begun for the old ones, whenever they come" {
  let png = small_png(8, 4)
  let plain = @utf8.encode(RedAndBlue)
  let nested = @utf8.encode(with_png(6, 3, "20 10", "width='20' height='10'"))
  let big = @utf8.encode(
    "<svg viewBox='0 0 30 10'><rect width='30' height='10'/></svg>",
  )
  for
    pair in [
      (plain, png, 8),
      (nested, png, 8),
      (png, plain, 20),
      (png, nested, 20),
      (plain, big, 30),
      (nested, big, 30),
    ] {
    let (old, new, width) = pair
    for frames in 0..<=8 {
      for held in [false, true] {
        let w = svg_window()
        let cache = w.ui.driver.image_cache()
        cache.put("k", old)
        if held {
          w.images.hold()
        }
        let (node, status) = w.show(2, () => Key("k"), () => (40, 40))
        for _ in 0..<frames {
          draw_frame(w.ui)
        }
        cache.put("k", new)
        assert_eq(w.images.open_count(), 0)
        w.images.finish()
        for _ in 0..<40 {
          draw_frame(w.ui)
          // The size of the old file is gone with it.
          assert_true(
            status()
            is (Loading(None)
            | Loading(Some({ width_px: 8, .. }))
            | Loading(Some({ width_px: 20, .. }))
            | Loading(Some({ width_px: 30, .. }))
            | Shown(_)),
          )
          if status() is (Loading(Some(info)) | Shown(info)) {
            assert_eq(info.width_px, width)
          }
        }
        assert_true(status() is Shown(_))
        assert_true(w.surface(node) is Some(_))
        assert_false(w.ui.driver.pictures_pending())
        assert_false(w.ui.driver.ext_needs_frame())
        assert_eq(
          (w.pixels.live_count(), cache.length(), w.images.open_count()),
          (1, 1, 0),
        )
      }
    }
  }
}

///|
test "a picture inside of an SVG is decoded once for all sizes, and has its own size" {
  let w = svg_window()
  let size = w.root.scope().signal(40.0F)
  let svg = with_png(3000, 300, "3000 300", "")
  let (node, status) = w.show(2, () => data("a", svg), () => (size.get(), 20))
  for side in [40, 60, 80, 100] {
    size.set(Float::from_int(side))
    ignore(w.settle())
    assert_true(status() is Shown({ width_px: 3000, height_px: 300, .. }))
    let s = w.surface(node).unwrap()
    // The bitmap is smaller than the picture, and still covers all of its place.
    assert_eq(w.pixels.pixel(s, side - 1, 1).unwrap().3, b'\xff')
    w.images.fail_with(Some(OutOfMemory))
  }
  assert_eq(w.images.decode_count(), 1)
  // What is kept for the next size counts, and goes with the file.
  let cache = w.ui.driver.image_cache()
  assert_true(cache.used_bytes() > 2048L * 205L * 4L)
  // One that never had its picture says so, and does not try again in every frame.
  let (_, status) = w.show(3, () => data("b", svg + " "), () => (40, 20))
  ignore(w.settle())
  assert_eq(status(), Failed(OutOfMemory))
  node.scope().dispose()
  cache.remove("a")
  ignore(w.settle())
  assert_true(cache.used_bytes() < 100_000L)
}

///|
test "an SVG is read once for all its sizes, and refused once" {
  let w = svg_window()
  let size = w.root.scope().signal(40.0F)
  let cache = w.ui.driver.image_cache()
  let sheet = "<style>" + "a{fill:red}".repeat(1000) + "</style>"
  let good = "<svg viewBox='0 0 9 9'>\{sheet}<path d='M0 0h9v9'/></svg>"
  let (node, status) = w.show(2, () => data("a", good), () => (size.get(), 40))
  ignore(w.settle())
  // What was read counts with the file, and only once.
  let kept = cache.used_bytes() - 40L * 40L * 4L
  assert_true(kept > good.length().to_int64() * 10L)
  size.set(80)
  ignore(w.settle())
  size.set(40)
  ignore(w.settle())
  assert_true(status() is Shown(_))
  assert_true(cache.used_bytes() < 2L * kept)
  node.scope().dispose()
  cache.remove("a")
  ignore(w.settle())
  // Every tile takes memory while the next one is drawn.
  let tile = (i : Int32) => {
    "<pattern id='p\{i + 1}' width='1' height='1'><path d='M0 0h99v99H0' fill='url(#p\{i})'/></pattern>"
  }
  let bad = "<svg viewBox='0 0 99 99'>" +
    Array::makei(80, tile).join("") +
    "<path d='M0 0h99v99H0' fill='url(#p80)'/></svg>"
  let (_, status) = w.show(3, () => data("b", bad), () => (size.get(), 1000))
  size.set(1000)
  ignore(w.settle())
  assert_true(status() is Failed(TooComplex(_)))
  let (_, other) = w.show(4, () => data("b", bad), () => (500, 500))
  assert_true(w.settle() <= 3)
  assert_true(other() is Failed(TooComplex(_)))
}

///|
test "text comes from the fonts of the host" {
  let w = svg_window()
  let svg = "<svg viewBox='0 0 20 10'><text y='10' font-size='20'>a</text></svg>"
  let (node, _) = w.show(2, () => data("a", svg), () => (40, 20))
  ignore(w.settle())
  let surface = w.surface(node).unwrap()
  assert_eq(w.pixels.pixel(surface, 10, 10).unwrap().3, b'\xff')
  assert_eq(w.pixels.pixel(surface, 30, 10).unwrap().3, b'\x00')
  assert_eq(@graphics.read_svg(w.ui.driver, svg).unsupported, [])
  let bare = @signal.SceneDriver::new(@signal.Graph::new())
  assert_eq(@graphics.read_svg(bare, svg).unsupported, ["text"])
}

///|
test "what an SVG keeps when its last view goes is finished and counted" {
  let w = svg_window()
  let cache = w.ui.driver.image_cache()
  let svg = with_png(200, 100, "20 10", "width='20' height='10'")
  let show = (key, side) => {
    w.show(key, () => data("a", svg), () => (side, side / 2))
  }
  let mut count = 0L
  for held in [false, true] {
    // All sizes of one file share its pictures: only the last drawing takes a decode with it.
    w.images.hold()
    let (one, _) = show(2, 40.0F)
    let (two, _) = show(3, 60.0F)
    for _ in 0..<8 {
      draw_frame(w.ui)
    }
    assert_eq(w.images.open_count(), 1)
    one.scope().dispose()
    draw_frame(w.ui)
    assert_eq(w.images.open_count(), 1)
    if held {
      two.scope().dispose()
      ignore(w.settle())
      assert_eq(w.images.open_count(), 0)
      w.images.finish()
      // Without the pixels of its picture, which nobody has.
      assert_true(cache.used_bytes() < 60_000L)
    }
    w.images.finish()
    let (node, status) = show(4, 50.0F)
    ignore(w.settle())
    assert_true(status() is Shown(_))
    let surface = w.surface(node).unwrap()
    assert_eq(w.pixels.pixel(surface, 25, 12).unwrap().3, b'\xff')
    assert_eq(w.images.open_count(), 0)
    if !two.scope().is_disposed() {
      two.scope().dispose()
    }
    node.scope().dispose()
    ignore(w.settle())
    // Whichever way it was reached, the same is kept.
    let all = cache.used_bytes()
    assert_true(all > 200L * 100L * 4L)
    if held {
      assert_true(all <= count)
    } else {
      count = all
    }
    cache.remove("a")
    ignore(w.settle())
    assert_eq((cache.used_bytes(), w.images.open_count()), (0L, 0))
  }
}

///|
test "an SVG with text is read again when the fonts change, for every size and key" {
  let wide = Ref(false)
  let asked = Ref(0)
  let w = svg_window(outlines=(text, names, spans, rtl) => {
    asked.val += 1
    // The family that comes later has letters of twice the size.
    if wide.val {
      let spans = spans.copy()
      spans[2] *= 2
      squares(text, names, spans, rtl)
    } else {
      squares(text, names, spans, rtl)
    }
  })
  let cache = w.ui.driver.image_cache()
  let text = @utf8.encode(
    "<svg viewBox='0 0 20 10'><text y='10' font-size='10'>a</text></svg>",
  )
  let plain = @utf8.encode(RedAndBlue)
  let size = w.root.scope().signal(40.0F)
  let sized = () => (size.get(), size.get() / 2)
  let (a, _) = w.show(2, () => Data("a", text), sized)
  let (b, _) = w.show(3, () => Data("b", text), sized)
  let (none, _) = w.show(4, () => Data("c", plain), () => (40, 20))
  // The letter ends at a quarter of the width, and at half of it in the other font.
  let looks = (node, wide : Bool) => {
    let side = size.peek().to_int()
    let s = w.surface(node).unwrap()
    let at = x => w.pixels.pixel(s, x, side / 2 - 2).unwrap().3 == b'\xff'
    assert_eq((at(side / 8), at(side * 3 / 8)), (true, wide))
  }
  ignore(w.settle())
  looks(a, false)
  looks(b, false)
  let still = w.surface(none)
  wide.val = true
  ignore(w.shaper.bump_font_epoch())
  ignore(w.settle())
  looks(a, true)
  looks(b, true)
  // One that asked for no font is not drawn again.
  assert_eq(w.surface(none), still)
  // The next size, the same bytes under a new key, and a reload.
  size.set(80)
  ignore(w.settle())
  looks(a, true)
  cache.reload("a")
  b.scope().dispose()
  let (c, _) = w.show(5, () => Data("d", text), sized)
  ignore(w.settle())
  looks(a, true)
  looks(c, true)
  // One that is out of sight meanwhile waits until it is seen, and then nothing changes any more.
  a.bind_layout(() => @engine.LayoutStyle::default().with_h(Pt(200)))
  wide.val = false
  ignore(w.settle())
  ignore(w.shaper.bump_font_epoch())
  ignore(w.settle())
  a.scope().dispose()
  ignore(w.settle())
  looks(c, false)
  let calls = asked.val
  ignore(w.settle())
  assert_eq(asked.val, calls)
  // `a` was drawn in the last fonts and stays warm. `b` went before that, and nothing of it is left.
  let used = cache.used_bytes()
  cache.remove("b")
  assert_eq((cache.used_bytes(), w.pixels.live_count()), (used, 3))
  cache.remove("a")
  ignore(w.settle())
  assert_eq(w.pixels.live_count(), 2)
}

///|
test "pictures inside of an SVG are decoded one at a time, each once, within a budget of pixels" {
  let image = (w : Int32, h : Int32) => {
    let png = @base64.encode(small_png(w, h))
    "<image width='9' height='9' href='data:image/png;base64,\{png}'/>"
  }
  let end = (body : String) => {
    let w = svg_window()
    let (_, status) = w.show(
      2,
      () => data("a", "<svg viewBox='0 0 9 9'>\{body}</svg>"),
      () => (40, 20),
    )
    w.images.hold()
    let mut most = 0
    for i = 0; i < 2000 && (i == 0 || status() is Loading(_)); i = i + 1 {
      draw_frame(w.ui)
      most = most.max(w.images.open_count())
      w.images.finish()
      w.images.hold()
    }
    assert_eq(w.images.open_count(), 0)
    (status(), most, w.images.decode_count())
  }
  // One file many times, and another.
  let (status, most, decodes) = end(image(200, 100).repeat(2000) + image(8, 4))
  assert_true(status is Shown(_))
  assert_eq((most, decodes), (1, 2))
  let many = image(4000, 2001) + image(4000, 2000)
  let (status, most, decodes) = end(many)
  assert_true(status is Failed(TooComplex(_)))
  assert_eq((most, decodes), (0, 0))
  assert_true(end(image(4000, 2000) + image(2000, 4000)).0 is Shown(_))
  assert_true(end(image(60000, 60000)).0 is Failed(TooComplex(_)))
}

///|
test "an arrow that a sheet gives every path is drawn, but not in itself" {
  let w = svg_window()
  let svg = "<svg viewBox='0 0 4 4'><style>path{marker-end:url(#m)}</style><marker id='m' markerUnits='userSpaceOnUse' markerWidth='4' markerHeight='4' refX='1' refY='1'><path d='M0 0h2v2h-2z' fill='red'/></marker><path d='M0 2h2' stroke='blue'/></svg>"
  let (node, status) = w.show(2, () => data("a", svg), () => (40, 40))
  ignore(w.settle())
  assert_true(status() is Shown(_))
  assert_eq(
    w.pixels.pixel(w.surface(node).unwrap(), 25, 25),
    Some((b'\x00', b'\x00', b'\xff', b'\xff')),
  )
}
