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
