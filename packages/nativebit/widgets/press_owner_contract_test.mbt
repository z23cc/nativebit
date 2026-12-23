///|
fn press_container(
  f : Fx,
  sortable : Bool,
  events : Array[String],
) -> @signal.NodeHandle raise {
  let slot = p33_slot(f, 801UL)
  if sortable {
    let group = @widgets.SortGroup::new(f.scope, (_, _) => events.push("sort"))
    f.ui.sortable(slot, group, () => { list: 1UL, index: 0, }, () => "Item")
    f.ui.sortable_empty(p33_slot(f, 802UL), group, 2UL) |> ignore
  } else {
    let group = @widgets.DragGroup::new()
    assert_true(
      f.ui.draggable(slot, group, () => {
        events.push("drag")
        1
      }),
    )
  }
  slot
}

///|
test "a drag back onto the original button suppresses only that click" {
  for sortable in [false, true] {
    let f = layered_fx()
    let events : Array[String] = []
    let slot = press_container(f, sortable, events)
    f.ui.button(f.scope, slot, 803UL, () => "Child", () => events.push("click"))
    |> ignore
    f.settle_layout()
    let r = f.key_rect(803UL)
    let (x, y) = (r.x + 6.0, r.y + r.h / 2.0)
    f.p33_pointer(x, y, Down)
    f.p33_pointer(x + 10.0, y, Move)
    f.p33_pointer(x, y, Move)
    f.p33_pointer(x, y, Up)
    assert_false(events.contains("click"))
    if !sortable {
      assert_eq(events, ["drag"])
    }
    events.clear()
    f.p33_pointer(x, y, Down)
    f.p33_pointer(x + 2.0, y, Move)
    f.p33_pointer(x + 2.0, y, Up)
    assert_eq(events, ["click"])
  }
}

///|
test "the threshold can be crossed by release alone in a draggable" {
  let f = layered_fx()
  let events : Array[String] = []
  let slot = press_container(f, false, events)
  f.ui.button(f.scope, slot, 803UL, () => "Child", () => events.push("click"))
  |> ignore
  f.settle_layout()
  let r = f.key_rect(803UL)
  f.driver.push_pointer(r.x + 4.0, r.y + 6.0, Down)
  f.driver.push_pointer(r.x + 14.0, r.y + 6.0, Up)
  assert_eq(events, ["drag"])
}

///|
test "a field selects past its draggable or sortable container without starting a drag" {
  for sortable in [false, true] {
    let f = layered_fx()
    let events : Array[String] = []
    let slot = press_container(f, sortable, events)
    let text = @signal.TextBuffer::new(f.scope, initial="a long subject")
    f.ui.text_input(f.scope, slot, 803UL, text, width=140.0) |> ignore
    f.settle_hosted()
    let r = f.key_rect(803UL)
    let (x, y) = (r.x + 8.0, r.y + r.h / 2.0)
    f.driver.push_pointer(x, y, Down)
    f.driver.push_pointer(x + 85.0, y, Move)
    f.settle_hosted()
    f.driver.push_pointer(x + 85.0, y + 40.0, Move)
    f.driver.push_pointer(x + 85.0, y + 40.0, Up)
    f.settle_hosted()
    let (a, b) = text.selection()
    assert_true(a != b)
    assert_true(f.on(803UL))
    assert_eq(events, [])
  }
}

///|
test "dragging an unselected tab past a neighbour reorders without selecting" {
  let f = layered_fx()
  let (keys, selected) = strip_fixture(f, 3)
  let second = f.key_rect(strip_button(2UL))
  let third = f.key_rect(strip_button(3UL))
  let y = second.y + second.h / 2.0
  f.driver.push_pointer(second.x + 6.0, y, Down)
  f.driver.push_pointer(third.x + third.w * 0.75, y, Move)
  f.settle_layout()
  assert_eq(keys.peek(), [1UL, 3UL, 2UL])
  let moved = f.key_rect(strip_button(2UL))
  f.driver.push_pointer(moved.x + 8.0, y, Up)
  f.settle_layout()
  assert_eq(selected.peek(), 1UL)
  f.driver.push_pointer(moved.x + 8.0, y, Down)
  f.driver.push_pointer(moved.x + 10.0, y, Move)
  f.driver.push_pointer(moved.x + 10.0, y, Up)
  f.settle_layout()
  assert_eq(selected.peek(), 2UL)
}

