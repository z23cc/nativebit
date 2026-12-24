///|
test "g19 reverse lines" {
  let (s, root, _) = direct_ext_scene()
  let style = @engine.LayoutStyle::default().with_w(Pt(130)).with_h(Pt(20))
  let ids = Array::makei(3, i => s.create_box((3 + i).to_uint64(), style))
  s.replace_children(root, ids) |> ignore
  let st = {
    ..@engine.LayoutStyle::default().with_w(Pt(300)).with_h(Pt(200)),
    direction: Row,
    flex_wrap: true,
  }
  s.set_layout(root, st.wrap_reverse()) |> ignore
  direct_ext_frame(s, 1, Accepted)
  let rs = ids.map(id => s.layout_rect(id).unwrap())
  assert_true(rs[0].x < rs[1].x)
  assert_eq((rs[0].y, rs[2].y), (180.0F, 80.0F))
}

///|
test "g20 independent gutters" {
  let (s, root, _) = direct_ext_scene()
  let style = @engine.LayoutStyle::default().with_w(Pt(130)).with_h(Pt(20))
  let ids = Array::makei(3, i => s.create_box((3 + i).to_uint64(), style))
  s.replace_children(root, ids) |> ignore
  let st = {
    ..@engine.LayoutStyle::default().with_w(Pt(300)).with_h(Pt(200)),
    direction: Row,
    flex_wrap: true,
    gap: 4,
  }
  s.set_layout(root, st.with_gaps(row=12, column=4)) |> ignore
  direct_ext_frame(s, 1, Accepted)
  let rs = ids.map(id => s.layout_rect(id).unwrap())
  assert_eq(rs[1].x, 134)
  assert_eq(rs[2].y, 32)
}

///|
test "reversed columns distribute free space and later gap changes only the main axis" {
  let (s, root, _) = direct_ext_scene()
  let st = @engine.LayoutStyle::default()
  let items = Array::makei(3, i => {
    s.create_box((3 + i).to_uint64(), st.with_w(Pt(30)).with_h(Pt(90)))
  })
  s.replace_children(root, items) |> ignore
  let g = st
    .with_w(Pt(300))
    .with_h(Pt(200))
    .with_gaps(row=16, column=12)
    .wrap_reverse()
  s.set_layout(root, { ..g, gap: 4, }) |> ignore
  direct_ext_frame(s, 1, Accepted)
  let rs = items.map(id => s.layout_rect(id).unwrap())
  assert_eq((rs[0].x, rs[1].y, rs[2].x), (270.0F, 94.0F, 114.0F))
}

///|
test "a column-first grid keeps its physical row and column gaps" {
  let (s, root, _) = direct_ext_scene()
  let st = @engine.LayoutStyle::default()
  let items = Array::makei(3, i => s.create_box((3 + i).to_uint64(), st))
  s.replace_children(root, items) |> ignore
  let g = st
    .with_grid(
      [Fixed(50), Fixed(60)],
      rows=[Fixed(30), Fixed(40)],
      column_first=true,
    )
    .with_gaps(row=8, column=16)
  s.set_layout(root, g) |> ignore
  direct_ext_frame(s, 1, Accepted)
  let rs = items.map(id => s.layout_rect(id).unwrap())
  assert_eq((rs[1].y, rs[2].x), (38.0F, 66.0F))
}
