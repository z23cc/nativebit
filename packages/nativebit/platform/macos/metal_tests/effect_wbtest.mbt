///|
fn effect_wait(
  port : &@engine.EffectPort,
  id : UInt32,
) -> @engine.EffectState raise {
  for _ in 0..<1000 {
    let state = port.state(id)
    if !(state is Compiling) {
      return state
    }
    p34_usleep(10_000U) |> ignore
  }
  fail("the program is still compiling")
}

///|
test "every sample draws with Metal what the CPU version draws" {
  let app = @macos_host.AppContext::new()
  let port : &@engine.EffectPort = @macos_host.MacosEffectPort::new(app)
  let side = @samples.side
  let target = @macos_host.OffscreenTarget::new(app, side, side)
  let samples = @samples.samples()
  let programs = samples.map(s => port.open(s.effect.source()))
  for i, sample in samples {
    assert_eq(effect_wait(port, programs[i]), Ready, msg=sample.name)
    let surface = port.surface(side, side).unwrap()
    assert_true(port.draw(programs[i], surface, sample.block))
    p34_show(target, surface, h=side)
    assert_eq(sample.fault(target.read_all_rgba()), None)
    port.close(programs[i])
  }
  assert_eq(port.state(programs[0]), Refused(""))
}

///|
test "a program Metal does not take says why" {
  let app = @macos_host.AppContext::new()
  let port : &@engine.EffectPort = @macos_host.MacosEffectPort::new(app)
  let id = port.open(
    "float4 shade(SHADE_INPUTS float x, float y) { return nothing; }",
  )
  guard effect_wait(port, id) is Refused(why) else { fail("it was taken") }
  assert_true(why.contains("nothing"), msg=why)
  let surface = port.surface(8, 8).unwrap()
  assert_false(port.draw(id, surface, FixedArray::make(8, 1.0)))
}

///|
test "a program closes while it compiles, and so does its window" {
  let source = i => {
    let effect = @effect.Effect::new(p => {
      let v = p.uv().clouds(4) + (i : Int32).to_double()
      @effect.V4::rgb(v, v, v)
    })
    effect.source()
  }
  let app = @macos_host.AppContext::new()
  let port : &@engine.EffectPort = @macos_host.MacosEffectPort::new(app)
  for i in 0..<8 {
    let id = port.open(source(i))
    if i % 2 == 0 {
      port.close(id)
    }
  }
  app.destroy()
  p34_usleep(300_000U) |> ignore
  let after = @macos_host.AppContext::new()
  let port : &@engine.EffectPort = @macos_host.MacosEffectPort::new(after)
  assert_eq(effect_wait(port, port.open(source(0))), Ready)
}
