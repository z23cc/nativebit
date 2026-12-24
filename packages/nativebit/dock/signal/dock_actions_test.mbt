///|
test "four side previews are the size and location of the new pane, retaining the panel" {
  for
    (xx, yy, axis, before) in [
      (0.1, 0.5, @layout.Horizontal, true),
      (0.9, 0.5, Horizontal, false),
      (0.5, 0.1, Vertical, true),
      (0.5, 0.9, Vertical, false),
    ] {
    let h = DockHarness::new()
    let old = h.ax("body two", Group).id
    let (x, y) = center(h.ax("two", Tab(true)).rect)
    let r = h.ax("three", TabPanel).rect
    let tx = r.x + r.w * Float::from_double(xx)
    let ty = r.y + r.h * Float::from_double(yy)
    h.pointer(Down, x, y)
    h.pointer(Move, tx, ty)
    let scene = h.driver.scene()
    let id = find_descendant(scene, scene.root_id(), id => {
      scene.resolved_paint(id) is Some(p) &&
      p.bg == h.palette.accent.with_opacity(0.32) &&
      scene.abs_rect(id) is Some({ w, .. }) &&
      w > 0
    }).unwrap()
    let mark = scene.abs_rect(id).unwrap()
    assert_eq(mark.w, if axis == Horizontal { r.w / 2 } else { r.w })
    assert_eq(mark.h, if axis == Vertical { r.h / 2 } else { r.h })
    assert_true(
      mark.x <= tx &&
      mark.y <= ty &&
      tx <= mark.x + mark.w &&
      ty <= mark.y + mark.h,
    )
    h.pointer(Up, tx, ty)
    guard h.tree() is Split(_, _, _, _, Split(_, a, _, first, _)) else {
      fail("missing split")
    }
    assert_eq(a, axis)
    assert_eq(first is Tabs(_, ["two"], _), before)
    assert_eq(h.ax("body two", Group).id, old)
    assert_true(h.ax("two", Tab(true)).focused)
  }
}

///|
test "zoom follows the group across selection and keeps focus target, content and scroll across docks" {
  let buffers : Array[@sg.TextBuffer] = []
  let h = DockHarness::new(content=(ui, c, b, id) => {
    if id == "two" {
      let buffer = @sg.TextBuffer::new(c)
      buffers.push(buffer)
      let port = ui.surface(c, b, key=55UL, layout={
        ..@engine.LayoutStyle::default().with_h(Pt(80)),
        direction: Column,
        overflow: Clip,
      })
      ui.text_input(c, port, 56UL, buffer, label="Draft", show_label=false)
      |> ignore
      ui.surface(c, port, layout={
        ..@engine.LayoutStyle::default().with_h(Pt(600)),
        flex_shrink: 0,
      })
      |> ignore
    }
  })
  let d = h.driver
  let scene = d.scene()
  let field = scene.find_unique_by_key(56UL)
  assert_true(d.focus_id(field))
  d.push_key(@sg.KeyInput::text("b")) |> ignore
  h.frame()
  assert_eq(buffers[0].text(), "b")
  let port = scene.find_unique_by_key(55UL)
  scene.set_scroll_offset(port, 0, 40)
  h.frame()
  let offset = scene.scroll_offset(port)
  assert_true(offset is Some((_, y)) && y > 0)
  h.state.update(s => s.zoom(Some("left")))
  h.frame()
  assert_eq(h.ax("two", TabPanel).rect.w, 480)
  h.state.update(s => s.update(Select("one")))
  h.frame()
  assert_eq(h.ax("one", TabPanel).rect.w, 480)
  assert_false(d.focus_id(field))
  d.push_key(@sg.KeyInput::text("x")) |> ignore
  let layout = h.state.peek().layout().drop_tab("two", ToEdge(Right))
  h.state.set(@signal.DockState::new(layout))
  h.frame()
  assert_eq(h.ax("two", TabPanel).rect.w, 220)
  assert_eq(scene.find_unique_by_key(56UL), field)
  assert_eq(buffers.length(), 1)
  assert_eq(buffers[0].text(), "b")
  assert_eq(scene.scroll_offset(port), offset)
  assert_true(d.focus_id(field))
}

