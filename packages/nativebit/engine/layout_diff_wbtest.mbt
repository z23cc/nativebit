///|
fn diff_sample(seed : Int32, overlays : Bool) -> UInt32 raise {
  let mut state = seed
  let roll = (max : Int32) => {
    state = (state * 1664525 + 1013904223) & 0x7fffffff
    (state >> 8) % max
  }
  let scene = Scene::new()
  let nodes : Array[StableId] = []
  for i in 0..<20 {
    let st = LayoutStyle::default()
    let st = if roll(5) == 0 {
      st.with_grid([Content, Fraction(1), Fixed(20)])
    } else {
      st
    }
    let st = if roll(3) > 0 {
      st.with_w(Pt(Float::from_int(roll(127)) / 3))
    } else {
      st
    }
    let st = if roll(3) > 0 {
      st.with_h(Pt(Float::from_int(roll(111)) / 3))
    } else {
      st
    }
    // Draw before the record: compilers disagree on the order in which an update of a large
    // struct evaluates its fields. The golden bits need this one.
    let flex_grow = Float::from_int(roll(3))
    let flex_shrink = Float::from_int(roll(3))
    let gap = Float::from_int(roll(15)) / 3
    let pad_t = Float::from_int(roll(10)) / 3
    let margin_r = Float::from_int(roll(12) - 4) / 3
    let direction : FlexDirection = if roll(2) == 0 { Row } else { Column }
    let flex_wrap = roll(2) == 0
    let align_items = [AlignItems::Start, Center, End, Stretch][roll(4)]
    let justify_content = [JustifyContent::Start, Center, End, SpaceBetween][roll(
        4,
      )]
    let id = scene.create_box(i.to_uint64() + 1UL, {
      ..st,
      flex_grow,
      flex_shrink,
      gap,
      pad_t,
      margin_r,
      direction,
      flex_wrap,
      align_items,
      justify_content,
    })
    if i == 0 {
      assert_true(scene.set_root_node(id))
    } else {
      assert_true(scene.append_child(nodes[roll(i)], id))
    }
    nodes.push(id)
  }
  if overlays {
    for i, id in nodes {
      ignore(
        wrap_box(
          scene,
          id,
          100UL + i.to_uint64(),
          cull_fixed(500, 400).with_absolute(start=Pct(50), bottom=Pt(-4)),
        ),
      )
    }
  }
  let mut checksum = 0U
  scene.layout(302, 241, DeterministicMetricsShaper::new())
  for id in nodes {
    let r = scene.layout_rect(id).unwrap()
    for v in [r.x, r.y, r.w, r.h] {
      checksum = checksum * 16777619U + v.reinterpret_as_uint()
    }
  }
  checksum
}

///|
/// Golden bits captured on b97bb448 before combining the two flex passes.
test "fixed seed ordinary trees preserve all box bits, including with absolute children" {
  let mut checksum = 0U
  for seed in 0..<512 {
    let plain = diff_sample(seed, false)
    assert_eq(diff_sample(seed, true), plain, msg=seed.to_string())
    checksum = checksum * 16777619U + plain
  }
  assert_eq(checksum, 4033439411U)
}
