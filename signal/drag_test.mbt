///|
fn drag_log(
  driver : @signal.SceneDriver,
  node : @signal.NodeHandle,
) -> Ref[Array[@signal.DragEvent]] raise {
  let log : Ref[Array[@signal.DragEvent]] = Ref([])
  assert_true(driver.on_drag(node, ev => log.val.push(ev)))
  log
}

///|
fn drag_phases(
  log : Ref[Array[@signal.DragEvent]],
) -> Array[@engine.PointerPhase] {
  log.val.map(e => e.phase)
}

///|
test "a press captures the pointer: moves outside the node and the release still arrive" {
  let (driver, node, _) = native_fixture()
  let log = drag_log(driver, node)
  let shaper = @engine.DeterministicMetricsShaper::new()
  assert_true(driver.frame(shaper) is Staged(_))
  let r = driver.scene().abs_rect(node.id()).unwrap()
  driver.push_pointer(r.x + 4.0, r.y + 4.0, Move)
  assert_eq(log.val.length(), 0)
  driver.push_pointer(r.x + 4.0, r.y + 4.0, Down)
  assert_true(driver.dragging())
  driver.push_pointer(r.x + 250.0, r.y + 300.0, Move)
  driver.push_pointer(r.x + 260.0, r.y + 310.0, Up)
  assert_false(driver.dragging())
  assert_true(drag_phases(log) == [Down, Move, Up])
  let last = log.val[2]
  assert_eq(last.x, r.x + 260.0)
  assert_eq(last.start_x, r.x + 4.0)
  assert_eq(last.rect, r)
  // The session is over: nothing more is delivered.
  driver.push_pointer(r.x + 5.0, r.y + 5.0, Move)
  driver.push_pointer(r.x + 5.0, r.y + 5.0, Up)
  assert_eq(log.val.length(), 3)
}

///|
test "Escape, the primary modifier with a period, a pointer cancel and cancel_drag each end the session once" {
  let (driver, node, _) = native_fixture()
  let log = drag_log(driver, node)
  let shaper = @engine.DeterministicMetricsShaper::new()
  assert_true(driver.frame(shaper) is Staged(_))
  let r = driver.scene().abs_rect(node.id()).unwrap()
  let start = () => driver.push_pointer(r.x + 4.0, r.y + 4.0, Down)
  start()
  assert_eq(driver.push_key(@signal.KeyInput::key(@engine.vk_escape)), L1)
  assert_false(driver.dragging())
  driver.push_pointer(r.x + 9.0, r.y + 9.0, Move)
  driver.push_pointer(r.x + 9.0, r.y + 9.0, Up)
  assert_true(drag_phases(log) == [Down, Cancel])
  // Outside a drag Escape is not consumed by the drag.
  assert_true(driver.push_key(@signal.KeyInput::key(@engine.vk_escape)) != L1)
  log.val.clear()
  start()
  assert_eq(driver.push_key(@signal.KeyInput::chord(@engine.mod_meta, '.')), L1)
  assert_true(drag_phases(log) == [Down, Cancel])
  log.val.clear()
  start()
  driver.push_pointer(0.0, 0.0, Cancel)
  assert_true(drag_phases(log) == [Down, Cancel])
  log.val.clear()
  start()
  assert_true(driver.cancel_drag())
  assert_false(driver.cancel_drag())
  assert_true(drag_phases(log) == [Down, Cancel])
  // A cancelled press leaves no armed click behind.
  driver.push_pointer(r.x + 4.0, r.y + 4.0, Up)
  assert_eq(log.val.length(), 2)
}

///|
test "a second press cancels the open session before opening its own" {
  let (driver, node, _) = native_fixture()
  let log = drag_log(driver, node)
  let shaper = @engine.DeterministicMetricsShaper::new()
  assert_true(driver.frame(shaper) is Staged(_))
  let r = driver.scene().abs_rect(node.id()).unwrap()
  driver.push_pointer(r.x + 4.0, r.y + 4.0, Down)
  driver.push_pointer(r.x + 6.0, r.y + 6.0, Down)
  assert_true(drag_phases(log) == [Down, Cancel, Down])
  driver.push_pointer(r.x + 6.0, r.y + 6.0, Up)
  assert_true(drag_phases(log) == [Down, Cancel, Down, Up])
}

