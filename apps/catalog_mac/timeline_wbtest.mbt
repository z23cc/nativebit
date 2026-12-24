///|
test "timeline drag changes the accepted catalog frame" {
  let ctx = @mac.AppContext::new()
  defer ctx.destroy()
  let target = @mac.OffscreenTarget::new(ctx, 1100, 760)
  defer target.destroy()
  let app = @catalog.Catalog::load(
    platform="macos",
    width=1100,
    height=760,
    page="timeline",
  )
  let host = app.host()
  host
  .driver()
  .set_surface_host(
    Some(
      @signal.SurfaceHost::new(
        @mac.MacosSurfacePort::new(ctx),
        caps=ctx.caps(),
        icons=@mac.MacosIconPort::new(ctx),
        images=@mac.MacosImagePort::new(ctx),
      ),
    ),
  )
  assert_eq(host.mount(), 0)
  defer host.close() |> ignore
  let driver = host.driver()
  let shaper = @mac.MacosTextShaper::new(ctx)
  let mut vectors = false
  let flush = () => {
    host.dispatch_pending() |> ignore
    host.flush_ext(
      shaper,
      submit=b => {
        match driver.staged_ext_packet() {
          Some({ sidecar: Some(side), .. }) => {
            vectors = true
            target.submit_packet_ext(b, side)
          }
          _ => target.submit_packet(b)
        }
      },
      viewport_w=1100,
      viewport_h=760,
    )
    |> ignore
  }
  flush()
  flush()
  let scene = driver.scene()
  let r = scene.abs_rect(scene.find_unique_by_key(305001UL)).unwrap()
  let before = target.read_pixel(r.x.to_int() + 280, r.y.to_int() + 66)
  vectors = false
  driver.push_pointer(r.x + 320, r.y + 82, Down)
  driver.push_pointer(r.x + 368, r.y + 82, Move)
  flush()
  flush()
  assert_true(driver.dragging())
  assert_true(vectors)
  assert_true(
    before != target.read_pixel(r.x.to_int() + 280, r.y.to_int() + 66),
  )
  if @env.get_env_var("NATIVEBIT_TIMELINE_DRAG_PNG") is Some(path) {
    target.save_png(@utf8.encode(path))
  }
  driver.push_pointer(r.x + 368, r.y + 82, Cancel)
}
