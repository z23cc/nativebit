///|
/// A graphics device that notes what is asked of it. A program is compiled once `done` says so.
priv struct FakeEffects {
  pixels : @engine.MockPixelPort
  /// The programs open now, by id, and whether each came out of the compiler.
  open : Map[UInt32, (String, Bool)]
  mut opened : Int32
  mut most_compiling : Int32
  draws : Array[FixedArray[Float]]
  /// What the compiler has against a source.
  mut refuses : (String) -> String?
  mut there : Bool
  /// How often it came back. A browser loses WebGL but not the surfaces.
  mut returns : UInt32
  /// It has room for surfaces.
  mut room : Bool
  /// What happens to it right before it draws.
  mut before_draw : () -> Unit
}

///|
fn FakeEffects::done(self : FakeEffects) -> Unit {
  for id, program in self.open.copy() {
    self.open[id] = (program.0, true)
  }
}

///|
fn FakeEffects::come_back(self : FakeEffects) -> Unit {
  self.there = true
  self.returns += 1U
}

///|
impl @engine.EffectPort for FakeEffects with fn device_gen(self) {
  2U * self.returns + (if self.there { 0U } else { 1U })
}

///|
impl @engine.EffectPort for FakeEffects with fn open(self, source) {
  guard self.there else { return 0U }
  self.opened += 1
  let id = self.opened.reinterpret_as_uint()
  self.open[id] = (source, false)
  let compiling = self.open.values().filter(p => !p.1).count()
  self.most_compiling = self.most_compiling.max(compiling)
  id
}

///|
impl @engine.EffectPort for FakeEffects with fn state(self, id) {
  match self.open.get(id) {
    Some((_, false)) => Compiling
    Some((source, true)) =>
      match (self.refuses)(source) {
        Some(why) => Refused(why)
        None => Ready
      }
    None => abort("a closed program was asked for")
  }
}

///|
impl @engine.EffectPort for FakeEffects with fn surface(self, w, h) {
  if self.room {
    @engine.PixelPort::create(self.pixels, w, h)
  } else {
    None
  }
}

///|
impl @engine.EffectPort for FakeEffects with fn draw(self, id, surface, block) {
  (self.before_draw)()
  guard self.there else { return false }
  guard self.open[id].1 && @engine.SurfacePort::is_alive(self.pixels, surface) else {
    abort("nothing to draw with")
  }
  self.draws.push(block)
  true
}

///|
impl @engine.EffectPort for FakeEffects with fn close(self, id) {
  guard self.open.contains(id) else { abort("closed twice") }
  self.open.remove(id)
}

///|
fn effect_window(
  reduced_motion? : () -> Bool,
  frame_cost_ms? : () -> Double,
) -> (@signal.SceneDriver, @signal.NodeHandle, FakeEffects) {
  let (driver, root, _) = canvas_window()
  let gpu : FakeEffects = {
    pixels: @engine.MockPixelPort::new(),
    open: Map([]),
    opened: 0,
    most_compiling: 0,
    draws: [],
    refuses: _ => None,
    there: true,
    returns: 0U,
    room: true,
    before_draw: () => (),
  }
  driver.set_surface_host(
    Some(
      @signal.SurfaceHost::new(
        gpu.pixels,
        effects=gpu,
        reduced_motion?,
        frame_cost_ms?,
      ),
    ),
  )
  (driver, root, gpu)
}

///|
fn effect_box(
  parent : @signal.NodeHandle,
  driver : @signal.SceneDriver,
  w~ : Float = 40.0,
  h~ : Float = 20.0,
) -> @signal.NodeHandle {
  let node = @signal.NodeHandle::box(
    parent.scope().child(),
    driver.scene(),
    0UL,
    layout={ ..canvas_box(w, h), flex_shrink: 0.0, },
  )
  parent.append(node) |> ignore
  node
}

///|
/// An effect no other call answers for another `number`.
fn plain_effect(number : Int32) -> @effect.Effect {
  @effect.Effect::new(p => {
    let v = p.uv().x * number.to_double()
    @effect.V4::rgb(v, v, v)
  })
}

