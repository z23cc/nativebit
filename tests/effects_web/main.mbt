///|
/// `bench/web/verify_effects.mjs` draws the samples with the real `effects.mjs` and hands their
/// pixels back, then runs one box of a window through what a browser does to WebGL.
let port : &@engine.EffectPort = @web_core.WebEffectPort::new()

///|
let samples : Array[@samples.Sample] = @samples.samples()

///|
#export_name("sample_count")
pub fn sample_count() -> Int32 {
  samples.length()
}

///|
#export_name("sample_open")
pub fn sample_open(i : Int32) -> UInt32 {
  port.open(samples[i].effect.source())
}

///|
#export_name("sample_draw")
pub fn sample_draw(i : Int32, id : UInt32) -> Bool {
  port.surface(@samples.side, @samples.side) is Some(surface) &&
  port.draw(id, surface, samples[i].block)
}

///|
/// What is wrong with the RGBA bytes of a sample, one code unit each.
#export_name("sample_fault")
pub fn sample_fault(i : Int32, rgba : String) -> String {
  samples[i]
  .fault(FixedArray::makei(rgba.length(), j => rgba[j].to_byte()))
  .unwrap_or("")
}

///|
#export_name("open")
pub fn open(source : String) -> UInt32 {
  port.open(source)
}

///|
/// "ready", "" while it compiles, or why it was refused.
#export_name("state")
pub fn state(id : UInt32) -> String {
  match port.state(id) {
    Compiling => ""
    Ready => "ready"
    Refused(why) => "refused: \{why}"
  }
}

///|
#export_name("close")
pub fn close(id : UInt32) -> Unit {
  port.close(id)
}

///|
let driver : @signal.SceneDriver = @signal.SceneDriver::new(
  @signal.Graph::new(),
  viewport_w=100.0,
  viewport_h=80.0,
)

///|
let root : @signal.NodeHandle = driver.mount_root(1UL).unwrap()

///|
let level : @signal.Signal[Double] = root.scope().signal(1.0)

///|
#export_name("mount")
pub fn mount() -> Unit {
  driver.set_surface_host(
    Some(@signal.SurfaceHost::new(@web_core.WebPixelPort::new(), effects=port)),
  )
  let node = @signal.NodeHandle::box(
    root.scope(),
    driver.scene(),
    2UL,
    layout=@engine.LayoutStyle::default().with_w(Pt(100.0)).with_h(Pt(80.0)),
  )
  root.append(node) |> ignore
  driver.bind_effect(
    node,
    @effect.Effect::new(p => @effect.V4::rgb(p.number(), p.uv().x, 0.0)),
    inputs=() => [Number(level.get())],
  )
}

///|
#export_name("set_level")
pub fn set_level(value : Double) -> Unit {
  level.set(value)
}

///|
#export_name("needs_frame")
pub fn needs_frame() -> Bool {
  driver.ext_needs_frame() || driver.needs_frame()
}

///|
/// Draws a frame and answers what the audit has against it.
#export_name("step")
pub fn step(ms : Int32) -> String {
  driver.set_frame_time(ms.to_uint64())
  driver.scene().mark_dirty(@engine.dirty_paint)
  if driver.begin_frame_ext(
      100.0,
      80.0,
      1.0,
      @nb.Color::rgb(0, 0, 0),
      @engine.DeterministicMetricsShaper::new(),
    )
    is Staged(_) {
    driver.on_submit_result_ext(Accepted)
  }
  guard driver.surface_ext().last_accepted() is Some((packet, side, _)) else {
    return "no frame"
  }
  @engine.audit_scene_ext(
    driver.scene(),
    packet,
    side.unwrap_or([]),
    @engine.host_cap_all,
  ).issues
  .map(issue => issue.detail)
  .join("; ")
}

///|
#export_name("dispose")
pub fn dispose() -> Unit {
  driver.set_surface_host(None)
  root.scope().dispose()
}
