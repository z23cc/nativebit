///|
test "draggable keeps local types and hands off only once outside the window" {
  let f = fx()
  let group = @widgets.DragGroup::new()
  let drops = []
  let ends : Array[@signal.DragResult] = []
  let starts = []
  let source = p33_slot(f, 10UL)
  let dest = p33_slot(f, 20UL)
  f.ui.drop_target(dest, group, _ => true, n => drops.push(n)) |> ignore
  assert_true(
    f.ui.draggable(source, group, () => 7, external=n => Text(n.to_string()), on_end=r => {
      ends.push(r)
    }),
  )
  f.frame()
  p33_drag_to(f, 10UL, 20UL)
  p33_release(f, 20UL)
  assert_eq(drops, [7])
  assert_true(ends.is_empty())
  // Web cannot turn a captured pointermove into a trusted dragstart.
  p33_drag_to(f, 10UL, 20UL)
  f.p33_pointer(-5, 60, Move)
  f.p33_pointer(-8, 60, Move)
  p33_release(f, 20UL)
  assert_eq(ends, [Unsupported])
  assert_eq(drops, [7, 7])
  f.driver.set_drag_writer(
    Some((kind, _, _, s) => {
      if kind > 0 {
        starts.push(s)
        1
      } else {
        2
      }
    }),
  )
  p33_drag_to(f, 10UL, 20UL)
  f.p33_pointer(-5, 60, Move)
  f.p33_pointer(-8, 60, Move)
  p33_release(f, 20UL)
  assert_eq(starts, ["7"])
  assert_eq(drops, [7, 7])
  f.driver.poll_drag()
  f.driver.poll_drag()
  assert_eq(ends, [Unsupported, Moved])
}

///|
fn p33_slots(
  f : Fx,
  area : @widgets.ScrollArea,
  base : UInt64,
  count : Int32,
  group : @widgets.SortGroup,
) -> Unit {
  for i in 0..<count {
    let slot = f.ui.surface(
      area.viewport.scope(),
      area.viewport,
      key=base + i.to_uint64(),
      layout={
        ..@engine.LayoutStyle::default().with_w(Pt(160.0)).with_h(Pt(40.0)),
        flex_shrink: 0.0,
      },
    )
    f.ui.sortable(
      slot,
      group,
      () => { list: base, index: i, },
      () => i.to_string(),
      scroll=area.scroll,
    )
  }
}

///|
test "P33 stationary press on a clipped sortable item does not scroll or reorder" {
  let f = fx()
  let moves = []
  let group = @widgets.SortGroup::new(f.scope, (a, b) => moves.push((a, b)))
  let area = f.ui.scroll_area(f.scope, f.root, 20UL, height=100.0)
  p33_slots(f, area, 100UL, 10, group)
  f.frame()
  let slot = f.key_rect(102UL)
  assert_true(slot.y < 98.0 && slot.y + slot.h > 100.0)
  f.p33_click(slot.x + 20.0, 98.0)
  assert_true(moves.is_empty())
  assert_eq(area.scroll.offset().1, 0.0)
}

///|
test "P33 cross-list drop ignores slots clipped behind the destination" {
  let f = fx()
  let moves = []
  let group = @widgets.SortGroup::new(f.scope, (a, b) => {
    moves.push(((a.list, a.index), (b.list, b.index)))
  })
  let first = f.ui.scroll_area(f.scope, f.root, 20UL, height=80.0)
  p33_slots(f, first, 100UL, 6, group)
  let second = f.ui.scroll_area(f.scope, f.root, 21UL, height=80.0)
  p33_slots(f, second, 200UL, 2, group)
  f.frame()
  p33_drag_to(f, 100UL, 201UL)
  p33_release(f, 201UL)
  assert_eq(moves, [((100UL, 0), (200UL, 1))])
  assert_eq(first.scroll.offset().1, 0.0)
}

///|
test "P33 dragging to an empty sortable list inserts at zero" {
  let f = fx()
  let moves = []
  let group = @widgets.SortGroup::new(f.scope, (a, b) => {
    moves.push((a.list, b.list, b.index))
  })
  f.ui.sortable(p33_slot(f, 10UL), group, () => { list: 1UL, index: 0, }, () => {
    "One"
  })
  f.ui.sortable_empty(p33_slot(f, 20UL), group, 2UL) |> ignore
  f.frame()
  p33_drag_to(f, 10UL, 20UL)
  p33_release(f, 20UL)
  assert_eq(moves, [(1UL, 2UL, 0)])
}

///|
test "P33 click inside a drop zone is inert and drag prefers the nested accepting target" {
  let f = fx()
  let group = @widgets.DragGroup::new()
  let drops = []
  let outer = f.ui.surface(f.scope, f.root, layout={
    ..@engine.LayoutStyle::default().with_w(Pt(200.0)).with_h(Pt(100.0)),
    direction: Column,
    flex_shrink: 0.0,
  })
  let parent_over = f.ui.drop_target(outer, group, _ => true, n => {
    drops.push(("outer", n))
  })
  let child = (key : UInt64) => {
    f.ui.surface(f.scope, outer, key~, layout={
      ..@engine.LayoutStyle::default().with_w(Pt(100.0)).with_h(Pt(40.0)),
      flex_shrink: 0.0,
    })
  }
  let card = child(31UL)
  let inner = child(32UL)
  let child_over = f.ui.drop_target(inner, group, _ => true, n => {
    drops.push(("inner", n))
  })
  assert_true(f.ui.draggable(card, group, () => 7))
  f.frame()
  f.p33_click_key(31UL)
  assert_true(drops.is_empty())
  p33_drag_to(f, 31UL, 32UL)
  assert_true(child_over() && !parent_over())
  p33_release(f, 32UL)
  assert_eq(drops, [("inner", 7)])
  assert_false(child_over() || parent_over())
}

