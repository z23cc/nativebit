///|
test "a list released from its own cursor notification leaves no cursor record behind" {
  let d = SceneDriver::new(Graph::new())
  let root = d
    .mount_root(
      1UL,
      layout=@engine.LayoutStyle::default().with_w(Pt(300.0)).with_h(Pt(400.0)),
    )
    .unwrap()
  let shaper = @engine.DeterministicMetricsShaper::new()
  for _ in 0..<30 {
    let sc = d.root_scope().child()
    let list = mount_virtual_list(
      sc,
      root,
      5UL,
      row_h=20.0,
      viewport_h=60.0,
      () => 4,
      (_, _, _) => (),
    )
    let cursor = sc.signal(0)
    d.track_virtual_list(list, cursor~)
    sc.effect(() => if cursor.get() == 1 { sc.dispose() })
    d.frame(shaper) |> ignore
    assert_true(d.focus_id(list.id()))
    d.push_key(KeyInput::key(@engine.vk_down)) |> ignore
    assert_true(sc.is_disposed())
  }
  d.frame(shaper) |> ignore
  assert_eq(d.tracked_virtual_lists(), 0)
  assert_eq(d.cursors.length(), 0)
}

///|
test "window teardown releases list storage and driver callbacks after the last mount" {
  let d = SceneDriver::new(Graph::new())
  let owner = d.root_scope()
  for _ in 0..<2 {
    let sc = owner.child()
    let root = d.mount_root_in(sc, 1UL).unwrap()
    let list = mount_virtual_list(
      sc,
      root,
      2UL,
      row_h=20.0,
      viewport_h=60.0,
      () => 4,
      (_, _, _) => (),
    )
    d.track_virtual_list(list)
    assert_true(d.on_action(root, () => ()))
    assert_true(d.bind_record_key(root, () => Some(3UL)))
    d.frame(@engine.DeterministicMetricsShaper::new()) |> ignore
    sc.dispose()
    assert_eq(sc.cleanups.capacity(), 0)
    assert_eq(sc.nodes.capacity(), 0)
    assert_eq(sc.children.capacity(), 0)
    assert_eq(d.lists.capacity(), 0)
    assert_true(d.native is Some(_))
    assert_true(d.publish is Some(_))
  }
  owner.dispose()
  assert_true(d.native is None)
  assert_true(d.publish is None)
  assert_eq(owner.cleanups.capacity(), 0)
}
