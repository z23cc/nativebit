///|
fn lazy_y(f : Fx, l : @signal.LazyListHandle, i : Int32) -> Float {
  f.scene().abs_rect(l.row(i).unwrap().id()).unwrap().y
}

///|
test "sticky sections retain one row, push, intercept clicks and reveal the active item" {
  let f = fx()
  let active = f.scope.signal(-1)
  let selected = f.scope.signal(-1)
  let total = f.scope.signal(100000)
  let sections = Array::makei(5000, i => i * 20)
  let l = f.ui.lazy_list(
    f.scope,
    f.root,
    134UL,
    () => total.get(),
    item_pt=20,
    viewport_h=100,
    active~,
    selected~,
    headers=() => sections,
    (_, _, _, _) => (),
  )
  f.frame()
  assert_eq(l.window(), (0, 5))
  assert_eq(l.scroll.content().1, 2000000.0)
  let header = l.row(0).unwrap()
  l.scroll.set_offset(0, 110)
  f.frame()
  assert_eq(l.window(), (5, 11))
  assert_eq(l.row(0).unwrap().id(), header.id())
  assert_eq(lazy_y(f, l, 0), 0.0)
  assert_eq(lazy_y(f, l, 6), 10.0)
  assert_true(l.mounted_rows() <= 7)
  let ax = f.ax().filter(r => r.role == 7U)
  assert_eq(ax.map(r => r.row_index), [1, 6, 7, 8, 9, 10, 11])
  assert_true(ax.iter().all(r => r.row_count == 100000))
  f.driver.push_pointer(8, 15, Down)
  f.driver.push_pointer(8, 15, Up)
  assert_eq(selected.get(), 0)
  active.set(7)
  f.frame()
  f.driver.focus_id(l.scroll.node.id()) |> ignore
  f.press(@engine.vk_up) |> ignore
  f.frame()
  assert_eq(active.get(), 6)
  assert_eq(lazy_y(f, l, 6), 20.0)
  l.scroll.set_offset(0, 390)
  f.frame()
  assert_eq(lazy_y(f, l, 0), -10.0)
  assert_eq(lazy_y(f, l, 20), 10.0)
  let next = l.row(20).unwrap().id()
  l.scroll.set_offset(0, 405)
  f.frame()
  assert_eq(l.row(20).unwrap().id(), next)
  assert_eq(lazy_y(f, l, 20), 0.0)
  total.set(17)
  f.frame()
  assert_eq(l.window(), (12, 17))
  assert_true(l.row(20) is None)
  f.press(@engine.vk_home) |> ignore
  f.frame()
  assert_eq(active.get(), 0)
  assert_eq(l.scroll.offset().1, 0.0)
  total.set(0)
  f.frame()
  assert_eq(l.mounted_rows(), 0)
}

///|
test "lazy horizontal coverage, keyboard, disabled, wheel and trackpad" {
  let f = fx(w=300)
  let active = f.scope.signal(-1)
  let selected = f.scope.signal(-1)
  let enabled = f.scope.signal(true)
  let l = f.ui.lazy_list(
    f.scope,
    f.root,
    135UL,
    () => 100000,
    item_pt=100,
    viewport_h=50,
    vertical=false,
    active~,
    selected~,
    enabled=() => enabled.get(),
    (_, _, _, _) => (),
  )
  f.frame()
  assert_eq(l.scroll.viewport(), (300.0, 50.0))
  assert_eq(l.scroll.content().0, 10000000.0)
  assert_eq(l.window(), (0, 3))
  assert_true(f.driver.push_scroll(10, 10, 0, 100, precise=false))
  f.frame()
  assert_eq(l.window(), (1, 4))
  assert_true(f.driver.push_scroll(12, 12, 110, 0, precise=true))
  f.frame()
  assert_eq(l.window(), (2, 6))
  f.press(@engine.vk_tab) |> ignore
  f.press(@engine.vk_end) |> ignore
  f.frame()
  assert_eq(active.get(), 99999)
  assert_eq(l.window(), (99997, 100000))
  assert_eq(f.ax().filter(r => r.role == 7U).map(r => r.row_index), [
    99998, 99999, 100000,
  ])
  f.press(@engine.vk_left) |> ignore
  f.press(@engine.vk_return) |> ignore
  assert_eq(selected.get(), 99998)
  f.press(@engine.vk_home) |> ignore
  f.press(@engine.vk_right) |> ignore
  f.frame()
  assert_eq(active.get(), 1)
  enabled.set(false)
  f.frame()
  f.click(l.row(1).unwrap())
  assert_eq(selected.get(), 99998)
  assert_eq(f.ax_of(l.row(1).unwrap()).flags & 5U, 0U)
}

