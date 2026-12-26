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
  assert_true(driver.frame(shaper) is Staged(Accepted))
  assert_eq(list.window(), (0, 32))
  assert_virtual_list_window(scene, list, 100000)

  // Shrink far, but not far enough to move a window that starts at row 0.
  total.set(50000)
  assert_true(driver.frame(shaper) is Staged(Accepted))
  assert_eq(list.window(), (0, 32))
  assert_virtual_list_window(scene, list, 50000)
  // `max_scroll` comes from `vl_total_h`, so a stale total shows up as a scroll
  // position the data can no longer justify.
  assert_true(scene.apply_scroll_request(list.id(), 0.0, 999_999_999.0))
  let (_, max_scroll) = scene.scroll_offset_d(list.id()).unwrap()
  assert_eq(max_scroll, 50000.0 * 20.0 - 400.0)

  // Append one row, as a log view does, from the top again.
  scene.apply_scroll_request(list.id(), 0.0, 0.0) |> ignore
  assert_true(driver.frame(shaper) is Staged(Accepted))
  assert_eq(list.window(), (0, 32))
  total.set(50001)
  assert_true(driver.frame(shaper) is Staged(Accepted))
  assert_eq(list.window(), (0, 32))
  assert_virtual_list_window(scene, list, 50001)
}

///|
test "every refusal lets the next frame draw new writes" {
  let rejections : Array[@engine.SubmitResult] = [
    Retry,
    NeedFull,
    NeedReshape,
    NeedIconRefresh,
    UnsupportedFeature,
  ]
  for res in rejections {
    let (_, driver) = sig_driver()
    let shaper = @engine.DeterministicMetricsShaper::new()
    let root = driver.mount_root(1UL, layout=sig_root_layout()).unwrap()
    let owner = driver.root_scope()
    let label = owner.signal("before")
    let leaf = @signal.NodeHandle::text(owner, root.scene(), 7UL, "before")
    leaf.bind_text(() => label.get())
    root.append(leaf) |> ignore
    assert_eq(
      driver.frame(shaper, viewport_w=300, viewport_h=400, submit=_ => res),
      Staged(res),
    )
    assert_eq(driver.staged_frames(), 1)
    assert_false(driver.is_in_frame())
    let dropped = driver.staged_packet() is None
    // Nothing was accepted, so the accepted-frame counter must not move.
    assert_eq(driver.accepted_frames(), 0)
    label.set("after")
    assert_true(driver.frame(shaper) is Staged(Accepted))
    assert_eq(driver.staged_frames(), 2)
    assert_eq(root.scene().text_of(leaf.id()).unwrap().0, "after")
    assert_true(dropped)
  }
}
