///|
test "group fades in snapped pixels clamp to half each side; two levels resolve in order" {
  let (s, root, child) = direct_ext_scene()
  let inf : Float = 1.0 / 0.0
  let g = @engine.Group::new(
    opacity=0.5,
    left_pt=5,
    top_pt=inf,
    right_pt=500,
    bottom_pt=-6,
  )
  assert_true(s.set_group(child, g))
  let (base, side, caps) = fill_frame(s, scale=2)
  assert_eq(caps, @engine.host_cap_group)
  let (packet, decoded) = @engine.decode_sidecar_ext(base, side, caps)
  guard decoded.unwrap().entries is [Group(ord, p)] else {
    fail("missing group")
  }
  assert_true(
    packet.cmds[ord.reinterpret_as_int()] is PushClip(0, 0, 160, 80, _),
  )
  assert_eq(p, [0, 0, 160, 80, 10, 0, 80, 0, 0.5, 0])
  assert_eq(packet.quads.length(), 1)
  for
    (i, bits) in [
      (0, 0x7FC00000U),
      (2, 0U),
      (5, 0x7F800000U),
      (6, 0x43000000U),
      (8, 0x40000000U),
      (9, 1U),
    ] {
    let bad = side.copy()
    bad.unsafe_write_uint32_le(40 + i * 4, bits)
    let mut refused = false
    ignore(@engine.decode_sidecar_ext(base, bad, caps)) catch {
      InvalidEntryPayload(_) => refused = true
      _ => fail("wrong error")
    }
    assert_true(refused)
  }
  s.set_group(root, @engine.Group::new(top_pt=10)) |> ignore
  let (b, e, c) = fill_frame(s)
  let (_, d) = @engine.decode_sidecar_ext(b, e, c)
  guard d.unwrap().entries is [Group(_, fields), Group(_, _)] else {
    fail("nested layer")
  }
  assert_eq(fields[5], 10)
}

///|
test "neutral group and missing capability add no packet bytes" {
  let (s, _, child) = direct_ext_scene()
  let (b, _, _) = fill_frame(s)
  for
    (g, c) in [
      (@engine.Group::new(left_pt=8), 0U),
      (@engine.Group::new(opacity=2), @engine.host_cap_all),
    ] {
    s.set_group(child, g) |> ignore
    let (base, side, caps) = fill_frame(s, caps=c)
    assert_eq((base.length(), side.length(), caps), (b.length(), 0, 0U))
  }
  assert_false(s.needs_ext_encode())
}

///|
test "the 65th visible group falls back to normal painting" {
  let (s, root, _) = direct_ext_scene()
  let cards = Array::makei(65, i => {
    let card = s.create_box(
      (30 + i).to_uint64(),
      @engine.LayoutStyle::default().with_w(Pt(80)).with_h(Pt(2)),
      paint={ ..@engine.PaintStyle::default(), bg: fill_red, },
    )
    s.set_group(card, @engine.Group::new(bottom_pt=4)) |> ignore
    card
  })
  s.replace_children(root, cards) |> ignore
  let (base, side, caps) = fill_frame(s)
  let (packet, decoded) = @engine.decode_sidecar_ext(base, side, caps)
  assert_eq(decoded.unwrap().entries.length(), 64)
  assert_eq(packet.quads.length(), 65)
  s.on_submit_result_presented(Accepted, 300, 200)
  assert_eq(
    s.capture_inspector_snapshot(base, side, caps).skipped_effects,
    (1, 0, 0),
  )
  s.set_group(
    cards[64],
    @engine.Group::new(mask=@engine.PathClip::new([[(0, 0), (1, 0), (0, 1)]])),
  )
  |> ignore
  let (b, e, c) = fill_frame(s)
  let (packet, d) = @engine.decode_sidecar_ext(b, e, c)
  assert_eq(d.unwrap().entries.length(), 64)
  assert_eq(packet.quads.length(), 64)
  s.on_submit_result_presented(Accepted, 300, 200)
  assert_eq(s.capture_inspector_snapshot(b, e, c).skipped_effects, (0, 0, 1))
  assert_false(
    s.hit_test_accepted_ext(2, 129, require_action=false) == cards[64],
  )
}

///|
test "color programs share a picture draw and validate the owner, operation and mode" {
  let (s, _, node) = direct_ext_scene()
  s.set_node_surface(
    node,
    Some({ surface: { id: 1U, gen: 1U, }, fit: Stretch, straight_alpha: true, }),
  )
  |> ignore
  s.set_group(
    node,
    @engine.Group::new(filters=[Grayscale(0.3), Hue(80), Opacity(0.8)]),
  )
  |> ignore
  let (base, side, caps) = fill_frame(s)
  let (_, decoded) = @engine.decode_sidecar_ext(base, side, caps)
  assert_true(decoded.unwrap().entries is [SurfaceQuad(_, _, _, _, _)])
  assert_eq(side.length(), 32 + 48 + 3 * 32)
  for (offset, v) in [(0, 15U), (8, 9U), (12, 1U), (20, 0x7fc00000U)] {
    let bad = side.copy()
    bad.unsafe_write_uint32_le(80 + offset, v)
    let mut refused = false
    ignore(@engine.decode_sidecar_ext(base, bad, caps)) catch {
      InvalidEntryPayload(_) => refused = true
      _ => fail("wrong error")
    }
    assert_true(refused)
  }
  let (plain, ext, c) = fill_frame(
    s,
    caps=@engine.host_cap_group | @engine.host_cap_visual,
  )
  ignore(@engine.decode_sidecar_ext(plain, ext, c))
  assert_eq(c, 0U)
}

