///|
fn drag_owner_fixture() -> (SceneDriver, Scope, NodeHandle) raise {
  let d = SceneDriver::new(Graph::new())
  let owner = d.root_scope().child()
  let root = d
    .mount_root_in(
      owner,
      1UL,
      layout=@engine.LayoutStyle::default().with_w(Pt(300)).with_h(Pt(200)),
    )
    .unwrap()
  let node = NodeHandle::box(
    owner,
    d.scene(),
    2UL,
    layout=@engine.LayoutStyle::default().with_w(Pt(80)).with_h(Pt(40)),
  )
  assert_true(root.append(node))
  (d, owner, node)
}

///|
test "rev1 D09: rebinding drag keeps one handler and bounded cleanups" {
  let (d, owner, node) = drag_owner_fixture()
  let before = owner.cleanups.length()
  let last = Ref(0)
  for i in 0..<1000 {
    assert_true(d.on_drag(node, ev => if ev.phase is Down { last.val = i }))
  }
  let added = owner.cleanups.length() - before
  assert_true(added <= 2, msg="added \{added} cleanups")
  assert_eq(d.drag_hook.unwrap().handlers.length(), 1)
  assert_true(d.frame(@engine.DeterministicMetricsShaper::new()) is Staged(_))
  let r = d.scene().abs_rect(node.id()).unwrap()
  d.push_pointer(r.x + 3, r.y + 3, Down)
  assert_eq(last.val, 999)
}

///|
test "rev1 D09: disposing the mount owner clears the active drag" {
  let (d, owner, node) = drag_owner_fixture()
  assert_true(d.on_drag(node, _ => ()))
  let hook = d.drag_hook.unwrap()
  assert_true(d.frame(@engine.DeterministicMetricsShaper::new()) is Staged(_))
  let r = d.scene().abs_rect(node.id()).unwrap()
  d.push_pointer(r.x + 3, r.y + 3, Down)
  assert_true(d.dragging())
  owner.dispose()
  assert_true(d.root() is None)
  assert_eq(hook.handlers.length(), 0)
  assert_false(d.dragging())
  assert_false(d.cancel_drag())
}