///|
test "auxiliary press coexists with recording, respects lock and veto, and shares the close policy" {
  let mut locked = true
  let calls = []
  let mut lock : @sg.Signal[Bool]? = None
  let h = DockHarness::new(
    setup=sc => lock = Some(sc.signal(locked)),
    locked=() => lock.unwrap().get(),
    policy=t => { hidden: false, close: t != "three", zoom: false, },
    on_close=t => {
      calls.push(t)
      calls.length() > 1
    },
  )
  let trace = @sg.InputTrace::new(h.driver)
  assert_true(trace.attach())
  let (x, y) = center(h.ax("two", Tab(true)).rect)
  let tree = h.tree()
  let aux = () => h.driver.push_pointer(x, y, Down, button=Aux)
  aux()
  h.pointer(Down, x, y)
  h.pointer(Move, 420, 100)
  h.pointer(Up, 420, 100)
  assert_eq(h.tree(), tree)
  assert_true(calls.is_empty())
  h.press("More left")
  for label in ["Zoom", "Move left", "Close"] {
    assert_false(h.ax(label, MenuItem).enabled)
  }
  h.key(@engine.vk_escape)
  assert_true(
    h.driver.push_ax_action_packed(
      6,
      h.ax("main pane divider", Slider(0.5)).packed,
    ),
  )
  h.frame()
  assert_eq(h.ratio(), 0.55)
  locked = false
  lock.unwrap().set(locked)
  h.frame()
  let (x, y) = center(h.ax("two", Tab(true)).rect)
  h.driver.push_pointer(x, y, Down, button=Aux)
  h.frame()
  assert_eq(calls, ["two"])
  trace.detach()
  h.press("Close one")
  assert_eq(calls, ["two", "one"])
  let (x, y) = center(h.ax("two", Tab(true)).rect)
  h.driver.push_pointer(x, y, Down, button=Aux)
  h.frame()
  assert_eq(h.tree(), Tabs("right", ["three"], Some("three")))
}

///|
test "edge dividers collapse below half minimum, reopen at the last size and give the center space" {
  let h = DockHarness::new(
    tree=Tabs("center", ["a", "b", "c", "d"], Some("a")),
    locked=() => true,
  )
  let l = h.state
    .peek()
    .layout()
    .drop_tab("b", ToEdge(Left))
    .set_edge(Left, size=116.5)
  h.state.set(@signal.DockState::new(l))
  h.frame()
  let body = h.ax("body b", Group).id
  let (x, y) = center(h.ax("Left dock pane divider", Slider(0.25)).rect)
  h.pointer(Down, x, y)
  h.pointer(Move, x - 90, y)
  h.pointer(Up, x - 90, y)
  assert_true(
    h.state.peek().layout().edge(Left) is Some({ open: false, size: 116.5, .. }),
  )
  h.press("More center")
  h.pick("Show Left dock")
  h.frame()
  assert_eq(h.ax("body b", Group).id, body)
  let all = l
    .drop_tab("c", ToEdge(Right))
    .drop_tab("d", ToEdge(Bottom))
    .set_edge(Left, size=5000)
    .set_edge(Right, size=5000)
  h.state.set(@signal.DockState::new(all))
  h.frame()
  let r = h.ax("a", TabPanel).rect
  assert_true(r.w >= 180 && r.h > 25)
  for id in ["a", "b", "c", "d"] {
    assert_eq(
      h.state.peek().content_bounds(id, h.bounds),
      Some(h.ax(id, TabPanel).rect),
    )
  }
}

