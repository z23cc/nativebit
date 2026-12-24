///|
fn font_driver(ctx : @mac.AppContext) -> @signal.SceneDriver {
  let d = @signal.SceneDriver::new(@signal.Graph::new())
  d.set_surface_host(
    Some(
      @signal.SurfaceHost::new(
        @mac.MacosSurfacePort::new(ctx),
        fonts=ctx.fonts(),
        outlines=ctx.outlines(),
      ),
    ),
  )
  d
}

///|
test "CoreText publishes regular and bold together for text and outlines, private to the app" {
  let ctx = @mac.AppContext::new()
  defer ctx.destroy()
  let d = font_driver(ctx)
  defer d.set_surface_host(None)
  let before = ctx.font_epoch()
  let mut family : @engine.FontFamily = Ui
  d.register_font(@fonts.lilex(), done=r => if r is Ok(f) { family = f })
  let mut named : @engine.FontFamily = Ui
  d.register_font([@engine.FontFace::installed("Helvetica")], done=r => {
    if r is Ok(f) {
      named = f
    }
  })
  assert_eq(family, Ui)
  assert_eq(ctx.font_epoch(), before)
  d.publish_fonts()
  assert_true(family is App(_) && named is App(_) && family != named)
  assert_eq(ctx.font_epoch(), before + 1U)
  let name = family.outline_name()
  let outlines = ctx.outlines()
  let get = weight => {
    outlines("WW", name, [2, name.length().to_double(), 20, weight, 0], false)
  }
  let regular = get(400.0)
  let bold = get(700.0)
  assert_true(regular.length() > 10 && bold.length() > 10 && regular != bold)
  let shaper = @mac.MacosTextShaper::new(ctx)
  let width = f => {
    let style = {
      ..@engine.TextStyle::default().with_family(f),
      font_size_pt: 20.0,
    }
    @engine.TextLayoutPort::shape_styled(
      shaper,
      @engine.StyledText::new("WW", style, -1),
    ).width_pt
  }
  assert_true((regular[0] - width(family).to_double()).abs() < 0.1)
  assert_true((width(family) - width(Ui)).abs() > 1)
  let second = @mac.AppContext::new()
  defer second.destroy()
  assert_true(second.outlines()("", name, [], false).is_empty())
  d.register_font(@fonts.lilex(), done=_ => ())
  d.publish_fonts()
  assert_eq(ctx.font_epoch(), before + 1U)
}

///|
test "font rejection is typed and a bad second face never leaks into the next publication" {
  let ctx = @mac.AppContext::new()
  defer ctx.destroy()
  let d = font_driver(ctx)
  defer d.set_surface_host(None)
  let before = ctx.font_epoch()
  let pair = @fonts.lilex()
  let bold = pair[1].bytes
  let register = faces => {
    let mut r : @engine.FontResult? = None
    d.register_font(faces, done=v => r = Some(v))
    d.publish_fonts()
    r.unwrap()
  }
  for
    bytes in [
      b"",
      b"bad!",
      bold[:75].to_owned(),
      bold[:bold.length() - 32].to_owned(),
    ] {
    assert_eq(
      register([pair[0], @engine.FontFace::new(bytes, weight=700)]),
      Err(InvalidFont),
    )
  }
  for bytes in [b"ttcf", b"wOFF", b"wOF2"] {
    assert_eq(register([@engine.FontFace::new(bytes)]), Err(UnsupportedFormat))
  }
  // A static face claiming to cover a range passes the directory check, then fails on the host.
  assert_eq(
    register([pair[0], @engine.FontFace::new(bold, weight=600, max_weight=800)]),
    Err(InvalidFont),
  )
  assert_eq(
    register([@engine.FontFace::installed("NativeBit missing font 814")]),
    Err(Unavailable),
  )
  assert_eq(ctx.font_epoch(), before)
  assert_true(
    register([@engine.FontFace::installed("Helvetica")]) is Ok(App(_)),
  )
  assert_eq(ctx.font_epoch(), before + 1U)
  assert_true(
    ctx.outlines()("W", "nb-app-2", [1, 8, 20, 400, 0], false).is_empty(),
  )
}

