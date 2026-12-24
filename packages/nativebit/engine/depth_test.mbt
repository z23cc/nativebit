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

///|
test "picture history follows accepted frames across retries, interruption, scale and device changes" {
  let (s, _, id) = direct_ext_scene()
  let frame = (
    page : UInt64,
    program : UInt32,
    scale : Float,
    result : @engine.SubmitResult,
  ) => {
    assert_true(
      s.set_picture_program(id, program, 31, page, 0.5, [80, 40, 0, scale]),
    )
    let (base, side, caps) = fill_frame(s, scale~)
    ignore(@engine.decode_sidecar_ext(base, side, caps))
    let at = side.length() - 64
    assert_eq(side[at + 4], b'\x07')
    let flags = side[at + 21].to_int()
    let dst = side[at + 22].to_int()
    s.on_submit_result_presented(result, 300, 200)
    (flags & 15, flags >> 4, dst)
  }
  assert_eq(frame(1, 1, 1, Accepted), (0, 0, 6))
  assert_eq(frame(2, 1, 1, Retry), (6, 6, 7))
  assert_eq(frame(3, 1, 1, Accepted), (6, 6, 7))
  assert_eq(frame(3, 1, 1, Accepted), (7, 6, 8))
  assert_eq(frame(4, 1, 1, Accepted), (8, 8, 6))
  assert_eq(frame(4, 1, 2, Accepted), (0, 0, 6))
  assert_eq(frame(4, 2, 2, Accepted), (0, 0, 6))
  assert_true(s.set_picture_program(id, 0, 0, 0, 0, []))
  assert_eq(frame(4, 2, 2, Accepted), (0, 0, 6))
}

///|
test "picture uniforms occupy at most eleven rows, before projection, and reject malformed packets" {
  let (s, p, id) = direct_ext_scene()
  assert_true(s.set_perspective(p, 500))
  assert_true(s.set_pose(id, Some(card_pose(10))))
  assert_false(s.set_picture_program(id, 4, 8, 0, 0, FixedArray::make(68, 0)))
  assert_false(s.set_picture_program(id, 4, 32, 0, 0, [80, 40, 0, 1]))
  assert_true(s.set_picture_program(id, 4, 31, 0, 0.5, FixedArray::make(64, 1)))
  let (base, side, caps) = fill_frame(s)
  ignore(@engine.decode_sidecar_ext(base, side, caps))
  let at = side.length() - 14 * 32
  assert_eq(side[at + 4].to_int(), 7)
  for
    (off, value) in [
      (8, 0U),
      (20, 0x6061fU),
      (24, 0x7fc00000U),
      (28, 68U),
      (28, 8U),
      (36, 9U),
      (40, 0x7f800000U),
      (380, 1U),
    ] {
    let bad = side.copy()
    bad.unsafe_write_uint32_le(at + off, value)
    let mut refused = false
    ignore(@engine.decode_sidecar_ext(base, bad, caps)) catch {
      _ => refused = true
    }
    assert_true(refused, msg="accepted change at \{off}")
  }
}

///|
test "retiring another history group keeps this group's last accepted picture" {
  let (s, other, id) = direct_ext_scene()
  assert_true(s.set_picture_program(other, 1, 4, 0, 1, [80, 40, 0, 1]))
  let frame = () => {
    assert_true(s.set_picture_program(id, 2, 4, 0, 1, [80, 40, 0, 1]))
    let (_, side, _) = fill_frame(s)
    s.on_submit_result_presented(Accepted, 300, 200)
    let at = side.length() - 64
    (side[at + 21].to_int() & 15, side[at + 22].to_int())
  }
  assert_eq(frame(), (0, 9))
  assert_true(s.set_picture_program(other, 0, 0, 0, 0, []))
  assert_eq(frame(), (9, 10))
}

///|
test "filter, path, picture and projection enclose a tone-mapped surface in order" {
  let (s, p, id) = direct_ext_scene()
  let mask = @engine.PathClip::new([[(0, 0), (1, 0), (0, 1)]])
  assert_true(s.set_group(id, @engine.Group::new(mask~, filters=[Invert(0.2)])))
  assert_true(s.set_perspective(p, 500))
  assert_true(s.set_pose(id, Some(card_pose(30))))
  assert_true(s.set_picture_program(id, 1, 1, 0, 1, [80, 40, 0, 1]))
  assert_true(
    s.set_node_surface(
      id,
      Some({
        surface: { id: 1U, gen: 1U, },
        fit: Stretch,
        straight_alpha: false,
      }),
    ),
  )
  assert_true(s.set_tone(id, -2, Reinhard))
  let (base, side, caps) = fill_frame(s)
  ignore(@engine.decode_sidecar_ext(base, side, caps))
  let off = side.length() - 288
  assert_eq(Array::makei(9, i => side[off + 32 * i + 4].to_int()), [
    3, 4, 4, 4, 7, 8, 5, 6, 9,
  ])
  for
    order in [
      [1, 2, 3, 0, 4, 5, 6, 7],
      [0, 4, 5, 1, 2, 3, 6, 7],
      [0, 1, 2, 3, 6, 7, 4, 5],
      [8, 0, 1, 2, 3, 4, 5, 6, 7],
    ] {
    let bad = side.copy()
    for i, j in order {
      for k in 0..<32 {
        bad[off + i * 32 + k] = side[off + j * 32 + k]
      }
    }
    let mut refused = false
    ignore(@engine.decode_sidecar_ext(base, bad, caps)) catch {
      _ => refused = true
    }
    assert_true(refused)
  }
}
