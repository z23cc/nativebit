///|
priv struct SwipeFx {
  f : Fx
  open : @signal.Signal[(UInt64, @widgets.SwipeSide)?]
  /// The records of the rows, top to bottom.
  ids : @signal.Signal[Array[UInt64]]
  enabled : @signal.Signal[Bool]
  can_delete : @signal.Signal[Bool]
  log : Array[String]
  list : @signal.VirtualListHandle
}

///|
let swipe_ids : Array[UInt64] = Array::makei(40, i => i.to_uint64() + 100UL)

///|
fn swipe_key(row : Int32) -> UInt64 {
  row.to_uint64() + 600UL
}

///|
fn swipe_part(row : Int32, part : UInt64) -> UInt64 {
  @widgets.part_key(swipe_key(row), part)
}

///|
fn swipe_surface(row : Int32) -> UInt64 {
  swipe_part(row, 0x53555246UL)
}

///|
fn swipe_more(row : Int32) -> UInt64 {
  swipe_part(row, 0x4D4F5245UL)
}

///|
/// The button of action `i` of a side.
fn swipe_action(row : Int32, side : @widgets.SwipeSide, i : UInt64) -> UInt64 {
  let panel = swipe_part(
    row,
    if side is Leading {
      0x4C454144UL
    } else {
      0x54524149UL
    },
  )
  @widgets.part_key(@widgets.part_key(panel, 0x414354UL), i)
}

///|
fn swipe_text(
  f : Fx,
  sc : @signal.Scope,
  at : @signal.NodeHandle,
  text : () -> String,
) -> Unit {
  f.ui.text(sc, at, text, size=13.0, color=p => p.text_primary) |> ignore
}

///|
/// A list of forty records, 340 pt wide: Pin at the left, Delete and Archive at the right.
fn swipe_fx(full_swipe~ : Bool = true) -> SwipeFx raise {
  let f = layered_fx()
  let open = f.scope.signal(None)
  let ids = f.scope.signal(swipe_ids)
  let enabled = f.scope.signal(true)
  let can_delete = f.scope.signal(true)
  let log : Array[String] = []
  let box = f.ui.surface(f.scope, f.root, layout={
    ..@engine.LayoutStyle::default().with_w(Pt(340.0)),
    direction: Column,
    flex_shrink: 0.0,
  })
  let list = f.ui.list(
    f.scope,
    box,
    500UL,
    () => ids.get().length(),
    viewport_h=280.0,
    active=f.scope.signal(-1),
    selected=f.scope.signal(-1),
    (sc, row, index, _) => {
      let id = () => ids.get().get(index).unwrap_or(0UL)
      f.ui.swipe_row(
        sc,
        row,
        swipe_key(index),
        id,
        () => "Row \{id()}",
        open,
        (sc, at) => swipe_text(f, sc, at, () => "Row \{id()}"),
        leading=[@widgets.SwipeAction::new("Pin", id => log.push("pin \{id}"))],
        trailing=[
          @widgets.SwipeAction::new(
            "Delete",
            id => log.push("delete \{id} \{open.peek() is None}"),
            tone=Danger,
            enabled=() => can_delete.get(),
          ),
          @widgets.SwipeAction::new("Archive", id => log.push("archive \{id}")),
        ],
        on_press=id => log.push("press \{id}"),
        full_swipe~,
        enabled=() => enabled.get(),
      )
      |> ignore
    },
    focusable=false,
  )
  f.ui.close_swipe_on_scroll(f.scope, list.node(), open)
  f.settle_layout()
  { f, open, ids, enabled, can_delete, log, list, }
}

///|
/// Drags row `row` by `dx` in steps and leaves the pointer down.
fn SwipeFx::pull(
  self : SwipeFx,
  row : Int32,
  dx : Float,
  dy~ : Float = 0.0,
) -> (Float, Float) raise {
  let r = self.f.key_rect(swipe_key(row))
  let (x, y) = (r.x + 170.0, r.y + r.h / 2.0)
  self.f.driver.push_pointer(x, y, Down)
  for i in 1..<5 {
    let t = Float::from_int(i) / 4.0
    self.f.driver.push_pointer(x + dx * t, y + dy * t, Move)
    self.f.settle_layout()
  }
  (x + dx, y + dy)
}

