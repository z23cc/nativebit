///|
test "g4 responsive card" {
  let (s, _, card) = direct_ext_scene()
  let st = @engine.LayoutStyle::default().with_w(Pct(50)).with_aspect(2)
  s.set_layout(card, st) |> ignore
  direct_ext_frame(s, 1, Accepted)
  let r = s.layout_rect(card).unwrap()
  assert_eq(r.w, 150)
  assert_eq(r.h, 75)
}

///|
test "g5 waveform" {
  let (s, _, wave) = direct_ext_scene()
  let st = @engine.LayoutStyle::default()
    .with_w(Pt(80))
    .with_measure((w, _, _, ah) => (80, (w.unwrap_or(0) / 4 + 6).min(ah)))
  s.set_layout(wave, st) |> ignore
  direct_ext_frame(s, 1, Accepted)
  assert_eq(s.layout_rect(wave).unwrap().h, 26)
}

///|
test "aspect follows Chromium flex sizing, both axes, stretch, grow and constraints" {
  // Chromium, 300 × 200 flex container, flex-shrink:0, min-size:0, border-box.
  let base = {
    ..@engine.LayoutStyle::default(),
    flex_shrink: 0,
    align_items: Start,
  }
  let st = base.with_aspect(2)
  let wide = st.with_w(Pt(100))
  let tall = st.with_h(Pt(40))
  let cases : Array[(@engine.LayoutStyle, @engine.LayoutStyle, Float, Float)] = [
    (base, tall, 80, 40),
    (base, wide, 100, 50),
    (base, wide.with_h(Pt(90)), 100, 90),
    (base, st.with_h(Pt(60)).with_max_w(Pt(90)), 90, 60),
    (base, wide.with_min_h(Pt(60)), 100, 60),
    ({ ..base, direction: Row, }, { ..wide, flex_grow: 1, }, 300, 150),
    (base, { ..tall, flex_grow: 1, }, 400, 200),
    ({ ..base, align_items: Stretch, }, st, 300, 150),
    ({ ..base, direction: Row, align_items: Stretch, }, st, 400, 200),
    ({ ..base, direction: Row, align_items: Stretch, }, wide, 100, 200),
  ]
  for item in cases {
    let (parent, child, w, h) = item
    let (s, root, card) = direct_ext_scene()
    s.set_layout(root, parent.with_w(Pt(300)).with_h(Pt(200))) |> ignore
    s.set_layout(card, child) |> ignore
    direct_ext_frame(s, 1, Accepted)
    let r = s.layout_rect(card).unwrap()
    assert_eq((r.w, r.h), (w, h))
  }
}

///|
test "text wraps inside a box whose automatic width comes from its height" {
  let (s, root, card) = direct_ext_scene()
  let st = @engine.LayoutStyle::default()
  s.set_layout(root, {
    ..st.with_w(Pt(300)).with_h(Pt(200)),
    align_items: Start,
  })
  |> ignore
  s.set_layout(card, st.with_h(Pt(40)).with_aspect(2)) |> ignore
  let text = s.create_text(
    57,
    st.with_w(Pct(100)),
    "one two three four five six seven eight nine ten",
    { ..@engine.TextStyle::default(), wrap: true, },
  )
  assert_true(s.append_child(card, text))
  direct_ext_frame(s, 1, Accepted)
  let r = s.layout_rect(text).unwrap()
  assert_eq(r.w, 80)
  assert_true(r.h > 25)
}

///|
test "custom measures receive a grid track width and the final width after flex growth" {
  let base = {
    ..@engine.LayoutStyle::default(),
    flex_shrink: 0,
    align_items: Start,
  }
  for grid in [true, false] {
    let (s, root, leaf) = direct_ext_scene()
    let parent = if grid {
      base.with_grid([Fixed(72)])
    } else {
      { ..base, direction: Row, }
    }
    let called = Ref(0)
    let child = { ..base, flex_grow: 1, }.with_measure((w, _, _, _) => {
      called.val += 1
      (10, w.unwrap_or(0) / 3)
    })
    s.set_layout(root, parent.with_w(Pt(300)).with_h(Pt(200))) |> ignore
    s.set_layout(leaf, child) |> ignore
    direct_ext_frame(s, 1, Accepted)
    let r = s.layout_rect(leaf).unwrap()
    assert_eq((r.w, r.h), if grid { (72.0F, 24.0F) } else { (300.0F, 100.0F) })
    assert_eq(called.val, if grid { 1 } else { 2 })
  }
}

///|
test "measuring ignores boxes with children and cleans bad measurements" {
  let (s, root, leaf) = direct_ext_scene()
  s.set_layout(root, {
    ..@engine.LayoutStyle::default().with_w(Pt(300)).with_h(Pt(200)),
    align_items: Start,
  })
  |> ignore
  let calls = Ref(0)
  let st = @engine.LayoutStyle::default()
  s.set_layout(
    leaf,
    st.with_measure((_, _, _, _) => {
      calls.val += 1
      (-1, 0.0F / 0.0F)
    }),
  )
  |> ignore
  direct_ext_frame(s, 1, Accepted)
  let r = s.layout_rect(leaf).unwrap()
  assert_eq((r.w, r.h), (0.0F, 0.0F))
  assert_true(
    s.append_child(leaf, s.create_box(19, st.with_w(Pt(12)).with_h(Pt(20)))),
  )
  direct_ext_frame(s, 2, Accepted)
  assert_eq(s.layout_rect(leaf).unwrap().h, 20)
  assert_eq(calls.val, 1)
}

///|
test "resizing the parent reuses a leaf measurement with the same four local constraints" {
  let (s, root, leaf) = direct_ext_scene()
  let base = @engine.LayoutStyle::default()
  let calls = Ref(0)
  let shape = () => {
    base
    .with_w(Pt(80))
    .with_measure((_, _, aw, ah) => {
      calls.val += 1
      (aw, ah / 4)
    })
  }
  s.set_layout(leaf, shape()) |> ignore
  direct_ext_frame(s, 1, Accepted)
  s.set_layout(root, base.with_w(Pt(220)).with_h(Pt(200))) |> ignore
  direct_ext_frame(s, 2, Accepted)
  assert_eq(calls.val, 1)
  s.set_layout(root, base.with_w(Pt(220)).with_h(Pt(160))) |> ignore
  direct_ext_frame(s, 3, Accepted)
  assert_eq(calls.val, 2)
  assert_eq(s.layout_rect(leaf).unwrap().h, 40)
  s.set_layout(leaf, shape()) |> ignore
  direct_ext_frame(s, 4, Accepted)
  assert_eq(calls.val, 3)
}