///|
test "a node that is disabled or released ends its session with Cancel, and a disabled node never starts one" {
  let (driver, node, sc) = native_fixture()
  let off = sc.signal(false)
  node.bind_control_flags(() => {
    if off.get() {
      @engine.ctrl_focusable | @engine.ctrl_disabled
    } else {
      @engine.ctrl_focusable
    }
  })
  let log = drag_log(driver, node)
  let shaper = @engine.DeterministicMetricsShaper::new()
  assert_true(driver.frame(shaper) is Staged(_))
  let r = driver.scene().abs_rect(node.id()).unwrap()
  driver.push_pointer(r.x + 4.0, r.y + 4.0, Down)
  off.set(true)
  driver.graph().flush() |> ignore
  driver.push_pointer(r.x + 40.0, r.y + 40.0, Move)
  assert_true(drag_phases(log) == [Down, Cancel])
  assert_false(driver.dragging())
  // Disabled when pressed: no session at all.
  log.val.clear()
  driver.push_pointer(r.x + 4.0, r.y + 4.0, Down)
  driver.push_pointer(r.x + 4.0, r.y + 4.0, Up)
  assert_eq(log.val.length(), 0)
  // Disabled by app code mid-drag: the settle that ends that code cancels it, with no pointer
  // event in between.
  off.set(false)
  driver.graph().flush() |> ignore
  assert_true(driver.frame(shaper) is Staged(_))
  log.val.clear()
  driver.push_pointer(r.x + 4.0, r.y + 4.0, Down)
  assert_true(driver.dragging())
  driver.invoke_app(() => off.set(true))
  assert_false(driver.dragging())
  assert_true(drag_phases(log) == [Down, Cancel])
  // Released by app code mid-drag: the same settle ends the session.
  off.set(false)
  driver.graph().flush() |> ignore
  let cs = sc.child()
  let other = @signal.NodeHandle::box(
    cs,
    driver.scene(),
    0xA2UL,
    layout=@engine.LayoutStyle::default().with_w(Pt(80.0)).with_h(Pt(30.0)),
  )
  assert_true(driver.root().unwrap().append(other))
  other.bind_control_flags(() => @engine.ctrl_focusable)
  let _ = drag_log(driver, other)
  assert_true(driver.frame(shaper) is Staged(_))
  let o = driver.scene().abs_rect(other.id()).unwrap()
  driver.push_pointer(o.x + 4.0, o.y + 4.0, Down)
  assert_true(driver.dragging())
  driver.invoke_app(() => cs.dispose())
  assert_false(driver.dragging())
}

///|
test "a drag handler runs batched and a release inside the node still clicks" {
  let (driver, node, sc) = native_fixture()
  let a = sc.signal(0)
  let b = sc.signal(0)
  let mut runs = 0
  sc.effect(() => {
    a.get() |> ignore
    b.get() |> ignore
    runs += 1
  })
  let clicks = sc.signal(0)
  assert_true(driver.on_action(node, () => clicks.update(v => v + 1)))
  assert_true(
    driver.on_drag(node, ev => {
      if ev.phase is Move {
        a.set(1)
        b.set(1)
      }
    }),
  )
  let shaper = @engine.DeterministicMetricsShaper::new()
  assert_true(driver.frame(shaper) is Staged(_))
  let r = driver.scene().abs_rect(node.id()).unwrap()
  driver.push_pointer(r.x + 4.0, r.y + 4.0, Down)
  let before = runs
  driver.push_pointer(r.x + 5.0, r.y + 5.0, Move)
  assert_eq(runs, before + 1)
  driver.push_pointer(r.x + 6.0, r.y + 6.0, Up)
  assert_eq(clicks.peek(), 1)
}
