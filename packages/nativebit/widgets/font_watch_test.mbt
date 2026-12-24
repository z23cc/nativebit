///|
test "missing text waits for acceptance, stays quiet during failed coverage and resets after recovery" {
  let m = motion_fixture()
  let d = m.f.driver
  let missing = Ref(true)
  let shaper = @engine.DeterministicMetricsShaper::new()
  let host = @signal.FontHost::new(@engine.FontBook::deterministic(shaper), missing=(
    _,
    _,
  ) => missing.val)
  d.set_surface_host(
    Some(@signal.SurfaceHost::new(@engine.MockPixelPort::new(), fonts=host)),
  )
  defer d.set_surface_host(None)
  let n = @signal.NodeHandle::text(
    m.node.scope(),
    m.f.scene(),
    200UL,
    "missing",
  )
  assert_true(m.node.append(n))
  let log = []
  m.ext.on_missing_glyphs(n, s => log.push(s)).unwrap()
  let pass = res => {
    match d.begin_frame_ext(480, 640, 1, @nb.Color::rgb(0, 0, 0), shaper) {
      Staged(_) | HeldForRetry => d.on_submit_result_ext(res)
      _ => ()
    }
  }
  pass(Retry)
  assert_true(log.is_empty())
  pass(Accepted)
  assert_true(log.is_empty())
  pass(Accepted)
  assert_eq(log.length(), 1)
  let publish = name => {
    d.register_font([@engine.FontFace::installed(name)], done=_ => ())
    d.publish_fonts()
    pass(Accepted)
    pass(Accepted)
  }
  publish("same gap")
  assert_eq(log.length(), 1)
  missing.val = false
  publish("covers")
  missing.val = true
  publish("lost")
  assert_eq(log.length(), 2)
  assert_eq(log[1], "missing")
}

///|
test "ordered family channel rejects ambiguous and overlong names" {
  for
    names in [
      [],
      [""],
      ["A\u001fB"],
      ["A,B"],
      ["nb-app-1"],
      ["A\nB"],
      [String::make(255, 'x')],
    ] {
    assert_true(@engine.FontFace::families(names) is None)
  }
  assert_true(@signal.decode_font_names("!") is Err(Denied))
  assert_true(@signal.decode_font_names("-") is Err(Unsupported))
}
