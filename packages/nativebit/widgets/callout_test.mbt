///|
test "callout names its dismiss action after the title and hides the cross from AX" {
  let f = fx()
  let title = f.scope.signal("Draft")
  let mut dismissed = 0
  f.ui.callout(f.scope, f.root, () => title.get(), on_dismiss=() => {
    dismissed = dismissed + 1
  })
  |> ignore
  assert_true(f.ax().any(r => r.label == "Dismiss Draft"))
  title.set("Offline")
  let nodes = f.ax()
  assert_false(nodes.any(r => r.label == "×"))
  let actions = nodes.filter(r => has(r.flags, ax_press))
  assert_eq(actions.map(r => r.label), ["Dismiss Offline"])
  assert_true(f.driver.push_ax_action_packed(1, actions[0].packed))
  assert_eq(dismissed, 1)
}

///|
test "empty state exposes its title and help once" {
  let f = fx()
  f.ui.empty_state(f.scope, f.root, () => "No files", text=() => "Upload a file")
  |> ignore
  assert_eq(f.ax().map(r => r.label).filter(s => !s.is_empty()), [
    "No files", "Upload a file",
  ])
}