///|
test "two lists preserve the page anchor in the first frame of growth and measurement" {
  let f = fx()
  let port = f.ui.scroll_area(f.scope, f.root, 300UL, height=120)
  let upper = f.scope.signal(20)
  let lead = f.scope.signal(40.0F)
  let top = f.ui.surface(f.scope, port.viewport)
  top.bind_layout(() => {
    ..@engine.LayoutStyle::default().with_h(Pt(lead.get())),
    flex_shrink: 0.0,
  })
  let add = (key : UInt64, count : () -> Int32, measure : Bool) => {
    f.ui.lazy_list(
      f.scope,
      port.viewport,
      key,
      count,
      page=port.scroll,
      item_pt=20,
      active=f.scope.signal(-1),
      selected=f.scope.signal(-1),
      measured=measure,
      headers=() => [0, 10, 20, 30],
      (s, row, i, _) => {
        if measure {
          f.ui.surface(
            s,
            row,
            layout=@engine.LayoutStyle::default().with_h(
              Pt(if i % 10 == 0 { 36 } else { 20 }),
            ),
          )
          |> ignore
        }
      },
    )
  }
  let first = add(301UL, () => upper.get(), false)
  let second = add(302UL, () => 100000, true)
  f.frame()
  assert_eq(first.window(), (0, 4))
  assert_eq(second.mounted_rows(), 0)
  port.scroll.set_offset(0, 431)
  f.frame()
  assert_eq(lazy_y(f, first, 10), -11.0)
  assert_eq(lazy_y(f, second, 0), 9.0)
  port.scroll.set_offset(0, 440 + 250)
  f.frame()
  assert_eq(first.mounted_rows(), 0)
  let before = second.window().0
  let y = lazy_y(f, second, before)
  assert_eq(lazy_y(f, second, 10), 0.0)
  assert_eq(f.scene().abs_rect(second.row(10).unwrap().id()).unwrap().h, 36.0)
  upper.set(33)
  lead.set(69.0F)
  f.frame()
  assert_eq(lazy_y(f, second, before), y)
  assert_eq(first.mounted_rows(), 0)
  assert_true(second.mounted_rows() <= 9)
}

///|
test "header clipping shares the device pixel edge with the pinned row" {
  for scale in [1.25F, 1.5F] {
    let f = fx()
    let l = f.ui.lazy_list(
      f.scope,
      f.root,
      137UL,
      () => 1000,
      item_pt=21,
      viewport_h=100,
      active=f.scope.signal(-1),
      selected=f.scope.signal(-1),
      headers=() => [0, 20],
      (_, _, _, _) => (),
    )
    let frame = () => {
      f.driver.frame(@engine.DeterministicMetricsShaper::new(), scale~)
      |> ignore
    }
    frame()
    l.scroll.set_offset(0, 124.5)
    frame()
    let bottom = lazy_y(f, l, 0) + 21
    let clip = f
      .scene()
      .abs_rect(f.scene().children_ids(l.node.id())[2])
      .unwrap()
    assert_true((bottom - clip.y).abs() < 0.001)
    let px = (bottom * scale).to_double()
    assert_true((px - px.round()).abs() < 0.001)
  }
}

///|
test "header keeps the focused field and its marked text when pinning and unpinning" {
  let f = fx()
  let buffer = @signal.TextBuffer::new(f.scope)
  let fields : Array[@signal.NodeHandle] = []
  let l = f.ui.lazy_list(
    f.scope,
    f.root,
    138UL,
    () => 1000,
    item_pt=40,
    viewport_h=180,
    active=f.scope.signal(-1),
    selected=f.scope.signal(-1),
    headers=() => [0, 2, 12],
    (s, row, i, _) => {
      if i == 2 {
        let field = f.driver
          .mount_text_field(
            s,
            row,
            413UL,
            buffer,
            layout=@engine.LayoutStyle::default().with_h(Pt(30)),
          )
          .unwrap()
        f.ui.bind_focus_ring(field)
        fields.push(field)
      }
    },
  )
  f.frame()
  f.press(@engine.vk_tab) |> ignore
  f.press(@engine.vk_tab) |> ignore
  f.frame()
  assert_true(f.is_focused(fields[0]))
  let session = f.driver.ime_session()
  assert_true(f.driver.push_ime_marked("拼", session~))
  for offset in [180.0, 0.0] {
    l.scroll.set_offset(0, offset)
    f.frame()
    assert_eq(fields.length(), 1)
    assert_eq(f.driver.ime_session(), session)
    assert_eq(buffer.marked(), "拼")
    assert_true(f.is_focused(fields[0]))
    assert_true(f.scene().is_focus_visible())
    assert_eq(lazy_y(f, l, 2), if offset > 0 { 0.0F } else { 80.0F })
  }
}

