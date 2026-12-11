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
  let bar1 = wb_native_menu_bar(1UL, true)
  let decoded = @element.decode_menu_snapshot(
    @element.encode_menu_snapshot(bar1),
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
  assert_true(win.set_menu(wb_native_menu_bar(2UL, false)))

  // 2. Context menu hit on workbench_app + outer cancel_pointer_capture clears held press!
  let shaper = @engine.DeterministicMetricsShaper::new()
  let host = @element.NoopHostOutbound::new()
  let clip = @element.MemoryClipboard::new()
  let rt = @element.Runtime::new(
    workbench_app(),
    WorkbenchState::initial(w_px=1080, h_px=700, scale=1.0),
    1080.0,
    700.0,
    1.0,
  )
  let _ = rt.frame_with_host([], 0UL, shaper, host, clip, fn(_) {
    @engine.SubmitResult::Accepted
  })
  // Hold Primary on a button/area, then Secondary Down at (400, 300) -> pending_ctx_menu populated!
  let _ = rt.frame_with_host(
    [
      @engine.HostEvent::Pointer(
        win.window_id(),
        10_000_000UL,
        5U,
        Down,
        Primary,
        0U,
        760.0,
        220.0,
      ),
      @engine.HostEvent::Pointer(
        win.window_id(),
        10_500_000UL,
        6U,
        Down,
        Secondary,
        0U,
        400.0,
        300.0,
      ),
    ],
    10_500_000UL,
    shaper,
    host,
    clip,
    fn(_) { @engine.SubmitResult::Accepted },
  )
  assert_true(rt.scene().captured_pointer().is_present())
  assert_eq(rt.state().pending_ctx_menu, Some((400.0, 300.0, 6U)))

  // Outer safe point cancels pointer capture BEFORE native popup.
  let cancelled_seq = rt.cancel_pointer_capture()
  assert_eq(cancelled_seq, 5U)
  assert_true(!rt.scene().captured_pointer().is_present())
  rt.dispatch_msg(ClearContextMenuRequest)
  assert_eq(rt.state().pending_ctx_menu, None)

  // Context menu snapshot wire round-trip
  let ctx_snap = wb_context_menu_snapshot(1001UL, true)
  assert_eq(
    @element.decode_menu_snapshot(@element.encode_menu_snapshot(ctx_snap)),
    ctx_snap,
  )

  win.destroy()
  app.destroy()
}
