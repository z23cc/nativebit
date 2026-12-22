///|
fn ext_fixture() -> (
  @signal.SceneDriver,
  @signal.NodeHandle,
  @signal.NodeHandle,
) {
  let driver = @signal.SceneDriver::new(
    @signal.Graph::new(),
    viewport_w=300.0,
    viewport_h=200.0,
  )
  let root = driver.mount_root(1UL).unwrap()
  let card = @signal.NodeHandle::box(
    root.scope(),
    driver.scene(),
    2UL,
    layout=@engine.LayoutStyle::default().with_w(Pt(80.0)).with_h(Pt(40.0)),
  )
  ignore(root.append(card))
  (driver, root, card)
}

///|
fn ext_frame(
  driver : @signal.SceneDriver,
  t : UInt64,
  res : @engine.SubmitResult,
) -> @signal.FrameOutcome {
  driver.set_frame_time_ns(t)
  let out = driver.begin_frame_ext(
    300.0,
    200.0,
    1.0,
    @nb.Color::rgb(0, 0, 0),
    @engine.DeterministicMetricsShaper::new(),
  )
  if out is Staged(_) {
    driver.on_submit_result_ext(res)
  }
  out
}

///|
test "WorkbenchExt springs a transform toward its target and settles" {
  let (driver, root, card) = ext_fixture()
  let ext = @signal.WorkbenchExt::new(driver)
  let tx = root.scope().signal((0.0 : Float))
  ext.bind_transform(card, () => {
    ..@engine.TransformStyle::default(),
    translate_x_pt: tx.get(),
  })
  ignore(
    ext.set_springs(card, [
      @engine.SpringSpec::new(TranslateX, @engine.SpringConfig::snappy()),
    ]),
  )
  assert_true(ext.install())
  let mut t = 1_000_000_000UL
  assert_true(ext_frame(driver, t, Accepted) is Staged(_))
  assert_false(driver.scene().has_active_springs())
  tx.set(100.0)
  t = t + 8_000_000UL
  assert_true(ext_frame(driver, t, Accepted) is Staged(_))
  assert_true(driver.scene().has_active_springs())
  assert_true(driver.ext_needs_frame())
  t = t + 8_000_000UL
  assert_true(ext_frame(driver, t, Accepted) is Staged(_))
  let mid = ext.presented_rect(card).unwrap()
  assert_true(mid.x > 0.5 && mid.x < 99.0)
  let mut n = 0
  while driver.ext_needs_frame() && n < 400 {
    t = t + 8_000_000UL
    ignore(ext_frame(driver, t, Accepted))
    n = n + 1
  }
  assert_true(n > 3 && n < 400)
  assert_false(driver.scene().has_active_springs())
  assert_true((ext.presented_rect(card).unwrap().x - 100.0).abs() < 0.01)
  assert_true(ext.accepted_frames() > 3)
}

///|
test "WorkbenchExt UnsupportedFeature narrows caps and resends without input, then halts" {
  let (driver, _root, card) = ext_fixture()
  let port = @engine.DeterministicIconPort::new()
  port.register_raw_r8(7UL, 4, 4, Bytes::make(16, b'\xff')) |> ignore
  let ext = @signal.WorkbenchExt::new(
    driver,
    host_caps=@engine.host_cap_all,
    icon_port=port,
  )
  ext.bind_icon(card, () => Some((RawR8(7UL), @nb.Color::rgb(255, 0, 0))))
  assert_true(ext.install())
  let t = 1_000_000_000UL
  assert_true(ext_frame(driver, t, UnsupportedFeature) is Staged(_))
  assert_eq(ext.effective_caps() & @engine.host_cap_r8_icon_atlas, 0U)
  // Not halted: the narrower packet is owed at once.
  assert_true(driver.needs_frame())
  assert_true(ext_frame(driver, t, Accepted) is Staged(_))
  assert_true(ext.last_accepted() is Some((_, None, 0U)))
  // A base packet refused with nothing left to drop halts the window.
  ext.set_host_caps(0U)
  assert_true(ext_frame(driver, t, UnsupportedFeature) is Staged(_))
  assert_false(driver.needs_frame())
  assert_false(driver.ext_needs_frame())
}