///|
fn SwipeFx::swipe(self : SwipeFx, row : Int32, dx : Float) -> Unit raise {
  let (x, y) = self.pull(row, dx)
  self.f.driver.push_pointer(x, y, Up)
  self.f.settle_layout()
}

///|
/// Where the content of the row stands.
fn SwipeFx::shift(self : SwipeFx, row : Int32) -> Float {
  self.f.key_rect(swipe_surface(row)).x - self.f.key_rect(swipe_key(row)).x
}

///|
test "a swipe opens a side as wide as its actions and a small one goes back" {
  let w = swipe_fx()
  w.swipe(1, -20.0)
  assert_true(w.open.peek() is None)
  assert_eq(w.shift(1), 0.0)
  w.swipe(1, -90.0)
  assert_eq(w.open.peek(), Some((101UL, @widgets.Trailing)))
  let row = w.f.key_rect(swipe_key(1))
  let delete = w.f.key_rect(swipe_action(1, Trailing, 0UL))
  let archive = w.f.key_rect(swipe_action(1, Trailing, 1UL))
  // The first action is at the edge, and both are wholly in the row.
  assert_true((delete.x + delete.w - (row.x + row.w)).abs() < 0.6)
  assert_true((archive.x + archive.w - delete.x).abs() < 0.6)
  assert_true((w.shift(1) + delete.w + archive.w).abs() < 0.6)
  w.swipe(2, 60.0)
  assert_eq(w.open.peek(), Some((102UL, @widgets.Leading)))
  assert_eq(w.shift(1), 0.0)
  let pin = w.f.key_rect(swipe_action(2, Leading, 0UL))
  assert_true((w.shift(2) - pin.w).abs() < 0.6)
  assert_true(pin.x.abs() < 0.6)
  assert_true(w.log.is_empty())
  assert_eq(w.f.scene().duplicate_key_count(), 0)
}

///|
test "a long label has room, in a row that is mounted open too" {
  for side in ([Leading, Trailing] : Array[@widgets.SwipeSide]) {
    let f = layered_fx()
    let actions = [@widgets.SwipeAction::new("Mark as unread again", _ => ())]
    f.ui.swipe_row(
      f.scope,
      f.root,
      600UL,
      () => 1UL,
      () => "Row",
      f.scope.signal(Some((1UL, side))),
      (sc, at) => swipe_text(f, sc, at, () => "Row"),
      leading=actions,
      trailing=actions,
    )
    |> ignore
    f.settle_layout()
    let button = f.key_rect(swipe_action(0, side, 0UL))
    let text = f
      .scene()
      .children_ids(f.scene().find_unique_by_key(swipe_action(0, side, 0UL)))[0]
    let text = f.scene().abs_rect(text).unwrap()
    assert_true(text.w > 64.0)
    assert_true(button.x + button.w >= text.x + text.w + 8.0)
    assert_eq(f.key_rect(swipe_surface(0)).x.abs(), button.w)
  }
}

///|
test "a full swipe runs the outermost action once, for the record it began on" {
  let w = swipe_fx()
  w.swipe(1, -230.0)
  assert_eq(w.log, ["delete 101 true"])
  assert_eq(w.shift(1), 0.0)
  w.swipe(1, 230.0)
  assert_eq(w.log, ["delete 101 true", "pin 101"])
  // A disabled one only opens the row.
  w.can_delete.set(false)
  w.swipe(1, -230.0)
  assert_eq(w.log.length(), 2)
  assert_eq(w.open.peek(), Some((101UL, @widgets.Trailing)))
  // The record under the pointer goes away.
  w.open.set(None)
  w.can_delete.set(true)
  w.f.settle_layout()
  let (x, y) = w.pull(1, -230.0)
  w.ids.set(swipe_ids[2:].to_owned())
  w.f.driver.push_pointer(x, y, Up)
  w.f.settle_layout()
  assert_eq(w.log.length(), 2)
  assert_eq(w.shift(1), 0.0)
  let w = swipe_fx(full_swipe=false)
  w.swipe(1, -300.0)
  assert_true(w.log.is_empty())
  assert_eq(w.open.peek(), Some((101UL, @widgets.Trailing)))
}

