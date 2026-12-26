///|
test "alert stacks three answers, ignores the scrim and returns focus after each answer" {
  let f = layered_fx()
  let open = f.scope.signal(false)
  let answers = []
  let opener = f.ui.button(f.scope, f.root, 10UL, () => "Delete", () => {
    open.set(true)
  })
  assert_true(
    f.ui.alert_dialog(
      f.scope,
      20UL,
      () => open.get(),
      "Delete file?",
      () => "This cannot be undone.",
      [
        @widgets.AlertAction::new(21UL, "Delete", role=Destructive),
        @widgets.AlertAction::new(22UL, "Cancel", role=Cancel),
        @widgets.AlertAction::new(23UL, "Archive"),
      ],
      key => {
        answers.push(key)
        open.set(false)
      },
    ),
  )
  f.frame()
  f.step_key(@engine.vk_tab)
  assert_true(f.is_focused(opener))
  f.step_key(@engine.vk_return)
  assert_true(f.on(22UL))
  let cancel = f.key_rect(22UL)
  let delete = f.key_rect(21UL)
  let archive = f.key_rect(23UL)
  assert_true(cancel.y + cancel.h <= delete.y)
  assert_true(delete.y + delete.h <= archive.y)
  assert_true(cancel.w > 0.0 && cancel.w == delete.w && delete.w == archive.w)
  f.driver.push_pointer(2.0, 2.0, Down)
  f.driver.push_pointer(2.0, 2.0, Up)
  f.frame()
  assert_true(open.get())
  assert_eq(answers, [])
  f.step_key(@engine.vk_escape)
  assert_false(open.get())
  assert_eq(answers, [22UL])
  assert_true(f.is_focused(opener))
  f.step_key(@engine.vk_return)
  assert_true(f.on(22UL))
  // The first click unmounts the button. Replay the second at the same coordinates.
  let answer = f.key_rect(21UL)
  for _ in 0..<2 {
    f.driver.push_pointer(answer.x + 3.0, answer.y + 3.0, Down)
    f.driver.push_pointer(answer.x + 3.0, answer.y + 3.0, Up)
  }
  f.frame()
  assert_false(open.get())
  assert_eq(answers, [22UL, 21UL])
  assert_true(f.is_focused(opener))
}

///|
test "long alert answers stay inside the panel and cannot be clicked past its edge" {
  let pair = [
    @widgets.AlertAction::new(
      21UL,
      "Delete all files permanently",
      role=Destructive,
    ),
    @widgets.AlertAction::new(22UL, "Keep my files", role=Cancel),
  ]
  let single = [
    @widgets.AlertAction::new(
      21UL,
      "Permanently delete all files from this device and every backup",
      role=Destructive,
    ),
  ]
  for w in ([640.0, 320.0] : Array[Float]) {
    for actions in [pair, single] {
      let f = layered_fx(w~, h=480.0)
      let answers = []
      assert_true(
        f.ui.alert_dialog(
          f.scope,
          20UL,
          () => true,
          "Discard?",
          () => "Delete all files from this device?",
          actions,
          key => answers.push(key),
        ),
      )
      let shaper = @engine.DeterministicMetricsShaper::new()
      assert_true(
        f.driver.frame(shaper, viewport_w=w, viewport_h=480.0)
        is Staged(Accepted),
      )
      let panel = f.key_rect(part_key_of(20UL, 0x444C475F50414E4CUL))
      let x = panel.x + panel.w + 10.0
      assert_true(x < w)
      for action in actions {
        let button = f.key_rect(action.key)
        assert_true(button.w > 0.0 && button.h > 0.0)
        assert_true(
          button.x >= panel.x && button.x + button.w <= panel.x + panel.w,
          msg=action.label,
        )
        assert_true(
          button.y >= panel.y && button.y + button.h <= panel.y + panel.h,
          msg=action.label,
        )
        let y = button.y + button.h / 2.0
        f.driver.push_pointer(x, y, Down)
        f.driver.push_pointer(x, y, Up)
        assert_eq(answers, [])
      }
      f.click_key(21UL)
      assert_eq(answers, [21UL])
    }
  }
}

///|
test "alert without actions rejects the mount and leaves focus alone" {
  let f = layered_fx()
  let opener = f.ui.button(f.scope, f.root, 10UL, () => "Open", () => ())
  f.frame()
  f.step_key(@engine.vk_tab)
  assert_true(f.is_focused(opener))
  let count = f.scene().live_node_count()
  assert_false(
    f.ui.alert_dialog(
      f.scope,
      20UL,
      () => true,
      "Discard?",
      () => "Choose an answer",
      [],
      _ => (),
    ),
  )
  f.frame()
  assert_eq(f.scene().live_node_count(), count)
  assert_false(f.scene().active_focus_trap().is_present())
  assert_true(f.is_focused(opener))
}

///|
test "alert with on_dismiss closes on outside press and Escape without picking an action" {
  let f = layered_fx()
  let open = f.scope.signal(false)
  let answers = []
  let dismissed = Ref(0)
  let opener = f.ui.button(f.scope, f.root, 10UL, () => "Open", () => {
    open.set(true)
  })
  assert_true(
    f.ui.alert_dialog(
      f.scope,
      20UL,
      () => open.get(),
      "Discard changes?",
      () => "Your edits will be lost.",
      [
        @widgets.AlertAction::new(21UL, "Discard", role=Destructive),
        @widgets.AlertAction::new(22UL, "Keep", role=Cancel),
      ],
      key => {
        answers.push(key)
        open.set(false)
      },
      on_dismiss=() => {
        dismissed.val += 1
        open.set(false)
      },
    ),
  )
  f.frame()
  f.step_key(@engine.vk_tab)
  assert_true(f.is_focused(opener))
  // Open and dismiss by clicking outside.
  f.step_key(@engine.vk_return)
  assert_true(f.on(22UL))
  f.driver.push_pointer(2.0, 2.0, Down)
  f.driver.push_pointer(2.0, 2.0, Up)
  f.frame()
  assert_false(open.get())
  assert_eq(answers, [])
  assert_eq(dismissed.val, 1)
  assert_true(f.is_focused(opener))
  // Open again and dismiss by Escape — calls on_dismiss, not the Cancel action.
  f.step_key(@engine.vk_return)
  assert_true(f.on(22UL))
  f.step_key(@engine.vk_escape)
  assert_false(open.get())
  assert_eq(answers, [])
  assert_eq(dismissed.val, 2)
  assert_true(f.is_focused(opener))
  // Action buttons still work normally.
  f.step_key(@engine.vk_return)
  f.click_key(21UL)
  f.frame()
  assert_false(open.get())
  assert_eq(answers, [21UL])
  assert_eq(dismissed.val, 2)
  assert_true(f.is_focused(opener))
}
