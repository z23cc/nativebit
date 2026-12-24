///|
test "paint the labels and private fonts catalogs on WARP" {
  for (page, output) in [("labels", "NB_LABELS_PNG"), ("fonts", "NB_FONTS_PNG")] {
    let ctx = @win.AppContext::new_warp()
    defer ctx.destroy()
    let shaper = @win.WinTextShaper::new(ctx)
    let target = @win.OffscreenTarget::new(ctx, 390, 1100)
    defer target.destroy()
    let host = @catalog.Catalog::load(
      platform="windows",
      page~,
      width=390,
      height=1100,
    ).host()
    let driver = host.driver()
    driver.set_surface_host(
      Some(
        @signal.SurfaceHost::new(
          @win.WinSurfacePort::new(ctx),
          caps=ctx.caps(),
          fonts=ctx.fonts(),
        ),
      ),
    )
    defer driver.set_surface_host(None)
    assert_eq(host.mount(), 0)
    defer host.close() |> ignore
    host.dispatch_pending() |> ignore
    defer host.driver().scene().release_all_shapes(shaper)
    // A page may turn or animate a control, which only the extended entry draws.
    let flush = () => {
      host.flush_ext(shaper, viewport_w=390, viewport_h=1100, submit=packet => {
        match driver.staged_ext_packet() {
          Some({ sidecar: Some(sidecar), base, .. }) =>
            target.submit_packet_ext(base, sidecar)
          _ => target.submit_packet(packet)
        }
      })
    }
    assert_true(flush() is Frame(Staged(_), Some(Accepted)))
    if page == "fonts" {
      let mut loaded = 0
      let done = (r : @engine.FontResult) => if r is Ok(_) { loaded += 1 }
      let face = @fonts.roboto_flex()
      for
        variant in [
          face,
          face.with_settings(axes=[("wdth", 25)]).unwrap(),
          face
          .with_settings(axes=[("wdth", 151), ("GRAD", 150)], features=[
            ("liga", 0U),
          ])
          .unwrap(),
          @fonts.lilex()[0],
        ] {
        driver.register_font([variant], done~)
      }
      driver.register_font(@fonts.lilex(), done~)
      for _ in 0..<100 {
        if loaded == 5 {
          break
        }
        ctx.poll_dispatch(wait_ms=100) |> ignore
        driver.publish_fonts()
      }
      assert_eq(loaded, 5)
      flush() |> ignore
    }
    if @env.get_env_var(output) is Some(path) {
      target.save_png(utf8_bytes(path))
    }
  }
}
