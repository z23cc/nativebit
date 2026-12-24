///|
fn card_pose(
  angle : Double,
  depth~ : Double = 0,
  show~ : Bool = false,
) -> @engine.Pose {
  { x: 0, y: angle, z: 0, depth, show_back: show, }
}

///|
test "depth emits a bounded pair after filters and validates both records" {
  let (s, parent, id) = direct_ext_scene()
  assert_true(s.set_perspective(parent, 400))
  assert_true(s.set_pose(id, Some(card_pose(24))))
  assert_true(s.set_group(id, @engine.Group::new(filters=[Invert(1)])))
  let (base, side, caps) = fill_frame(s, scale=2)
  let (_, decoded) = @engine.decode_sidecar_ext(base, side, caps)
  guard decoded.unwrap().entries is [Group(_, g)] else { fail("missing group") }
  assert_eq(g[2], 160)
  assert_eq(g[3], 80)
  let at = side.length() - 64
  assert_eq(side[at + 4].to_uint(), 5U)
  assert_eq(side[at + 36].to_uint(), 6U)
  for (off, value) in [(4, 97U), (36, 4U), (8, 0x7FC00000U), (48, 0U), (52, 1U)] {
    let bad = side.copy()
    bad.unsafe_write_uint32_le(at + off, value)
    let mut refused = false
    ignore(@engine.decode_sidecar_ext(base, bad, caps)) catch {
      _ => refused = true
    }
    assert_true(refused)
  }
}

///|
test "perspective inverse and accepted visibility survive retry and a flat host" {
  let (s, parent, id) = direct_ext_scene()
  assert_true(s.set_perspective(parent, 500))
  assert_true(s.set_pose(id, Some({ ..card_pose(35), x: 9, z: 12, })))
  direct_ext_frame(s, 0, Accepted)
  let shown = s.accepted_node(id).unwrap()
  for x in [10.0F, 40.0F, 65.0F] {
    let (px, py) = shown.window_point(x, 22)
    let (u, v) = shown.local_point(px, py)
    assert_true((u - x).abs() < 0.001 && (v - 22).abs() < 0.001)
    assert_true(shown.contains(px, py))
  }
  assert_true(shown.window_rect().w != 80)
  assert_true(s.set_pose(id, Some(card_pose(180))))
  direct_ext_frame(s, 1, Retry)
  assert_eq(s.accepted_node(id).unwrap(), shown)
  direct_ext_frame(s, 2, Accepted)
  assert_true(s.accepted_node(id).unwrap().visible_rect() is None)
  direct_ext_frame(s, 3, Accepted, caps=0)
  assert_eq(s.accepted_node(id).unwrap().window_rect().w, 80)
  for pose in [card_pose(0, depth=500), card_pose(45, depth=495)] {
    s.set_pose(id, Some(pose)) |> ignore
    direct_ext_frame(s, 4, Accepted)
    assert_true(s.accepted_node(id).unwrap().visible_rect() is None)
  }
  s.set_pose(id, Some(card_pose(180, show=true))) |> ignore
  direct_ext_frame(s, 5, Accepted)
  assert_eq(s.accepted_node(id).unwrap().window_point(10, 20).0, 70)
}

///|
test "path hit follows the projected group" {
  let (s, parent, id) = direct_ext_scene()
  let mask = @engine.PathClip::new([[(0, 0), (0.5, 0), (0.5, 1), (0, 1)]])
  assert_true(s.set_group(id, @engine.Group::new(mask~)))
  assert_true(s.set_perspective(parent, 500))
  assert_true(s.set_pose(id, Some(card_pose(180, show=true))))
  direct_ext_frame(s, 0, Accepted)
  let shown = s.accepted_node(id).unwrap()
  assert_true(shown.contains(70, 20))
  assert_false(shown.contains(10, 20))
}