///|
test "unavailable, neutral and excessive programs leave plain content visible" {
  let (s, _, child) = direct_ext_scene()
  let inf : Float = 1.0 / 0.0
  for
    (group, caps) in [
      (
        @engine.Group::new(filters=[Blur(51)], blend=Multiply),
        @engine.host_cap_all,
      ),
      (
        @engine.Group::new(filters=[Brightness(1), Invert(0), Hue(360), Blur(0)]),
        @engine.host_cap_all,
      ),
      (@engine.Group::new(filters=[Hue(inf)]), @engine.host_cap_all),
      (@engine.Group::new(filters=[Blur(1)]), @engine.host_cap_group),
      (
        @engine.Group::new(filters=Array::make(9, Contrast(1.25))),
        @engine.host_cap_all,
      ),
    ] {
    s.set_group(child, group) |> ignore
    let (base, side, c) = fill_frame(s, scale=2, caps~)
    let (packet, _) = @engine.decode_sidecar_ext(base, side, c)
    assert_eq(packet.quads.length(), 1)
    assert_eq(c, 0U)
  }
}

///|
test "drop shadow and blur resolve in order and reject inconsistent blend modes" {
  let (s, _, child) = direct_ext_scene()
  s.set_group(
    child,
    @engine.Group::new(
      filters=[Blur(1), DropShadow(@engine.Shadow::new(fill_red, blur_pt=3))],
      blend=Screen,
    ),
  )
  |> ignore
  let (b, ext, caps) = fill_frame(s)
  let (_, d) = @engine.decode_sidecar_ext(b, ext, caps)
  assert_true(d.unwrap().entries is [Group(_, _)])
  let bad = ext.copy()
  bad.unsafe_write_uint32_le(124, 3U)
  let mut refused = false
  ignore(@engine.decode_sidecar_ext(b, bad, caps)) catch {
    InvalidEntryPayload(_) => refused = true
    _ => fail("wrong error")
  }
  assert_true(refused)
}

///|
test "path clips follow the visible frame across rejection and close on fallback" {
  let (scene, root, child) = direct_ext_scene()
  let mask = @engine.PathClip::new([[(0, 0), (0.2, 0), (0, 0.2)]])
  scene.set_group(root, @engine.Group::new(mask~)) |> ignore
  let hit = (x, y) => {
    scene.hit_test_accepted_ext(x, y, require_action=false) == child
  }
  direct_ext_frame(scene, 1, Accepted)
  assert_true(hit(5, 5))
  assert_false(hit(50, 25))
  scene.set_group(root, @engine.Group::new(mask=@engine.PathClip::new([])))
  |> ignore
  direct_ext_frame(scene, 2, Retry)
  assert_true(hit(5, 5))
  direct_ext_frame(scene, 3, Accepted)
  assert_false(hit(5, 5))
  scene.set_group(root, @engine.Group::new(mask~)) |> ignore
  direct_ext_frame(scene, 4, Accepted, caps=0)
  assert_false(hit(5, 5))
}

///|
test "nonzero and even-odd masks close open contours and reject bad vertices" {
  let (s, _, id) = direct_ext_scene()
  let contour : Array[(Float, Float)] = [(0, 0), (1, 0), (1, 1), (0, 1)]
  for odd in [true, false] {
    s.set_group(
      id,
      @engine.Group::new(
        mask=@engine.PathClip::new([contour, contour], even_odd=odd),
      ),
    )
    |> ignore
    direct_ext_frame(s, 1, Accepted)
    assert_eq(s.hit_test_accepted_ext(40, 20, require_action=false) == id, !odd)
    let (b, e, c) = fill_frame(s)
    let (_, d) = @engine.decode_sidecar_ext(b, e, c)
    assert_true(d.unwrap().entries is [Group(_, _)])
    for
      (offset, value) in [
        (48, Float::reinterpret_as_uint(8193.0)),
        (e.length() - 4, 0x7fc00000U),
      ] {
      let bad = e.copy()
      bad.unsafe_write_uint32_le(offset, value)
      let mut refused = false
      ignore(@engine.decode_sidecar_ext(b, bad, c)) catch {
        InvalidEntryPayload(_) => refused = true
        _ => fail("wrong error")
      }
      assert_true(refused)
    }
  }
}

///|
test "nested paths intersect in their own coordinate spaces" {
  let (s, root, child) = direct_ext_scene()
  let left = @engine.PathClip::new([[(0, 0), (0.2, 0), (0.2, 1), (0, 1)]])
  let top = @engine.PathClip::new([[(0, 0), (1, 0), (1, 0.5), (0, 0.5)]])
  s.set_group(root, @engine.Group::new(mask=left)) |> ignore
  s.set_group(child, @engine.Group::new(mask=top)) |> ignore
  direct_ext_frame(s, 1, Accepted)
  let hit = (x, y) => {
    s.hit_test_accepted_ext(x, y, require_action=false) == child
  }
  assert_true(hit(10, 10))
  assert_false(hit(10, 30))
  assert_false(hit(70, 10))
}
