///|
test "panel changes preserve the moved tabs, active selection and empty split groups" {
  let saved = @layout.DockLayout::new(
    Split(
      "columns",
      Horizontal,
      0.27,
      Tabs("left", ["logs", "files"], Some("files")),
      Tabs("right", ["tasks"], Some("tasks")),
    ),
  )
  let next = saved.reconcile_panels(["files", "logs", "notes", "terminal"])
  assert_eq(
    next.root(),
    @layout.DockNode::Split(
      "columns",
      Horizontal,
      0.27,
      Tabs("left", ["logs", "files", "notes", "terminal"], Some("files")),
      Tabs("right", [], None),
    ),
  )
  assert_eq(
    next.reconcile_panels(["terminal", "logs", "notes", "files"]).root(),
    next.root(),
  )
  assert_eq(
    next.reconcile_panels(["logs"]).root(),
    @layout.DockNode::Split(
      "columns",
      Horizontal,
      0.27,
      Tabs("left", ["logs"], Some("logs")),
      Tabs("right", [], None),
    ),
  )
  for bad in [["files", "files"], [""], ["notes", "notes"]] {
    let result = Some(saved.reconcile_panels(bad)) catch { _ => None }
    assert_true(result is None)
  }
}
