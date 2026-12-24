///|
test "layer direction follows its declaring scope at first placement and after toggling" {
  let (d, main) = layered()
  let world = d.root_scope()
  let sub = world.child()
  let dir = sub.signal(@engine.WritingDirection::Rtl)
  let base = world.signal(@engine.WritingDirection::Ltr)
  assert_eq(d.direction(world), Ltr)
  d.bind_direction(world, () => base.get())
  let section = @signal.NodeHandle::box(
    sub,
    d.scene(),
    20UL,
    layout=@engine.LayoutStyle::default().with_w(Pt(300)).with_h(Pt(60)),
  )
  assert_true(main.append(section))
  d.bind_direction(sub, () => dir.get(), root=section)
  let anchor = lbtn(d, sub, section, 21UL, 11, w=120)
  let child : Ref[@signal.NodeHandle?] = Ref(None)
  assert_true(
    d.show_layer(
      sub,
      () => true,
      @signal.LayerSpec::new(
        22UL,
        anchor_key=21UL,
        placement=BottomStart,
        margin_pt=0,
      ),
      (scope, content) => {
        child.val = Some(lbtn(d, scope, content, 23UL, 12, w=60))
      },
    ),
  )
  let x = (n : @signal.NodeHandle) => d.scene().abs_rect(n.id()).unwrap().x
  lframe(d) |> ignore
  let btn = child.val.unwrap()
  assert_eq(d.direction(btn.scope()), Rtl)
  assert_eq((x(section), x(anchor), x(btn)), (0.0, 180.0, 240.0))
  base.set(Rtl)
  dir.set(Ltr)
  lframe(d) |> ignore
  assert_eq(d.direction(btn.scope()), Ltr)
  assert_eq((x(section), x(anchor), x(btn)), (100.0, 100.0, 100.0))
  lclick(d, btn)
  assert_eq(invoked(d), [12])
  dir.set(Rtl)
  lframe(d) |> ignore
  assert_eq((x(section), x(anchor), x(btn)), (100.0, 280.0, 340.0))
}

///|
test "scroll API reads distances from start while scene and edges stay physical" {
  let (d, main) = layered()
  let sc = d.root_scope()
  let dir = sc.signal(@engine.WritingDirection::Rtl)
  d.bind_direction(sc, () => dir.get())
  let viewport = @signal.NodeHandle::box(sc, d.scene(), 2UL, layout={
    ..@engine.LayoutStyle::default().with_w(Pt(100)).with_h(Pt(50)),
    overflow: Clip,
    direction: Row,
  })
  assert_true(main.append(viewport))
  let children = []
  for i in 0..<3 {
    let n = @signal.NodeHandle::box(sc, d.scene(), 10UL + i.to_uint64(), layout={
      ..@engine.LayoutStyle::default().with_w(Pt(100)).with_h(Pt(30)),
      flex_shrink: 0,
    })
    children.push(n)
    assert_true(viewport.append(n))
  }
  let scroll = d.watch_scroll(viewport)
  let check = () => d.scene().scroll_offset_d(viewport.id()).unwrap().0
  lframe(d) |> ignore
  assert_eq((scroll.offset().0, check()), (0.0, 200.0))
  assert_true(scroll.at_edge().2)
  scroll.into_view(children[2], align=Start)
  lframe(d) |> ignore
  assert_eq((scroll.offset().0, check()), (200.0, 0.0))
  scroll.set_offset(30, 0)
  scroll.scroll_by(40, 0)
  lframe(d) |> ignore
  assert_eq((scroll.offset().0, check()), (70.0, 130.0))
  dir.set(Ltr)
  lframe(d) |> ignore
  assert_eq((scroll.offset().0, check()), (70.0, 70.0))
}
