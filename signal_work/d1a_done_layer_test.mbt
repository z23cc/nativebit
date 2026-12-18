///|
test "帧内换层 (D1c done): a command completion that opens a layer commits, lays out and focuses it in that frame" {
  let driver = @signal.SceneDriver::new(@signal.Graph::new())
  let main = driver
    .mount_layered_root(
      1UL,
      layout=@engine.LayoutStyle::default().with_w(Pt(400.0)).with_h(Pt(300.0)),
    )
    .unwrap()
  let work = @signal_work.FrameWork::install(driver).unwrap()
  let scope = driver.root_scope()
  let scene = driver.scene()
  let layout = @engine.LayoutStyle::default()
    .with_w(Pt(100.0))
    .with_h(Pt(100.0))
  let scroll = @signal.NodeHandle::box(scope, scene, 11UL, layout={
    ..layout,
    overflow: Clip,
  })
  assert_true(main.append(scroll))
  assert_true(
    scroll.append(
      @signal.NodeHandle::box(scope, scene, 12UL, layout={
        ..layout.with_w(Pt(200.0)).with_h(Pt(200.0)),
        flex_shrink: 0.0,
      }),
    ),
  )
  let open = scope.signal(false)
  let inner : Ref[@signal.NodeHandle?] = Ref(None)
  assert_true(
    driver.show_layer(
      scope,
      () => open.get(),
      @signal.LayerSpec::new(0xB00UL, modal=true, autofocus=true),
      (s, m) => {
        let b = @signal.NodeHandle::box(s, scene, 0xB01UL, layout~)
        m.append(b) |> ignore
        scene.set_control_flags(b.id(), @engine.ctrl_focusable) |> ignore
        inner.val = Some(b)
      },
    ),
  )
  let shaper = @engine.DeterministicMetricsShaper::new()
  let color = @nb.Color::rgb(0, 0, 0)
  assert_true(
    driver.frame(shaper, viewport_w=400.0, viewport_h=300.0) is Staged(_),
  )
  assert_true(work.scroll_to(scope, 11UL, 50.0, _ => open.set(true)))
  // The scroll lands after layout; its result is delivered at the next frame start.
  assert_true(driver.begin_frame(400.0, 300.0, 1.0, color, shaper) is Staged(_))
  driver.on_submit_result(Accepted)
  assert_false(open.peek())
  assert_true(driver.begin_frame(400.0, 300.0, 1.0, color, shaper) is Staged(_))
  assert_true(open.peek())
  let b = inner.val.unwrap()
  assert_true(scene.layer_index_of(b.id()) > 0)
  assert_eq(scene.focused_id(), b.id())
  let r = scene.abs_rect(b.id()).unwrap()
  assert_eq((r.x, r.y), (150.0, 100.0))
}
