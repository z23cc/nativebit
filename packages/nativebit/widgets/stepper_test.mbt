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