///|
test "a drag up or down is no swipe, and no drag presses the row" {
  let w = swipe_fx()
  let (x, y) = w.pull(1, 5.0, dy=10.0)
  assert_eq(w.shift(1), 0.0)
  w.f.driver.push_pointer(x, y, Up)
  w.log.clear()
  let (x, y) = w.pull(1, -40.0)
  let (_, _) = (x, y)
  w.f.driver.push_pointer(x + 38.0, y, Move)
  w.f.driver.push_pointer(x + 38.0, y, Up)
  w.f.settle_layout()
  assert_true(w.log.is_empty())
  w.f.click_key(swipe_surface(1))
  w.f.settle_layout()
  assert_eq(w.log, ["press 101"])
  // Escape during the drag gives it up.
  let (x, y) = w.pull(1, -90.0)
  w.f.press(@engine.vk_escape) |> ignore
  w.f.driver.push_pointer(x, y, Up)
  w.f.settle_layout()
  assert_eq(w.shift(1), 0.0)
  assert_true(w.open.peek() is None)
  assert_eq(w.log, ["press 101"])
}

///|
test "an open row closes on its content, on a press elsewhere, on Escape and on a scroll" {
  let w = swipe_fx()
  w.swipe(1, -90.0)
  w.f.click_key(swipe_part(1, 0x504C4143UL))
  let r = w.f.key_rect(swipe_key(1))
  w.f.driver.push_pointer(r.x + 5.0, r.y + 5.0, Down)
  w.f.driver.push_pointer(r.x + 5.0, r.y + 5.0, Up)
  w.f.settle_layout()
  assert_true(w.open.peek() is None)
  w.log.clear()
  w.swipe(1, -90.0)
  w.f.click_key(swipe_surface(3))
  w.f.settle_layout()
  assert_true(w.open.peek() is None)
  assert_eq(w.log, ["press 103"])
  w.swipe(1, -90.0)
  w.f.press(@engine.vk_tab) |> ignore
  w.f.settle_layout()
  w.f.press(@engine.vk_escape) |> ignore
  w.f.settle_layout()
  assert_true(w.open.peek() is None)
  // The wheel over the open row reaches the list.
  w.swipe(1, -90.0)
  let r = w.f.key_rect(swipe_key(1))
  assert_true(
    w.f.driver.push_scroll(r.x + 40.0, r.y + 5.0, 0.0, 10.0, precise=true),
  )
  w.f.frame()
  w.f.frame()
  assert_eq(w.f.scene().scroll_offset_d(w.list.id()).unwrap().1, 10.0)
  assert_true(w.open.peek() is None)
}

///|
test "covered actions are no Tab stops and not in AX, and the menu has them all" {
  let w = swipe_fx()
  assert_true(w.f.ax().iter().find_first(r => r.label == "Delete") is None)
  w.f.press(@engine.vk_tab) |> ignore
  assert_true(w.f.on(swipe_surface(0)))
  w.f.press(@engine.vk_tab) |> ignore
  assert_true(w.f.on(swipe_more(0)))
  w.f.press(@engine.vk_tab) |> ignore
  assert_true(w.f.on(swipe_surface(1)))
  w.f.press(@engine.vk_tab) |> ignore
  w.f.press(@engine.vk_return) |> ignore
  w.f.settle_layout()
  assert_eq(w.f.menu_rows().map(r => r.label), ["Pin", "Delete", "Archive"])
  // A disclosure, open: the name does not have to say it.
  let more = ax_view(w.f.driver.encode_ax_packet_v7(1U).unwrap()).filter(r => {
    r.role == 27U
  })
  assert_true(more.iter().all(r => r.label == "Actions"))
  assert_eq(more.filter(r => has(r.flags, ax_expanded)).length(), 1)
  w.f.press(@engine.vk_down) |> ignore
  w.f.press(@engine.vk_return) |> ignore
  w.f.settle_layout()
  assert_eq(w.log, ["delete 101 true"])
  assert_true(w.f.on(swipe_more(1)))
}