///|
fn moving_effect() -> @effect.Effect {
  @effect.Effect::new(p => @effect.V4::rgb(p.time(), 0.0, 0.0))
}

///|
/// What the audit has against the pictures of the frame at `ms`.
fn effect_faults(
  driver : @signal.SceneDriver,
  ms : UInt64,
) -> Array[String] raise {
  loop_at(driver, ms) |> ignore
  driver.scene().mark_dirty(@engine.dirty_paint)
  loop_at(driver, ms) |> ignore
  let (packet, side, _) = driver.surface_ext().last_accepted().unwrap()
  let report = @engine.audit_scene_ext(
    driver.scene(),
    packet,
    side.unwrap_or([]),
    @engine.host_cap_all,
  )
  report.issues.map(issue => {
    assert_true(issue.severity is Warn && issue.node is Some(_))
    issue.detail
  })
}

///|
test "a box shows its paint until its program is compiled and draws a still effect once" {
  let (driver, root, gpu) = effect_window()
  let level = root.scope().signal(1.0)
  let effect = @effect.Effect::new(p => @effect.V4::rgb(p.number(), 0.0, 0.0))
  let node = effect_box(root, driver)
  driver.bind_effect(node, effect, inputs=() => [Number(level.get())])
  assert_eq(loop_at(driver, 1000UL), -1)
  assert_true(driver.scene().node_surface(node.id()) is None)
  // A snapshot waits for the picture.
  assert_true(driver.pictures_pending())
  gpu.done()
  assert_true(driver.ext_needs_frame())
  assert_true(driver.pictures_pending())
  assert_eq(loop_at(driver, 1100UL), -1)
  assert_true(driver.scene().node_surface(node.id()) is Some(_))
  assert_false(driver.pictures_pending())
  assert_eq(gpu.draws, [effect.block(40, 20, 0.0, 1.0, [Number(1.0)])])
  level.set(2.0)
  assert_eq(loop_at(driver, 1200UL), -1)
  assert_eq(gpu.draws.length(), 2)
  assert_eq(gpu.draws[1][4], 2.0)
  assert_eq(gpu.opened, 1)
  node.scope().dispose()
  loop_at(driver, 1300UL) |> ignore
  assert_eq(gpu.pixels.live_count(), 0)
  driver.set_surface_host(None)
  assert_eq(gpu.open.length(), 0)
}

///|
test "a moving effect keeps its pace and its time, and rests with the others" {
  let still = Ref(false)
  let cost = Ref(0.0)
  let (driver, root, gpu) = effect_window(reduced_motion=() => still.val, frame_cost_ms=() => {
    cost.val
  })
  driver.bind_effect(effect_box(root, driver), moving_effect(), fps=25.0)
  loop_at(driver, 1000UL) |> ignore
  gpu.done()
  let mut second = 1UL
  let run = () => {
    let before = gpu.draws.length()
    second += 1UL
    for i in 0UL..<60UL {
      loop_at(driver, second * 1000UL + i * 1000UL / 60UL) |> ignore
    }
    gpu.draws.length() - before
  }
  let time = () => gpu.draws[gpu.draws.length() - 1][2]
  assert_true(run() is (24..<=26))
  let first = time()
  assert_true(run() is (24..<=26))
  assert_true((time() - first - 1.0).abs() < 0.05)
  let second_time = time()
  // Drawing less often is no slower.
  cost.val = 12.2
  assert_true(run() is (6..<=9))
  assert_true((time() - second_time - 1.0).abs() < 0.2)
  still.val = true
  assert_eq(run(), 1)
  assert_eq(time(), 0.0)
  assert_eq(driver.picture_wait_ms(-1), -1)
  still.val = false
  assert_true(run() > 5)
  assert_true(time() > 2.0)
}