///|
test "hidden panels keep their place, an overflowing tab strip reveals the selection and actions follow it" {
  let ids = Array::makei(18, i => "document-\{i}")
  let mut hide : @sg.Signal[Bool]? = None
  let shown = []
  let h = DockHarness::new(
    tree=Tabs("docs", ids, Some(ids[0])),
    setup=sc => hide = Some(sc.signal(false)),
    policy=t => {
      hidden: t == ids[0] && hide.unwrap().get(),
      close: false,
      zoom: true,
    },
    actions=(_, _, id) => shown.push(id),
  )
  let body = h.ax("body " + ids[0], Group)
  hide.unwrap().set(true)
  h.frame()
  assert_false(h.driver.push_ax_action_packed(2, body.packed))
  assert_eq(shown, [ids[0], ids[1]])
  hide.unwrap().set(false)
  h.frame()
  assert_eq(h.ax("body " + ids[0], Group).id, body.id)
  h.state.update(s => s.update(Select(ids[17])))
  h.frame()
  let rect = h.ax(ids[17], Tab(true)).rect
  assert_true(rect.x >= 0 && rect.x + rect.w <= 480)
}

///|
test "narrow sheet and one center bar reuse every panel on widening" {
  let mut width : @sg.Signal[Float]? = None
  let h = DockHarness::new(
    layered=true,
    setup=sc => width = Some(sc.signal(480)),
    area=() => @nb.Rect::new(0, 0, width.unwrap().get(), 240),
    narrow_at=420,
  )
  let original = h.ax("body two", Group).id
  h.state.set(
    @signal.DockState::new(
      h.state.peek().layout().drop_tab("two", ToEdge(Left)),
    ),
  )
  h.frame()
  width.unwrap().set(380)
  h.frame()
  assert_eq(h.ax("one", TabPanel).rect.w, 380)
  h.state.update(s => s.update(Select("three")))
  h.frame()
  assert_eq(h.ax("three", TabPanel).rect.w, 380)
  h.press("More right")
  h.pick("Show Left dock")
  h.frame()
  h.frame()
  assert_eq(h.ax("body two", Group).id, original)
  h.key(@engine.vk_escape)
  width.unwrap().set(480)
  h.frame()
  assert_eq(h.ax("body two", Group).id, original)
}

///|
test "Shift F10 and Return split beside a group without a pointer" {
  let h = DockHarness::new(layered=true)
  assert_true(h.driver.focus_id(h.ax("two", Tab(true)).id))
  h.driver.push_key(@sg.KeyInput::key(@engine.vk_f10, mods=@engine.mod_shift))
  |> ignore
  h.frame()
  h.key(@engine.vk_down)
  h.key(@engine.vk_return)
  assert_true(h.ax("two", Tab(true)).focused)
  assert_true(
    h.tree()
    is Split(_, _, _, Split(_, Horizontal, _, Tabs(_, ["two"], _), _), _),
  )
}

///|
test "outside release needs screen coordinates and never removes a tab" {
  let calls = []
  let mut origin = None
  let h = DockHarness::new(screen_origin=() => origin, on_tear_out=(id, x, y) => {
    calls.push((id, x, y))
  })
  let tree = h.tree()
  let (x, y) = center(h.ax("two", Tab(true)).rect)
  for point in [None, Some((-250.0F, 75.0F))] {
    origin = point
    h.pointer(Down, x, y)
    h.pointer(Move, 501, 41)
    h.pointer(Up, 502, 42)
  }
  assert_eq(calls, [("two", 252.0, 117.0)])
  assert_eq(h.tree(), tree)
}

///|
test "outside release uses the host screen origin when the app gives none" {
  let calls = []
  let h = DockHarness::new(on_tear_out=(id, x, y) => calls.push((id, x, y)))
  h.driver.set_screen_origin(Some((1000.0, 200.0)))
  let (x, y) = center(h.ax("two", Tab(true)).rect)
  h.pointer(Down, x, y)
  h.pointer(Move, 501, 41)
  h.pointer(Up, 502, 42)
  assert_eq(calls, [("two", 1502.0, 242.0)])
}