///|
test "a menu stays anchored to the same header across both transitions" {
  let f = layered_fx()
  let model = f.scope.signal(@widgets.MenuModel::closed())
  let items = (_ : UInt64) => [@widgets.menu_action(501UL, "Archive", 10U)]
  let l = f.ui.lazy_list(
    f.scope,
    f.root,
    141UL,
    () => 1000,
    item_pt=30,
    viewport_h=180,
    active=f.scope.signal(-1),
    selected=f.scope.signal(-1),
    headers=() => [0, 2, 12],
    (_, _, _, _) => (),
  )
  f.ui.menu(
    f.scope,
    model,
    items,
    _ => (),
    anchor_key=@signal.virtual_list_row_key(141UL, 2),
  )
  f.frame()
  model.set(@widgets.menu_update(model.peek(), Open(500UL), items).0)
  f.frame()
  let menu = f.ax().filter(r => r.role == 8U)[0].packed
  for offset in [112.0, 0.0] {
    l.scroll.set_offset(0, offset)
    f.frame()
    assert_eq(f.ax().filter(r => r.role == 8U).map(r => r.packed), [menu])
    assert_eq(lazy_y(f, l, 2), if offset > 0 { 0.0F } else { 60.0F })
  }
}

///|
test "hover and an animated descendant survive both header transitions" {
  let f = fx()
  let motion = @signal.WorkbenchExt::new(f.driver, host_caps=8U)
  assert_true(motion.install())
  let l = f.ui.lazy_list(
    f.scope,
    f.root,
    142UL,
    () => 1000,
    item_pt=30,
    viewport_h=180,
    active=f.scope.signal(-1),
    selected=f.scope.signal(-1),
    headers=() => [0, 2, 12],
    (s, row, i, _) => {
      if i == 2 {
        f.ui.skeleton(s, row, height_pt=10, width_pt=20, key=909UL, motion~)
        |> ignore
      }
    },
  )
  skeleton_frame(f) |> ignore
  let id = f.scene().find_unique_by_key(909UL)
  let header = l.row(2).unwrap().id()
  for offset in [60.0, 128.0, 59.0] {
    l.scroll.set_offset(0, offset)
    skeleton_frame(f) |> ignore
    f.driver.push_pointer(40, 12, Move)
    assert_eq(f.scene().hovered_id(), header)
    assert_eq(f.scene().find_unique_by_key(909UL), id)
    assert_true(f.scene().has_fill_loops())
    assert_true(f.driver.ext_needs_frame())
  }
}

///|
test "snapping waits for the end of momentum and respects reduction and invalid pitch" {
  for
    (step, reduced, want) in [
      (Some(40.0), false, 80.0),
      (None, false, 100.0),
      (Some(40.0), true, 80.0),
      (Some(0.0 / 0.0), false, 76.0),
      (Some(1.0 / 0.0), false, 76.0),
    ] {
    let f = fx()
    let motion = @signal.WorkbenchExt::new(f.driver)
    motion.set_reduced_motion(reduced)
    let l = f.ui.lazy_list(
      f.scope,
      f.root,
      139UL,
      () => 1000,
      item_pt=40,
      viewport_h=100,
      active=f.scope.signal(-1),
      selected=f.scope.signal(-1),
      (_, _, _, _) => (),
    )
    l.scroll.snap(item_pt?=step)
    f.driver.set_frame_time_ns(1000000000UL)
    f.frame()
    f.driver.push_scroll(10, 10, 0, 62, phase=Began, now_ns=1010000000UL)
    |> ignore
    f.frame()
    f.driver.push_scroll(10, 10, 0, 14, momentum=Began, now_ns=1020000000UL)
    |> ignore
    f.driver.set_frame_time_ns(1500000000UL)
    f.frame()
    assert_false(l.scroll.at_rest())
    assert_eq(l.scroll.offset().1, 76.0)
    f.driver.push_scroll(10, 10, 0, 0, momentum=Ended, now_ns=1510000000UL)
    |> ignore
    if reduced {
      f.frame()
      assert_eq(f.scene().scroll_offset_d(l.scroll.node.id()).unwrap().1, want)
    }
    for i in 1..<20 {
      f.driver.set_frame_time_ns(1510000000UL + i.to_uint64() * 16000000UL)
      f.frame()
    }
    assert_true(l.scroll.at_rest())
    assert_eq(l.scroll.offset().1, want)
  }
}

