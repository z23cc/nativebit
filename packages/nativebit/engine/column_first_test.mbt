///|
test "n29 grid down first" {
  let (s, root, _) = direct_ext_scene()
  let ids = Array::makei(3, i => {
    s.create_box((3 + i).to_uint64(), @engine.LayoutStyle::default())
  })
  s.replace_children(root, ids) |> ignore
  s.set_layout(
    root,
    @engine.LayoutStyle::default().with_grid(
      [Fixed(120), Fixed(120)],
      rows=[Fixed(30), Fixed(30)],
      column_first=true,
    ),
  )
  |> ignore
  direct_ext_frame(s, 1, Accepted)
  let rs = ids.map(id => s.layout_rect(id).unwrap())
  assert_eq(rs[1].y, 30)
  assert_eq(rs[1].x, 0)
  assert_eq(rs[2].x, 120)
}

///|
test "column-first dense placement reserves spans and adds content columns" {
  let (s, root, _) = direct_ext_scene()
  let st = @engine.LayoutStyle::default().with_w(Pt(36))
  let ids = [
    s.create_box(8, st.with_span(rows=2)),
    s.create_box(9, st),
    s.create_box(10, st.with_cell(column=0, row=1)),
  ]
  s.replace_children(root, ids) |> ignore
  let g = @engine.LayoutStyle::default().with_grid(
    [Fixed(80)],
    rows=[Fixed(30), Fixed(40)],
    column_first=true,
  )
  s.set_layout(root, g.with_dense()) |> ignore
  direct_ext_frame(s, 1, Accepted)
  let rs = ids.map(id => s.layout_rect(id).unwrap())
  assert_eq(rs[0].x, 80)
  assert_eq(rs[0].w, 36)
  assert_eq(rs[0].h, 70)
  assert_eq(rs[1].x, 0)
  assert_eq(rs[1].y, 0)
  assert_eq(rs[2].y, 30)
}
