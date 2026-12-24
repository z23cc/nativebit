///|
test "leaving a link or disposing it under the pointer restores the app cursor" {
  let driver = @signal.SceneDriver::new(@signal.Graph::new())
  let host = @runtime_abi.RuntimeHost::new(
    driver,
    @runtime_abi.HostConfig::new(contract_version="c@1", platform="macos", mount_root=(
      d,
      sc,
      key,
      layout,
    ) => d.mount_layered_root_in(sc, key, layout~)),
  )
  let bundle : ListBundle = { host: Some(host), calls: 0, dispatched: [], }
  let templates =
    #|{"version":1,"contract_version":"c@1","templates":[{"id":"row","row_height_pt":20,"slots":[]}]}
  assert_eq(host.load(bundle, templates), 0)
  assert_eq(host.mount(), 0)
  let root = driver.root().unwrap()
  let scope = root.scope().child()
  let link = @signal.NodeHandle::box(
    scope,
    driver.scene(),
    901UL,
    layout=@engine.LayoutStyle::default().with_w(Pt(40.0)).with_h(Pt(20.0)),
  )
  assert_true(root.append(link))
  assert_true(driver.mark_link(link))
  assert_true(driver.on_action(link, () => ()))
  let win = CapsWindow::new()
  let loop_host = SignalHost::new(host, win, width_pt=300.0, height_pt=500.0)
  let shaper = @engine.DeterministicMetricsShaper::new()
  loop_host.set_cursor(IBeam)
  assert_eq(loop_host.step(shaper), 0)
  let r = driver.scene().abs_rect(link.id()).unwrap()
  let move_pointer = fn(x : Float) -> Unit raise {
    loop_host.handle_events([
      Pointer(win.id, 0UL, 1U, Move, Primary, 0U, x, r.y + 2.0),
    ])
    assert_eq(loop_host.step(shaper), 0)
  }
  move_pointer(r.x + 2.0)
  assert_true(driver.cursor() is Some(PointingHand))
  assert_eq(win.cursors, [IBeam, PointingHand])
  move_pointer(r.x + r.w + 2.0)
  assert_false(driver.cursor() is Some(PointingHand))
  assert_eq(win.cursors, [IBeam, PointingHand, IBeam])
  move_pointer(r.x + 2.0)
  assert_true(driver.cursor() is Some(PointingHand))
  scope.dispose()
  assert_eq(loop_host.step(shaper), 0)
  assert_false(driver.cursor() is Some(PointingHand))
  assert_eq(win.cursors, [IBeam, PointingHand, IBeam, PointingHand, IBeam])
  assert_eq(loop_host.shutdown(), 0)
}