///|
test "the actions of an open row are buttons, and focus is not lost with them" {
  let w = swipe_fx()
  w.open.set(Some((101UL, @widgets.Trailing)))
  w.f.settle_layout()
  let all = w.f.ax()
  let delete = all.iter().find_first(r => r.label == "Delete").unwrap()
  assert_true(has(delete.flags, ax_enabled | ax_press))
  assert_true(
    w.f.driver.focus_id(
      w.f.scene().find_unique_by_key(swipe_action(1, Trailing, 1UL)),
    ),
  )
  w.f.press(@engine.vk_return) |> ignore
  w.f.settle_layout()
  assert_eq(w.log, ["archive 101"])
  assert_true(w.f.on(swipe_more(1)))
  w.open.set(Some((101UL, @widgets.Trailing)))
  w.f.settle_layout()
  let all = w.f.ax()
  let delete = all.iter().find_first(r => r.label == "Delete").unwrap()
  assert_true(w.f.driver.push_ax_action_packed(1, delete.packed))
  w.f.settle_layout()
  assert_eq(w.log, ["archive 101", "delete 101 true"])
}

///|
test "a row that is no button closes on a press, and a swipe eats no later key" {
  let f = layered_fx()
  let open = f.scope.signal(None)
  let ran : Array[UInt64] = []
  f.ui.swipe_row(
    f.scope,
    f.root,
    600UL,
    () => 7UL,
    () => "Row",
    open,
    (sc, at) => swipe_text(f, sc, at, () => "Row"),
    trailing=[@widgets.SwipeAction::new("Delete", id => ran.push(id))],
  )
  |> ignore
  f.settle_layout()
  let r = f.key_rect(600UL)
  let drag = (to : Float) => {
    f.driver.push_pointer(r.x + 200.0, r.y + 5.0, Down)
    f.driver.push_pointer(r.x + 200.0 + to, r.y + 5.0, Move)
    f.driver.push_pointer(r.x + 200.0 + to, r.y + 5.0, Up)
  }
  drag(-60.0)
  f.settle_layout()
  assert_eq(open.peek(), Some((7UL, @widgets.Trailing)))
  drag(0.0)
  f.settle_layout()
  assert_true(open.peek() is None)
  drag(-60.0)
  f.settle_layout()
  open.set(None)
  f.settle_layout()
  assert_true(f.driver.focus_id(f.scene().find_unique_by_key(swipe_more(0))))
  f.press(@engine.vk_return) |> ignore
  f.settle_layout()
  assert_eq(f.menu_rows().map(r => r.label), ["Delete"])
}

///|
test "a disabled row does not move,and one that becomes disabled shuts" {
  let w = swipe_fx()
  w.open.set(Some((101UL, @widgets.Trailing)))
  w.f.settle_layout()
  assert_true(w.shift(1) < -100.0)
  w.enabled.set(false)
  w.f.settle_layout()
  assert_eq(w.shift(1), 0.0)
  w.swipe(2, -230.0)
  w.f.click_key(swipe_surface(2))
  w.f.settle_layout()
  assert_eq(w.shift(2), 0.0)
  assert_true(w.log.is_empty())
}

///|
test "a row opens by gliding with motion, at once without, and then the window sleeps" {
  for reduced in [false, true] {
    let f = layered_fx()
    let ext = @signal.WorkbenchExt::new(f.driver)
    assert_true(ext.install())
    ext.set_reduced_motion(reduced)
    let open = f.scope.signal(None)
    f.ui.swipe_row(
      f.scope,
      f.root,
      600UL,
      () => 1UL,
      () => "Row",
      open,
      (sc, at) => swipe_text(f, sc, at, () => "Row"),
      trailing=[@widgets.SwipeAction::new("Delete", _ => ())],
      motion=ext,
    )
    |> ignore
    f.at_ms(1000UL)
    f.at_ms(1016UL)
    let x = () => f.key_rect(swipe_surface(0)).x
    open.set(Some((1UL, @widgets.Trailing)))
    f.at_ms(1032UL)
    f.at_ms(1048UL)
    if reduced {
      assert_true(x() <= -64.0)
    } else {
      assert_true(x() < 0.0 && x() > -60.0)
    }
    for i in 0..<30 {
      f.at_ms(1064UL + 16UL * i.to_uint64())
    }
    assert_true(x() <= -64.0)
    assert_false(f.driver.needs_frame())
    assert_true(f.driver.work_wait_ms(1064UL + 16UL * 29UL, -1) < 0)
  }
}
