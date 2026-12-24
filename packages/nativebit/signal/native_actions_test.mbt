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

///|
test "layout bindings win, digits and non-Latin keys fall back, and position remains bindable" {
  let (driver, node, _) = native_fixture()
  let pm = @engine.mod_meta
  let hits = []
  let take = (ch : Char) => (@engine.chord_char(pm, ch), () => hits.push(ch))
  let key = (s : String) => @signal.key_position(s).unwrap()
  assert_true(
    driver.on_keys(node, () => {
      [
        take('y'),
        take('z'),
        take('1'),
        take('&'),
        (@engine.chord_key(pm, key("KeyQ")), () => hits.push('Q')),
      ]
    }),
  )
  assert_true(
    driver.frame(@engine.DeterministicMetricsShaper::new()) is Staged(_),
  )
  driver.push_key(@signal.KeyInput::key(@engine.vk_tab)) |> ignore
  for
    k in [
      ("Digit1", "&"),
      ("Digit1", "+"),
      ("KeyZ", "я"),
      ("KeyZ", "y"),
      ("KeyY", "z"),
      ("KeyQ", "a"),
    ] {
    let ev = @signal.KeyInput::key(key(k.0), mods=pm, chars=k.1)
    assert_eq(ev.code(), k.0)
    assert_eq(ev.logical(), k.1)
    assert_eq(driver.push_key(ev), L3)
  }
  assert_eq(hits, ['&', '1', 'z', 'y', 'z', 'Q'])
  assert_eq(@signal.KeyInput::text("a").code(), "Unidentified")
  assert_eq(@signal.KeyInput::key(0U).code(), "KeyA")
  for
    name in [
      "ShiftLeft", "ShiftRight", "MetaRight", "ControlLeft", "AltRight", "Numpad0",
      "NumpadEnter",
    ] {
    assert_eq(@signal.KeyInput::key(key(name)).code(), name)
  }
}
