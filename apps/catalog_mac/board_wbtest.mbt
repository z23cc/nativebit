///|
test "the board shows its destination while the source is still held" {
  let ctx = @mac.AppContext::new()
  defer ctx.destroy()
  for (width, dark) in [(960, false), (390, false), (390, true), (960, true)] {
    let target = @mac.OffscreenTarget::new(ctx, width, 720)
    defer target.destroy()
    let app = @catalog.Catalog::load(
      platform="macos",
      width=Float::from_int(width),
      height=720,
      page="data",
      open="board",
      dark~,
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

    let flush = () => {
      host.dispatch_pending() |> ignore
      host.flush_ext(
        shaper,
        submit=b => {
          match driver.staged_ext_packet() {
            Some({ sidecar: Some(side), .. }) =>
              target.submit_packet_ext(b, side)
            _ => target.submit_packet(b)
          }
        },
        viewport_w=Float::from_int(width),
        viewport_h=720,
      )
      |> ignore
      // The four windows share one GPU queue; a full one refuses the next frame, and a press only
      // reaches what a window has shown.
      target.wait_timing() |> ignore
    }
    flush()
    flush()
    let scene = driver.scene()
    let board = scene.find_unique_by_key(92001UL)
    let r = scene.abs_rect(board).unwrap()
    let held = width == 960 && dark
    if held {
      let x = r.x.to_int() + 170
      let y = r.y.to_int() + 95
      let before = target.read_pixel(x, y)
      driver.push_pointer(r.x + 60, r.y + 60, Down)
      driver.push_pointer(r.x + 208, r.y + 120, Move)
      flush()
      flush()
      assert_true(driver.dragging())
      assert_true(before != target.read_pixel(x, y))
    }
    if @env.get_env_var("NATIVEBIT_BOARD_PNG") is Some(path) {
      let theme = if dark { "dark" } else { "light" }
      target.save_png(@utf8.encode("\{path}/board-\{theme}-\{width}.png"))
    }
    if held {
      driver.push_pointer(r.x + 208, r.y + 120, Cancel)
    }
  }
}
