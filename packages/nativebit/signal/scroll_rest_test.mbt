///|
priv struct RestFx {
  driver : @signal.SceneDriver
  scroll : @signal.Scroll
  total : @signal.Signal[Int32]
  seen : Array[Bool]
  mut ms : UInt64
}

///|
fn rest_fx() -> RestFx raise {
  let (driver, list, total) = virtual_list_fixture()
  let scroll = driver.watch_scroll(list.node())
  let seen : Array[Bool] = []
  driver.root_scope().effect(() => seen.push(scroll.at_rest()))
  let fx = { driver, scroll, total, seen, ms: 1000UL, }
  fx.step(16UL)
  fx.step(16UL)
  assert_true(scroll.at_rest())
  assert_false(driver.needs_frame())
  fx
}

///|
fn RestFx::step(self : RestFx, ms : UInt64) -> Unit raise {
  self.ms += ms
  self.driver.set_frame_time_ns(self.ms * 1_000_000UL)
  match self.driver.frame(@engine.DeterministicMetricsShaper::new()) {
    Staged(_) => self.driver.on_submit_result(Accepted)
    r => assert_true(r is Unchanged)
  }
}

///|
fn RestFx::wheel(
  self : RestFx,
  dy : Float,
  phase~ : @engine.ScrollPhase = None,
  momentum~ : @engine.MomentumPhase = None,
  precise~ : Bool = true,
) -> Unit {
  self.driver.push_scroll(
    10.0,
    10.0,
    0.0,
    dy,
    now_ns=self.ms * 1_000_000UL,
    phase~,
    momentum~,
    precise~,
  )
  |> ignore
}

///|
/// Steps only while the window asks for frames or a deadline is open.
fn RestFx::run_down(self : RestFx) -> Unit raise {
  for _ in 0..<400 {
    if !self.driver.needs_frame() && self.driver.work_wait_ms(self.ms, -1) < 0 {
      return
    }
    self.step(16UL)
  }
  fail("the window never went idle")
}

///|
test "a wheel fling is at rest only once its inertia ends, and the window sleeps after it" {
  let fx = rest_fx()
  fx.wheel(120.0, precise=false)
  fx.step(16UL)
  assert_false(fx.scroll.at_rest())
  fx.run_down()
  assert_true(fx.scroll.at_rest())
  assert_eq(fx.seen, [true, false, true])
}

///|
test "an interrupted fling is at rest" {
  let fx = rest_fx()
  fx.wheel(120.0, precise=false)
  fx.step(16UL)
  fx.wheel(0.0, phase=Cancelled)
  assert_true(fx.driver.needs_frame())
  fx.step(16UL)
  assert_true(fx.scroll.at_rest())
  fx.wheel(120.0, precise=false)
  fx.step(16UL)
  assert_false(fx.scroll.at_rest())
  fx.scroll.set_offset(0.0, 300.0)
  fx.step(16UL)
  assert_true(fx.scroll.at_rest())
  assert_eq(fx.scroll.offset().1, 300.0)
  fx.run_down()
}

///|
test "a finger that lifts without momentum comes to rest on its own" {
  let fx = rest_fx()
  fx.wheel(40.0, phase=Began)
  fx.step(16UL)
  assert_false(fx.scroll.at_rest())
  fx.step(500UL)
  assert_false(fx.scroll.at_rest())
  assert_false(fx.driver.needs_frame())
  fx.wheel(0.0, phase=Ended)
  assert_true(fx.driver.needs_frame())
  fx.run_down()
  assert_true(fx.scroll.at_rest())
  assert_eq(fx.seen, [true, false, true])
}

///|
test "momentum after a lift is one movement, not two" {
  let fx = rest_fx()
  fx.wheel(40.0, phase=Changed)
  fx.step(16UL)
  fx.wheel(0.0, phase=Ended)
  fx.step(16UL)
  fx.wheel(30.0, momentum=Began)
  for _ in 0..<10 {
    fx.step(16UL)
    assert_false(fx.scroll.at_rest())
    fx.wheel(10.0, momentum=Changed)
  }
  fx.wheel(0.0, momentum=Ended)
  fx.run_down()
  assert_true(fx.scroll.at_rest())
  assert_eq(fx.seen, [true, false, true])
}

///|
test "content that shrinks under a fling leaves it at rest" {
  let fx = rest_fx()
  fx.wheel(400.0, precise=false)
  fx.step(16UL)
  assert_false(fx.scroll.at_rest())
  fx.total.set(3)
  fx.run_down()
  assert_eq(fx.scroll.offset().1, 0.0)
  assert_true(fx.scroll.at_rest())
}

