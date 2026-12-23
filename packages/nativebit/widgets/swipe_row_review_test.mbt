///|
/// A row of its own, 340 pt wide, with a text field, a button and a slider in it. A swipe all the way
/// deletes.
priv struct BusyRow {
  f : Fx
  open : @signal.Signal[(UInt64, @widgets.SwipeSide)?]
  text : @signal.TextBuffer
  log : Array[String]
}

///|
fn busy_row() -> BusyRow raise {
  let f = layered_fx(w=340.0)
  let open = f.scope.signal(None)
  let text = @signal.TextBuffer::new(f.scope, initial="a subject line")
  let value = f.scope.signal(5.0)
  let log = []
  f.ui.swipe_row(
    f.scope,
    f.root,
    600UL,
    () => 7UL,
    () => "Row",
    open,
    (sc, at) => {
      f.ui.text_input(sc, at, 901UL, text, width=100.0) |> ignore
      f.ui.button(sc, at, 902UL, () => "Child", () => log.push("child"))
      |> ignore
      f.ui.slider(
        sc,
        at,
        903UL,
        "Level",
        () => value.get(),
        v => {
          value.set(v)
          log.push("slide")
        },
        max=10.0,
        width_pt=100.0,
      )
      |> ignore
    },
    leading=[@widgets.SwipeAction::new("Pin", _ => log.push("pin"))],
    trailing=[@widgets.SwipeAction::new("Delete", _ => log.push("delete"))],
    full_swipe=true,
  )
  |> ignore
  f.settle_hosted()
  { f, open, text, log, }
}

///|
/// Drags from near the right end of node `key` by `dx`.
fn BusyRow::drag(self : BusyRow, key : UInt64, dx : Float) -> Unit raise {
  let r = self.f.key_rect(key)
  let (x, y) = (r.x + r.w - 6.0, r.y + r.h / 2.0)
  self.f.driver.push_pointer(x, y, Down)
  for i in 1..<5 {
    self.f.driver.push_pointer(x + dx * Float::from_int(i) / 4.0, y, Move)
    self.f.settle_hosted()
  }
  self.f.driver.push_pointer(x + dx, y, Up)
  self.f.settle_hosted()
}

///|
test "a drag that selects text in a row leaves the row alone" {
  let w = busy_row()
  w.drag(901UL, -230.0)
  assert_true(w.f.on(901UL))
  let (start, end) = w.text.selection()
  assert_true(start != end)
  assert_eq(w.log, [])
  assert_true(w.open.peek() is None)
}

///|
test "a slider in a row keeps its drag" {
  let w = busy_row()
  w.drag(903UL, -60.0)
  assert_true(w.log.contains("slide"))
  assert_false(w.log.contains("delete"))
  assert_true(w.open.peek() is None)
}

///|
test "a swipe that begins on a button in the row does not press it" {
  let w = busy_row()
  w.drag(902UL, -45.0)
  assert_eq(w.open.peek(), Some((7UL, @widgets.Trailing)))
  assert_eq(w.log, [])
  // Nor does the press that closes the row, and the next one does.
  w.drag(902UL, 0.0)
  assert_true(w.open.peek() is None)
  assert_eq(w.log, [])
  w.drag(902UL, 0.0)
  assert_eq(w.log, ["child"])
}

///|
test "a full swipe has to be asked for" {
  let f = layered_fx(w=340.0)
  let open = f.scope.signal(None)
  let log : Array[UInt64] = []
  f.ui.swipe_row(
    f.scope,
    f.root,
    600UL,
    () => 7UL,
    () => "Row",
    open,
    (sc, at) => swipe_text(f, sc, at, () => "row"),
    trailing=[@widgets.SwipeAction::new("Delete", id => log.push(id))],
  )
  |> ignore
  f.settle_layout()
  let r = f.key_rect(600UL)
  let (x, y) = (r.x + r.w - 5.0, r.y + 5.0)
  f.driver.push_pointer(x, y, Down)
  f.driver.push_pointer(x - 320.0, y, Move)
  f.settle_layout()
  f.driver.push_pointer(x - 320.0, y, Up)
  f.settle_layout()
  assert_eq(log, [])
  assert_eq(open.peek(), Some((7UL, @widgets.Trailing)))
}

///|
test "a swipe is for the record that was on screen" {
  let w = swipe_fx()
  let r = w.f.key_rect(swipe_key(1))
  let (x, y) = (r.x + 260.0, r.y + r.h / 2.0)
  // The list moved up under the pointer and no frame has shown it yet.
  w.ids.set(swipe_ids[2:].to_owned())
  w.f.driver.push_pointer(x, y, Down)
  w.f.driver.push_pointer(x - 240.0, y, Move)
  w.f.driver.push_pointer(x - 240.0, y, Up)
  w.f.settle_layout()
  assert_eq(w.log, [])
  assert_true(w.open.peek() is None)
  assert_eq(w.shift(1), 0.0)
}

///|
test "the menu button opens for the record that was on screen" {
  let w = swipe_fx()
  let r = w.f.key_rect(swipe_more(1))
  let (x, y) = (r.x + r.w / 2.0, r.y + r.h / 2.0)
  w.ids.set(swipe_ids[2:].to_owned())
  w.f.driver.push_pointer(x, y, Down)
  w.f.driver.push_pointer(x, y, Up)
  w.f.settle_layout()
  let view = ax_view(w.f.driver.encode_ax_packet_v6(1U).unwrap())
  assert_false(view.iter().any(n => n.label == "Delete"))
  // The frame has shown it now.
  w.f.driver.push_pointer(x, y, Down)
  w.f.driver.push_pointer(x, y, Up)
  w.f.settle_layout()
  let view = ax_view(w.f.driver.encode_ax_packet_v6(2U).unwrap())
  assert_true(view.iter().any(n => n.label == "Delete"))
}

///|
test "one long move opens a row no frame has measured" {
  let w = swipe_fx(full_swipe=false)
  let r = w.f.key_rect(swipe_key(1))
  let (x, y) = (r.x + 240.0, r.y + r.h / 2.0)
  w.f.driver.push_pointer(x, y, Down)
  w.f.driver.push_pointer(x - 140.0, y, Move)
  w.f.driver.push_pointer(x - 140.0, y, Up)
  w.f.settle_layout()
  assert_eq(w.open.peek(), Some((101UL, @widgets.Trailing)))
}

///|
test "Escape closes what the pointer opened with nothing focused" {
  for dx in ([-90.0, 90.0] : Array[Float]) {
    let w = swipe_fx()
    assert_false(w.f.focused().is_present())
    w.swipe(1, dx)
    assert_true(w.open.peek() is Some(_))
    w.f.press(@engine.vk_escape) |> ignore
    w.f.settle_layout()
    assert_true(w.open.peek() is None)
    assert_eq(w.shift(1), 0.0)
    assert_eq(w.log, [])
  }
}
