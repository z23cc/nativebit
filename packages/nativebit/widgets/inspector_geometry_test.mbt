///|
fn geometry_node(idx : Int32, r : @nb.Rect) -> @engine.InspectorNode {
  {
    ..insp_node(idx, if idx == 0 { 0 } else { 1 }, ""),
    parent_idx: if idx == 0 {
      -1
    } else {
      0
    },
    layout_rect: r,
    presented_rect: r,
    clip_rect: r,
  }
}

///|
fn geometry_snapshot(n~ : Int32 = 2) -> @engine.InspectorSnapshot {
  let s = insp_snapshot(1U, n)
  s.nodes[0] = geometry_node(0, @nb.Rect::new(40.0, 20.0, 400.0, 200.0))
  s.nodes[1] = {
    ..geometry_node(537, @nb.Rect::new(60.0, 30.0, 40.0, 20.0)),
    presented_rect: @nb.Rect::new(280.0, 100.0, 80.0, 60.0),
    clip_rect: @nb.Rect::new(280.0, 100.0, 60.0, 60.0),
  }
  s
}

///|
test "inspector_geometry distinguishes waiting and empty snapshots" {
  let waiting = @widgets.inspector_geometry_layout(None, 0, 200.0, 150.0)
  assert_false(waiting.has_snapshot)
  assert_false(waiting.has_selection)
  let s = insp_snapshot(1U, 0)
  let empty = @widgets.inspector_geometry_layout(Some(s), 0, 200.0, 150.0)
  assert_true(empty.has_snapshot)
  assert_false(empty.has_selection)
  assert_eq((empty.viewport_w, empty.viewport_h, empty.scale), (0.0, 0.0, 0.0))
  assert_eq(@widgets.inspector_geometry_pick(s, empty, 0.0, 0.0), None)
  assert_eq(
    @widgets.inspector_geometry_pick(geometry_snapshot(), waiting, 0.0, 0.0),
    None,
  )
}

///|
test "inspector_geometry fits landscape and portrait roots and clamps selection" {
  let s = geometry_snapshot()
  let last = @widgets.inspector_geometry_layout(Some(s), 99, 200.0, 150.0)
  assert_true(last.has_selection)
  assert_eq(last.scene_viewport, s.nodes[0].layout_rect)
  assert_eq((last.viewport_w, last.viewport_h, last.scale), (200.0, 100.0, 0.5))
  assert_eq(last.layout_rect, Some(@nb.Rect::new(10.0, 5.0, 20.0, 10.0)))
  assert_eq(last.presented_rect, Some(@nb.Rect::new(120.0, 40.0, 40.0, 30.0)))
  assert_eq(last.clip_rect, Some(@nb.Rect::new(120.0, 40.0, 30.0, 30.0)))
  s.nodes[0] = geometry_node(0, @nb.Rect::new(-30.0, 10.0, 200.0, 400.0))
  let first = @widgets.inspector_geometry_layout(Some(s), -1, 200.0, 100.0)
  assert_eq(
    (first.viewport_w, first.viewport_h, first.scale),
    (50.0, 100.0, 0.25),
  )
  assert_eq(first.layout_rect, Some(@nb.Rect::new(0.0, 0.0, 50.0, 100.0)))
}

///|
test "inspector_geometry falls back to the union of layout and presented bounds" {
  let s = geometry_snapshot(n=3)
  s.nodes[0] = geometry_node(0, @nb.Rect::zero())
  s.nodes[2] = geometry_node(2, @nb.Rect::new(-40.0, 10.0, 80.0, 50.0))
  let g = @widgets.inspector_geometry_layout(Some(s), 1, 200.0, 100.0)
  assert_eq(g.scene_viewport, @nb.Rect::new(-40.0, 10.0, 400.0, 150.0))
  assert_eq((g.viewport_w, g.viewport_h), (200.0, 75.0))
  assert_eq(g.layout_rect, Some(@nb.Rect::new(50.0, 10.0, 20.0, 10.0)))
}

