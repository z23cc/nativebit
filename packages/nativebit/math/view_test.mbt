///|
priv struct Page {
  ui : @widgets.Ui
  view : @widgets.TextView
  source : @signal.Signal[@widgets.TextSource]
  pixels : @engine.MockPixelPort
  shaper : @engine.DeterministicMetricsShaper
  scene : @engine.Scene
  copies : Array[String]
}

///|
fn page(
  source : @widgets.TextSource,
  bounded~ : Bool = false,
  math~ : Bool = true,
) -> Page raise {
  let d = @signal.SceneDriver::new(@signal.Graph::new())
  let root = d
    .mount_layered_root(
      1UL,
      layout=@engine.LayoutStyle::default().with_w(Pt(480.0)).with_h(Pt(640.0)),
    )
    .unwrap()
  let sc = root.scope()
  let pixels = @engine.MockPixelPort::new()
  d.set_surface_host(Some(@signal.SurfaceHost::new(pixels)))
  let copies = []
  d.set_clipboard_writer(
    Some((text, done) => {
      copies.push(text)
      done(Done)
    }),
  )
  let ui = @widgets.Ui::new(d, sc, palette=@widgets.Palette::light())
  let source = sc.signal(source)
  let view = ui.text_view(
    sc,
    root,
    2UL,
    () => source.get(),
    math?=if math { Some(@math.markdown()) } else { None },
    height?=if bounded { Some(() => 120.0) } else { None },
  )
  let p : Page = {
    ui,
    view,
    source,
    pixels,
    shaper: @engine.DeterministicMetricsShaper::new(),
    scene: d.scene(),
    copies,
  }
  p.frame(steps=1)
  p
}

///|
fn Page::frame(self : Page, steps~ : Int32 = 6) -> Unit raise {
  let d = self.ui.driver
  for _ in 0..<steps {
    assert_true(
      d.frame_ext(self.shaper, viewport_w=480.0, viewport_h=640.0)
      is (Staged(_) | Unchanged),
    )
    if !d.ext_needs_frame() {
      break
    }
  }
}

///|
fn Page::text(self : Page, value : String) -> @engine.StableId raise {
  let ids = [self.view.node.id()]
  for i = 0; i < ids.length(); i = i + 1 {
    if self.scene.text_of(ids[i]) is Some((s, _)) && s == value {
      return ids[i]
    }
    ids.append(self.scene.children_ids(ids[i]))
  }
  fail("missing text \{value}")
}

///|
fn Page::surface(self : Page) -> (@engine.StableId, @engine.SurfaceRef) raise {
  guard self.scene.active_surface_refs() is [one] else {
    fail("expected one canvas")
  }
  one
}

///|
test "a display formula exposes one image named with TeX and no child text" {
  let tex = "\\sqrt{中文}"
  let p = page(Markdown("$$" + tex + "$$"))
  let id = p.surface().0
  let word = p.text("中文")
  let stub = p.text("\u{fffc}")
  assert_eq(p.scene.children_ids(id), [word, stub])
  let b = p.ui.driver.encode_ax_packet_v7(1U).unwrap()
  let read = i => {
    b[i].to_int() |
    (b[i + 1].to_int() << 8) |
    (b[i + 2].to_int() << 16) |
    (b[i + 3].to_int() << 24)
  }
  let mut images = 0
  for i in 0..<read(16) {
    let r = 32 + i * 72
    assert_false(read(r) == word.idx || read(r) == stub.idx)
    if read(r + 12) == 33 {
      images += 1
      assert_eq(read(r), id.idx)
      let at = read(20) + read(r + 32)
      assert_eq(read(r + 36), tex.length())
      for j in 0..<tex.length() {
        assert_eq(
          b[at + 2 * j].to_int() | (b[at + 2 * j + 1].to_int() << 8),
          tex[j].to_int(),
        )
      }
    }
  }
  assert_eq(images, 1)
}

