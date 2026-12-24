///|
test "offscreen Signal web page drains WebKit and drops the adapter on window close" {
  let ctx = @macos_host.AppContext::new()
  defer ctx.destroy()
  if !ctx.metal_available() {
    println("Skipped native page test: no Metal device")
    return
  }
  let win = @macos_host.NativeWindow::new(ctx, b"Page", 220, 165)
  defer win.destroy()
  let driver = @signal.SceneDriver::new(@signal.Graph::new())
  let views = win.install_host_views(ctx, driver, session=231UL).unwrap()
  let root = driver.mount_root(1UL).unwrap()
  defer root.scope().dispose()
  let sc = root.scope().child()
  let page = @signal.WebPage::new(
    sc,
    win.web_port(sc),
    private_mode=true,
    messages=true,
  ).unwrap()
  let (_, id) = views.host_view(
    sc,
    root,
    2UL,
    page.factory(),
    label="报告",
    layout=@engine.LayoutStyle::default().with_w(Pt(200)).with_h(Pt(140)),
  )
  assert_true(id is Some(_))
  assert_false(page.load("https://127.0.0.1/"))
  assert_true(page.inline_html("<p>你好 🌍</p>"))
  let deadline = @macos_host.host_now_ns() + 30000000000UL
  while page.state().loading && @macos_host.host_now_ns() < deadline {
    let batch = ctx.poll_dispatch(wait_ms=10)
    ctx.ack_barrier(batch.max_barrier_serial)
  }
  assert_false(page.state().loading)
  assert_true(page.state().error is None)
  assert_false(page.send("inline"))
  win.destroy()
  assert_false(page.inline_html("<p>closed</p>"))
  driver.set_frame_ext(None) |> ignore
}
