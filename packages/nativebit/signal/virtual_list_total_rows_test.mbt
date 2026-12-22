///|
/// A `total_rows` change has to reach the engine even when the mounted window
/// is a subrange of both the old and the new row count.
///
/// Sitting at the top of a 100,000-row list, the window is `[0, 32)`. Shrinking
/// to 50,000 or appending one row leaves that window identical, so a commit
/// gated on the window alone skips the write and the engine keeps the stale
/// `vl_total_rows` — which is what `max_scroll` is derived from, so the list
/// would scroll into rows that are not there any more.

///|
test "a total_rows change commits even when the window does not move" {
  let (driver, list, total) = virtual_list_fixture()
  let scene = driver.scene()
  let shaper = @engine.DeterministicMetricsShaper::new()
  assert_true(driver.frame(shaper) is Staged(1))
  assert_eq(list.window(), (0, 32))
  assert_virtual_list_window(scene, list, 100000)

  // Shrink far, but not far enough to move a window that starts at row 0.
  total.set(50000)
  assert_true(driver.frame(shaper) is Staged(2))
  assert_eq(list.window(), (0, 32))
  assert_virtual_list_window(scene, list, 50000)
  // `max_scroll` comes from `vl_total_h`, so a stale total shows up as a scroll
  // position the data can no longer justify.
  assert_true(scene.apply_scroll_request(list.id(), 0.0, 999_999_999.0))
  let (_, max_scroll) = scene.scroll_offset_d(list.id()).unwrap()
  assert_eq(max_scroll, 50000.0 * 20.0 - 400.0)

  // Append one row, as a log view does, from the top again.
  scene.apply_scroll_request(list.id(), 0.0, 0.0) |> ignore
  assert_true(driver.frame(shaper) is Staged(3))
  assert_eq(list.window(), (0, 32))
  total.set(50001)
  assert_true(driver.frame(shaper) is Staged(4))
  assert_eq(list.window(), (0, 32))
  assert_virtual_list_window(scene, list, 50001)
}

///|
/// Only `Retry` keeps the frame in flight. Every other rejection asks the host
/// for a different packet, so the driver has to reopen the write gate or the
/// next `begin_frame` answers `HeldForRetry` forever.
test "a rejection that is not a Retry reopens the frame instead of hanging" {
  let rejections : Array[@engine.SubmitResult] = [
    NeedFull,
    NeedReshape,
    NeedIconRefresh,
    UnsupportedFeature,
  ]
  for res in rejections {
    let (graph, driver) = sig_driver()
    let shaper = @engine.DeterministicMetricsShaper::new()
    let root = driver.mount_root(1UL, layout=sig_root_layout()).unwrap()
    let owner = driver.root_scope()
    let label = owner.signal("before")
    let leaf = @signal.NodeHandle::text(owner, root.scene(), 7UL, "before")
    leaf.bind_text(() => label.get())
    root.append(leaf) |> ignore
    assert_true(
      driver.begin_frame(300.0, 400.0, 1.0, @nb.Color::rgb(0, 0, 0), shaper)
      is Staged(1),
    )
    driver.on_submit_result(res)
    assert_true(driver.phase() is Idle)
    assert_false(graph.is_write_gate_closed())
    // Nothing was accepted, so the accepted-frame counter must not move.
    assert_eq(driver.accepted_frames(), 0)
    label.set("after")
    assert_true(
      driver.begin_frame(300.0, 400.0, 1.0, @nb.Color::rgb(0, 0, 0), shaper)
      is Staged(2),
    )
    assert_eq(root.scene().text_of(leaf.id()).unwrap().0, "after")
  }
}
