///|
test "a vertical drag that ends inside the surface never presses the row" {
  let w = swipe_fx()
  let (x, y) = w.pull(1, 0.0, dy=10.0)
  w.f.driver.push_pointer(x, y, Up)
  w.f.settle_layout()
  assert_eq(w.open.peek(), None)
  assert_eq(w.log, [])
}

///|
test "a short swipe before the next frame still snaps closed" {
  let w = swipe_fx()
  let r = w.f.key_rect(swipe_key(1))
  let (x, y) = (r.x + 100.0, r.y + r.h / 2.0)
  w.f.driver.push_pointer(x, y, Down)
  w.f.driver.push_pointer(x - 12.0, y, Move)
  w.f.driver.push_pointer(x - 12.0, y, Up)
  w.f.settle_layout()
  assert_eq(w.open.peek(), None)
  assert_eq(w.log, [])
}

///|
test "an open record removed from the list leaves no buttons on its replacement" {
  let w = swipe_fx()
  w.swipe(1, -90.0)
  w.ids.set(swipe_ids[2:].to_owned())
  w.f.settle_layout()
  assert_eq(w.shift(1), 0.0)
  assert_false(
    w.f.ax().iter().any(r => r.label == "Delete" || r.label == "Archive"),
  )
  w.f.click_key(swipe_surface(1))
  assert_eq(w.log, ["press 103"])
}

///|
test "a swipe menu closes when its record is replaced" {
  let w = swipe_fx()
  w.f.click_key(swipe_more(1))
  w.f.settle_layout()
  assert_eq(w.f.menu_rows().length(), 3)
  w.ids.set(swipe_ids[2:].to_owned())
  w.f.settle_layout()
  assert_eq(w.f.menu_rows().length(), 0)
  assert_eq(w.log, [])
}

///|
test "one-sided rows keep their actions and ignore a swipe toward the absent side" {
  for side in ([@widgets.Leading, Trailing] : Array[@widgets.SwipeSide]) {
    let f = layered_fx()
    let open = f.scope.signal(None)
    let ran : Array[UInt64] = []
    let actions = [@widgets.SwipeAction::new("Save", id => ran.push(id))]
    f.ui.swipe_row(
      f.scope,
      f.root,
      600UL,
      () => 7UL,
      () => "Item",
      open,
      (sc, at) => swipe_text(f, sc, at, () => "Item"),
      leading=if side is Leading { actions } else { [] },
      trailing=if side is Trailing { actions } else { [] },
    )
    |> ignore
    actions.clear()
    f.settle_layout()
    let r = f.key_rect(swipe_key(0))
    let (x, y) = (r.x + r.w / 2.0, r.y + r.h / 2.0)
    let dx : Float = if side is Leading { 60.0 } else { -60.0 }
    for delta in [-dx, dx] {
      f.driver.push_pointer(x, y, Down)
      f.driver.push_pointer(x + delta, y, Move)
      f.settle_layout()
      f.driver.push_pointer(x + delta, y, Up)
      f.settle_layout()
      if delta == -dx {
        assert_eq(open.peek(), None)
      }
    }
    assert_eq(open.peek(), Some((7UL, side)))
    let action = f.ax_by_key(swipe_action(0, side, 0UL))
    assert_true(f.driver.push_ax_action_packed(1, action.packed))
    f.settle_layout()
    assert_eq(open.peek(), None)
    assert_eq(ran, [7UL])
  }
}

///|
test "a full swipe is cancelled if its row unmounts while held" {
  let w = swipe_fx()
  let (x, y) = w.pull(1, -250.0)
  w.ids.set([])
  w.f.settle_layout()
  w.f.driver.push_pointer(x, y, Up)
  w.f.settle_layout()
  assert_eq(w.log, [])
  assert_eq(w.open.peek(), None)
}

///|
test "a disabled row exposes no action through its surface or menu" {
  let w = swipe_fx()
  let more = w.f.ax_by_key(swipe_more(1))
  let surface = w.f.ax_by_key(swipe_surface(1))
  w.enabled.set(false)
  w.f.settle_layout()
  for key in [swipe_surface(1), swipe_more(1)] {
    let node = w.f.ax_by_key(key)
    assert_false(has_any(node.flags, ax_press | ax_enabled | ax_focusable))
  }
  w.f.driver.push_ax_action_packed(1, more.packed) |> ignore
  w.f.driver.push_ax_action_packed(1, surface.packed) |> ignore
  w.f.settle_layout()
  assert_eq(w.f.menu_rows().length(), 0)
  assert_eq(w.log, [])
}

///|
test "adjacent rows may share their action objects without sharing keys or record ids" {
  let f = layered_fx(w=680.0)
  let line = f.ui.surface(f.scope, f.root, layout={
    ..@engine.LayoutStyle::default(),
    direction: Row,
  })
  let ran : Array[UInt64] = []
  let actions = [@widgets.SwipeAction::new("Pin", id => ran.push(id))]
  for i in 0..<2 {
    let item = i.to_uint64() + 100UL
    let box = f.ui.surface(
      f.scope,
      line,
      layout=@engine.LayoutStyle::default().with_w(Pt(340.0)),
    )
    f.ui.swipe_row(
      f.scope,
      box,
      swipe_key(i),
      () => item,
      () => "Item",
      f.scope.signal(Some((item, @widgets.Leading))),
      (sc, at) => swipe_text(f, sc, at, () => "Item"),
      leading=actions,
    )
    |> ignore
  }
  f.settle_layout()
  assert_eq(f.scene().duplicate_key_count(), 0)
  for i in 0..<2 {
    let pin = f.ax_by_key(swipe_action(i, Leading, 0UL))
    assert_true(f.driver.push_ax_action_packed(1, pin.packed))
    f.settle_layout()
  }
  assert_eq(ran, [100UL, 101UL])
}

///|
test "disabling a row before release cancels a partial swipe" {
  let w = swipe_fx()
  let (x, y) = w.pull(1, -90.0)
  w.enabled.set(false)
  w.f.settle_layout()
  w.f.driver.push_pointer(x, y, Up)
  w.f.settle_layout()
  assert_eq(w.open.peek(), None)
  w.enabled.set(true)
  w.f.settle_layout()
  assert_eq(w.shift(1), 0.0)
  assert_eq(w.log, [])
}