///|
test "inspector_geometry floors tiny outlines but omits empty and invalid rectangles" {
  let nan : Float = 0.0 / 0.0
  let inf : Float = 1.0 / 0.0
  let s = geometry_snapshot()
  s.nodes[1] = {
    ..s.nodes[1],
    layout_rect: @nb.Rect::new(50.0, 30.0, 0.25, 1.0),
    presented_rect: @nb.Rect::zero(),
    clip_rect: @nb.Rect::new(50.0, 30.0, -1.0, 10.0),
  }
  let g = @widgets.inspector_geometry_layout(Some(s), 1, 200.0, 100.0)
  assert_eq(g.layout_rect, Some(@nb.Rect::new(5.0, 5.0, 2.0, 2.0)))
  assert_eq(g.presented_rect, None)
  assert_eq(g.clip_rect, None)
  let invalid_widths : Array[Float] = [0.0, -1.0, nan, inf]
  for w in invalid_widths {
    let no_space = @widgets.inspector_geometry_layout(Some(s), 1, w, 100.0)
    assert_true(no_space.has_snapshot && !no_space.has_selection)
    assert_eq(no_space.scale, 0.0)
    assert_eq(@widgets.inspector_geometry_pick(s, no_space, 0.0, 0.0), None)
  }
  s.nodes[0] = geometry_node(0, @nb.Rect::new(0.0, 0.0, nan, 100.0))
  s.nodes[1] = geometry_node(1, @nb.Rect::new(0.0, 0.0, 100.0, inf))
  let invalid = @widgets.inspector_geometry_layout(Some(s), 1, 200.0, 100.0)
  assert_false(invalid.has_selection)
  assert_eq(invalid.scene_viewport, @nb.Rect::zero())
  assert_eq(invalid.layout_rect, None)
}

///|
test "inspector_geometry maps a presented hit to the array index through both clips and disabled overlays" {
  let s = geometry_snapshot(n=4)
  s.nodes[1] = { ..s.nodes[1], rounded_clip: true, rclip_len: 1, }
  s.rclip_floats.append([280.0, 100.0, 80.0, 60.0, 20.0, 20.0, 20.0, 20.0])
  let overlay = s.nodes[1].presented_rect
  s.nodes[2] = { ..geometry_node(2, overlay), exiting: true, }
  s.nodes[3] = { ..geometry_node(3, overlay), inert: true, }
  let g = @widgets.inspector_geometry_layout(Some(s), 0, 200.0, 150.0)
  assert_eq(s.pick_node_at(320.0, 130.0).idx, 537)
  assert_eq(@widgets.inspector_geometry_pick(s, g, 140.0, 55.0), Some(1))
  // Outside the rectangular clip, in the rounded corner, and in the old layout.
  assert_eq(@widgets.inspector_geometry_pick(s, g, 155.0, 55.0), Some(0))
  assert_eq(@widgets.inspector_geometry_pick(s, g, 121.0, 41.0), Some(0))
  assert_eq(@widgets.inspector_geometry_pick(s, g, 20.0, 10.0), Some(0))
}

///|
test "inspector_geometry returns no pick for uncovered, non-finite, or out-of-bounds points" {
  let s = geometry_snapshot()
  let g = @widgets.inspector_geometry_layout(Some(s), 1, 200.0, 150.0)
  let nan : Float = 0.0 / 0.0
  let inf : Float = 1.0 / 0.0
  // Even with node 0 covering (0, 0), non-finite and out-of-bounds points must not pick.
  assert_eq(@widgets.inspector_geometry_pick(s, g, nan, 55.0), None)
  assert_eq(@widgets.inspector_geometry_pick(s, g, 140.0, nan), None)
  assert_eq(@widgets.inspector_geometry_pick(s, g, inf, 55.0), None)
  assert_eq(@widgets.inspector_geometry_pick(s, g, -1.0, 55.0), None)
  assert_eq(@widgets.inspector_geometry_pick(s, g, 201.0, 55.0), None)
  s.nodes[0] = { ..s.nodes[0], inert: true, }
  assert_eq(@widgets.inspector_geometry_pick(s, g, 80.0, 55.0), None)
}

