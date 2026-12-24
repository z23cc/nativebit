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
