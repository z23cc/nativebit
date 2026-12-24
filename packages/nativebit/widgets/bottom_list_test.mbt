///|
fn feed(
  f : Fx,
  n : @signal.Signal[Int32],
  bottom~ : Bool = false,
) -> @signal.LazyListHandle {
  f.ui.lazy_list(
    f.scope,
    f.root,
    40UL,
    () => n.get(),
    item_pt=40,
    anchor_mode=if bottom { BottomAnchor } else { TopAnchor },
    viewport_h=100,
    active=f.scope.signal(-1),
    selected=f.scope.signal(-1),
    (_, _, _, _) => (),
  )
}

///|
test "bottom row zero" {
  let f = fx()
  let n = f.scope.signal(20)
  let l = feed(f, n, bottom=true)
  f.frame()
  assert_eq(lazy_y(f, l, 0), 60.0)
  l.scroll.set_offset(0, 500)
  f.frame()
  n.set(25)
  f.frame()
  assert_eq(l.scroll.offset().1, 700.0)
}

///|
test "short messages stick to the bottom across a measured resize and keyboard reveal" {
  let f = fx()
  let n = f.scope.signal(1)
  let active = f.scope.signal(0)
  let l = f.ui.lazy_list(
    f.scope,
    f.root,
    101UL,
    () => n.get(),
    active~,
    selected=f.scope.signal(-1),
    item_pt=45,
    measured=true,
    viewport_h=100,
    anchor_mode=BottomAnchor,
    (sc, row, i, _) => {
      row.append(
        @signal.NodeHandle::box(
          sc,
          f.scene(),
          0UL,
          layout=@engine.LayoutStyle::default().with_h(
            Pt(if i == 0 { 20 } else { 30 }),
          ),
        ),
      )
      |> ignore
    },
  )
  f.frame()
  assert_eq(lazy_y(f, l, 0), 80.0)
  n.set(50)
  f.frame()
  assert_eq(lazy_y(f, l, 0), 80.0)
  assert_eq(lazy_y(f, l, 1), 50.0)
  f.driver.focus_id(l.scroll.node.id()) |> ignore
  f.press(@engine.vk_up) |> ignore
  f.frame()
  assert_eq(active.get(), 1)
  l.into_view(49)
  f.frame()
  assert_eq(lazy_y(f, l, 49), 0.0)
}
