///|
fn native_fixture() -> (@signal.SceneDriver, @signal.NodeHandle, @signal.Scope) raise {
  let (_, driver) = sig_driver()
  let root = driver.mount_root(1UL, layout=sig_root_layout()).unwrap()
  let sc = driver.root_scope()
  let node = @signal.NodeHandle::box(
    sc,
    driver.scene(),
    0xA1UL,
    layout=@engine.LayoutStyle::default().with_w(Pt(80.0)).with_h(Pt(30.0)),
  )
  assert_true(root.append(node))
  node.bind_control_flags(() => @engine.ctrl_focusable)
  (driver, node, sc)
}

///|
test "a native handler runs from a click and from its key, batched with a flush" {
  let (driver, node, sc) = native_fixture()
  let hits = sc.signal(0)
  let seen = sc.signal(0)
  sc.effect(() => seen.set(hits.get() * 2))
  assert_true(
    driver.on_action(node, () => hits.update(v => v + 1), keys=() => {
      [(@engine.chord_char(0U, 'k'), () => hits.update(v => v + 10))]
    }),
  )
  let shaper = @engine.DeterministicMetricsShaper::new()
  assert_true(driver.frame(shaper) is Staged(_))
  let r = driver.scene().abs_rect(node.id()).unwrap()
  driver.push_pointer(r.x + 2.0, r.y + 2.0, Down)
  driver.push_pointer(r.x + 2.0, r.y + 2.0, Up)
  assert_eq(hits.peek(), 1)
  assert_eq(seen.peek(), 2)
  assert_eq(driver.push_key(@signal.KeyInput::key(@engine.vk_space)), L2_5)
  assert_eq(hits.peek(), 2)
  assert_eq(driver.push_key(@signal.KeyInput::chord(0U, 'k')), L3)
  assert_eq(hits.peek(), 12)
}

///|
test "a disabled node refuses its native handler" {
  let (driver, node, sc) = native_fixture()
  let hits = sc.signal(0)
  let off = sc.signal(false)
  node.bind_control_flags(() => {
    if off.get() {
      @engine.ctrl_focusable | @engine.ctrl_disabled
    } else {
      @engine.ctrl_focusable
    }
  })
  assert_true(driver.on_action(node, () => hits.update(v => v + 1)))
  let shaper = @engine.DeterministicMetricsShaper::new()
  assert_true(driver.frame(shaper) is Staged(_))
  let r = driver.scene().abs_rect(node.id()).unwrap()
  off.set(true)
  driver.graph().flush() |> ignore
  driver.push_pointer(r.x + 2.0, r.y + 2.0, Down)
  driver.push_pointer(r.x + 2.0, r.y + 2.0, Up)
  assert_eq(hits.peek(), 0)
}

///|
test "invoke_app batches its writes into one flush" {
  let (driver, _, sc) = native_fixture()
  let a = sc.signal(0)
  let b = sc.signal(0)
  let mut runs = 0
  sc.effect(() => {
    a.get() |> ignore
    b.get() |> ignore
    runs += 1
  })
  let before = runs
  driver.invoke_app(() => {
    a.set(1)
    b.set(1)
  })
  assert_eq(runs, before + 1)
}

///|
test "Space on a focused node without an action reaches its key binding" {
  let (driver, node, sc) = native_fixture()
  let hits = sc.signal(0)
  assert_true(
    driver.on_keys(node, () => {
      [(@engine.chord_key(0U, @engine.vk_space), () => hits.update(v => v + 1))]
    }),
  )
  let shaper = @engine.DeterministicMetricsShaper::new()
  assert_true(driver.frame(shaper) is Staged(_))
  assert_eq(driver.push_key(@signal.KeyInput::key(@engine.vk_tab)), L4)
  assert_eq(driver.push_key(@signal.KeyInput::key(@engine.vk_space)), L3)
  assert_eq(hits.peek(), 1)
}
