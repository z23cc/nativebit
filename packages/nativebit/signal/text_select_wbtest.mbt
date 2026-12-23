///|
test "selection hooks are lazy, region state goes with its owner and the painter with the window" {
  let d = SceneDriver::new(Graph::new())
  let root = d
    .mount_layered_root(
      1UL,
      layout=@engine.LayoutStyle::default().with_w(Pt(100.0)).with_h(Pt(80.0)),
    )
    .unwrap()
  let scope = root.scope().child()
  let box = NodeHandle::box(scope, d.scene(), 2UL)
  assert_true(root.append(box))
  let text = NodeHandle::text(scope, d.scene(), 3UL, "word")
  assert_true(box.append(text))
  let shaper = @engine.DeterministicMetricsShaper::new()
  assert_true(d.frame(shaper) is Staged(_))
  assert_true(d.selecting is None && d.painters is None)
  let region = d.text_region(box, color=() => @nb.Color::rgb(10, 20, 30))
  let hook = d.selecting.unwrap()
  assert_eq(hook.regions.length(), 1)
  assert_eq(d.painters.unwrap().length(), 1)
  region.select_all()
  assert_true(hook.current is Some(_))
  scope.dispose()
  assert_true(hook.current is None && hook.regions.is_empty())
  d.root_scope().dispose()
  assert_true(d.selecting is None && d.painters is None)
}
