///|
test "inset focus rings follow opaque descendants inside the clip and do not scroll" {
  let color = @nb.Color::rgb(212, 10, 30)
  for clipped in [true, false] {
    let scene = Scene::new()
    let layout = cull_fixed(64, 64)
    let root = scene.create_box(
      1UL,
      if clipped {
        { ..layout, overflow: Clip, }
      } else {
        layout
      },
    )
    let row = scene.create_box(2UL, cull_fixed(64, 96), paint=cull_fill())
    assert_true(scene.set_root_node(root))
    assert_true(scene.append_child(root, row))
    assert_true(
      scene.set_style_deltas(root, [
        {
          mask: StateMask::focus_visible(),
          patch: patch().outline(2, color, offset_pt=-2),
        },
      ]),
    )
    scene.focused_node = root
    scene.focus_visible = true
    assert_true(scene.sync_slot_state_and_resolve(root.idx))
    scene.layout(64, 64, DeterministicMetricsShaper::new())
    if clipped {
      scene.set_scroll_offset(root, 0, 12)
    }
    let f = cull_read_all(scene)
    assert_eq(f.quads.length(), 2)
    assert_eq(f.quads[1].border, color)
    assert_eq(f.quads[1].y, 0.0)
    if clipped {
      assert_eq(f.quads[0].y, -12.0)
      assert_true(f.cmds.last() is Some(PopClip))
    }
  }
}