///|
/// Variable.ttf is the H from the two Lilex subsets, joined by fontTools.varLib on
/// wght 400..700 with named instances at 400 and 500. Both weights use the same glyph and PS name.
test "the atlas keeps the two rasterizations of one variable glyph" {
  let ctx = @mac.AppContext::new()
  defer ctx.destroy()
  let d = font_driver(ctx)
  defer d.set_surface_host(None)
  let mut family : @engine.FontFamily = Ui
  d.register_font([@engine.FontFace::new(variable, max_weight=700)], done=r => {
    if r is Ok(f) {
      family = f
    }
  })
  d.publish_fonts()
  assert_true(family is App(_))
  let layout = @engine.LayoutStyle::default().with_w(Pt(100)).with_h(Pt(100))
  let root = d
    .mount_root(1UL, layout={ ..layout.with_w(Pt(200)), direction: Row, })
    .unwrap()
  for i, weight in [@engine.FontWeight::Regular, Medium] {
    let style = {
      ..@engine.TextStyle::default().with_format(family~, weight~),
      font_size_pt: 72,
      color: @nb.Color::rgb(0, 0, 0),
    }
    root.append(
      @signal.NodeHandle::text(
        root.scope(),
        d.scene(),
        i.to_uint64() + 2UL,
        "H",
        style~,
        layout~,
      ),
    )
    |> ignore
  }
  let target = @mac.OffscreenTarget::new(ctx, 200, 100)
  defer target.destroy()
  let shaper = @mac.MacosTextShaper::new(ctx)
  assert_true(
    d.begin_frame(200, 100, 1, @nb.Color::rgb(255, 255, 255), shaper)
    is Staged(_),
  )
  let result = target.submit_packet(d.staged_packet().unwrap())
  d.on_submit_result(result)
  assert_eq(result, Accepted)
  target.wait_timing() |> ignore
  let pixels = target.read_all_rgba()
  let ink = left => {
    let mut sum = 0
    for y in 0..<100 {
      for x in left..<(left + 100) {
        sum += 255 - pixels[(y * 200 + x) * 4].to_int()
      }
    }
    sum
  }
  assert_true(ink(0) > 0 && ink(100) > ink(0) * 11 / 10)
}

///|
test "OpenType settings shape distinct instances and respect the font's width limits" {
  let ctx = @mac.AppContext::new()
  defer ctx.destroy()
  let d = font_driver(ctx)
  defer d.set_surface_host(None)
  let shaper = @mac.MacosTextShaper::new(ctx)
  let sample = (
    axes : Array[(String, Float)],
    features : Array[(String, UInt32)],
  ) => {
    let mut family : @engine.FontFamily = Ui
    d.register_font(
      [@fonts.roboto_flex().with_settings(axes~, features~).unwrap()],
      done=r => if r is Ok(f) { family = f },
    )
    d.publish_fonts()
    guard family is App(_) else { abort("no family") }
    let style = {
      ..@engine.TextStyle::default().with_family(family),
      font_size_pt: 36.0,
    }
    let p = @engine.TextLayoutPort::shape_styled(
      shaper,
      @engine.StyledText::new("Flex fi 12", style, -1),
    )
    @engine.TextLayoutPort::release_shape(shaper, p.shape_id)
    p.width_pt
  }
  let plain = sample([], [])
  let narrow = sample([("wdth", 25)], [])
  let wide = sample([("wdth", 151), ("GRAD", 150)], [("liga", 0U)])
  assert_true(narrow < plain && wide > plain)
  assert_eq(narrow, sample([("wdth", -500)], []))
  assert_eq(plain, sample([("FAKE", 42)], []))
  assert_true(plain > sample([], [("pnum", 1U)]))
}

///|
test "CoreText visual lines starting in Latin inherit the base of the Hebrew paragraph" {
  let ctx = @mac.AppContext::new()
  defer ctx.destroy()
  let host : &@engine.TextLayoutPort = @mac.MacosTextShaper::new(ctx)
  let text = "שלום שלום ABC שלום"
  for
    flow in (
      [None, Some(Justify), Some(Balance)] : Array[@engine.ParagraphFlow?]) {
    let s = @engine.Scene::new()
    let root = s.create_box(1UL, @engine.LayoutStyle::default().with_w(Pt(105)))
    s.set_root_node(root) |> ignore
    let format = match flow {
      Some(mode) =>
        @engine.TextFormat::plain().with_flow(mode, () => Some(host))
      None => @engine.TextFormat::plain()
    }
    let n = s.create_text(
      2UL,
      @engine.LayoutStyle::default().with_w(Pt(105)),
      text,
      { ..@engine.TextStyle::default(), wrap: true, font_size_pt: 19, format, },
    )
    s.append_child(root, n) |> ignore
    s.layout(105, 200, host)
    let p = s.shaped_of(n).unwrap()
    defer s.release_all_shapes(host)
    assert_eq(p.lines.length(), 2)
    assert_eq(p.lines[1].utf16_start, 10)
    let x = i => {
      host.line_spans(@engine.SpanQuery::new(p.shape_id, 1, i, i + 1))[0].0
    }
    assert_true(x(10) > x(14), msg="Latin should be right of Hebrew")
  }
}

