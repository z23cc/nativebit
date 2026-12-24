///|
test "export rejects unsupported, disposed, detached or oversized nodes without reading" {
  let d = @signal.SceneDriver::new(@signal.Graph::new())
  let sc = d.root_scope()
  let root = d
    .mount_root(
      1UL,
      layout=@engine.LayoutStyle::default().with_w(Pt(200)).with_h(Pt(100)),
    )
    .unwrap()
  let box = @signal.NodeHandle::box(sc, d.scene(), 2UL)
  let count = Ref(0)
  let reader = @engine.NodeReader::new(0U, (_, _, _, _) => {
    count.val += 1
    None
  })
  assert_true(root.capture() is Err(Unsupported))
  assert_true(box.capture(reader~) is Err(Unmounted))
  d.frame(
    @engine.DeterministicMetricsShaper::new(),
    viewport_w=200,
    viewport_h=100,
  )
  |> ignore
  for scale in [0.0F, -1.0F, 1000.0F, 0.0F / 0.0F, 1.0F / 0.0F] {
    assert_true(root.capture(reader~, scale~) is Err(InvalidSize))
  }
  assert_eq(count.val, 0)
  assert_true(root.capture(reader~) is Err(ReadFailed))
  sc.dispose()
  assert_true(root.capture(reader~) is Err(Unmounted))
  assert_eq(count.val, 1)
}