///|
test "one Shift step takes a whole formula and a drag copies it on its own line" {
  let p = page(Markdown("head $$x^2$$ tail"))
  let r = p.view.region.unwrap()
  let d = p.ui.driver
  let a = p.scene.text_range_rects(p.shaper, p.text("head"), 0, 1)[0]
  let b = p.scene.text_range_rects(p.shaper, p.text("tail"), 3, 4)[0]
  d.push_pointer(a.x + 1, a.y + 2, Down)
  d.push_pointer(b.x + b.w - 1, b.y + 2, Move)
  d.push_pointer(b.x + b.w - 1, b.y + 2, Up)
  r.copy()
  assert_eq(p.copies, ["head\n$$x^2$$\ntail"])
  let start = r.selection().unwrap().0
  let end = { ..start, offset: 4, }
  assert_true(r.select(end, end))
  for _ in 0..<2 {
    d.push_key(@signal.KeyInput::key(@engine.vk_right, mods=@engine.mod_shift))
    |> ignore
  }
  assert_eq(r.selected_text(), "\n$$x^2$$")
  assert_eq(r.selection().unwrap().1.offset, 1)
}

///|
test "a clipped formula drops its surface before unmount and still copies when unbuilt" {
  let p = page(Markdown("a\n\n$$x$$\n\n" + "b\n\n".repeat(300)), bounded=true)
  p.frame()
  let s = p.view.scroll.unwrap()
  let id = p.surface().0
  let uploads = p.pixels.upload_count()
  s.set_offset(0.0, 180.0)
  p.frame()
  assert_true(p.scene.is_valid(id))
  assert_eq(p.pixels.live_count(), 0)
  s.set_offset(0.0, 0.0)
  p.frame()
  assert_eq(p.surface().0, id)
  assert_eq(p.pixels.upload_count(), uploads + 1)
  s.set_offset(0.0, 5000.0)
  p.frame()
  assert_false(p.scene.is_valid(id))
  let r = p.view.region.unwrap()
  r.select_all()
  r.copy()
  assert_eq(p.copies, ["a\n$$x$$" + "\nb".repeat(300)])
}

///|
test "the first upload uses the measured host width instead of the guess" {
  let p = page(Markdown("$$中文$$"))
  let (id, surface) = p.surface()
  let measured = p.scene.shaped_of(p.text("中文")).unwrap().width_pt.to_double()
  let width = (measured + 0.4 * 15 * 1.1).ceil().to_int()
  assert_true(width != ((2.0 + 0.4) * 15 * 1.1).ceil().to_int())
  assert_eq(p.scene.layout_rect(id).unwrap().w.to_int(), width)
  assert_eq(@engine.SurfacePort::size_px(p.pixels, surface).unwrap().0, width)
  assert_eq(p.pixels.upload_count(), 1)
}

///|
test "the character that stands for a formula is as large as its canvas" {
  for tex in ["x", "中文", "\\sum_{i=1}^n i", "\\hspace{-1em}xy+1"] {
    let p = page(Markdown("$$\{tex}$$"))
    p.frame()
    let canvas = p.scene.abs_rect(p.surface().0).unwrap()
    let one = p.scene.text_range_rects(p.shaper, p.text("\u{fffc}"), 0, 1)[0]
    assert_true((one.w - canvas.w).abs() < 0.1, msg=tex)
    assert_true((one.h - canvas.h).abs() < 0.1, msg=tex)
    assert_false(p.ui.driver.ext_needs_frame())
  }
}

///|
test "a formula that no canvas can hold shows its source at every scale" {
  let port = @engine.MockPixelPort::new(max_size=8192)
  for (tex, shown) in [("x".repeat(240), false), ("x".repeat(150), true)] {
    let p = page(Markdown("$$\{tex}$$"))
    p.ui.driver.set_surface_host(Some(@signal.SurfaceHost::new(port)))
    for scale in [1.0F, 4.0F, 5.0F] {
      port.set_device_scale(scale)
      p.ui.driver.frame_ext(
        p.shaper,
        viewport_w=480.0,
        viewport_h=640.0,
        scale~,
      )
      |> ignore
      assert_eq(
        p.scene.active_surface_refs().length(),
        if shown {
          1
        } else {
          0
        },
      )
    }
    if !shown {
      p.text("$$\{tex}$$") |> ignore
    }
  }
  // Letters that may turn out as wide as the font has them count as such from the start.
  let word = "中" + "M".repeat(255)
  let p = page(Markdown("$$\\textbf{\{word}}+1$$"))
  p.text("$$\\textbf{\{word}}+1$$") |> ignore
}