///|
test "a long list of effects holds what is in view and a few programs" {
  let (driver, root, gpu) = effect_window()
  let list = effect_box(root, driver, w=80.0, h=100.0)
  list.bind_layout(() => {
    ..canvas_box(80.0, 100.0),
    direction: Column,
    overflow: Clip,
  })
  for i in 0..<200 {
    driver.bind_effect(effect_box(list, driver), plain_effect(i))
  }
  let ms = Ref(1000UL)
  let to = (y : Float) => {
    driver.scene().set_scroll_offset(list.id(), 0.0, y)
    for _ in 0..<3 {
      ms.val += 16UL
      loop_at(driver, ms.val) |> ignore
      gpu.done()
      assert_true(gpu.pixels.live_count() <= 6)
      assert_true(gpu.open.length() <= 16 + 6 + 8)
    }
  }
  for i in 0..<100 {
    to(Float::from_int(i) * 39.0)
  }
  assert_true(gpu.opened is (150..<=200))
  assert_true(gpu.most_compiling <= 8)
  let opened = gpu.opened
  // A little back compiles nothing.
  to(99.0 * 39.0 - 200.0)
  assert_eq(gpu.opened, opened)
  to(4000.0)
  driver.set_surface_host(None)
  assert_eq((gpu.open.length(), gpu.pixels.live_count()), (0, 0))
}

///|
test "an effect made anew in every frame compiles once, and new ones do not pile up" {
  let (driver, root, gpu) = effect_window()
  // `compiles` is how many frames a program takes.
  let run = (boxes, frames, compiles, number : (Int32) -> Int32) => {
    for i in 0..<frames {
      let nodes = Array::makei(boxes, b => {
        let node = effect_box(root, driver, w=4.0, h=2.0)
        driver.bind_effect(node, plain_effect(number(i * boxes + b)))
        node
      })
      loop_at(driver, 1000UL) |> ignore
      assert_true(gpu.open.length() <= boxes + 16 + 8)
      if i % compiles == 0 {
        gpu.done()
      }
      for node in nodes {
        node.scope().dispose()
      }
      assert_true(gpu.open.length() <= 16 + 8)
      assert_eq(gpu.pixels.live_count(), 0)
    }
  }
  run(1, 100, 1, _ => 1)
  assert_eq((gpu.opened, gpu.draws.length()), (1, 99))
  run(1, 1000, 1, i => i + 2)
  assert_eq(gpu.opened, 1001)
  run(1, 100, 9, i => i + 2000)
  run(64, 10, 1, i => i + 3000)
  assert_true(gpu.most_compiling <= 8)
}

///|
fn sleeps(driver : @signal.SceneDriver) -> Unit raise {
  assert_eq(loop_at(driver, 5000UL), -1)
  assert_eq(loop_at(driver, 5100UL), -1)
  assert_false(driver.pictures_pending())
}

///|
test "an effect that cannot be drawn says why and lets the window sleep" {
  let (driver, root, gpu) = effect_window()
  gpu.refuses = source => {
    if source.contains("* (7.0)") {
      Some("line 3: no")
    } else {
      None
    }
  }
  let endless = @effect.Effect::new(p => {
    @effect.V4::rgb(p.uv().x.min(1.0 / 0.0), 0.0, 0.0)
  })
  let broken = effect_box(root, driver)
  driver.bind_effect(broken, endless)
  let refused = effect_box(root, driver)
  driver.bind_effect(refused, plain_effect(7))
  let given = root.scope().signal(false)
  driver.bind_effect(
    effect_box(root, driver),
    @effect.Effect::new(p => @effect.V4::rgb(p.number() * p.time(), 0.0, 0.0)),
    inputs=() => if given.get() { [Number(1.0)] } else { [] },
  )
  loop_at(driver, 1000UL) |> ignore
  gpu.done()
  assert_eq(effect_faults(driver, 1100UL), [
    "effect not drawn: a number from outside the effect", "effect not drawn: line 3: no",
    "effect not drawn: the effect reads 1 inputs and got 0",
  ])
  sleeps(driver)
  assert_eq(gpu.draws.length(), 0)
  given.set(true)
  broken.scope().dispose()
  assert_eq(effect_faults(driver, 5200UL), ["effect not drawn: line 3: no"])
  assert_true(gpu.draws.length() > 0)
  refused.scope().dispose()
  assert_eq(effect_faults(driver, 5300UL), [])
  // No room, no device, and no effects at all.
  let (driver, root, gpu) = effect_window()
  gpu.room = false
  driver.bind_effect(effect_box(root, driver), moving_effect())
  loop_at(driver, 1000UL) |> ignore
  gpu.done()
  assert_eq(effect_faults(driver, 1100UL), [
    "effect not drawn: no surface of 40 by 20 pixels",
  ])
  sleeps(driver)
  let (driver, root, gpu) = effect_window()
  gpu.there = false
  driver.bind_effect(effect_box(root, driver), moving_effect())
  assert_eq(effect_faults(driver, 1000UL), [
    "effect not drawn: no graphics device",
  ])
  sleeps(driver)
  let (driver, root, port) = canvas_window()
  driver.set_surface_host(Some(@signal.SurfaceHost::new(port)))
  driver.bind_effect(effect_box(root, driver), moving_effect())
  assert_eq(effect_faults(driver, 1000UL), [
    "effect not drawn: this window has no effects",
  ])
  sleeps(driver)
}

