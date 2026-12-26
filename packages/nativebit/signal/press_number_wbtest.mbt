///|
test "the number of a press wraps past zero, which the scene takes for none" {
  let d = SceneDriver::new(Graph::new())
  let main = d.mount_layered_root(1UL).unwrap()
  let b = NodeHandle::box(
    main.scope(),
    d.scene(),
    2UL,
    layout=@engine.LayoutStyle::default().with_w(Pt(40.0)).with_h(Pt(20.0)),
  )
  assert_true(main.append(b))
  assert_true(d.register_action(b, 1))
  assert_true(d.frame(@engine.DeterministicMetricsShaper::new()) is Staged(_))
  d.press.last = 0xFFFF_FFFEU
  for number in [0xFFFF_FFFFU, 1U, 2U] {
    d.push_pointer(5.0, 5.0, Down)
    assert_eq(d.press.seq, number)
    assert_eq(d.scene().captured_pointer(), b.id())
    d.push_pointer(5.0, 5.0, Up)
    assert_eq(d.press.seq, 0U)
    assert_false(d.scene().captured_pointer().is_present())
  }
  assert_eq(d.take_actions().length(), 3)
}
