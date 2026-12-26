///|
test "the real window stages an AppKit field and its covering frame through Signal" {
  let ctx = @macos_host.AppContext::new()
  defer ctx.destroy()
  if !ctx.metal_available() {
    println("Skipped native view test: no Metal device")
    return
  }
  let win = @macos_host.NativeWindow::new(ctx, b"Views", 180, 120)
  defer win.destroy()
  let driver = @signal.SceneDriver::new(@signal.Graph::new())
  let views = win.install_host_views(ctx, driver, session=87UL).unwrap()
  let root = driver.mount_root(1UL).unwrap()
  defer root.scope().dispose()
  let sc = root.scope().child()
  let (node, id) = views.host_view(
    sc,
    root,
    2UL,
    win.view_factory(sc, "NbTestEditor"),
    label="Search",
    layout=@engine.LayoutStyle::default().with_w(Pt(80)).with_h(Pt(30)),
    radius=8,
  )
  let (w, h, s) = win.metrics()
  let shaper = @macos_host.MacosTextShaper::for_window(ctx, win)
  let submit = fn() raise {
    assert_true(
      driver.frame_ext(
        shaper,
        viewport_w=Float::from_int(w) / s,
        viewport_h=Float::from_int(h) / s,
        scale=s,
        clear_color=@nb.Color::rgb(1, 2, 3),
        submit=_ => {
          let packet = driver.staged_ext_packet().unwrap()
          match packet.sidecar {
            Some(extra) => win.submit_packet_ext(packet.base, extra)
            None => win.submit_packet(packet.base)
          }
        },
      )
      is Staged(Accepted),
    )
  }
  submit()
  assert_eq(views.state(id.unwrap()), Some(Ready))
  assert_eq(views.accepted().unwrap().placements.length(), 1)
  assert_true(driver.focus_id(node.id()))
  sc.dispose()
  submit()
  assert_true(views.accepted().unwrap().placements.is_empty())
  driver.set_frame_ext(None) |> ignore
}
