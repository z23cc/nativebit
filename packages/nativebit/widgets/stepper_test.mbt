///|
fn step_body(step : UInt64) -> UInt64 {
  @widgets.part_key(
    @widgets.part_key(@widgets.part_key(90UL, 0x53545053UL), step),
    0x53544244UL,
  )
}

///|
fn wizard_steps() -> Array[@widgets.Step] {
  [
    @widgets.Step::new(1UL, "Cart", description="Items"),
    @widgets.Step::new(2UL, "Payment", description="Card"),
    @widgets.Step::new(3UL, "Done", disabled=true),
  ]
}

///|
test "step states derive from position, error and disabled" {
  assert_eq(@widgets.step_state(0, 1, false, false), @widgets.Done)
  assert_eq(@widgets.step_state(1, 1, false, false), @widgets.Current)
  assert_eq(@widgets.step_state(2, 1, false, false), @widgets.Open)
  assert_eq(@widgets.step_state(0, 1, false, true), @widgets.Error)
  assert_eq(@widgets.step_state(0, 1, true, true), @widgets.Disabled)
  assert_eq(@widgets.step_state(5, -3, false, false), @widgets.Open)
}

///|
test "stepper says the current step in words and opens enabled steps only" {
  let f = fx(w=800.0)
  let opened : Array[UInt64] = []
  let root = f.ui.stepper(
    f.scope,
    f.root,
    90UL,
    "Checkout",
    () => wizard_steps(),
    () => 1,
    on_open=k => opened.push(k),
  )
  f.frame()
  assert_eq(f.ax_by_key(90UL).role, 6U)
  let body2 = step_body(2UL)
  assert_eq(f.ax_by_key(body2).label, "Payment, current step")
  let body1 = step_body(1UL)
  assert_eq(f.ax_by_key(body1).label, "Cart, completed")
  // One Tab stop, arrows walk the steps, Return opens, disabled never opens.
  f.step_key(@engine.vk_tab)
  assert_true(f.on(body2))
  f.step_key(@engine.vk_left)
  assert_true(f.on(body1))
  f.step_key(@engine.vk_return)
  assert_eq(opened, [1UL])
  f.click_key(step_body(3UL))
  f.frame()
  assert_eq(opened, [1UL])
  assert_true(root.is_alive())
}

///|
test "stepper folds five wide names at 360 and unfolds for shorter ones" {
  let f = fx(w=360.0)
  let names = f.scope.signal([
    @widgets.Step::new(1UL, "第一步结算"),
    @widgets.Step::new(2UL, "第二步结算"),
    @widgets.Step::new(3UL, "第三步结算"),
    @widgets.Step::new(4UL, "第四步结算"),
    @widgets.Step::new(5UL, "第五步结算"),
  ])
  f.ui.stepper(f.scope, f.root, 90UL, "Checkout", () => names.get(), () => 1)
  |> ignore
  f.frame()
  f.frame()
  f.frame()
  let texts = input_scene_text(f.scene(), f.scene().root_id())
  assert_true(
    texts.iter().any(t => t.has_prefix("Step 2 of 5")),
    msg="folded wide names",
  )
  assert_true(
    f
    .ax()
    .iter()
    .any(r => r.label.contains("Step 2 of 5") || r.value.contains("Step 2 of 5")),
    msg="folded text reaches the screen reader",
  )
  names.set([
    @widgets.Step::new(1UL, "A"),
    @widgets.Step::new(2UL, "B"),
    @widgets.Step::new(3UL, "C"),
  ])
  f.frame()
  f.frame()
  f.frame()
  assert_true(f.scene().find_unique_by_key(step_body(1UL)).is_present())
  let texts = input_scene_text(f.scene(), f.scene().root_id())
  assert_false(
    texts.iter().any(t => t.has_prefix("Step 2 of 5")),
    msg="unfolded again",
  )
}

///|
test "the current step keeps its place with an error" {
  let f = fx(w=800.0)
  let steps = () => {
    [
      @widgets.Step::new(1UL, "Cart"),
      @widgets.Step::new(2UL, "Payment", error=true),
      @widgets.Step::new(3UL, "Done"),
    ]
  }
  f.ui.stepper(f.scope, f.root, 90UL, "Checkout", steps, () => 1) |> ignore
  f.frame()
  assert_eq(@widgets.step_state(1, 1, false, true), @widgets.Current)
  assert_eq(f.ax_by_key(step_body(2UL)).label, "Payment, error, current step")
  let texts = input_scene_text(f.scene(), f.scene().root_id())
  assert_true(texts.iter().any(t => t == "!"), msg="error mark")
}

///|
test "stepper without on_open takes no input and folds when there is no room" {
  let f = fx(w=220.0)
  f.ui.stepper(f.scope, f.root, 90UL, "Checkout", () => wizard_steps(), () => 1)
  |> ignore
  f.frame()
  f.frame()
  let texts = input_scene_text(f.scene(), f.scene().root_id())
  assert_true(
    texts.iter().any(t => t.has_prefix("Step 2 of 3")),
    msg="folded stepper",
  )
  assert_false(f.scene().find_unique_by_key(step_body(1UL)).is_present())
}

///|
test "stepper folds when a step it already shows gets a longer name" {
  let f = fx(w=360.0)
  let names = f.scope.signal([
    @widgets.Step::new(1UL, "A"),
    @widgets.Step::new(2UL, "B"),
    @widgets.Step::new(3UL, "C"),
  ])
  f.ui.stepper(f.scope, f.root, 90UL, "Checkout", () => names.get(), () => 1)
  |> ignore
  let folded = () => {
    input_scene_text(f.scene(), f.scene().root_id())
    .iter()
    .any(t => t.has_prefix("Step 2 of 3"))
  }
  for _ in 0..<3 {
    f.frame()
  }
  assert_false(folded())
  names.set([
    @widgets.Step::new(1UL, "A"),
    @widgets.Step::new(2UL, "Payment and billing address"),
    @widgets.Step::new(3UL, "Confirm the whole order"),
  ])
  for _ in 0..<3 {
    f.frame()
  }
  assert_true(folded())
}
