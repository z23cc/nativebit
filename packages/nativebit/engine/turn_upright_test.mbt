///|
/// Where nothing is turned the numbers here are those of the engine before it had turns.
test "Tab on a zoomed page scrolls what is around it to the field, not to the page" {
  let arena = @engine.FrameArena::new()
  let root = arena.push_box(-1, 1UL, wheel_box(320.0, 260.0), None, -1, -1)
  let page = arena.push_box(
    root,
    2UL,
    { ..wheel_box(274.0, 352.0), margin_t: 22.0, },
    None,
    1,
    2,
    control_flags=@engine.ctrl_focusable,
  )
  arena.set_transform(
    page,
    {
      ..@engine.TransformStyle::default(),
      scale_x: 1.1,
      scale_y: 1.1,
      translate_y_pt: -5.0,
      zooms_text: true,
    },
    [],
  )
  arena.push_box(
    page,
    3UL,
    { ..wheel_box(120.0, 20.0), margin_t: 240.0, },
    None,
    1,
    3,
    control_flags=@engine.ctrl_focusable,
  )
  |> ignore
  arena.set_root(root)
  let scene = @engine.Scene::new()
  scene.reconcile_with_springs(arena)
  scene.sync_cold_after_reconcile(arena, @engine.StableId::invalid())
  scene.layout(320.0, 260.0, @engine.DeterministicMetricsShaper::new())
  let accept = () => {
    scene.sync_spring_targets(0UL)
    scene.evaluate_springs_and_xforms(0UL) |> ignore
    scene.encode_ext(320.0, 260.0, 1.0, clear(), turn_caps) |> ignore
    scene.on_submit_result_presented(Accepted, 320.0, 260.0)
  }
  accept()
  for _ in 0..<2 {
    scene.apply_tab_in_scope(false, 320.0, 260.0) |> ignore
    accept()
  }
  let field = scene.find_unique_by_key(3UL)
  assert_eq(scene.focused_id(), field)
  assert_eq(scene.scroll_offset(scene.root_id()).unwrap(), (0.0, 22.0))
  assert_true(scene.accepted_node(field).unwrap().visible_rect() is Some(_))
}

///|
test "assistive technology gets a row that a clip leaves out where the zoom puts it" {
  let scene = turn_scene([
    turn_box(-1, 400.0, 300.0),
    turn_box(0, 100.0, 100.0, top=100.0, left=100.0, clip=true),
    turn_box(1, 100.0, 200.0, xf=turned_by(0.0, scale=1.5, pivot=0.0)),
    turn_box(2, 50.0, 20.0, top=90.0, clip=true),
    turn_box(3, 50.0, 20.0),
  ])
  turn_frame(scene) |> ignore
  let row = scene.find_unique_by_key(5UL)
  let read = scene.collect_ax_scene_nodes().iter().find_first(n => n.id == row)
  assert_eq(
    read.unwrap().presented_rect,
    @nb.Rect::new(100.0, 235.0, 75.0, 30.0),
  )
}

///|
test "the edge of a clip belongs to a turned node, whatever is between the two" {
  for between in [false, true] {
    for angle in ([0.0, 90.0, 180.0, 270.0] : Array[Float]) {
      let radius : Float = if between { 1.0 } else { 0.0 }
      let scene = turn_scene([
        turn_box(-1, 400.0, 300.0),
        turn_box(0, 100.0, 100.0, top=100.0, left=100.0, clip=true),
        turn_box(
          1,
          140.0,
          140.0,
          top=-20.0,
          left=-20.0,
          clip=between,
          radius~,
          xf=turned_by(angle),
        ),
        turn_box(2, 140.0, 140.0),
      ])
      turn_frame(scene) |> ignore
      let node = scene.find_unique_by_key(4UL)
      // The left and the upper edge are in the clip, the other two are not.
      for
        at in (
          [
            (100.0, 150.0, true),
            (150.0, 100.0, true),
            (200.0, 150.0, false),
            (150.0, 200.0, false),
          ] : Array[(Float, Float, Bool)]) {
        assert_eq(
          scene.hit_test_accepted_ext(at.0, at.1) == node,
          at.2,
          msg="\{angle} at \{at.0},\{at.1}, round clip between: \{between}",
        )
      }
    }
  }
}
