///|
fn toast_card_key(id : UInt64) -> UInt64 {
  @widgets.part_key(@widgets.part_key(70UL, 0x5453544BUL), id)
}

///|
test "a queued toast gets its full time when shown and an update restarts it" {
  let f = layered_fx()
  let toasts = @widgets.Toasts::new(f.scope, limit=1)
  assert_true(f.ui.toast_stack(f.scope, 70UL, toasts))
  let first = toasts.push(@widgets.ToastSpec::new("One", duration_ms=0))
  let second = toasts.push(@widgets.ToastSpec::new("Two", duration_ms=1000))
  f.at_ms(1000UL)
  f.at_ms(3000UL)
  assert_eq(toasts.visible(), [first])
  assert_eq(toasts.queued(), 1)
  assert_false(
    f.scene().find_unique_by_key(toast_card_key(second)).is_present(),
  )
  toasts.dismiss(first)
  f.at_ms(3010UL)
  f.at_ms(3020UL)
  f.at_ms(3800UL)
  assert_eq(toasts.visible(), [second])
  assert_eq(toasts.queued(), 0)
  let updated = @widgets.ToastSpec::new("Saved", duration_ms=1000)
  assert_true(toasts.update(second, updated))
  f.at_ms(3810UL)
  f.at_ms(4700UL)
  assert_eq(toasts.visible(), [second])
  f.at_ms(4900UL)
  assert_true(toasts.visible().is_empty())
  assert_false(toasts.update(second, updated))
}

///|
test "pointer, focus and an inactive window each pause the stack and preserve time left" {
  for pause in ["hover", "focus", "inactive"] {
    let f = layered_fx()
    let outside = f.ui.button(f.scope, f.root, 10UL, () => "Outside", () => ())
    let toasts = @widgets.Toasts::new(f.scope)
    assert_true(f.ui.toast_stack(f.scope, 70UL, toasts))
    let a = toasts.push(@widgets.ToastSpec::new("Saved", duration_ms=1000))
    let b = toasts.push(@widgets.ToastSpec::new("More", duration_ms=0))
    f.at_ms(1000UL)
    f.at_ms(1010UL)
    f.at_ms(1500UL)
    match pause {
      "hover" => f.hover_key(toast_card_key(b))
      "focus" => {
        let close = @widgets.part_key(toast_card_key(b), 0x434C4F53UL)
        assert_true(f.driver.focus_id(f.scene().find_unique_by_key(close)))
      }
      _ => f.driver.push_window_focus(false)
    }
    f.at_ms(1510UL)
    f.at_ms(6510UL)
    assert_eq(toasts.visible(), [a, b])
    match pause {
      "hover" => f.driver.push_pointer(20.0, 300.0, Move)
      "focus" => assert_true(f.driver.focus_id(outside.id()))
      _ => f.driver.push_window_focus(true)
    }
    f.at_ms(6520UL)
    f.at_ms(6920UL)
    assert_eq(toasts.visible(), [a, b])
    f.at_ms(7120UL)
    assert_eq(toasts.visible(), [b])
  }
}

///|
test "toast progress has width and an updated AX percentage and action dismisses it" {
  let f = layered_fx()
  let toasts = @widgets.Toasts::new(f.scope)
  assert_true(f.ui.toast_stack(f.scope, 70UL, toasts))
  let runs = Ref(0)
  let id = toasts.push(@widgets.ToastSpec::new("Upload", progress=0.25))
  f.settle_layout()
  let bar = @widgets.part_key(toast_card_key(id), 0x50524F47UL)
  assert_true(f.key_rect(bar).w > 0.0)
  assert_true(f.key_rect(@widgets.part_key(bar, 0x46494C4CUL)).w > 0.0)
  let rec = f.ax_by_key(bar)
  assert_eq(
    (rec.role, rec.label, rec.value, rec.row_index),
    (29U, "Upload", "25%", 2500),
  )
  assert_true(
    toasts.update(
      id,
      @widgets.ToastSpec::new(
        "Sending",
        progress=0.6,
        action=("Cancel", () => runs.val += 1),
      ),
    ),
  )
  f.settle_layout()
  let rec = f.ax_by_key(bar)
  assert_eq(
    (rec.role, rec.label, rec.value, rec.row_index),
    (29U, "Sending", "60%", 6000),
  )
  f.click_key(@widgets.part_key(toast_card_key(id), 0x4143544EUL))
  f.frame()
  assert_eq(runs.val, 1)
  assert_true(toasts.visible().is_empty())
}

