///|
#cfg(platform="windows")
test "the real window stages a Win32 field and its covering frame through Signal" {
  let ctx = AppContext::new_warp()
  defer ctx.destroy()
  let win = NativeWindow::new(ctx, b"Views", 360, 120)
  defer win.destroy()
  let driver = @signal.SceneDriver::new(@signal.Graph::new())
  assert_true(
    win.install_host_views(ctx, driver, session=87UL, commands=["unknown"])
    is None,
  )
  let views = win
    .install_host_views(ctx, driver, session=87UL, commands=["p"])
    .unwrap()
  let root = driver.mount_root(1UL).unwrap()
  defer root.scope().dispose()
  let sc = root.scope().child()
  let (node, id) = views.host_view(
    sc,
    root,
    2UL,
    win.view_factory(sc, "EDIT"),
    label="城市",
    layout=@engine.LayoutStyle::default().with_w(Pt(220)).with_h(Pt(32)),
    radius=8,
  )
  let (w, h, s) = win.metrics()
  let shaper = WinTextShaper::for_window(ctx, win)
  let submit = fn() raise {
    assert_true(
      driver.begin_frame_ext(
        Float::from_int(w) / s,
        Float::from_int(h) / s,
        s,
        @nb.Color::rgb(1, 2, 3),
        shaper,
      )
      is Staged(_),
    )
    let p = driver.staged_ext_packet().unwrap()
    let result = match p.sidecar {
      Some(extra) => win.submit_packet_ext(p.base, extra)
      None => win.submit_packet(p.base)
    }
    driver.on_submit_result_ext(result)
    assert_true(result is Accepted)
  }
  submit()
  assert_eq(views.state(id.unwrap()), Some(Ready))
  assert_eq(views.accepted().unwrap().placements.length(), 1)
  assert_true(driver.focus_id(node.id()))
  assert_true(nb_views_test_close(win.handle, id.unwrap().instance) != 0)
  ctx.ack_barrier(0UL)
  submit()
  assert_true(views.state(id.unwrap()) is Some(Failed(Unavailable(_))))
  assert_true(views.accepted().unwrap().placements.is_empty())
  sc.dispose()
  submit()
  assert_true(views.accepted().unwrap().placements.is_empty())
  driver.set_frame_ext(None) |> ignore
}

///|
#cfg(platform="windows")
extern "C" fn nb_views_test_close(window : Int64, instance : UInt64) -> Int32 = "nb_views_test_close"
