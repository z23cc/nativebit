///|
test "radius steps scale with density and touch controls are at least 44 points" {
  let touch = @widgets.Metrics::touch()
  assert_true(touch.control_h() >= 44.0)
  for m in [@widgets.Metrics::compact(), @widgets.Metrics::regular(), touch] {
    assert_eq(m.radius(Square), 0.0)
    assert_true(m.radius(Sm) > 0.0 && m.radius(Sm) < m.radius(Md))
    assert_eq(m.radius(Md), m.radius_pt)
    assert_true(m.radius(Md) < m.radius(Lg) && m.radius(Lg) < m.radius(Pill))
    assert_eq(m.radius(Pill), m.control_h() * 0.5)
  }
}

///|
test "a derived theme reacts to both channels of its parent" {
  let f = fx()
  let child = f.ui.with_theme(f.scope.child(), () => f.ui.theme())
  f.frame()
  let dark = @widgets.Palette::dark()
  let compact = @widgets.Metrics::compact()
  f.ui.set_theme(@widgets.Theme::new(dark, @widgets.Metrics::regular()))
  f.frame()
  assert_eq(child.theme().palette, dark)
  f.ui.set_theme(@widgets.Theme::new(dark, compact))
  f.frame()
  assert_eq(child.theme().metrics, compact)
  assert_eq(child.theme().palette, dark)
}

///|
test "scoped theme repaints and resizes only its button and releases its bindings" {
  let f = fx()
  let light = @widgets.Palette::light()
  let dark = @widgets.Palette::dark()
  let regular = @widgets.Metrics::regular()
  let touch = @widgets.Metrics::touch()
  let source = f.scope.signal(@widgets.Theme::new(light, regular))
  let parent = f.ui.button(f.scope, f.root, 2UL, () => "Parent", () => ())
  f.frame()
  let graph = f.scope.graph()
  let subs = graph.live_subscriptions()
  let scopes = graph.live_scopes()
  let nodes = f.scene().live_node_count()
  let scope = f.scope.child()
  let child = f.ui.with_theme(scope, () => source.get())
  let button = child.button(scope, f.root, 3UL, () => "Child", () => ())
  f.frame()
  let id = button.id()
  let layouts = f.driver.layout_runs()
  assert_eq(f.scene().resolved_paint(id).unwrap().bg, light.bg_elevated)
  assert_eq(f.key_rect(3UL).h, regular.control_h())

  source.set(@widgets.Theme::new(dark, regular))
  f.frame()
  assert_eq(f.scene().find_unique_by_key(3UL), id)
  assert_eq(f.scene().resolved_paint(id).unwrap().bg, dark.bg_elevated)
  assert_eq(
    f.scene().resolved_paint(parent.id()).unwrap().bg,
    light.bg_elevated,
  )
  assert_eq(f.driver.layout_runs(), layouts)

  source.set(@widgets.Theme::new(dark, touch))
  f.frame()
  assert_eq(f.scene().find_unique_by_key(3UL), id)
  assert_eq(f.key_rect(3UL).h, touch.control_h())
  assert_eq(f.key_rect(2UL).h, regular.control_h())
  assert_eq(f.ui.theme(), @widgets.Theme::new(light, regular))

  f.ui.set_theme(@widgets.Theme::new(light, @widgets.Metrics::compact()))
  f.frame()
  assert_eq(child.theme(), source.get())
  scope.dispose()
  source.set(@widgets.Theme::new(light, regular))
  f.frame()
  assert_false(button.is_alive())
  assert_true(parent.is_alive())
  assert_eq(f.scene().live_node_count(), nodes)
  assert_eq(graph.live_subscriptions(), subs)
  assert_eq(graph.live_scopes(), scopes)
}
