///|
fn toast_action_key(id : UInt64) -> UInt64 {
  @widgets.part_key(toast_card_key(id), 0x4143544EUL)
}

///|
test "toasts go with the scope of their list and with the stack" {
  let f = layered_fx()
  let runs = Ref(0)
  let spec = @widgets.ToastSpec::new(
    "Deleted",
    duration_ms=0,
    action=("Undo", () => runs.val += 1),
  )
  // The list belongs to something shorter lived than the stack.
  let page = f.scope.child()
  let toasts = @widgets.Toasts::new(page)
  assert_true(f.ui.toast_stack(f.scope, 70UL, toasts))
  let id = toasts.push(spec)
  f.settle_layout()
  let button = f.key_rect(toast_action_key(id))
  assert_true(button.w > 0.0)
  page.dispose()
  f.settle_layout()
  assert_false(f.scene().find_unique_by_key(toast_card_key(id)).is_present())
  f.driver.push_pointer(button.x + 5.0, button.y + 5.0, Down)
  f.driver.push_pointer(button.x + 5.0, button.y + 5.0, Up)
  assert_eq(runs.val, 0)
  // The stack belongs to something shorter lived than the list.
  let window = f.scope.child()
  let kept = @widgets.Toasts::new(f.scope)
  assert_true(f.ui.toast_stack(window, 71UL, kept))
  let id = kept.push(spec)
  f.settle_layout()
  assert_eq(kept.visible(), [id])
  window.dispose()
  f.settle_layout()
  assert_true(kept.visible().is_empty())
  assert_false(kept.update(id, spec))
}

///|
test "a press on a toast runs the action it began on or nothing" {
  // Another action by the time of the release, no action, and the same one updated.
  for case in ["Send", "", "Undo"] {
    let f = layered_fx()
    let toasts = @widgets.Toasts::new(f.scope)
    assert_true(f.ui.toast_stack(f.scope, 70UL, toasts))
    let calls : Array[String] = []
    let spec = (name : String, tag : String) => {
      if name.is_empty() {
        @widgets.ToastSpec::new("File", duration_ms=0)
      } else {
        @widgets.ToastSpec::new(
          "File",
          duration_ms=0,
          action=(name, () => calls.push(tag)),
        )
      }
    }
    let id = toasts.push(spec("Undo", "old"))
    f.settle_layout()
    let r = f.key_rect(toast_action_key(id))
    let (x, y) = (r.x + 5.0, r.y + 5.0)
    f.driver.push_pointer(x, y, Down)
    assert_true(toasts.update(id, spec(case, "new")))
    f.settle_layout()
    f.driver.push_pointer(x, y, Up)
    f.settle_layout()
    if case == "Undo" {
      assert_eq(calls, ["old"])
      assert_true(toasts.visible().is_empty())
    } else {
      assert_true(calls.is_empty())
      assert_eq(toasts.visible(), [id])
    }
  }
}

///|
test "a press let go outside the action button leaves nothing for the next one" {
  let f = layered_fx()
  let toasts = @widgets.Toasts::new(f.scope)
  assert_true(f.ui.toast_stack(f.scope, 70UL, toasts))
  let calls : Array[String] = []
  let spec = (tag : String) => {
    @widgets.ToastSpec::new(
      "File",
      duration_ms=0,
      action=("Undo", () => calls.push(tag)),
    )
  }
  let id = toasts.push(spec("old"))
  f.settle_layout()
  let r = f.key_rect(toast_action_key(id))
  f.driver.push_pointer(r.x + 5.0, r.y + 5.0, Down)
  f.driver.push_pointer(20.0, 20.0, Move)
  f.driver.push_pointer(20.0, 20.0, Up)
  assert_true(toasts.update(id, spec("new")))
  f.settle_layout()
  assert_true(
    f.driver.focus_id(f.scene().find_unique_by_key(toast_action_key(id))),
  )
  f.step_key(@engine.vk_return)
  assert_eq(calls, ["new"])
}

///|
test "the toasts that wait are bounded and those that stay outlast the others" {
  let f = layered_fx()
  let toasts = @widgets.Toasts::new(f.scope, limit=1)
  let sticky = @widgets.ToastSpec::new("Uploading", duration_ms=0)
  let plain = @widgets.ToastSpec::new("Saved")
  let first = toasts.push(sticky)
  let waiting = toasts.push(sticky)
  let ids = Array::makei(1000, _ => toasts.push(plain))
  assert_eq(toasts.queued(), 32)
  assert_eq(toasts.visible(), [first])
  assert_true(toasts.update(waiting, sticky))
  assert_false(toasts.update(ids[0], plain))
  assert_false(toasts.update(ids[968], plain))
  assert_true(toasts.update(ids[969], plain))
  // With nothing but toasts that stay, the oldest of them goes.
  let stay = Array::makei(40, _ => toasts.push(sticky))
  assert_eq(toasts.queued(), 32)
  assert_false(toasts.update(waiting, sticky))
  assert_true(toasts.update(stay[39], sticky))
  assert_eq(toasts.visible(), [first])
}
