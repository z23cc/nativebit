///|
test "p32_workbench_native_menu_bar_h2_and_context_menu_capture_safety" {
  let app = @macos_host.AppContext::new()
  let win = @macos_host.NativeWindow::open(app, {
    title_utf8: b"P3.2 Menu Test",
    width_pt: 800,
    height_pt: 520,
    role: Peer,
    domain_policy: MainShared,
    owner_window_id: 0U,
  })

  // 1. Install workbench native NSMenu bar: valid NBMN v1, Cmd+M NOT owned by OS, rev dedup works.
  let bar1 = @wb_app.wb_native_menu_bar(1UL, true)
  let decoded = @menu_codec.decode_menu_snapshot(
    @menu_codec.encode_menu_snapshot(bar1),
  )
  assert_eq(decoded, bar1)
  // Verify NO System shortcut binds "m" (Cmd+M remains strictly Runtime-owned!).
  for row in bar1.items {
    match row.shortcut {
      Some(sc) =>
        if sc.owner is System {
          assert_true(sc.key != "m" && sc.key != "M")
        }
      None => ()
    }
  }
  assert_true(win.set_menu(bar1))
  assert_true(win.set_menu(bar1)) // revision dedup O(1) hit
  // Corrupt raw bytes MUST fail without breaking previous valid menu.
  assert_true(!win.set_menu_raw(FixedArray::make(8, b'\x00')))
  assert_true(win.set_menu(@wb_app.wb_native_menu_bar(2UL, false)))

  // 2. Context menu hit on the workbench + outer cancel_pointer_capture clears held press!
  let shaper = @engine.DeterministicMetricsShaper::new()
  let wb = wbt_load()
  let d = wb.driver()
  assert_eq(wbt_frame(wb, shaper, 0UL), Some(Accepted))
  // Hold Primary on the theme button, then Secondary Down at (400, 300) -> a context menu request.
  let scene = d.scene()
  let theme = scene
    .abs_rect(scene.find_unique_by_key(@wb_app.wb_key("wb-btn-theme")))
    .unwrap()
  let (tx, ty) = (theme.x + theme.w / 2.0, theme.y + theme.h / 2.0)
  let dark0 = wb.dark()
  d.push_pointer(tx, ty, Down, button=Primary, now_ns=10_000_000UL, seq_id=5U)
  let _ = wbt_frame(wb, shaper, 10_000_000UL)
  d.push_pointer(
    400.0,
    300.0,
    Down,
    button=Secondary,
    now_ns=10_500_000UL,
    seq_id=6U,
  )
  let _ = wbt_frame(wb, shaper, 10_500_000UL)
  assert_eq(d.last_context_menu_seq(), 6U)

  // The menu ended the held press with Cancel before its handler ran: the host's safe point
  // finds no capture left, and releasing the press on the button clicks nothing.
  assert_false(d.cancel_pointer_capture())
  assert_true(!scene.captured_pointer().is_present())
  let req = d.take_context_menu_request().unwrap()
  assert_eq((req.x_pt, req.y_pt, req.trigger_seq_id), (400.0, 300.0, 6U))
  assert_true(@menu_codec.decode_menu_snapshot(req.bytes).items.length() > 0)
  assert_true(d.take_context_menu_request() is None)
  d.push_pointer(tx, ty, Up, button=Primary, now_ns=11_000_000UL, seq_id=5U)
  let _ = wbt_frame(wb, shaper, 11_000_000UL)
  assert_eq(wb.dark(), dark0)
  // The same press without a right click toggles the theme, so the release above did reach it.
  wbt_click(wb, tx, ty, 12_000_000UL, 7U)
  let _ = wbt_frame(wb, shaper, 12_100_000UL)
  assert_eq(wb.dark(), !dark0)

  // Context menu snapshot wire round-trip
  let ctx_snap = @wb_app.wb_context_menu_snapshot(1001UL, true)
  assert_eq(
    @menu_codec.decode_menu_snapshot(@menu_codec.encode_menu_snapshot(ctx_snap)),
    ctx_snap,
  )

  win.destroy()
  app.destroy()
}
