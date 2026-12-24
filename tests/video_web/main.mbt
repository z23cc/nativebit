///|
/// The browser drives the real video wish and reads the published report.
/// The test takes pixels directly from the canvas backing each surface.
let driver : @signal.SceneDriver = @signal.SceneDriver::new(
  @signal.Graph::new(),
  viewport_w=320.0,
  viewport_h=180.0,
)

///|
let root : @signal.NodeHandle = driver.mount_root(1UL).unwrap()

///|
let wish : @signal.Signal[@signal.MediaWish] = root
  .scope()
  .signal(@signal.MediaWish::new(""))

///|
let player : @signal.Media = {
  driver.set_surface_host(
    Some(@signal.SurfaceHost::new(@web_core.WebPixelPort::new())),
  )
  let node = @signal.NodeHandle::box(
    root.scope(),
    driver.scene(),
    2UL,
    layout=@engine.LayoutStyle::default().with_w(Pt(320.0)).with_h(Pt(180.0)),
  )
  root.append(node) |> ignore
  driver.bind_video(node, node, @web_signal.web_video(), () => wish.get())
}

///|
#export_name("load")
pub fn load(src : String) -> Unit {
  wish.set(@signal.MediaWish::new(src, muted=true, repeat=true))
}

///|
#export_name("pause")
pub fn pause(value : Int32) -> Unit {
  wish.set({ ..wish.peek(), paused: value != 0, })
}

///|
#export_name("seek")
pub fn seek(t : Double) -> Int32 {
  player.seek(t)
}

///|
#export_name("step")
pub fn step(ms : Int32) -> Double {
  driver.set_frame_time(ms.to_uint64())
  if driver.begin_frame_ext(
      320.0,
      180.0,
      1.0,
      @nb.Color::rgb(0, 0, 0),
      @engine.DeterministicMetricsShaper::new(),
    )
    is Staged(_) {
    driver.on_submit_result_ext(Accepted)
  }
  player.state().time
}

///|
#export_name("report")
pub fn report(i : Int32) -> Int32 {
  let s = player.state()
  match i {
    0 => s.completed
    1 => s.ends
    2 => if s.error is Some(_) { 1 } else { 0 }
    _ => if driver.ext_needs_frame() || driver.needs_frame() { 1 } else { 0 }
  }
}

///|
#export_name("dispose")
pub fn dispose() -> Unit {
  driver.set_surface_host(None)
  root.scope().dispose()
}