///|
test "a repeating decrement and immediate AX press have no extra release step" {
  let t = number_fixture(initial=10.0)
  let key = part_key_of(50UL, 0x44454352UL)
  let btn = t.f.ax_by_key(key)
  let r = t.f.key_rect(key)
  t.f.driver.push_pointer(r.x + 5.0, r.y + 5.0, Down)
  for ms in [1000UL, 1400UL, 1460UL] {
    t.tick(ms)
  }
  assert_eq(t.changes, [9.0, 8.0, 7.0])
  t.f.driver.push_pointer(r.x + 5.0, r.y + 5.0, Up)
  assert_eq(t.changes, [9.0, 8.0, 7.0])
  assert_true(t.f.driver.push_ax_action_packed(1, btn.packed))
  t.tick(3000UL)
  assert_eq(t.changes, [9.0, 8.0, 7.0, 6.0])
  assert_eq(t.f.driver.work_wait_ms(3000UL, -1), -1)
}

///|
test "a swipe over a stale row is cancelled even when it is repainted before release" {
  let w = swipe_fx()
  let r = w.f.key_rect(swipe_key(1))
  let (x, y) = (r.x + 12.0, r.y + r.h / 2.0)
  w.ids.set(swipe_ids[2:].to_owned())
  w.f.driver.push_pointer(x, y, Down)
  w.f.settle_layout()
  w.f.driver.push_pointer(x + 235.0, y, Move)
  w.f.settle_layout()
  w.f.driver.push_pointer(x + 235.0, y, Up)
  w.f.settle_layout()
  assert_eq(w.open.peek(), None)
  assert_eq(w.log, [])
  assert_eq(w.shift(1), 0.0)
}

///|
test "a slider keeps its drag even after crossing the full swipe threshold" {
  let w = busy_row()
  w.drag(903UL, -260.0)
  assert_true(w.log.contains("slide"))
  assert_true(w.log.iter().all(s => s == "slide"))
  assert_eq(w.open.peek(), None)
}

///|
test "Escape closes a leading side even when its only action is disabled" {
  let f = layered_fx(w=340.0)
  let open = f.scope.signal(None)
  f.ui.swipe_row(
    f.scope,
    f.root,
    600UL,
    () => 7UL,
    () => "Row",
    open,
    (sc, at) => swipe_text(f, sc, at, () => "Row"),
    leading=[@widgets.SwipeAction::new("Save", _ => (), enabled=() => false)],
  )
  |> ignore
  f.settle_layout()
  let r = f.key_rect(600UL)
  let (x, y) = (r.x + 100.0, r.y + r.h / 2.0)
  f.driver.push_pointer(x, y, Down)
  f.driver.push_pointer(x + 90.0, y, Move)
  f.driver.push_pointer(x + 90.0, y, Up)
  f.settle_layout()
  assert_eq(open.peek(), Some((7UL, @widgets.Leading)))
  f.press(@engine.vk_escape) |> ignore
  f.settle_layout()
  assert_eq(open.peek(), None)
}

///|
test "a drag inherits its nearest accepted ancestor record through cancellation" {
  let f = fx()
  let row = p33_slot(f, 812UL)
  let inner = f.ui.surface(
    f.scope,
    row,
    layout=@engine.LayoutStyle::default().with_w(Pt(130.0)).with_h(Pt(34.0)),
  )
  let grip = f.ui.button(f.scope, inner, 813UL, () => "Handle", () => ())
  let id = f.scope.signal(20UL)
  assert_true(f.driver.bind_record_key(row, () => Some(10UL)))
  assert_true(f.driver.bind_record_key(inner, () => Some(id.get())))
  let records : Array[UInt64?] = []
  assert_true(f.driver.on_drag(grip, e => records.push(e.record)))
  f.settle_layout()
  let r = f.key_rect(813UL)
  id.set(21UL)
  f.driver.push_pointer(r.x + 5.0, r.y + 5.0, Down)
  f.settle_layout()
  f.driver.push_pointer(r.x + 15.0, r.y + 5.0, Move)
  f.driver.push_pointer(r.x + 15.0, r.y + 5.0, Cancel)
  assert_eq(records, [Some(20UL), Some(20UL), Some(20UL)])
}