///|
test "one box too many gets its turn when another leaves" {
  let (driver, root, gpu) = effect_window()
  let boxes = []
  for _ in 0..<65 {
    let node = effect_box(root, driver, w=3.0, h=3.0)
    driver.bind_effect(node, plain_effect(1))
    boxes.push(node)
  }
  loop_at(driver, 1000UL) |> ignore
  gpu.done()
  assert_eq(effect_faults(driver, 1100UL), [
    "effect not drawn: 64 others are in view",
  ])
  assert_eq(loop_at(driver, 1200UL), -1)
  assert_eq((gpu.pixels.live_count(), gpu.opened), (64, 1))
  boxes[0].scope().dispose()
  assert_eq(effect_faults(driver, 1300UL), [])
  assert_eq(gpu.pixels.live_count(), 64)
}

///|
test "inputs may unmount the box they belong to" {
  let (driver, root, gpu) = effect_window()
  let end = root.scope().signal(false)
  let node = effect_box(root, driver)
  driver.bind_effect(node, plain_effect(1), inputs=() => {
    if end.get() {
      node.scope().dispose()
      return [Number(1.0)]
    }
    []
  })
  loop_at(driver, 1000UL) |> ignore
  gpu.done()
  loop_at(driver, 1100UL) |> ignore
  end.set(true)
  assert_eq(effect_faults(driver, 1200UL), [])
  assert_eq((gpu.draws.length(), gpu.pixels.live_count()), (1, 0))
}

///|
test "a lost device gets the programs again" {
  let (driver, root, gpu) = effect_window()
  let level = root.scope().signal(1.0)
  driver.bind_effect(
    effect_box(root, driver),
    @effect.Effect::new(p => @effect.V4::rgb(p.number(), 0.0, 0.0)),
    inputs=() => [Number(level.get())],
  )
  loop_at(driver, 1000UL) |> ignore
  // Lost while it compiles.
  gpu.pixels.lose_device()
  loop_at(driver, 1100UL) |> ignore
  assert_eq((gpu.opened, gpu.open.length()), (2, 1))
  gpu.done()
  loop_at(driver, 1200UL) |> ignore
  assert_eq(gpu.draws.length(), 1)
  assert_false(driver.pictures_pending())
  gpu.pixels.lose_device()
  loop_at(driver, 1300UL) |> ignore
  assert_true(driver.pictures_pending())
  gpu.done()
  loop_at(driver, 1400UL) |> ignore
  assert_false(driver.pictures_pending())
  assert_eq((gpu.opened, gpu.draws.length()), (3, 2))
  // The canvases and WebGL go in the frame that was about to draw, WebGL back a while after.
  gpu.before_draw = () => {
    gpu.before_draw = () => ()
    gpu.pixels.lose_device()
    gpu.there = false
  }
  level.set(3.0)
  loop_at(driver, 1700UL) |> ignore
  assert_eq(gpu.draws.length(), 2)
  gpu.come_back()
  assert_eq(effect_faults(driver, 1800UL), [])
  gpu.done()
  loop_at(driver, 1900UL) |> ignore
  assert_eq((gpu.opened, gpu.open.length(), gpu.draws.length()), (4, 1, 3))
  assert_eq(gpu.draws[2][4], 3.0)
  driver.set_surface_host(None)
  assert_eq(gpu.open.length(), 0)
}

