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
  on_link? : (@markdown.Link) -> Unit,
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
    on_link?,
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
      is (Staged(Accepted) | Unchanged),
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
  let nodes = p.ax()
  assert_false(nodes.any(n => n.0 == word.idx || n.0 == stub.idx))
  assert_eq(nodes.filter(n => n.1 == 33), [(id.idx, 33, tex)])
}

///|
fn Page::ax(p : Page) -> Array[(Int32, Int32, String)] {
  let b = p.ui.driver.encode_ax_packet_v7(1U).unwrap()
  let read = i => {
    b[i].to_int() |
    (b[i + 1].to_int() << 8) |
    (b[i + 2].to_int() << 16) |
    (b[i + 3].to_int() << 24)
  }
  Array::makei(read(16), i => {
    let r = 32 + i * 72
    let at = read(20) + read(r + 32)
    let label = StringBuilder()
    for j in 0..<read(r + 36) {
      let k = at + j * 2
      let unit = b[k].to_int() | (b[k + 1].to_int() << 8)
      label.write_char(unit.unsafe_to_char())
    }
    (read(r), read(r + 12), label.to_string())
  })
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
  let p = page(Markdown("$\\text{中文}$"))
  let id = p.text("\u{fffc}")
  let measured = p.scene.shaped_of(p.text("中文")).unwrap().width_pt
  assert_eq(p.scene.inline_box_rect(p.shaper, id, 0).unwrap().w, measured)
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

///|
test "one Shift step copies one inline formula and unbuilt rows keep their marks" {
  let line = "(中文 $x^2$, 中 \\(y\\))"
  let md = line + "\n\n# $h$\n\na|b\n-|-\n$c$|d\n\n" + "end\n\n".repeat(300)
  let p = page(Markdown(md), bounded=true)
  p.frame()
  let id = p.text("(中文 \u{fffc}, 中 \u{fffc})")
  let r = p.view.region.unwrap()
  r.select_all()
  let start = { ..r.selection().unwrap().0, offset: 4, }
  assert_true(r.select(start, start))
  let step = @signal.KeyInput::key(@engine.vk_right, mods=@engine.mod_shift)
  p.ui.driver.push_key(step) |> ignore
  assert_eq(r.selected_text(), "$x^2$")
  let scroll = p.view.scroll.unwrap()
  scroll.set_offset(0, 250)
  p.frame()
  assert_true(p.scene.is_valid(id))
  assert_eq(p.pixels.live_count(), 0)
  scroll.set_offset(0, 5000)
  p.frame()
  assert_false(p.scene.is_valid(id))
  r.select_all()
  r.copy()
  assert_eq(p.copies, [line + "\n$h$\na\tb\n$c$\td" + "\nend".repeat(300)])
}

///|
test "inline math appears at the closing mark and keeps its canvas as words move" {
  let p = page(Growing("\\(x"))
  assert_eq(p.pixels.live_count(), 0)
  let change = fn(md) raise {
    p.source.set(Growing(md))
    p.frame()
    p.surface().0
  }
  let id = change("\\(x\\)")
  assert_eq(change("\\(x\\) tail"), id)
  assert_eq(change("head \\(x\\) tail"), id)
  assert_not_eq(change("head \\(xy\\) tail"), id)
  let text = p.text("head \u{fffc} tail")
  let box = p.scene.inline_box_rect(p.shaper, text, 5).unwrap()
  assert_eq(box.w, Float::from_double(@math.typeset("xy").width * 16.5))
}

///|
fn Page::resize(self : Page, w : Float) -> Unit raise {
  let layout = @engine.LayoutStyle::default().with_w(Pt(w))
  self.scene.set_layout(self.view.node.id(), layout) |> ignore
  self.frame()
}

///|
test "only the formula too wide for its paragraph falls back to source" {
  // The host measures less for the words than they were taken for.
  let words = "$\\text{中文中文中文}$"
  for wide in ["$abcdefghijklmnop$", words] {
    let p = page(Markdown("$x$ and " + wide))
    for w in [60.0F, 480.0F, 110.0F, 60.0F, 110.0F] {
      p.resize(w)
      let shows = w == 480 || (w == 110 && wide == words)
      p.text("\u{fffc} and " + (if shows { "\u{fffc}" } else { wide }))
      |> ignore
      assert_eq(p.pixels.live_count(), if shows { 2 } else { 1 })
    }
  }
  let p = page(Markdown("a"))
  p.resize(110)
  p.source.set(Markdown("$x$ and " + words))
  p.frame(steps=1)
  assert_eq(p.pixels.live_count(), 2)
}

///|
test "a formula that is replaced leaves nothing behind" {
  let p = page(Markdown("value $x$"))
  let sc = p.ui.driver.root().unwrap().scope()
  let held = sc.cleanup_count()
  for i in 0..<200 {
    p.source.set(Markdown(if i % 2 == 0 { "value $y$" } else { "value $x$" }))
    p.frame()
  }
  assert_eq(sc.cleanup_count(), held)
}

///|
test "a selection keeps to what is written, whatever shows of it" {
  let wide = "$abcdefghijklmnop$"
  let p = page(Markdown("one \{wide} two\n\nthree \{wide} four"))
  let r = p.view.region.unwrap()
  let select = fn(from, to) raise {
    r.select_all()
    let (first, last) = r.selection().unwrap()
    let end = n => { ..(if n < 0 { last } else { first }), offset: n.abs(), }
    assert_true(r.select(end(from), end(to)))
    r.selected_text()
  }
  assert_eq(select(4, -7), "\{wide} two\nthree \{wide}")
  let all = r.selected_text()
  for w in [60.0F, 480] {
    p.resize(w)
    assert_eq(r.selected_text(), all)
  }
  // Within the source, and all of the formula while that shows.
  for
    (from, to, part, all) in [
      (5, 8, "abc", wide),
      (8, 5, "abc", wide),
      (20, 25, "p$ tw", "\{wide} tw"),
      (25, 20, "p$ tw", "\{wide} tw"),
      (8, 2, "e $abc", "e \{wide}"),
    ] {
    p.resize(60)
    assert_eq(select(from, to), part)
    p.resize(480)
    assert_eq(r.selected_text(), all)
    p.resize(60)
    assert_eq(r.selected_text(), part)
  }
  p.resize(480)
  for (md, at) in [("abc $x$ xyz", 4), ("$x$|b\n-|-\nc|d", 0)] {
    p.source.set(Markdown(md))
    p.frame()
    assert_eq(select(at, at + 1), "$x$")
    p.source.set(Markdown(md.replace(old="x", new="y^2")))
    p.frame()
    assert_true(r.selection() is None)
  }
}

///|
test "a press inside a linked formula follows it and its name speaks the TeX" {
  let urls = []
  let p = page(Markdown("[see $x^2$](/go)"), on_link=l => urls.push(l.url))
  assert_eq(p.ax().filter(n => n.1 == 25).map(n => n.2), ["see x^2"])
  let id = p.text("see \u{fffc}")
  let box = p.scene.inline_box_rect(p.shaper, id, 4).unwrap()
  for phase in [@engine.PointerPhase::Down, Up] {
    p.ui.driver.push_pointer(box.x + box.w / 2, box.y + box.h / 2, phase)
  }
  assert_eq(urls, ["/go"])
}

///|
test "inline math is named once in its text and cell without separate images" {
  let p = page(
    Markdown("$x$ and $y$\n\nA|B\n-|-\narea $r^2$|b\n\n- [ ] prove $z$"),
  )
  let nodes = p.ax()
  assert_false(nodes.any(n => n.1 == 33 || n.2.contains("\u{fffc}")))
  for name in ["x and y", "area r^2", "A", "B", "b", "prove z"] {
    assert_eq(nodes.filter(n => n.2 == name).length(), 1, msg=name)
  }
}

///|
test "a task with a formula that shows its source is named once" {
  let wide = "$" + "x+".repeat(60) + "x$"
  for formula in ["$\\nosuch$", wide] {
    let p = page(Markdown("- [ ] prove \{formula}"))
    assert_eq(p.ax().filter(n => n.2.has_prefix("prove ")).map(n => n.2), [
      "prove " + formula,
    ])
  }
}

///|
test "a selection starts on a formula, on a word in it, and by a double click" {
  for tex in ["x^2", "\\text{中文}"] {
    let p = page(Markdown("a $\{tex}$, b"))
    let id = p.text("a \u{fffc}, b")
    let box = p.scene.inline_box_rect(p.shaper, id, 2).unwrap()
    let y = box.y + box.h / 2
    let end = p.scene.text_range_rects(p.shaper, id, 5, 6)[0]
    let r = p.view.region.unwrap()
    let push = (x : Float, phase) => p.ui.driver.push_pointer(x, y, phase)
    push(box.x + 3, Down)
    push(end.x + end.w, Move)
    push(end.x + end.w, Up)
    assert_eq(r.selected_text(), "$\{tex}$, b")
    r.clear()
    for t in [100_000_000UL, 200_000_000UL] {
      p.ui.driver.push_pointer(box.x + 3, y, Down, now_ns=t)
      push(box.x + 3, Up)
    }
    assert_eq(r.selected_text(), "$\{tex}$")
  }
  let p = page(Markdown("$$\\text{中文}$$\n\nb"))
  let word = p.scene.abs_rect(p.text("中文")).unwrap()
  let end = p.scene.abs_rect(p.text("b")).unwrap()
  let push = (x, y, phase) => p.ui.driver.push_pointer(x, y, phase)
  push(word.x + 1, word.y + 5, Down)
  push(end.x + 100, end.y + 5, Move)
  push(end.x + 100, end.y + 5, Up)
  assert_eq(p.view.region.unwrap().selected_text(), "$$\\text{中文}$$\nb")
}
