///|
test "unequal snap stops" {
  for
    (align, near, expected) in [
      (@signal.ScrollAlign::Start, None, 120.0),
      (Center, Some(10.0), 97.5),
      (Center, Some(5.0), 89.0),
      (End, None, 75.0),
    ] {
    let f = fx()
    let box = @signal.NodeHandle::box(f.scope, f.scene(), 50UL, layout={
      ..@engine.LayoutStyle::default().with_h(Pt(100)),
      direction: Column,
      overflow: Clip,
    })
    f.root.append(box) |> ignore
    for h in [40.0F, 80.0F, 55.0F, 120.0F] {
      box.append(
        @signal.NodeHandle::box(f.scope, f.scene(), 0UL, layout={
          ..@engine.LayoutStyle::default().with_h(Pt(h)),
          flex_shrink: 0,
        }),
      )
      |> ignore
    }
    let s = f.driver.watch_scroll(box, reduced_motion=() => true)
    s.snap(children=align, near?)
    f.frame()
    f.driver.push_scroll(10, 10, 0, 89, phase=Began, now_ns=1000000UL) |> ignore
    f.frame()
    f.driver.push_scroll(10, 10, 0, 0, momentum=Ended, now_ns=2000000UL)
    |> ignore
    f.frame()
    f.driver.set_frame_time(200UL)
    f.frame()
    assert_eq(f.scene().scroll_offset_d(box.id()).unwrap().1, expected)
  }
}

///|
test "a still finger stops an animated snap until a new gesture moves" {
  let f = fx()
  let l = feed(f, f.scope.signal(50))
  l.scroll.snap(item_pt=40)
  f.frame()
  let d = f.driver
  d.push_scroll(8, 8, 0, 106, phase=Began, now_ns=1000000UL) |> ignore
  f.frame()
  d.push_scroll(8, 8, 0, 0, momentum=Ended, now_ns=2000000UL) |> ignore
  f.frame()
  for t in [20UL, 40UL, 60UL] {
    d.set_frame_time(t)
    f.frame()
  }
  let at = f.scene().scroll_offset_d(l.scroll.node.id()).unwrap().1
  assert_true(at > 106 && at < 120)
  d.push_scroll(8, 8, 0, 0, phase=Began, now_ns=70000000UL) |> ignore
  d.set_frame_time(400UL)
  f.frame()
  assert_eq(f.scene().scroll_offset_d(l.scroll.node.id()).unwrap().1, at)
}

///|
test "horizontal child centers include spacing and follow resize after a fling" {
  let f = fx(w=100)
  let box = @signal.NodeHandle::box(f.scope, f.scene(), 88UL, layout={
    ..@engine.LayoutStyle::default().with_h(Pt(60)).with_w(Pt(100)),
    direction: Row,
    overflow: Clip,
    gap: 10,
  })
  f.root.append(box) |> ignore
  let lead = f.scope.signal(70.0F)
  for i in 0..<5 {
    let child = @signal.NodeHandle::box(f.scope, f.scene(), 0UL)
    child.bind_layout(() => {
      ..@engine.LayoutStyle::default()
      .with_w(Pt(if i == 0 { lead.get() } else { 90.0F }))
      .with_h(Pt(40)),
      flex_shrink: 0,
    })
    box.append(child) |> ignore
  }
  let s = f.driver.watch_scroll(box, reduced_motion=() => true)
  s.snap(children=Center, vertical=false)
  f.frame()
  for (w, dx, want) in [(70.0F, 68.0F, 75.0), (90.0F, 10.0F, 95.0)] {
    f.driver.push_scroll(10, 10, dx, 0, phase=Began, precise=true) |> ignore
    f.frame()
    f.driver.push_scroll(10, 10, 1, 0, momentum=Began, precise=true) |> ignore
    lead.set(w)
    f.frame()
    assert_false(s.at_rest())
    f.driver.push_scroll(10, 10, 0, 0, momentum=Ended, precise=true) |> ignore
    f.frame()
    f.frame()
    assert_eq(s.offset().0, want)
  }
}