///|
test "hiding or removing a moving scroll lets the window sleep" {
  for lift in [false, true] {
    for remove in [false, true] {
      let (_, driver) = sig_driver()
      let root = driver.mount_root(1UL, layout=sig_root_layout()).unwrap()
      let owner = driver.root_scope().child()
      let list = @signal.mount_virtual_list(
        owner,
        root,
        0xAB01UL,
        row_h=20.0,
        viewport_h=400.0,
        () => 1000,
        (_, _, _) => (),
      )
      driver.track_virtual_list(list)
      let fx = {
        driver,
        scroll: driver.watch_scroll(list.node()),
        total: owner.signal(0),
        seen: [],
        ms: 1000UL,
      }
      fx.step(16UL)
      fx.step(16UL)
      if lift {
        fx.wheel(40.0, phase=Began)
        fx.step(16UL)
        fx.wheel(0.0, phase=Ended)
      } else {
        fx.wheel(120.0, precise=false)
      }
      fx.step(16UL)
      assert_false(fx.scroll.at_rest())
      if remove {
        owner.dispose()
      } else {
        assert_true(driver.set_hidden(list.node(), true))
      }
      fx.run_down()
      if !remove {
        assert_true(fx.scroll.at_rest())
      }
    }
  }
}

///|
test "a jump made by an effect that reads the offset is read back, rows and all" {
  let fx = rest_fx()
  let ys : Array[Double] = []
  fx.driver
  .root_scope()
  .effect(() => {
    let y = fx.scroll.offset().1
    ys.push(y)
    if y == 20.0 {
      fx.scroll.set_offset(0.0, 40000.0)
    }
  })
  fx.scroll.set_offset(0.0, 20.0)
  fx.run_down()
  assert_eq(ys, [0.0, 20.0, 40000.0])
  let scene = fx.driver.scene()
  let row = scene.find_unique_by_key(
    @signal.virtual_list_row_key(0xAB01UL, 2000),
  )
  assert_true(scene.is_valid(row))
}

///|
test "a layer stays at its anchor when a scroll in it is read for the first time" {
  let (_, driver) = sig_driver()
  let root = driver.mount_layered_root(1UL, layout=sig_root_layout()).unwrap()
  let owner = driver.root_scope()
  let box = (sc : @signal.Scope, key : UInt64, h : Float) => {
    @signal.NodeHandle::box(sc, driver.scene(), key, layout={
      ..@engine.LayoutStyle::default().with_h(Pt(h)),
      flex_shrink: 0.0,
    })
  }
  root.append(box(owner, 11UL, 60.0)) |> ignore
  root.append(box(owner, 12UL, 20.0)) |> ignore
  driver.show_layer(
    owner,
    () => true,
    @signal.LayerSpec::new(20UL, anchor_key=12UL),
    (sc, mount) => {
      let inner = box(sc, 21UL, 50.0)
      mount.append(inner) |> ignore
      let scroll = driver.watch_scroll(inner)
      // What the reading changes is laid out within the frame.
      inner.bind_layout(() => {
        ..@engine.LayoutStyle::default()
        .with_h(Pt(50.0))
        .with_w(Pt(if scroll.viewport().1 > 0.0 { 90.0 } else { 80.0 })),
        flex_shrink: 0.0,
      })
    },
  )
  |> ignore
  for _ in 0..<3 {
    let out = driver.frame(@engine.DeterministicMetricsShaper::new())
    if out is Staged(_) {
      driver.on_submit_result(Accepted)
    }
    let r = driver.scene().abs_rect(driver.scene().find_unique_by_key(21UL))
    assert_true(r is Some(r) && r.y >= 80.0 && r.w == 90.0)
  }
}

///|
test "a hidden scroll that is moved lets the window sleep" {
  let fx = rest_fx()
  assert_true(fx.driver.set_hidden(fx.scroll.node, true))
  fx.run_down()
  fx.scroll.set_offset(0.0, 200.0)
  fx.run_down()
}

///|
test "a smooth move is at rest when it arrives, a plain one at once" {
  let fx = rest_fx()
  fx.scroll.set_offset(0.0, 200.0)
  fx.step(16UL)
  assert_true(fx.scroll.at_rest())
  assert_eq(fx.seen, [true])
  fx.scroll.set_offset(0.0, 600.0, smooth=true)
  fx.step(16UL)
  assert_false(fx.scroll.at_rest())
  fx.run_down()
  assert_true(fx.scroll.at_rest())
  assert_eq(fx.scroll.offset().1, 600.0)
  assert_eq(fx.seen, [true, false, true])
}
