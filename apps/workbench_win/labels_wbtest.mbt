///|
test "paint the labels catalog on WARP" {
  let ctx = @win.AppContext::new_warp()
  defer ctx.destroy()
  let shaper = @win.WinTextShaper::new(ctx)
  let target = @win.OffscreenTarget::new(ctx, 390, 1100)
  defer target.destroy()
  let host = @catalog.Catalog::load(
    platform="windows",
    page="labels",
    width=390,
    height=1100,
  ).host()
  assert_eq(host.mount(), 0)
  defer host.close() |> ignore
  host.dispatch_pending() |> ignore
  defer host.driver().scene().release_all_shapes(shaper)
  let frame = host.flush(shaper, viewport_w=390, viewport_h=1100, submit=packet => {
    target.submit_packet(packet)
  })
  assert_true(frame is Frame(Staged(_), Some(Accepted)))
  if @env.get_env_var("NB_LABELS_PNG") is Some(path) {
    target.save_png(utf8_bytes(path))
  }
}
