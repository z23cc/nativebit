///|
test "tour spots the target, walks its steps and gives focus back on Escape" {
  let f = layered_fx()
  let first = f.ui.button(f.scope, f.root, 10UL, () => "First", () => ())
  let second = f.ui.button(f.scope, f.root, 11UL, () => "Second", () => ())
  let step = f.scope.signal(None)
  let steps = () => {
    [
      @widgets.TourStep::new(first, "Start here", "The first stop."),
      @widgets.TourStep::new(second, "Then here", "The second stop."),
    ]
  }
  assert_true(f.ui.tour(f.scope, 90UL, steps, step))
  f.frame()
  assert_true(step.get() is None)
  step.set(Some(0))
  f.frame()
  f.frame()
  let texts = input_scene_text(f.scene(), f.scene().root_id())
  assert_true(texts.iter().any(t => t == "Start here"), msg="card title")
  assert_true(texts.iter().any(t => t == "Step 1 of 2"), msg="progress")
  // Next moves the spotlight and the card to the second target.
  f.click_key(@widgets.part_key(90UL, 0x54554E58UL))
  f.frame()
  f.frame()
  assert_eq(step.get(), Some(1))
  let texts = input_scene_text(f.scene(), f.scene().root_id())
  assert_true(texts.iter().any(t => t == "Then here"), msg="second card")
  // Escape ends the tour; the card is gone and focus is back in the page.
  f.step_key(@engine.vk_escape)
  f.frame()
  assert_true(step.get() is None)
  let texts = input_scene_text(f.scene(), f.scene().root_id())
  assert_false(texts.iter().any(t => t == "Then here"), msg="card closed")
  assert_true(f.is_focused(second) || f.is_focused(first))
}

///|
test "tour skips a step whose target is gone and ends after the last" {
  let f = layered_fx()
  let live = f.ui.button(f.scope, f.root, 10UL, () => "Live", () => ())
  let gone_scope = f.scope.child()
  let gone = f.ui.button(gone_scope, f.root, 11UL, () => "Gone", () => ())
  let step = f.scope.signal(None)
  let missing : Array[Int32] = []
  let steps = () => {
    [
      @widgets.TourStep::new(gone, "Gone", "Not mounted."),
      @widgets.TourStep::new(live, "Live", "Mounted."),
    ]
  }
  assert_true(
    f.ui.tour(f.scope, 90UL, steps, step, on_missing=i => missing.push(i)),
  )
  gone_scope.dispose()
  f.frame()
  step.set(Some(0))
  f.frame()
  f.frame()
  assert_eq(missing, [0])
  assert_eq(step.get(), Some(1))
  // Next on the last step closes the tour.
  f.click_key(@widgets.part_key(90UL, 0x54554E58UL))
  f.frame()
  assert_true(step.get() is None)
}