///|
test "the first measurement in a new window compensates growth above and keeps the pixel" {
  let f = fx()
  let page = f.ui.scroll_area(f.scope, f.root, 242UL, height=100)
  let lead = f.scope.signal(40.0F)
  let above = f.ui.surface(f.scope, page.viewport)
  above.bind_layout(() => {
    ..@engine.LayoutStyle::default().with_h(Pt(lead.get())),
    flex_shrink: 0.0,
  })
  let l = f.ui.lazy_list(
    f.scope,
    page.viewport,
    243UL,
    () => 100000,
    item_pt=20,
    page=page.scroll,
    measured=true,
    active=f.scope.signal(-1),
    selected=f.scope.signal(-1),
    headers=() => [0, 20],
    (s, r, i, _) => {
      f.ui.surface(
        s,
        r,
        layout=@engine.LayoutStyle::default().with_h(
          Pt(if i == 20 { 35 } else { 20 }),
        ),
      )
      |> ignore
    },
  )
  f.frame()
  page.scroll.set_offset(0, 40 + 15 * 20 + 3)
  f.frame()
  assert_eq(lazy_y(f, l, 17), 37.0)
  assert_true(l.row(20) is Some(_))
  let h = lazy_y(f, l, 17)
  lead.set(79.0F)
  page.scroll.scroll_by(0, 2)
  f.frame()
  assert_eq(lazy_y(f, l, 17), h - 2)
  assert_true(l.mounted_rows() <= 7)
  page.scroll.set_offset(0, 79 + 550)
  f.frame()
  let i = l.window().0 + 1
  l.scroll.into_view(l.row(i).unwrap())
  f.frame()
  assert_eq(lazy_y(f, l, i), 35.0)
  l.into_view(99200)
  f.frame()
  assert_true(l.row(99200) is Some(_))
  assert_true(l.mounted_rows() < 10)
}

///|
test "hostile counts, heights, and reveal indices never escape the window" {
  let f = fx()
  let count = f.scope.signal(-1)
  let l = f.ui.lazy_list(
    f.scope,
    f.root,
    144UL,
    () => count.get(),
    item_pt=0.0 / 0.0,
    viewport_h=100,
    active=f.scope.signal(-1),
    selected=f.scope.signal(-1),
    headers=() => [-100, 0, 200],
    (_, _, _, _) => (),
  )
  f.frame()
  assert_eq(l.window(), (0, 0))
  count.set(40)
  l.into_view(900)
  f.frame()
  assert_eq(l.window(), (0, 3))
  assert_eq(l.mounted_rows(), 3)
}

///|
/// docs/lists.md
fn observe_builds(
  sc : @signal.Scope,
  list : @signal.LazyListHandle,
  count : () -> Int32,
  load : (Bool) -> Unit,
  warm : (Int32, Int32) -> Unit,
  read : (Int32) -> Unit,
) -> Unit {
  sc.effect(() => {
    let (a, b) = list.window()
    guard b > a else { return }
    let n = count()
    if a == 0 {
      load(true)
    }
    if b == n {
      load(false)
    }
    if b < n {
      warm(b, (b + 12).min(n))
    }
    for i in a..<b {
      read(i)
    }
  })
}

///|
fn pull_refresh(
  driver : @signal.SceneDriver,
  scroll : @signal.Scroll,
  refresh : () -> Unit,
) -> Unit {
  driver.on_wheel(scroll.node, e => {
    guard e.mods == 0U &&
      e.momentum is None &&
      e.dy < 0 &&
      e.dy.abs() > e.dx.abs() &&
      scroll.at_edge().2 else {
      return false
    }
    refresh()
    true
  })
  |> ignore
}