///|
/// What happens to a window while WebGL is gone.
#derive(Debug)
priv enum DuringLoss {
  Nothing
  Resize
  Remount
  NewBox
  InDraw
  InDrawAfterResize
}

///|
test "without WebGL a box shows its last picture or its paint, and says why" {
  let effect = @effect.Effect::new(p => @effect.V4::rgb(p.number(), 0.0, 0.0))
  for what in [Nothing, Resize, Remount, NewBox, InDraw, InDrawAfterResize] {
    let (driver, root, gpu) = effect_window()
    let level = root.scope().signal(1.0)
    let wide : @signal.Signal[Float] = root.scope().signal(40.0)
    let mount = (effect : @effect.Effect) => {
      let node = effect_box(root, driver)
      node.bind_layout(() => {
        ..canvas_box(wide.get(), 20.0),
        flex_shrink: 0.0,
      })
      driver.bind_effect(node, effect, inputs=() => [Number(level.get())])
      node
    }
    let mut node = mount(effect)
    loop_at(driver, 1000UL) |> ignore
    gpu.done()
    loop_at(driver, 1100UL) |> ignore
    assert_eq(gpu.draws.length(), 1)
    let first = driver.scene().node_surface(node.id()).unwrap().surface
    let in_draw = what is (InDraw | InDrawAfterResize)
    if in_draw {
      gpu.before_draw = () => {
        gpu.before_draw = () => ()
        gpu.there = false
      }
    } else {
      gpu.there = false
      loop_at(driver, 1200UL) |> ignore
    }
    level.set(0.5)
    if what is (Resize | InDrawAfterResize) {
      wide.set(30.0)
    }
    if what is (Remount | NewBox) {
      node.scope().dispose()
      node = mount(
        if what is NewBox {
          @effect.Effect::new(p => @effect.V4::rgb(p.number(), p.uv().x, 1.0))
        } else {
          effect
        },
      )
    }
    // If it never comes back the window rests, and the audit says why.
    assert_eq(
      effect_faults(driver, 1300UL),
      ["effect not drawn: no graphics device"],
      msg="\{repr(what)}",
    )
    sleeps(driver)
    assert_eq(gpu.draws.length(), 1)
    let shown = driver.scene().node_surface(node.id())
    if what is (Nothing | Resize | InDraw) {
      assert_eq(shown.unwrap().surface, first)
      assert_eq(@engine.SurfacePort::size_px(gpu.pixels, first), Some((40, 20)))
    } else {
      assert_true(shown is None, msg="\{repr(what)}")
    }
    gpu.come_back()
    assert_true(driver.ext_needs_frame())
    loop_at(driver, 1400UL) |> ignore
    gpu.done()
    assert_eq(effect_faults(driver, 1500UL), [])
    assert_true(driver.scene().node_surface(node.id()) is Some(_))
    assert_eq(gpu.draws.length(), 2)
    assert_eq((gpu.draws[1][0], gpu.draws[1][4]), (wide.get(), 0.5))
    sleeps(driver)
  }
}

///|
test "WebGL that comes back compiles eight programs at a time" {
  let (driver, root, gpu) = effect_window()
  for i in 0..<20 {
    driver.bind_effect(effect_box(root, driver, w=4.0, h=2.0), plain_effect(i))
  }
  let all_drawn = (ms : UInt64) => {
    for _ in 0..<4 {
      loop_at(driver, ms) |> ignore
      gpu.done()
    }
    assert_eq(effect_faults(driver, ms), [])
    assert_eq(gpu.open.length(), 20)
  }
  all_drawn(1000UL)
  gpu.there = false
  loop_at(driver, 1100UL) |> ignore
  assert_eq(gpu.open.length(), 0)
  gpu.come_back()
  all_drawn(1200UL)
  assert_eq((gpu.opened, gpu.draws.length(), gpu.most_compiling), (40, 40, 8))
}