///|
test "P33 Space during a pointer sort cannot strand a ghost or autoscroll timer" {
  let f = layered_fx()
  let moves = []
  let group = @widgets.SortGroup::new(f.scope, (a, b) => moves.push((a, b)))
  let area = f.ui.scroll_area(
    f.scope,
    f.root,
    20UL,
    height=100.0,
    auto_hide=false,
  )
  p33_slots(f, area, 100UL, 10, group)
  f.driver.set_frame_time_ns(1_000_000_000UL)
  f.frame()
  let layers = () => f.scene().children_ids(f.scene().root_id()).length()
  let base = layers()
  let r = f.key_rect(100UL)
  f.p33_pointer(r.x + 20.0, r.y + 10.0, Down)
  f.p33_pointer(r.x + 20.0, r.y + 95.0, Move)
  assert_true(f.driver.dragging())
  assert_true(layers() > base)
  f.step_key(@engine.vk_space)
  f.p33_pointer(r.x + 20.0, r.y + 95.0, Up)
  let released = area.scroll.offset()
  for i in 1..<31 {
    f.driver.set_frame_time_ns(1_000_000_000UL + i.to_uint64() * 50_000_000UL)
    f.frame()
  }
  assert_false(f.driver.dragging())
  assert_eq(moves.length(), 1)
  assert_eq(layers(), base)
  assert_eq(area.scroll.offset(), released)
  assert_eq(f.driver.work_wait_ms(2500UL, -1), -1)
}

///|
test "P33 keyed sortable positions follow items on the second reorder" {
  let f = fx()
  let items = f.scope.signal([1UL, 2UL, 3UL])
  let group = @widgets.SortGroup::new(f.scope, (a, b) => {
    let order = items.peek().copy()
    let item = order.remove(a.index)
    order.insert(b.index, item)
    items.set(order)
  })
  let list = f.ui.surface(f.scope, f.root)
  @signal.for_each_in(f.scope, list, () => items.get(), (s, id) => {
    let slot = f.ui.surface(s, list, key=100UL + id, layout={
      ..@engine.LayoutStyle::default().with_w(Pt(160.0)).with_h(Pt(40.0)),
      flex_shrink: 0.0,
    })
    f.ui.sortable(
      slot,
      group,
      () => { list: 1UL, index: items.get().search(id).unwrap(), },
      () => id.to_string(),
    )
    slot
  })
  f.frame()
  for expected in [[2UL, 1UL, 3UL], [1UL, 2UL, 3UL]] {
    let first = f.scene().find_unique_by_key(100UL + items.peek()[0])
    assert_true(f.driver.focus_id(first))
    f.step_key(@engine.vk_space)
    f.step_key(@engine.vk_down)
    f.step_key(@engine.vk_space)
    assert_eq(items.get(), expected)
  }
}

///|
test "P33 a second primary press cancels the previous sort and stale release cannot drop it" {
  let f = fx()
  let moves = []
  let group = @widgets.SortGroup::new(f.scope, (a, b) => {
    moves.push((a.index, b.index))
  })
  for i in 0..<3 {
    f.ui.sortable(
      p33_slot(f, 10UL + i.to_uint64()),
      group,
      () => { list: 1UL, index: i, },
      () => i.to_string(),
    )
  }
  f.frame()
  let y = (key : UInt64) => f.key_rect(key).y + 20.0
  f.p33_pointer(20.0, y(10UL), Down, seq_id=1U)
  f.p33_pointer(20.0, y(12UL), Move, seq_id=1U)
  f.p33_pointer(20.0, y(11UL), Down, seq_id=2U)
  f.p33_pointer(20.0, y(12UL), Move, seq_id=2U)
  f.p33_pointer(20.0, y(10UL), Up, seq_id=1U)
  assert_true(f.driver.dragging() && moves.is_empty())
  f.p33_pointer(20.0, y(12UL), Up, seq_id=2U)
  assert_eq(moves, [(1, 2)])
  assert_false(f.driver.dragging())
}

///|
priv enum P33Teardown {
  Source
  List
  Window
}

///|
test "P33 removing a sortable source, list or window during drag cancels without committing" {
  for target in ([Source, List, Window] : Array[P33Teardown]) {
    let f = layered_fx()
    let serial = f.driver.attach_window(1U).unwrap()
    let moves = []
    let group = @widgets.SortGroup::new(f.scope, (a, b) => moves.push((a, b)))
    let owner = f.scope.child()
    let source = owner.child()
    let area = f.ui.scroll_area(owner, f.root, 20UL, height=100.0)
    let card = f.ui.surface(source, area.viewport, key=10UL, layout={
      ..@engine.LayoutStyle::default().with_w(Pt(160.0)).with_h(Pt(40.0)),
      flex_shrink: 0.0,
    })
    f.ui.sortable(card, group, () => { list: 1UL, index: 0, }, () => "A")
    f.ui.sortable(p33_slot(f, 21UL), group, () => { list: 2UL, index: 0, }, () => {
      "B"
    })
    f.frame()
    let layers = () => f.scene().children_ids(f.scene().root_id()).length()
    let base = layers()
    p33_drag_to(f, 10UL, 21UL)
    assert_true(f.driver.dragging())
    match target {
      Window => {
        assert_true(f.driver.detach_window(serial))
        assert_false(f.driver.dragging())
        f.driver.root_scope().dispose()
      }
      Source | List => {
        if target is Source {
          source.dispose()
        } else {
          owner.dispose()
        }
        f.frame()
        assert_false(f.driver.dragging())
        p33_release(f, 21UL)
        assert_eq(layers(), base)
      }
    }
    assert_false(f.driver.dragging())
    assert_true(moves.is_empty())
  }
}
