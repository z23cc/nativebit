///|
test "a mid-roll reversal through an empty value keeps right-aligned Unicode places" {
  let r = roll_fx("€98")
  let scene = r.f.scene()
  let root = scene.find_unique_by_key(40UL)
  let slots = scene.children_ids(root)
  r.text.set("😀108")
  r.frame()
  assert_eq(scene.children_ids(root)[3], slots[2])
  assert_eq(r.mounted(), ["😀", "€1", "90", "8"])
  r.text.set("8")
  r.frame()
  assert_eq(scene.children_ids(root), [slots[2]])
  assert_eq(r.mounted(), ["8"])
  r.text.set("")
  r.frame()
  assert_eq(r.mounted(), [])
  r.text.set("−18")
  r.frame()
  let texts = ax_view(r.f.driver.encode_ax_packet_v7(1U).unwrap()).filter(n => {
    n.role == 5U
  })
  assert_eq(texts.map(n => n.label), ["−18"])
  for _ in 0..<80 {
    r.frame()
  }
  assert_eq(r.mounted(), ["−", "1", "8"])
  assert_true(r.sleeps())
}

///|
test "disposing rolling text during a transition releases the springs and trim timer" {
  let f = fx()
  let ext = @signal.WorkbenchExt::new(f.driver)
  assert_true(ext.install())
  let sc = f.scope.child()
  let text = f.scope.signal("99")
  f.ui.rolling_text(sc, f.root, 40UL, () => text.get(), motion=ext) |> ignore
  let r = { f, text, now: 1000000000UL, }
  r.frame()
  text.set("100")
  r.frame()
  assert_true(f.scene().active_spring_count() > 0)
  sc.dispose()
  r.frame()
  r.frame()
  assert_eq(f.scene().active_spring_count(), 0)
  assert_true(r.sleeps())
}

///|
test "switching to reduced motion during a roll settles the next update immediately" {
  let f = fx()
  let ext = @signal.WorkbenchExt::new(f.driver)
  assert_true(ext.install())
  let text = f.scope.signal("99")
  f.ui.rolling_text(f.scope, f.root, 40UL, () => text.get(), motion=ext)
  |> ignore
  let r = { f, text, now: 1000000000UL, }
  r.frame()
  text.set("100")
  r.frame()
  ext.set_reduced_motion(true)
  r.frame()
  text.set("23")
  r.frame()
  assert_eq(r.mounted(), ["2", "3"])
  assert_eq(f.scene().active_spring_count(), 0)
  assert_false(f.driver.ext_needs_frame())
  r.frame(ms=800UL)
  assert_true(r.sleeps())
}

///|
test "two simultaneous rolls with identical values have independent keys and AX nodes" {
  let f = fx()
  let ext = @signal.WorkbenchExt::new(f.driver)
  assert_true(ext.install())
  let line = f.ui.surface(f.scope, f.root, layout={
    ..@engine.LayoutStyle::default(),
    direction: Row,
  })
  let text = f.scope.signal("9")
  for key in [40UL, 41UL] {
    f.ui.rolling_text(f.scope, line, key, () => text.get(), motion=ext)
    |> ignore
  }
  let r = { f, text, now: 1000000000UL, }
  r.frame()
  for next in ["10", "11", "8"] {
    text.set(next)
    r.frame()
    assert_eq(f.scene().duplicate_key_count(), 0)
    let texts = ax_view(f.driver.encode_ax_packet_v7(1U).unwrap()).filter(n => {
      n.role == 5U
    })
    assert_eq(texts.map(n => n.label), [next, next])
  }
}

///|
test "system motion changes wake a resting roll and settle its springs" {
  let f = fx()
  let ext = @signal.WorkbenchExt::new(f.driver)
  assert_true(ext.install())
  let still = Ref(false)
  f.driver.set_surface_host(
    Some(
      @signal.SurfaceHost::new(@engine.MockPixelPort::new(), reduced_motion=() => {
        still.val
      }),
    ),
  )
  let text = f.scope.signal("1")
  f.ui.rolling_text(f.scope, f.root, 40UL, () => text.get(), motion=ext)
  |> ignore
  let r = { f, text, now: 1000000000UL, }
  r.frame()
  text.set("2")
  r.frame()
  assert_true(f.scene().active_spring_count() > 0)
  still.val = true
  r.frame()
  assert_eq(f.scene().active_spring_count(), 0)
  text.set("3")
  r.frame(ms=800UL)
  assert_eq(r.mounted(), ["3"])
  assert_true(r.sleeps())
  still.val = false
  assert_true(f.driver.ext_needs_frame())
  r.frame()
  text.set("4")
  r.frame()
  assert_true(f.scene().active_spring_count() > 0)
}