///|
test "an effect as fast as the display misses no frame for a rounded clock" {
  for rate in [(60UL, 60UL), (120UL, 120UL), (30UL, 60UL), (50UL, 60UL)] {
    let (fps, hz) = rate
    let (driver, root, gpu) = effect_window()
    driver.bind_effect(
      effect_box(root, driver),
      moving_effect(),
      fps=fps.to_double(),
    )
    loop_at(driver, 500UL) |> ignore
    gpu.done()
    // Whole milliseconds, as WebKit gives them, and every third frame one late or early. The first
    // is late, and the others are measured by it.
    for i in 0UL..<(4UL * hz) {
      let off = if i % 3UL == 0UL { 2UL - i % 2UL * 2UL } else { 1UL }
      loop_at(driver, 999UL + off + i * 1000UL / hz) |> ignore
    }
    let count = gpu.draws.length()
    assert_true(
      (count - 4 * fps.to_int()).abs() <= 1,
      msg="\{count} draws for \{fps} at \{hz}",
    )
    let time = gpu.draws[gpu.draws.length() - 1][2]
    assert_true((time - 4.0).abs() < 0.1, msg="\{time}")
  }
}

///|
test "a large box is drawn coarser, and a coarse one says how fine it is" {
  let (driver, root, gpu) = effect_window()
  driver.bind_effect(
    effect_box(root, driver, w=8000.0, h=5000.0),
    plain_effect(1),
  )
  loop_at(driver, 1000UL) |> ignore
  gpu.done()
  loop_at(driver, 1100UL) |> ignore
  let block = gpu.draws[0]
  assert_true(block[0] * block[1] <= 8310000.0 && block[0] > 3600.0)
  assert_true((block[0] / block[3] - 8000.0).abs() < 8.0)
  let (driver, root, gpu) = effect_window()
  driver.bind_effect(effect_box(root, driver), plain_effect(1), detail=0.5)
  loop_at(driver, 1000UL) |> ignore
  gpu.done()
  loop_at(driver, 1100UL) |> ignore
  assert_eq(gpu.draws[0], [20.0, 10.0, 0.0, 0.5])
}

///|
test "a group effect wakes only while running and visible, without allocating a surface" {
  let still = Ref(false)
  let (driver, root, gpu) = effect_window(reduced_motion=() => still.val)
  let node = effect_box(root, driver)
  let running = root.scope().signal(false)
  let page = root.scope().signal(1UL)
  let e = @effect.Effect::new(p => {
    p.sample(Previous, p.uv()).mix(p.sample(Content, p.uv()), p.progress())
  })
  driver.bind_effect(
    node,
    e,
    running=() => running.get(),
    page=() => page.get(),
    fps=25,
  )
  loop_at(driver, 100UL) |> ignore
  assert_true(driver.pictures_pending())
  assert_true(driver.surface_ext().last_accepted().unwrap().1 is None)
  gpu.done()
  loop_at(driver, 200UL) |> ignore
  assert_false(driver.pictures_pending())
  assert_eq(gpu.pixels.live_count(), 0)
  assert_eq(driver.picture_wait_ms(-1), -1)
  let (_, side, _) = driver.surface_ext().last_accepted().unwrap()
  assert_true(
    side is Some(bytes) &&
    bytes.length() >= 64 &&
    bytes[bytes.length() - 60] == 7,
  )
  page.set(2)
  running.set(true)
  loop_at(driver, 300UL) |> ignore
  assert_true(driver.picture_wait_ms(-1) > 0)
  assert_eq(gpu.opened, 1)
  still.val = true
  loop_at(driver, 400UL) |> ignore
  assert_eq(driver.picture_wait_ms(-1), -1)
  gpu.come_back()
  loop_at(driver, 500UL) |> ignore
  assert_eq(gpu.opened, 2)
  gpu.done()
  loop_at(driver, 600UL) |> ignore
  node.scope().dispose()
  loop_at(driver, 700UL) |> ignore
  assert_eq(driver.picture_wait_ms(-1), -1)
  assert_eq(gpu.draws.length(), 0)
}
