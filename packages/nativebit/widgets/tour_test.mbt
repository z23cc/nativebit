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
  assert_true(f.driver.focus_id(first.id()))
  f.frame()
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
  assert_true(f.is_focused(first))
}

///|
fn tour_ring_key() -> UInt64 {
  @widgets.part_key(@widgets.part_key(90UL, 0x54554C52UL), 0x54554C34UL)
}

///|
test "tour ring is the target grown by six, after scroll and resize" {
  let f = layered_fx()
  let area = f.ui.scroll_area(f.scope, f.root, 5UL, height=140.0)
  let top = f.ui.surface(f.scope, area.viewport)
  top.bind_layout(() => {
    ..@engine.LayoutStyle::default().with_h(Pt(160.0)),
    flex_shrink: 0.0,
  })
  let target = f.ui.button(f.scope, area.viewport, 10UL, () => "Deep", () => ())
  let step = f.scope.signal(None)
  assert_true(
    f.ui.tour(
      f.scope,
      90UL,
      () => [@widgets.TourStep::new(target, "Deep", "Down.")],
      step,
    ),
  )
  step.set(Some(0))
  f.frame()
  f.frame()
  let ring = f.scene().find_unique_by_key(tour_ring_key())
  let want = f.scene().window_rect(target.id()).unwrap()
  let got = f.scene().window_rect(ring).unwrap()
  let (vw, vh) = f.driver.viewport()
  assert_true(
    (got.x - (want.x - 6.0).max(0.0)).abs() < 0.6 &&
    (got.y - (want.y - 6.0).max(0.0)).abs() < 0.6 &&
    (got.w - ((want.x + want.w + 6.0).min(vw) - (want.x - 6.0).max(0.0))).abs() <
    0.6 &&
    (got.h - ((want.y + want.h + 6.0).min(vh) - (want.y - 6.0).max(0.0))).abs() <
    0.6,
    msg="ring on target",
  )
  // The card is above the dim: its Next button takes the hit.
  let next = f.key_rect(@widgets.part_key(90UL, 0x54554E58UL))
  assert_eq(
    f
    .scene()
    .hit_test_accepted_ext(
      next.x + next.w / 2.0,
      next.y + next.h / 2.0,
      require_action=true,
    ),
    f.scene().find_unique_by_key(@widgets.part_key(90UL, 0x54554E58UL)),
  )
  area.scroll.set_offset(0.0, 50.0)
  f.frame()
  f.frame()
  let want = f.scene().window_rect(target.id()).unwrap()
  let got = f.scene().window_rect(ring).unwrap()
  assert_true(
    (got.y - (want.y - 6.0).max(0.0)).abs() < 0.6 &&
    (got.h - (want.h + 12.0)).abs() < 12.6,
    msg="ring after scroll",
  )
  f.driver.set_viewport(300.0, 300.0)
  f.frame()
  f.frame()
  let got = f.scene().window_rect(ring).unwrap()
  assert_true(got.x >= 0.0 && got.x + got.w <= 300.6, msg="ring clamped")
}

///|
test "tour ring stays on the target in RTL and scrolls a plain panel into view" {
  let f = layered_fx()
  f.driver.bind_direction(f.scope, () => Rtl)
  let area = f.ui.scroll_area(f.scope, f.root, 5UL, height=120.0)
  let top = f.ui.surface(f.scope, area.viewport)
  top.bind_layout(() => {
    ..@engine.LayoutStyle::default().with_h(Pt(200.0)),
    flex_shrink: 0.0,
  })
  let panel = f.ui.surface(f.scope, area.viewport, layout={
    ..@engine.LayoutStyle::default().with_h(Pt(40.0)),
    flex_shrink: 0.0,
  })
  let step = f.scope.signal(None)
  assert_true(
    f.ui.tour(
      f.scope,
      90UL,
      () => [@widgets.TourStep::new(panel, "Panel", "Not focusable.")],
      step,
    ),
  )
  step.set(Some(0))
  f.frame()
  f.frame()
  let ring = f.scene().find_unique_by_key(tour_ring_key())
  let want = f.scene().window_rect(panel.id()).unwrap()
  let got = f.scene().window_rect(ring).unwrap()
  let (vw, vh) = f.driver.viewport()
  assert_true(
    want.y >= 0.0 && want.y + want.h <= vh + 0.6,
    msg="panel scrolled in",
  )
  assert_true(
    (got.x - (want.x - 6.0).max(0.0)).abs() < 0.6 &&
    (got.y - (want.y - 6.0).max(0.0)).abs() < 0.6,
    msg="ring in RTL",
  )
  assert_true(vw > 0.0)
}

///|
test "tour back skips a missing step and focus returns to where it was" {
  let f = layered_fx()
  let before = f.ui.button(f.scope, f.root, 12UL, () => "Before", () => ())
  let first = f.ui.button(f.scope, f.root, 10UL, () => "First", () => ())
  let gone_scope = f.scope.child()
  let gone = f.ui.button(gone_scope, f.root, 11UL, () => "Gone", () => ())
  let third = f.ui.button(f.scope, f.root, 13UL, () => "Third", () => ())
  let step = f.scope.signal(None)
  let steps = () => {
    [
      @widgets.TourStep::new(first, "First", "One."),
      @widgets.TourStep::new(gone, "Gone", "Two."),
      @widgets.TourStep::new(third, "Third", "Three."),
    ]
  }
  assert_true(f.ui.tour(f.scope, 90UL, steps, step))
  gone_scope.dispose()
  assert_true(f.driver.focus_id(before.id()))
  f.frame()
  assert_true(f.is_focused(before))
  step.set(Some(2))
  f.frame()
  f.frame()
  // Back is offered and lands on the first step, passing the missing one.
  f.click_key(@widgets.part_key(90UL, 0x5455424BUL))
  f.frame()
  f.frame()
  assert_eq(step.get(), Some(0))
  // No Back on the first step.
  assert_false(
    f
    .scene()
    .find_unique_by_key(@widgets.part_key(90UL, 0x5455424BUL))
    .is_present(),
  )
  f.step_key(@engine.vk_escape)
  f.frame()
  assert_true(step.get() is None)
  assert_true(f.is_focused(before))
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