///|
let geometry_key = 0x1A6UL

///|
let geometry_viewport_key : UInt64 = part_key_of(geometry_key, 0x56504F52UL)

///|
test "inspector_geometry mounts once across waiting, populated and empty snapshots" {
  let f = fx()
  let snap : @signal.Signal[@engine.InspectorSnapshot?] = f.scope.signal(None)
  let selected = f.scope.signal(1)
  f.ui.inspector_geometry(
    f.scope,
    f.root,
    geometry_key,
    () => snap.get(),
    selected~,
  )
  |> ignore
  f.frame()
  assert_true(f.key_rect(geometry_viewport_key).is_empty())
  snap.set(Some(geometry_snapshot()))
  f.frame()
  assert_false(f.key_rect(geometry_viewport_key).is_empty())
  let count = f.scene().live_node_count()
  snap.set(Some(geometry_snapshot(n=200)))
  selected.set(199)
  f.frame()
  assert_eq(f.scene().live_node_count(), count)
  snap.set(Some(insp_snapshot(3U, 0)))
  f.frame()
  assert_true(f.key_rect(geometry_viewport_key).is_empty())
}

///|
test "inspector_geometry constrains the footprint on resize and repaints on palette changes" {
  let f = fx()
  let s = geometry_snapshot()
  let selected = f.scope.signal(1)
  f.driver.set_viewport(1280.0, 640.0)
  f.ui.inspector_geometry(
    f.scope,
    f.root,
    geometry_key,
    () => Some(s),
    selected~,
  )
  |> ignore
  f.frame()
  let wide = f.key_rect(geometry_key)
  let wide_vp = f.key_rect(geometry_viewport_key)
  assert_true(wide.w <= 390.0 && wide.h <= 210.0 && !wide.is_empty())
  f.driver.set_viewport(260.0, 640.0)
  f.frame()
  let narrow = f.key_rect(geometry_key)
  let vp = f.key_rect(geometry_viewport_key)
  assert_true(narrow.w <= 260.0 && narrow.w < wide.w && narrow.h <= 210.0)
  assert_true(!vp.is_empty() && vp.w < wide_vp.w && vp.h < wide_vp.h)
  assert_true(vp.x >= narrow.x && vp.x + vp.w <= narrow.x + narrow.w)
  assert_true(vp.y >= narrow.y && vp.y + vp.h <= narrow.y + narrow.h)
  let layouts = f.driver.layout_runs()
  let light = f.driver.staged_packet_digest()
  f.ui.set_palette(@widgets.Palette::dark())
  f.frame()
  assert_true(f.driver.staged_packet_digest() != light)
  assert_eq(f.driver.layout_runs(), layouts)
}

///|
test "inspector_geometry commits a pick only on release inside the viewport" {
  let f = fx()
  let s = geometry_snapshot()
  let selected = f.scope.signal(0)
  f.ui.inspector_geometry(
    f.scope,
    f.root,
    geometry_key,
    () => Some(s),
    selected~,
  )
  |> ignore
  f.frame()
  let vp = f.key_rect(geometry_viewport_key)
  let x = vp.x + vp.w * 0.7
  let y = vp.y + vp.h * 0.55
  f.driver.push_pointer(x, y, Down)
  assert_eq(selected.peek(), 0)
  f.driver.push_pointer(x, y, Up)
  f.frame()
  assert_eq(selected.peek(), 1)
  let root_x = vp.x + vp.w * 0.25
  f.driver.push_pointer(root_x, y, Down)
  f.driver.push_pointer(vp.x - 2.0, y, Up)
  f.frame()
  assert_eq(selected.peek(), 1)
  f.driver.push_pointer(root_x, y, Down)
  f.driver.push_pointer(root_x, y, Cancel)
  f.frame()
  assert_eq(selected.peek(), 1)
}