///|
test "screen conversion handles two monitors at different scales" {
  // A window on a 150% monitor: physical origin (3000, 600) px is (2000, 400) pt.
  let origin = @sg.screen_origin_from_px(3000.0, 600.0, 1.5)
  assert_eq(origin, (2000.0, 400.0))
  assert_eq(@sg.screen_point(origin, 502.0, 42.0), (2502.0, 442.0))
  // An unscaled monitor and hostile scales stay exact.
  assert_eq(@sg.screen_origin_from_px(300.0, 60.0, 1.0), (300.0, 60.0))
  assert_eq(@sg.screen_origin_from_px(300.0, 60.0, 0.0), (300.0, 60.0))
  assert_eq(@sg.screen_origin_from_px(300.0, 60.0, -2.0), (300.0, 60.0))
}

///|
test "menu and drag count past hidden tabs" {
  let h = DockHarness::new(tree=Tabs("docs", ["a", "b", "c"], Some("a")), policy=t => {
    close: false,
    zoom: true,
    hidden: t == "b",
  })
  h.press("More docs")
  h.pick("Move right")
  assert_eq(h.tree(), Tabs("docs", ["b", "c", "a"], Some("a")))
  let (x, y) = center(h.ax("a", Tab(true)).rect)
  h.pointer(Down, x, y)
  h.pointer(Move, 4, y)
  h.pointer(Up, 4, y)
  assert_eq(h.tree(), Tabs("docs", ["b", "a", "c"], Some("a")))
}

///|
test "keyboard zoom, restore and close follow the tab down to the empty group" {
  let h = DockHarness::new(tree=Tabs("docs", ["a", "b"], Some("b")), policy=_ => {
    close: true,
    zoom: true,
    hidden: false,
  })
  assert_true(h.driver.focus_id(h.ax("b", Tab(true)).id))
  for label in ["Restore", "Zoom docs"] {
    h.menu()
    h.key(@engine.vk_end)
    h.key(@engine.vk_up)
    h.key(@engine.vk_return)
    assert_true(h.ax("b", Tab(true)).focused)
    h.ax(label, Button) |> ignore
  }
  for id in ["b", "a"] {
    assert_true(h.ax(id, Tab(true)).focused)
    h.menu()
    h.key(@engine.vk_end)
    h.key(@engine.vk_return)
  }
  assert_eq(h.tree(), Tabs("docs", [], None))
  assert_true(h.ax("docs", TabList).focused)
}

///|
test "hidden groups and edge docks give up their space and return intact" {
  let mut hide : @sg.Signal[Bool]? = None
  let h = DockHarness::new(setup=c => hide = Some(c.signal(false)), policy=t => {
    hidden: t != "two" && hide.unwrap().get(),
    close: false,
    zoom: true,
  })
  let layout = h.state
    .peek()
    .layout()
    .drop_tab("one", ToEdge(Left))
    .set_edge(Left, size=100)
  h.state.set(@signal.DockState::new(layout))
  h.frame()
  let before = h.ax("two", TabPanel).rect
  hide.unwrap().set(true)
  h.frame()
  assert_eq(h.ax("two", TabPanel).rect.w, 480)
  hide.unwrap().set(false)
  h.frame()
  assert_eq(h.ax("two", TabPanel).rect, before)
  assert_eq(h.state.peek().layout().to_json(), layout.to_json())
}

///|
test "a zoomed group losing its last panel no longer blocks narrow sheets" {
  let h = DockHarness::new(narrow_at=500)
  let layout = h.state.peek().layout().drop_tab("one", ToEdge(Left))
  h.state.set(@signal.DockState::new(layout).zoom(Some("right")))
  h.frame()
  h.state.update(s => s.update(MoveTab("three", "left", 0)))
  h.frame()
  h.press("More left")
  h.pick("Show Left dock")
  h.frame()
  h.ax("body one", Group) |> ignore
}

///|
test "keyboard move out of zoom reveals and focuses the destination tab" {
  let h = DockHarness::new()
  h.state.update(s => s.zoom(Some("left")))
  h.frame()
  assert_true(h.driver.focus_id(h.ax("two", Tab(true)).id))
  h.menu()
  for _ in 0..<5 {
    h.key(@engine.vk_down)
  }
  h.key(@engine.vk_return)
  assert_true(
    h.tree() is Split(_, _, _, _, Tabs("right", ["three", "two"], Some("two"))),
  )
  assert_true(h.ax("two", Tab(true)).focused)
}
