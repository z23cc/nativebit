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