///|
test "changing a formula replaces its nodes and changing its neighbour reuses them" {
  let p = page(Growing("$$中文$$\n\na"))
  let old = p.surface().0
  let word = p.text("中文")
  let stub = p.text("\u{fffc}")
  p.source.set(Growing("$$x$$\n\na"))
  p.frame()
  let id = p.surface().0
  for gone in [old, word, stub] {
    assert_false(p.scene.is_valid(gone))
  }
  let width = ((@math.typeset("x").width + 0.4) * 15 * 1.1).ceil().to_int()
  let now = p.text("\u{fffc}")
  let uploads = p.pixels.upload_count()
  p.source.set(Growing("$$x$$\n\nabc"))
  p.frame()
  assert_eq(p.surface().0, id)
  assert_eq(p.text("\u{fffc}"), now)
  assert_eq(p.scene.layout_rect(id).unwrap().w.to_int(), width)
  assert_eq(p.pixels.upload_count(), uploads)
}

///|
test "math is opt in and unsupported formulas keep their source as code" {
  let plain = page(Markdown("$$x$$"), math=false)
  assert_eq(plain.pixels.create_count(), 0)
  let id = plain.text("$$x$$")
  assert_true(plain.scene.text_runs(id).all(r => r.scale == 1.0))
  for
    (md, value) in [
      ("$$\\unknown$$", "$$\\unknown$$"),
      ("$\\no$", "$\\no$"),
      ("# $$\\no$$", "$$\\no$$"),
      ("a|b\n-|-\n$$\\no$$|c", "$$\\no$$"),
      ("[$$\\no$$](/go)", "$$\\no$$"),
    ] {
    let p = page(Markdown(md))
    assert_eq(p.pixels.create_count(), 0, msg=md)
    guard p.scene.text_runs(p.text(value)) is [run] else { fail(md) }
    assert_true(run.background.a() > 0, msg=md)
    let code = @engine.TextRun::new(
      0,
      value.length(),
      family=Mono,
      background=run.background,
      scale=0.88,
      color?=run.color(),
      underline=run.underline(),
    )
    assert_true(run == code, msg=md)
  }
}

///|
fn Page::check_ink(self : Page, color : @nb.Color) -> Unit raise {
  let surface = self.surface().1
  let (w, h) = @engine.SurfacePort::size_px(self.pixels, surface).unwrap()
  let mut filled = 0
  for y in 0..<h {
    for x in 0..<w {
      let (b, g, r, a) = self.pixels.pixel(surface, x, y).unwrap()
      if a.to_int() == 255 {
        assert_eq(
          (r.to_int(), g.to_int(), b.to_int()),
          (color.r(), color.g(), color.b()),
        )
        filled += 1
      }
    }
  }
  assert_true(filled > 0)
}

///|
test "the formula redraws in the theme ink of the surrounding paragraph or quote" {
  for quote in [false, true] {
    let p = page(Markdown(if quote { "> $$\\sum$$" } else { "$$\\sum$$" }))
    let ink = (palette : @widgets.Palette) => {
      if quote {
        palette.text_muted
      } else {
        palette.text_primary
      }
    }
    p.check_ink(ink(p.ui.palette.peek()))
    let count = p.pixels.upload_count()
    p.ui.palette.set(@widgets.Palette::dark())
    p.frame()
    assert_eq(p.pixels.upload_count(), count + 1)
    p.check_ink(ink(p.ui.palette.peek()))
  }
}