///|
test "ordered family selects first available name, shares slots and invalidates Ui only on change" {
  let ctx = @mac.AppContext::new()
  defer ctx.destroy()
  let d = font_driver(ctx)
  defer d.set_surface_host(None)
  let shaper = @mac.MacosTextShaper::new(ctx)
  let width = family => {
    @engine.TextLayoutPort::shape_styled(
      shaper,
      @engine.StyledText::new(
        "WWiiiiii",
        @engine.TextStyle::default().with_family(family),
        -1,
      ),
    ).width_pt
  }
  let base = width(Ui)
  let register = names => {
    let mut f = @engine.FontFamily::Ui
    d.register_font([@engine.FontFace::families(names).unwrap()], done=r => {
      f = r.unwrap()
    })
    d.publish_fonts()
    f
  }
  let styled = family => {
    @engine.TextLayoutPort::shape_styled(
      shaper,
      @engine.StyledText::new(
        "WWiiiiii",
        @engine.TextStyle::default().with_format(
          weight=Bold,
          italic=true,
          family~,
        ),
        -1,
      ),
    ).width_pt
  }
  let bold = styled(Ui)
  assert_true(bold != base)
  let missing = register(["NoSuchNativeBitFamily"])
  assert_eq(styled(missing), bold)
  assert_true(d.set_default_font(missing))
  assert_eq(styled(Ui), bold)
  assert_true(d.set_default_font(Ui))
  let mono = register(["NoSuchNativeBitFamily", "Menlo", "Helvetica"])
  let sans = register(["Helvetica", "Menlo"])
  assert_true(width(mono) != width(sans))
  assert_eq(mono, register(["NoSuchNativeBitFamily", "Menlo", "Helvetica"]))
  assert_eq(width(mono), width(Mono))
  let epoch = ctx.font_epoch()
  assert_true(d.set_default_font(mono))
  assert_eq(width(Ui), width(mono))
  assert_true(d.set_default_font(mono))
  assert_eq(ctx.font_epoch(), epoch + 1U)
  assert_true(d.set_default_font(Ui))
  assert_eq(width(Ui), base)
}

///|
extern "C" fn font_wait(us : Int32) -> Int32 = "usleep"

///|
test "family directory returns localized names asynchronously on a manual queue" {
  let bus = @desktop.Desktop::new(f => f())
  let (drain, stop) = bus.attach(0L)
  defer stop()
  let sc = @signal.Scope::root(@signal.Graph::new())
  let mut entries = None
  @desktop_fonts.installed_families(bus, sc, r => entries = Some(r))
  assert_true(entries is None)
  for _ in 0..<5000 {
    drain()
    if entries is Some(_) {
      break
    }
    font_wait(1000) |> ignore
  }
  let names = entries.unwrap().unwrap()
  assert_true(names.any(pair => pair.0 == "Helvetica" && pair.1.length() > 0))
  sc.dispose()
  drain()
}

///|
extern "C" fn missing_font(
  app : Int64,
  window : UInt32,
  shape : UInt32,
) -> Bool = "nb_missing_font"

///|
test "CoreText distinguishes system fallback from a missing character" {
  let app = @mac.AppContext::new()
  defer app.destroy()
  let mut handle = 0L
  app.attach_services(h => {
    handle = h
    (() => (), () => ())
  })
  |> ignore
  let shaper = @mac.MacosTextShaper::new(app)
  let missing = s => {
    let p = @engine.TextLayoutPort::shape_paragraph(shaper, s, 20, -1)
    missing_font(handle, 0U, p.shape_id)
  }
  assert_false(missing("Hello 世界"))
  assert_true(missing("\u0378"))
}