///|
test "Escape dismisses only the toast with keyboard focus" {
  let f = layered_fx()
  let toasts = @widgets.Toasts::new(f.scope)
  assert_true(f.ui.toast_stack(f.scope, 70UL, toasts))
  let a = toasts.push(@widgets.ToastSpec::new("One", duration_ms=0))
  let b = toasts.push(@widgets.ToastSpec::new("Two", duration_ms=0))
  f.settle_layout()
  f.step_key(@engine.vk_escape)
  assert_eq(toasts.visible(), [a, b])
  f.step_key(@engine.vk_tab)
  assert_true(f.on(@widgets.part_key(toast_card_key(a), 0x434C4F53UL)))
  f.step_key(@engine.vk_escape)
  assert_eq(toasts.visible(), [b])
}

///|
test "a dismissed toast leaves with motion, then the gap closes" {
  let f = layered_fx()
  let ext = @signal.WorkbenchExt::new(f.driver)
  let toasts = @widgets.Toasts::new(f.scope)
  assert_true(f.ui.toast_stack(f.scope, 70UL, toasts, motion=ext))
  assert_true(ext.install())
  let runs = Ref(0)
  let id = toasts.push(
    @widgets.ToastSpec::new(
      "Saved",
      duration_ms=0,
      action=("Undo", () => runs.val += 1),
    ),
  )
  let other = toasts.push(@widgets.ToastSpec::new("More", duration_ms=0))
  f.at_ms(1000UL)
  f.at_ms(1600UL)
  f.at_ms(2200UL)
  // Close the first toast: it stays while it leaves, and its action is dead.
  f.click_key(@widgets.part_key(toast_card_key(id), 0x434C4F53UL))
  f.at_ms(2300UL)
  assert_eq(toasts.visible(), [id, other])
  f.click_key(toast_action_key(id))
  f.at_ms(2400UL)
  assert_eq(runs.val, 0)
  assert_eq(toasts.visible(), [id, other])
  f.at_ms(2800UL)
  assert_eq(toasts.visible(), [other])
}

///|
test "an update while leaving cancels the exit and the spring runs at 140 ms" {
  let f = layered_fx()
  let ext = @signal.WorkbenchExt::new(f.driver)
  let toasts = @widgets.Toasts::new(f.scope)
  assert_true(f.ui.toast_stack(f.scope, 70UL, toasts, motion=ext))
  assert_true(ext.install())
  let id = toasts.push(@widgets.ToastSpec::new("Old", duration_ms=0))
  f.at_ms(1000UL)
  f.at_ms(1600UL)
  f.at_ms(2200UL)
  f.click_key(@widgets.part_key(toast_card_key(id), 0x434C4F53UL))
  f.at_ms(2300UL)
  assert_eq(toasts.visible(), [id])
  // At 140 ms into the exit the card is still there, on its spring.
  f.at_ms(2440UL)
  assert_eq(toasts.visible(), [id])
  assert_true(f.scene().has_active_springs())
  // An update now brings it back with the new text, and it stays.
  assert_true(toasts.update(id, @widgets.ToastSpec::new("New", duration_ms=0)))
  f.at_ms(2600UL)
  assert_eq(toasts.visible(), [id])
  let texts = input_scene_text(f.scene(), f.scene().root_id())
  assert_true(texts.iter().any(t => t == "New"), msg="updated text")
  f.at_ms(3400UL)
  assert_eq(toasts.visible(), [id])
}

///|
test "reduced motion removes a dismissed toast at once" {
  let f = layered_fx()
  let ext = @signal.WorkbenchExt::new(f.driver)
  ext.set_reduced_motion(true)
  let toasts = @widgets.Toasts::new(f.scope)
  assert_true(f.ui.toast_stack(f.scope, 70UL, toasts, motion=ext))
  assert_true(ext.install())
  let id = toasts.push(@widgets.ToastSpec::new("Saved", duration_ms=0))
  f.at_ms(1000UL)
  f.at_ms(1010UL)
  f.click_key(@widgets.part_key(toast_card_key(id), 0x434C4F53UL))
  f.at_ms(1020UL)
  assert_true(toasts.visible().is_empty())
}

///|
test "late toast calls are harmless after disposal" {
  let f = layered_fx()
  let owner = f.scope.child()
  let toasts = @widgets.Toasts::new(owner)
  assert_true(f.ui.toast_stack(owner, 70UL, toasts))
  let spec = @widgets.ToastSpec::new("Saved")
  let id = toasts.push(spec)
  f.at_ms(1000UL)
  owner.dispose()
  assert_false(toasts.update(id, spec))
  toasts.push(spec) |> ignore
  toasts.dismiss(id)
  toasts.dismiss_all()
  f.at_ms(6000UL)
  assert_true(toasts.visible().is_empty())
  assert_eq(toasts.queued(), 0)
  assert_false(f.scene().find_unique_by_key(toast_card_key(id)).is_present())
}
