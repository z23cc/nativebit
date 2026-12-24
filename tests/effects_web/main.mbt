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
let wide : @signal.Signal[Float] = root.scope().signal(70.0)

///|
let box : Ref[@signal.NodeHandle?] = Ref(None)

///|
/// A box at (12, 12), 50 high, with a red border, a shadow and a magenta fill on blue, in place of
/// the one there was. `blue` is part of its effect.
#export_name("mount")
pub fn mount(blue : Double) -> Unit {
  if box.val is Some(old) {
    old.scope().dispose()
  } else {
    driver.set_surface_host(
      Some(
        @signal.SurfaceHost::new(@web_core.WebPixelPort::new(), effects=port),
      ),
    )
  }
  let magenta = @nb.Color::rgb(255, 0, 255)
  let node = @signal.NodeHandle::box(
    root.scope().child(),
    driver.scene(),
    2UL,
    paint={
      ..@engine.PaintStyle::default(),
      bg: @nb.Color::rgb(0, 0, 255),
      fill: @engine.BoxFill::gradient(
        Linear(90.0, [
          { offset: 0.0, color: magenta, },
          { offset: 1.0, color: magenta, },
        ]),
      ),
      border_color: @nb.Color::rgb(255, 0, 0),
      shadows: [@engine.Shadow::new(@nb.Color::rgb(0, 0, 0), blur_pt=4.0)],
    },
  )
  node.bind_layout(() => {
    ..@engine.LayoutStyle::default().with_w(Pt(wide.get())).with_h(Pt(50.0)),
    border_width: 6.0,
    margin_t: 12.0,
    margin_l: 12.0,
  })
  root.append(node) |> ignore
  box.val = Some(node)
  driver.bind_effect(
    node,
    @effect.Effect::new(p => @effect.V4::rgb(p.number(), p.uv().x, blue)),
    inputs=() => [Number(level.get())],
  )
}

///|
#export_name("set_wide")
pub fn set_wide(value : Float) -> Unit {
  wide.set(value)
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
/// Draws a frame on the page and answers what the audit has against it.
#export_name("step")
pub fn step(ms : Int32) -> String {
  driver.set_frame_time(ms.to_uint64())
  driver.scene().mark_dirty(@engine.dirty_paint)
  if driver.begin_frame_ext(
      100.0,
      80.0,
      1.0,
      @nb.Color::rgb(255, 255, 255),
      @engine.DeterministicMetricsShaper::new(),
    )
    is Staged(_) {
    let result = match driver.staged_ext_packet() {
      Some({ base, sidecar, .. }) =>
        @web_core.submit_frame(base, sidecar.unwrap_or([]))
      None => @web_core.submit_frame(driver.staged_packet().unwrap(), [])
    }
    driver.on_submit_result_ext(result)
    guard result is Accepted else { return "not accepted" }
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
