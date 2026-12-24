///|
test "scroll drives poses in depth order with matching hits and AX even under reduced motion" {
  let c = scroll_case()
  c.ext.set_host_caps(@engine.host_cap_all)
  let s = c.d.scene
  assert_true(s.set_perspective(s.root_id(), 600))
  let link = c.ext
    .scroll_value(
      c.d.root_scope,
      c.scroll,
      Offset,
      input=(0, 180),
      output=(0, 180),
    )
    .unwrap()
  assert_true(
    link.bind_pose(c.header, a => {
      x: 0,
      y: a,
      z: 0,
      depth: if a == 0 {
        -30
      } else {
        10
      },
      show_back: false,
    }),
  )
  let hit = () => s.hit_test_accepted_ext(100, 30, require_action=false)
  c.draw(scale=2)
  assert_true(hit() != c.header.id())
  c.ext.set_reduced_motion(true)
  c.scroll.set_offset(0, 50)
  c.draw(scale=2)
  assert_true(hit() == c.header.id())
  let b = c.ext.presented_rect(c.header).unwrap()
  assert_true(b.w < 170)
  assert_true(
    c.d.ax_records().unwrap().0.any(r => {
      r.packed_id == engine_pack(c.header.id()) && (r.rect.w - b.w).abs() < 0.01
    }),
  )
  c.scroll.set_offset(0, 180)
  c.draw(scale=2)
  assert_true(hit() != c.header.id())
}

///|
test "under reduced motion a flip fades for 100 ms and then stops" {
  let d = SceneDriver::new(Graph::new(), viewport_w=200, viewport_h=200)
  let mut now = 1000000000UL
  let ext = WorkbenchExt::new(d, host_caps=@engine.host_cap_all, clock=() => now)
  ext.install() |> ignore
  ext.set_reduced_motion(true)
  let root = d.mount_root(1).unwrap()
  let face = NodeHandle::box(
    root.scope().child(),
    d.scene,
    2,
    layout=@engine.LayoutStyle::default().with_w(Pt(80)).with_h(Pt(80)),
    paint={ ..@engine.PaintStyle::default(), bg: @nb.Color::rgb(10, 90, 150), },
  )
  assert_true(root.append(face))
  assert_true(d.scene.set_perspective(root.id(), 500))
  let v = ext.motion_value(root.scope(), 0).unwrap()
  assert_true(
    v.bind_pose(face, a => { x: 0, y: a, z: 0, depth: 0, show_back: false, }),
  )
  let draw = () => {
    d.scene.mark_dirty(@engine.dirty_paint)
    guard d.begin_frame_ext(
        200,
        200,
        1,
        @nb.Color::transparent(),
        @engine.DeterministicMetricsShaper::new(),
      )
      is Staged(_) else {
      fail("no frame")
    }
    let bytes = d.staged_ext_packet().unwrap().base
    let q = @engine.decode_packet(bytes).quads
    d.on_submit_result_ext(Accepted)
    if q.is_empty() {
      0U
    } else {
      q[0].fill.to_uint() >> 24
    }
  }
  assert_eq(draw(), 255U)
  assert_true(v.to(180, Timed(500, Linear)))
  assert_eq(draw(), 255U)
  now += 50000000UL
  assert_true(draw() is (127U..<=128U))
  now += 50000000UL
  assert_eq(draw(), 0U)
  assert_false(d.ext_needs_frame())
}
