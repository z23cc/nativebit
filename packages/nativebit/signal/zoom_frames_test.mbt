///|
/// A box laid out right of the 300 pt window, which a state delta moves back into it.
fn moved_in(
  ext : @signal.WorkbenchExt,
  root : @signal.NodeHandle,
) -> @signal.NodeHandle {
  let node = @signal.NodeHandle::box(root.scope(), ext.driver().scene(), 2UL, layout={
    ..zoom_box(100.0, 60.0),
    margin_l: 360.0,
  })
  root.append(node) |> ignore
  ext.bind_transform(node, () => @engine.TransformStyle::default(), deltas=[
    {
      mask: @engine.StateMask::none(),
      patch: @engine.TransformPatch::new().translate(-300.0, 0.0),
    },
  ])
  node
}

///|
test "where a node settles follows its state deltas" {
  let d = @signal.SceneDriver::new(@signal.Graph::new())
  let root = d.mount_root(1UL, layout=zoom_box(300.0, 300.0)).unwrap()
  let ext = @signal.WorkbenchExt::new(d)
  assert_true(ext.install())
  let node = moved_in(ext, root)
  d.frame_ext(
    @engine.DeterministicMetricsShaper::new(),
    viewport_w=300.0,
    viewport_h=300.0,
  )
  |> ignore
  assert_eq(ext.presented_rect(node).unwrap().x, 60.0)
  assert_eq(d.scene().window_rect(node.id()).unwrap().x, 60.0)
  assert_true(d.scene().in_view(node.id(), 300.0, 300.0))
}

///|
test "a picture that a state delta moves into the window loads" {
  let (d, root, _, images, _) = image_window()
  let node = moved_in(d.surface_ext(), root)
  let status = d.bind_image(node, () => Data("img", png(8, 4)))
  settle_image(d)
  assert_eq(images.decode_count(), 1)
  assert_true(status() is Shown(_))
}

///|
test "a press outside counts against where the anchor is shown, not where it goes" {
  let f = zoom_fx(() => (1.0, 0.0, 0.0))
  let trigger = f.add(30UL, zoom_box(40.0, 20.0))
  f.ext.set_springs(f.page, [
    @engine.SpringSpec::new(TranslateX, @engine.SpringConfig::snappy()),
  ])
  |> ignore
  f.driver.show_layer(
    f.scope,
    () => true,
    @signal.LayerSpec::new(
      31UL,
      anchor_key=30UL,
      placement=BottomStart,
      gap_pt=4.0,
      dismiss_on_outside=true,
    ),
    (_, mount) => mount.write_layout(zoom_box(30.0, 10.0)) |> ignore,
  )
  |> ignore
  f.driver.set_frame_time_ns(1_000_000_000UL)
  f.frame()
  let scene = f.driver.scene()
  scene.set_node_zoom(f.page.id(), 2.0, 160.0, 0.0) |> ignore
  f.driver.set_frame_time_ns(1_008_000_000UL)
  f.frame()
  // The layer is placed for where the anchor will be. The spring has hardly moved it yet.
  let shown = scene.presented_rect(trigger.id()).unwrap()
  assert_eq(scene.window_rect(trigger.id()).unwrap().x, 200.0)
  assert_true(shown.x + shown.w < 200.0)
  assert_true(
    scene.check_outside_click_accepted(205.0, 35.0) is DismissOutside(_, _, _),
  )
  assert_true(
    scene.check_outside_click_accepted(shown.x + 5.0, shown.y + 5.0)
    is InsideOverlay,
  )
}
