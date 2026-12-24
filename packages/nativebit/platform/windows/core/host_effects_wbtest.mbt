///|
#cfg(platform="windows")
extern "C" fn nb_host_app_simulate_device_lost(app_handle : Int64) -> Int32 = "nb_host_app_simulate_device_lost"

///|
/// Sleeps until a compiler thread wakes the app.
#cfg(platform="windows")
fn effect_wake(app : AppContext) -> Unit raise {
  let from = host_now_ns()
  app.poll_dispatch(wait_ms=20_000) |> ignore
  assert_true(
    host_now_ns() - from < 19_000_000_000UL,
    msg="nothing woke the app",
  )
}

///|
#cfg(platform="windows")
fn effect_wait(
  app : AppContext,
  port : &@engine.EffectPort,
  id : UInt32,
) -> @engine.EffectState raise {
  for _ in 0..<1000 {
    let state = port.state(id)
    if !(state is Compiling) {
      return state
    }
    effect_wake(app)
  }
  fail("the program is still compiling")
}

///|
/// Draws the surface over the whole target, `w` by `h`, and reads it back.
#cfg(platform="windows")
fn effect_show(
  app : AppContext,
  surface : @engine.SurfaceRef,
  w : Int32,
  h : Int32,
) -> FixedArray[Byte] raise {
  let target = OffscreenTarget::new(app, w, h)
  defer target.destroy()
  let enc = @engine.PacketEncoder::new(
    1U,
    w,
    h,
    1.0,
    @nb.Color::rgb(255, 255, 255),
  )
  let sc = @engine.SidecarEncoder::new(1U, 0U)
  let clear = @nb.Color::transparent()
  let ord = enc.push_surface_quad(
    {
      x: 0.0,
      y: 0.0,
      w: Float::from_int(w),
      h: Float::from_int(h),
      r_tl: 0.0,
      r_tr: 0.0,
      r_br: 0.0,
      r_bl: 0.0,
      fill: clear,
      border: clear,
      border_width: 0.0,
      shadow_blur: 0.0,
      shadow: clear,
      shadow_offset_y: 0.0,
      shadow_offset_x: 0.0,
    },
    1.0,
  )
  sc.push_surface_quad(
    ord.reinterpret_as_uint(),
    surface.id,
    surface.gen,
    65535U,
    Stretch,
    straight_alpha=true,
  )
  assert_eq(target.submit_packet_ext(enc.finish(), sc.finish()), Accepted)
  target.read_all_rgba()
}

///|
#cfg(platform="windows")
fn effect_worst(want : FixedArray[Byte], got : FixedArray[Byte]) -> Int32 raise {
  assert_eq(got.length(), want.length())
  let mut worst = 0
  for i, v in want {
    worst = worst.max((v.to_int() - got[i].to_int()).abs())
  }
  worst
}

///|
#cfg(platform="windows")
test "every sample draws with D3D11 what the CPU version draws" {
  let app = AppContext::new_warp()
  defer app.destroy()
  let port = app.effect_port()
  let side = @samples.side
  let faults = []
  for sample in @samples.samples() {
    let id = port.open(sample.effect.source())
    if effect_wait(app, port, id) is Refused(why) {
      faults.push("\{sample.name}: \{why}")
      continue
    }
    let surface = port.surface(side, side).unwrap()
    assert_true(port.draw(id, surface, sample.block))
    let got = effect_show(app, surface, side, side)
    if sample.fault(got) is Some(why) {
      let worst = effect_worst(sample.effect.pixels(sample.block), got)
      faults.push("\{why}; at most \{worst} off")
    }
    port.close(id)
    assert_eq(port.state(id), Refused(""))
  }
  assert_eq(faults, [])
}

///|
#cfg(platform="windows")
test "a program D3D11 does not take says why" {
  let app = AppContext::new_warp()
  defer app.destroy()
  let port = app.effect_port()
  let id = port.open(
    "float4 shade(SHADE_INPUTS float x, float y) { return nothing; }",
  )
  guard effect_wait(app, port, id) is Refused(why) else { fail("it was taken") }
  assert_true(why.has_prefix("error") && why.contains("nothing"), msg=why)
  let surface = port.surface(8, 8).unwrap()
  assert_false(port.draw(id, surface, FixedArray::make(8, 1.0)))
}

///|
/// `noises` noises on top of each other, about 65 operations each.
fn heavy_effect(noises : Int32, more : Int32) -> @effect.Effect {
  @effect.Effect::new(p => {
    let mut v = p.uv().scale(more.to_double() + 3.0).noise()
    for i in 1..<noises {
      v = v + p.uv().scale(i.to_double() * 7.0 + 5.0).noise()
    }
    let v = v / noises.to_double()
    @effect.V4::rgb(v, v, v)
  })
}

///|
test "what the tests on Windows draw is within the limits of an effect" {
  assert_true(heavy_effect(30, 0).ops() is (1900..<=2048))
  for sample in @samples.samples() {
    assert_eq(sample.effect.error(), None, msg=sample.name)
  }
}

///|
#cfg(platform="windows")
test "a program closes while it compiles, and so does its window" {
  let app = AppContext::new_warp()
  let port = app.effect_port()
  for i in 0..<8 {
    let id = port.open(heavy_effect(6, i).source())
    if i % 2 == 0 {
      port.close(id)
    }
  }
  app.destroy()
  let app = AppContext::new_warp()
  defer app.destroy()
  let port = app.effect_port()
  let id = port.open(heavy_effect(6, 0).source())
  assert_eq(effect_wait(app, port, id), Ready)
}