///|
test "recipe: start at row, read, prefetch, load both ways and pull at top" {
  let f = fx()
  let list = f.ui.lazy_list(
    f.scope,
    f.root,
    145UL,
    () => 90,
    item_pt=20,
    viewport_h=100,
    active=f.scope.signal(-1),
    selected=f.scope.signal(-1),
    (_, _, _, _) => (),
  )
  let pages : Array[Bool] = []
  let seen : Array[Int32] = []
  let ranges : Array[(Int32, Int32)] = []
  let mut refreshed = 0
  observe_builds(
    f.scope,
    list,
    () => 90,
    p => pages.push(p),
    (a, b) => ranges.push((a, b)),
    i => seen.push(i),
  )
  pull_refresh(f.driver, list.scroll, () => refreshed += 1)
  list.into_view(60)
  f.frame()
  assert_eq(seen, [56, 57, 58, 59, 60])
  assert_eq(ranges, [(61, 73)])
  list.into_view(89)
  f.frame()
  list.into_view(0)
  f.frame()
  assert_eq(pages, [false, true])
  f.driver.push_scroll(10, 10, 0, -20, precise=false) |> ignore
  assert_eq(refreshed, 1)
}

///|
test "a shared list waits for a cursor change or explicit reveal before scrolling its page" {
  for explicit in [false, true] {
    let f = fx()
    let area = f.ui.scroll_area(f.scope, f.root, 600UL, height=120)
    f.ui.surface(f.scope, area.viewport, layout={
      ..@engine.LayoutStyle::default().with_h(Pt(500)),
      flex_shrink: 0,
    })
    |> ignore
    let active = f.scope.signal(0)
    let l = f.ui.lazy_list(
      f.scope,
      area.viewport,
      601UL,
      () => 100,
      item_pt=20,
      page=area.scroll,
      active~,
      selected=f.scope.signal(-1),
      (_, _, _, _) => (),
    )
    if explicit {
      l.into_view(3)
    }
    f.frame()
    assert_eq(area.scroll.offset().1, if explicit { 460.0 } else { 0.0 })
    active.set(0)
    f.frame()
    assert_eq(area.scroll.offset().1, if explicit { 460.0 } else { 0.0 })
    active.set(5)
    f.frame()
    assert_eq(area.scroll.offset().1, 500.0)
    assert_true(l.row(5) is Some(_))
  }
}

///|
test "a horizontal list hands wheel ticks back to the page at both ends" {
  for rtl in [false, true] {
    let f = fx(w=300)
    if rtl {
      f.driver.bind_direction(f.scope, () => Rtl)
    }
    let area = f.ui.scroll_area(f.scope, f.root, 602UL, height=150)
    let l = f.ui.lazy_list(
      f.scope,
      area.viewport,
      603UL,
      () => 4,
      item_pt=100,
      viewport_h=120,
      vertical=false,
      active=f.scope.signal(-1),
      selected=f.scope.signal(-1),
      (_, _, _, _) => (),
    )
    f.ui.surface(f.scope, area.viewport, layout={
      ..@engine.LayoutStyle::default().with_h(Pt(500)),
      flex_shrink: 0,
    })
    |> ignore
    f.frame()
    let wheel = (dy : Float) => {
      f.driver.push_scroll(10, 10, 0, dy, precise=false) |> ignore
    }
    for x in [60.0, 100.0] {
      wheel(60)
      f.frame()
      assert_eq(l.scroll.offset().0, x)
      assert_eq(area.scroll.offset().1, 0.0)
    }
    wheel(60)
    f.frame()
    assert_true(area.scroll.offset().1 > 0.0)
    assert_eq(l.scroll.user_scrolls(), 2)
    area.scroll.set_offset(0, 60)
    wheel(-60)
    wheel(-60)
    wheel(-60)
    f.frame()
    assert_eq(l.scroll.offset().0, 0.0)
    assert_eq(area.scroll.offset().1, 0.0)
    assert_eq(l.scroll.user_scrolls(), 4)
  }
}

///|
test "page keys step by complete uncovered rows on both axes" {
  for vertical in [true, false] {
    let f = fx(w=350)
    let active = f.scope.signal(0)
    let l = f.ui.lazy_list(
      f.scope,
      f.root,
      604UL,
      () => 100000,
      item_pt=if vertical { 20 } else { 100 },
      viewport_h=109,
      vertical~,
      headers=() => [0],
      active~,
      selected=f.scope.signal(-1),
      (_, _, _, _) => (),
    )
    f.frame()
    f.press(@engine.vk_tab) |> ignore
    let step = if vertical { 4 } else { 3 }
    f.press(@engine.vk_page_down) |> ignore
    f.frame()
    assert_eq(active.peek(), step)
    f.press(@engine.vk_page_down) |> ignore
    f.frame()
    assert_eq(active.peek(), step * 2)
    assert_true(l.row(step * 2) is Some(_))
    f.press(@engine.vk_page_up) |> ignore
    f.frame()
    assert_eq(active.peek(), step)
  }
}