///|
#cfg(platform="windows")
test "a program of nearly 2,048 operations compiles" {
  let app = AppContext::new_warp()
  defer app.destroy()
  let port = app.effect_port()
  let (w, h) = (1600, 1000)
  for noises in [7, 30] {
    let effect = heavy_effect(noises, 0)
    assert_eq(effect.error(), None)
    let from = host_now_ns()
    let id = port.open(effect.source())
    assert_eq(effect_wait(app, port, id), Ready)
    let ready = host_now_ns()
    let surface = port.surface(w, h).unwrap()
    let block = effect.block(w, h, 0.0, 1.0, [])
    assert_true(port.draw(id, surface, block))
    effect_show(app, surface, w, h) |> ignore
    let ms = (ns : UInt64) => ns / 1_000_000UL
    println(
      "WARP effect of \{effect.ops()} operations: \{ms(ready - from)} ms to compile, \{ms(host_now_ns() - ready)} ms to draw and read back at \{w} by \{h}",
    )
  }
}

///|
#cfg(platform="windows")
test "a program of a lost device draws on no other" {
  let app = AppContext::new_warp()
  defer app.destroy()
  let port = app.effect_port()
  let source = heavy_effect(1, 0).source()
  let old = port.open(source)
  assert_eq(effect_wait(app, port, old), Ready)
  let block : FixedArray[Float] = [8.0, 8.0, 0.0, 1.0]
  assert_true(port.draw(old, port.surface(8, 8).unwrap(), block))
  assert_eq(nb_host_app_simulate_device_lost(app.handle), 1)
  assert_eq(port.open(source), 0U)
  assert_true(app.recover_device())
  let surface = port.surface(8, 8).unwrap()
  assert_false(port.draw(old, surface, block))
  port.close(old)
  let id = port.open(source)
  assert_eq(effect_wait(app, port, id), Ready)
  assert_true(port.draw(id, surface, block))
}

///|
#cfg(platform="windows")
test "a box with an effect is drawn again after the device is lost" {
  let app = AppContext::new_warp()
  defer app.destroy()
  let driver = @signal.SceneDriver::new(@signal.Graph::new())
  let root = driver.mount_root(1UL).unwrap()
  defer root.scope().dispose()
  driver.set_surface_host(
    Some(
      @signal.SurfaceHost::new(
        WinSurfacePort::new(app),
        effects=app.effect_port(),
      ),
    ),
  )
  let side = 32
  let points = Float::from_int(side)
  let node = @signal.NodeHandle::box(
    root.scope().child(),
    driver.scene(),
    2UL,
    layout=@engine.LayoutStyle::default().with_w(Pt(points)).with_h(Pt(points)),
  )
  root.append(node) |> ignore
  let effect = @effect.Effect::new(p => {
    let { x, y, } = p.uv()
    @effect.V4::rgb(x, y, p.number())
  })
  let level = root.scope().signal(0.25)
  driver.bind_effect(node, effect, inputs=() => [Number(level.get())])
  let shaper = WinTextShaper::new(app)
  let mut target = OffscreenTarget::new(app, side, side)
  // As a window does it: a frame the lost device refuses asks for another device and is sent again.
  let frame = () => {
    let out = driver.begin_frame_ext(
      points,
      points,
      1.0,
      @nb.Color::rgb(255, 255, 255),
      shaper,
    )
    guard out is (Staged(_) | HeldForRetry) else { return }
    let result = match driver.staged_ext_packet() {
      Some({ base, sidecar: Some(extra), .. }) =>
        target.submit_packet_ext(base, extra)
      Some({ base, .. }) => target.submit_packet(base)
      None => target.submit_packet(driver.staged_packet().unwrap())
    }
    driver.on_submit_result_ext(result)
    if result is Retry {
      assert_true(app.recover_device())
      target.destroy()
      target = OffscreenTarget::new(app, side, side)
    }
  }
  let shows = (number : Double) => {
    for _ in 0..<100 {
      if driver.ext_needs_frame() || driver.needs_frame() {
        frame()
      } else if driver.pictures_pending() {
        effect_wake(app)
      } else {
        let block = effect.block(side, side, 0.0, 1.0, [Number(number)])
        let worst = effect_worst(effect.pixels(block), target.read_all_rgba())
        assert_true(worst <= 2, msg="\{worst} off")
        return
      }
    }
    fail("the window never sleeps")
  }
  shows(0.25)
  assert_eq(nb_host_app_simulate_device_lost(app.handle), 1)
  shows(0.25)
  // Lost with an input that changed, and once more while the program compiles again.
  level.set(0.75)
  assert_eq(nb_host_app_simulate_device_lost(app.handle), 1)
  // Refused, sent again, and the one that has the program compiled for the new device.
  for _ in 0..<3 {
    frame()
  }
  assert_true(driver.pictures_pending())
  assert_eq(nb_host_app_simulate_device_lost(app.handle), 1)
  shows(0.75)
  assert_eq(app.device_gen(), 4U)
  driver.set_surface_host(None)
  target.destroy()
}
