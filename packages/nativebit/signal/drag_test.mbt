///|
fn drag_log(
  driver : @signal.SceneDriver,
  node : @signal.NodeHandle,
) -> Ref[Array[@signal.DragEvent]] raise {
  let log : Ref[Array[@signal.DragEvent]] = Ref([])
  assert_true(driver.on_drag(node, ev => log.val.push(ev)))
  log
}

///|
fn drag_phases(
  log : Ref[Array[@signal.DragEvent]],
) -> Array[@engine.PointerPhase] {
  log.val.map(e => e.phase)
}

///|
test "a press captures the pointer: moves outside the node and the release still arrive" {
  let (driver, node, _) = native_fixture()
  let log = drag_log(driver, node)
  let shaper = @engine.DeterministicMetricsShaper::new()
  assert_true(driver.frame(shaper) is Staged(_))
  let r = driver.scene().abs_rect(node.id()).unwrap()
  driver.push_pointer(r.x + 4.0, r.y + 4.0, Move)
  assert_eq(log.val.length(), 0)
  driver.push_pointer(r.x + 4.0, r.y + 4.0, Down)
  assert_true(driver.dragging())
  driver.push_pointer(r.x + 250.0, r.y + 300.0, Move)
  driver.push_pointer(r.x + 260.0, r.y + 310.0, Up)
  assert_false(driver.dragging())
  assert_true(drag_phases(log) == [Down, Move, Up])
  let last = log.val[2]
  assert_eq(last.x, r.x + 260.0)
  assert_eq(last.start_x, r.x + 4.0)
  assert_eq(last.rect, r)
  // The session is over: nothing more is delivered.
  driver.push_pointer(r.x + 5.0, r.y + 5.0, Move)
  driver.push_pointer(r.x + 5.0, r.y + 5.0, Up)
  assert_eq(log.val.length(), 3)
}

///|
test "Escape, the primary modifier with a period, a pointer cancel and cancel_drag each end the session once" {
  let (driver, node, _) = native_fixture()
  let log = drag_log(driver, node)
  let shaper = @engine.DeterministicMetricsShaper::new()
  assert_true(driver.frame(shaper) is Staged(_))
  let r = driver.scene().abs_rect(node.id()).unwrap()
  let start = () => driver.push_pointer(r.x + 4.0, r.y + 4.0, Down)
  start()
  assert_eq(driver.push_key(@signal.KeyInput::key(@engine.vk_escape)), L1)
  assert_false(driver.dragging())
  driver.push_pointer(r.x + 9.0, r.y + 9.0, Move)
  driver.push_pointer(r.x + 9.0, r.y + 9.0, Up)
  assert_true(drag_phases(log) == [Down, Cancel])
  // Outside a drag Escape is not consumed by the drag.
  assert_true(driver.push_key(@signal.KeyInput::key(@engine.vk_escape)) != L1)
  log.val.clear()
  start()
  assert_eq(driver.push_key(@signal.KeyInput::chord(@engine.mod_meta, '.')), L1)
  assert_true(drag_phases(log) == [Down, Cancel])
  log.val.clear()
  start()
  driver.push_pointer(0.0, 0.0, Cancel)
  assert_true(drag_phases(log) == [Down, Cancel])
  log.val.clear()
  start()
  assert_true(driver.cancel_drag())
  assert_false(driver.cancel_drag())
  assert_true(drag_phases(log) == [Down, Cancel])
  // A cancelled press leaves no armed click behind.
  driver.push_pointer(r.x + 4.0, r.y + 4.0, Up)
  assert_eq(log.val.length(), 2)
}

///|
test "a second press cancels the open session before opening its own" {
  let (driver, node, _) = native_fixture()
  let log = drag_log(driver, node)
  let shaper = @engine.DeterministicMetricsShaper::new()
  assert_true(driver.frame(shaper) is Staged(_))
  let r = driver.scene().abs_rect(node.id()).unwrap()
  driver.push_pointer(r.x + 4.0, r.y + 4.0, Down)
  driver.push_pointer(r.x + 6.0, r.y + 6.0, Down)
  assert_true(drag_phases(log) == [Down, Cancel, Down])
  driver.push_pointer(r.x + 6.0, r.y + 6.0, Up)
  assert_true(drag_phases(log) == [Down, Cancel, Down, Up])
}

///|
test "a node that is disabled or released ends its session with Cancel, and a disabled node never starts one" {
  let (driver, node, sc) = native_fixture()
  let off = sc.signal(false)
  node.bind_control_flags(() => {
    if off.get() {
      @engine.ctrl_focusable | @engine.ctrl_disabled
    } else {
      @engine.ctrl_focusable
    }
  })
  let log = drag_log(driver, node)
  let shaper = @engine.DeterministicMetricsShaper::new()
  assert_true(driver.frame(shaper) is Staged(_))
  let r = driver.scene().abs_rect(node.id()).unwrap()
  driver.push_pointer(r.x + 4.0, r.y + 4.0, Down)
  off.set(true)
  driver.graph().flush() |> ignore
  driver.push_pointer(r.x + 40.0, r.y + 40.0, Move)
  assert_true(drag_phases(log) == [Down, Cancel])
  assert_false(driver.dragging())
  // Disabled when pressed: no session at all.
  log.val.clear()
  driver.push_pointer(r.x + 4.0, r.y + 4.0, Down)
  driver.push_pointer(r.x + 4.0, r.y + 4.0, Up)
  assert_eq(log.val.length(), 0)
  // Disabled by app code mid-drag: the settle that ends that code cancels it, with no pointer
  // event in between.
  off.set(false)
  driver.graph().flush() |> ignore
  assert_true(driver.frame(shaper) is Staged(_))
  log.val.clear()
  driver.push_pointer(r.x + 4.0, r.y + 4.0, Down)
  assert_true(driver.dragging())
  driver.invoke_app(() => off.set(true))
  assert_false(driver.dragging())
  assert_true(drag_phases(log) == [Down, Cancel])
  // Released by app code mid-drag: the same settle ends the session.
  off.set(false)
  driver.graph().flush() |> ignore
  let cs = sc.child()
  let other = @signal.NodeHandle::box(
    cs,
    driver.scene(),
    0xA2UL,
    layout=@engine.LayoutStyle::default().with_w(Pt(80.0)).with_h(Pt(30.0)),
  )
  assert_true(driver.root().unwrap().append(other))
  other.bind_control_flags(() => @engine.ctrl_focusable)
  let _ = drag_log(driver, other)
  assert_true(driver.frame(shaper) is Staged(_))
  let o = driver.scene().abs_rect(other.id()).unwrap()
  driver.push_pointer(o.x + 4.0, o.y + 4.0, Down)
  assert_true(driver.dragging())
  driver.invoke_app(() => cs.dispose())
  assert_false(driver.dragging())
}

///|
test "a drag handler runs batched and a release inside the node still clicks" {
  let (driver, node, sc) = native_fixture()
  let a = sc.signal(0)
  let b = sc.signal(0)
  let mut runs = 0
  sc.effect(() => {
    a.get() |> ignore
    b.get() |> ignore
    runs += 1
  })
  let clicks = sc.signal(0)
  assert_true(driver.on_action(node, () => clicks.update(v => v + 1)))
  assert_true(
    driver.on_drag(node, ev => {
      if ev.phase is Move {
        a.set(1)
        b.set(1)
      }
    }),
  )
  let shaper = @engine.DeterministicMetricsShaper::new()
  assert_true(driver.frame(shaper) is Staged(_))
  let r = driver.scene().abs_rect(node.id()).unwrap()
  driver.push_pointer(r.x + 4.0, r.y + 4.0, Down)
  let before = runs
  driver.push_pointer(r.x + 5.0, r.y + 5.0, Move)
  assert_eq(runs, before + 1)
  driver.push_pointer(r.x + 6.0, r.y + 6.0, Up)
  assert_eq(clicks.peek(), 1)
}

///|
/// G2: a node hidden after Down ends its session with one Cancel, and gets no Move after it.
test "G2: a drag node hidden after Down gets one Cancel and no Move" {
  let (d, node, _) = native_fixture()
  let log = drag_log(d, node)
  let sh = @engine.DeterministicMetricsShaper::new()
  assert_true(d.frame(sh) is Staged(_))
  let r = d.scene().abs_rect(node.id()).unwrap()
  d.push_pointer(r.x + 4.0, r.y + 4.0, Down)
  assert_true(d.set_hidden(node, true))
  d.scene().mark_dirty(@engine.dirty_paint)
  d.frame(sh) |> ignore
  d.push_pointer(r.x + 8.0, r.y + 8.0, Move)
  d.push_pointer(r.x + 9.0, r.y + 9.0, Move)
  assert_true(drag_phases(log) == [Down, Cancel])
  assert_false(d.dragging())
}

///|
/// G2 without a frame in between: the next Move finds the node hidden and cancels instead.
test "G2: a Move right after hiding the node cancels instead of moving" {
  let (d, node, _) = native_fixture()
  let log = drag_log(d, node)
  let sh = @engine.DeterministicMetricsShaper::new()
  assert_true(d.frame(sh) is Staged(_))
  let r = d.scene().abs_rect(node.id()).unwrap()
  d.push_pointer(r.x + 4.0, r.y + 4.0, Down)
  assert_true(d.set_hidden(node, true))
  d.push_pointer(r.x + 8.0, r.y + 8.0, Move)
  d.push_pointer(r.x + 9.0, r.y + 9.0, Move)
  assert_true(drag_phases(log) == [Down, Cancel])
}

///|
/// G17: Click and drag on one node; disabled after Down, enabled again, then released: one
/// Cancel and no click. Without the cancel the release still clicks.
test "G17: a drag cancelled by disabling its node leaves no click for the release" {
  let (d, node, sc) = native_fixture()
  let log = drag_log(d, node)
  let disabled = sc.signal(false)
  node.bind_control_flags(() => {
    if disabled.get() {
      @engine.ctrl_disabled
    } else {
      @engine.ctrl_focusable
    }
  })
  let mut hits = 0
  assert_true(d.on_action(node, () => hits += 1))
  let sh = @engine.DeterministicMetricsShaper::new()
  assert_true(d.frame(sh) is Staged(_))
  let r = d.scene().abs_rect(node.id()).unwrap()
  d.push_pointer(r.x + 4.0, r.y + 4.0, Down)
  disabled.set(true)
  d.frame(sh) |> ignore
  assert_true(drag_phases(log) == [Down, Cancel])
  disabled.set(false)
  d.frame(sh) |> ignore
  d.push_pointer(r.x + 4.0, r.y + 4.0, Up)
  assert_eq(hits, 0)
  assert_true(drag_phases(log) == [Down, Cancel])
  // An uncancelled press and release on the same node still clicks.
  d.push_pointer(r.x + 4.0, r.y + 4.0, Down)
  d.push_pointer(r.x + 4.0, r.y + 4.0, Up)
  assert_eq(hits, 1)
  assert_true(drag_phases(log) == [Down, Cancel, Down, Up])
}

///|
test "Retry replays Down against the accepted hit area and freezes that rect through Up" {
  let (d, node, _) = native_fixture()
  let log = drag_log(d, node)
  let shaper = @engine.DeterministicMetricsShaper::new()
  assert_true(d.frame(shaper) is Staged(_))
  let shown = d.scene().abs_rect(node.id()).unwrap()
  let x = shown.x + shown.w - 2.0
  let y = shown.y + 4.0
  assert_true(
    node.write_layout(
      @engine.LayoutStyle::default().with_w(Pt(20.0)).with_h(Pt(30.0)),
    ),
  )
  let result = d.frame(shaper, submit=_ => {
    d.push_pointer(x, y, Down)
    try! assert_eq(d.pending_input(), 1)
    try! assert_true(log.val.is_empty())
    Retry
  })
  assert_true(result is Staged(Retry))
  let staged = d.scene().abs_rect(node.id()).unwrap()
  assert_true(staged.x + staged.w < x)
  assert_eq(drag_phases(log), [Down])
  assert_eq(log.val[0].rect, shown)
  assert_true(d.frame(shaper) is Staged(_))
  assert_eq(d.scene().abs_rect(node.id()), Some(staged))
  d.push_pointer(x + 100.0, y, Move)
  d.push_pointer(x + 150.0, y, Up)
  assert_eq(drag_phases(log), [Down, Move, Up])
  for event in log.val {
    assert_eq(event.rect, shown)
    assert_eq(event.start_x, x)
    assert_eq(event.start_y, y)
  }
}

///|
test "Down settles pending disable and removal before looking up a drag handler" {
  for remove in [false, true] {
    let (_, d) = sig_driver()
    let root = d.mount_root(1UL, layout=sig_root_layout()).unwrap()
    let sc = d.root_scope()
    let child = sc.child()
    let node = @signal.NodeHandle::box(
      child,
      d.scene(),
      2UL,
      layout=field_layout(),
    )
    assert_true(root.append(node))
    let stale = sc.signal(false)
    node.bind_control_flags(() => {
      if stale.get() && !remove {
        @engine.ctrl_disabled
      } else {
        @engine.ctrl_focusable
      }
    })
    sc.effect(() => if stale.get() && remove { child.dispose() })
    let log = drag_log(d, node)
    assert_true(d.frame(@engine.DeterministicMetricsShaper::new()) is Staged(_))
    let r = d.scene().abs_rect(node.id()).unwrap()
    stale.set(true)
    d.push_pointer(r.x + 2.0, r.y + 2.0, Down)
    assert_false(d.dragging())
    assert_eq(node.is_alive(), !remove)
    d.push_pointer(r.x + 8.0, r.y + 2.0, Up)
    assert_true(log.val.is_empty())
  }
}

///|
test "opening a modal from drag Down cancels that same session before the next input" {
  let f = modal_fixture()
  let phases = []
  assert_true(
    f.d.on_drag(f.main_btn, ev => {
      phases.push(ev.phase)
      if ev.phase is Down {
        f.open.set(true)
      }
    }),
  )
  assert_true(lframe(f.d) is Staged(_))
  let r = f.d.scene().abs_rect(f.main_btn.id()).unwrap()
  f.d.push_pointer(r.x + 2.0, r.y + 2.0, Down)
  assert_false(f.d.dragging())
  assert_eq(phases, [Down, Cancel])
  f.d.push_pointer(r.x + 22.0, r.y + 2.0, Move)
  f.d.push_pointer(r.x + 22.0, r.y + 2.0, Up)
  assert_eq(phases, [Down, Cancel])
}

///|
test "secondary and auxiliary presses neither start nor interrupt a primary drag" {
  let (d, node, _) = native_fixture()
  let log = drag_log(d, node)
  assert_true(d.frame(@engine.DeterministicMetricsShaper::new()) is Staged(_))
  let r = d.scene().abs_rect(node.id()).unwrap()
  let other_buttons = () => {
    for button in [@engine.PointerButton::Secondary, Aux] {
      d.push_pointer(r.x + 2.0, r.y + 2.0, Down, button~)
      d.push_pointer(r.x + 2.0, r.y + 2.0, Up, button~)
    }
  }
  other_buttons()
  assert_true(log.val.is_empty())
  d.push_pointer(r.x + 5.0, r.y + 5.0, Down)
  other_buttons()
  assert_true(d.dragging())
  d.push_pointer(r.x + 100.0, r.y + 100.0, Up)
  assert_eq(drag_phases(log), [Down, Up])
  assert_eq(log.val[1].start_x, r.x + 5.0)
}

///|
test "host Cancel and explicit capture loss each report the last position only once" {
  for explicit in [false, true] {
    let (d, node, _) = native_fixture()
    let log = drag_log(d, node)
    assert_true(d.frame(@engine.DeterministicMetricsShaper::new()) is Staged(_))
    let r = d.scene().abs_rect(node.id()).unwrap()
    d.push_pointer(r.x + 4.0, r.y + 3.0, Down)
    d.push_pointer(r.x + 100.0, r.y + 45.0, Move)
    if explicit {
      assert_true(d.cancel_pointer_capture())
      assert_false(d.cancel_pointer_capture())
    } else {
      d.push_pointer(0.0, 0.0, Cancel)
    }
    d.push_pointer(r.x + 110.0, r.y + 50.0, Up)
    assert_eq(drag_phases(log), [Down, Move, Cancel])
    assert_eq(log.val[2], { ..log.val[1], phase: Cancel, })
  }
}

///|
test "disposing the driver root scope drops an active drag silently" {
  let (d, node, _) = native_fixture()
  let log = drag_log(d, node)
  assert_true(d.frame(@engine.DeterministicMetricsShaper::new()) is Staged(_))
  let r = d.scene().abs_rect(node.id()).unwrap()
  d.push_pointer(r.x + 2.0, r.y + 2.0, Down)
  assert_true(d.dragging())
  d.root_scope().dispose()
  assert_false(d.dragging())
  assert_false(d.cancel_drag())
  assert_eq(drag_phases(log), [Down])
}

///|
test "a click on the drag target is delivered after drag Up" {
  let (d, node, _) = native_fixture()
  let order = []
  assert_true(d.on_action(node, () => order.push("click")))
  assert_true(
    d.on_drag(node, ev => {
      order.push(
        match ev.phase {
          Down => "down"
          Up => "up"
          Move => "move"
          Cancel => "cancel"
        },
      )
    }),
  )
  assert_true(d.frame(@engine.DeterministicMetricsShaper::new()) is Staged(_))
  click_node(d, node)
  assert_eq(order, ["down", "up", "click"])
}

///|
test "a tracked drop zone follows accepted frames without becoming a drag source" {
  let (d, node, _) = native_fixture()
  let bounds = d.track_drag_bounds(node)
  let shaper = @engine.DeterministicMetricsShaper::new()
  assert_eq(bounds(), None)
  assert_true(d.frame(shaper) is Staged(_))
  let shown = d.scene().abs_rect(node.id()).unwrap()
  assert_eq(bounds(), Some(shown))
  d.push_pointer(shown.x + 2.0, shown.y + 2.0, Down)
  assert_false(d.dragging())
  d.push_pointer(shown.x + 2.0, shown.y + 2.0, Up)
  assert_true(node.write_layout(field_layout()))
  assert_true(d.frame(shaper, submit=_ => Retry) is Staged(Retry))
  let resized = d.scene().abs_rect(node.id()).unwrap()
  assert_true(resized != shown)
  assert_eq(bounds(), Some(shown))
  assert_true(d.frame(shaper) is Staged(Accepted))
  assert_eq(bounds(), Some(resized))
  assert_true(d.set_hidden(node, true))
  assert_eq(bounds(), None)
  assert_true(d.set_hidden(node, false))
  assert_eq(bounds(), Some(resized))
  d.root_scope().dispose()
  assert_eq(bounds(), None)
}

///|
test "window focus loss or Tab cancels drag once and disarms the release click" {
  for tab in [false, true] {
    let (d, node, _) = native_fixture()
    let clicks = Ref(0)
    assert_true(d.on_action(node, () => clicks.val += 1))
    let log = drag_log(d, node)
    assert_true(d.frame(@engine.DeterministicMetricsShaper::new()) is Staged(_))
    let r = d.scene().abs_rect(node.id()).unwrap()
    d.push_pointer(r.x + 4.0, r.y + 4.0, Down)
    assert_true(d.dragging())
    if tab {
      d.push_key(@signal.KeyInput::key(@engine.vk_tab)) |> ignore
    } else {
      d.push_window_focus(false)
    }
    assert_false(d.dragging())
    assert_true(drag_phases(log) == [Down, Cancel])
    d.push_pointer(r.x + 4.0, r.y + 4.0, Up)
    assert_true(drag_phases(log) == [Down, Cancel])
    assert_eq(clicks.val, 0)
  }
}

///|
test "touch directions come from the winning drag without sending a press" {
  let (d, node, _) = native_fixture()
  let called = Ref(0)
  let handler = (_ : @signal.DragEvent) => called.val += 1
  assert_true(d.on_drag(node, handler, touch_y=true))
  assert_true(d.frame(@engine.DeterministicMetricsShaper::new()) is Staged(_))
  let r = d.scene().abs_rect(node.id()).unwrap()
  let hit = () => d.touch_axes(r.x + 4, r.y + 4)
  assert_eq(hit(), 2)
  assert_true(d.on_drag(node, handler, touch_x=true, touch_y=true))
  assert_eq(hit(), 3)
  assert_true(d.on_drag(node, handler))
  assert_eq(hit(), 0)
  assert_eq(called.val, 0)
  assert_false(d.dragging())
}

///|
test "a drag without reserved axes defers touch for the accepted record" {
  let (d, node, sc) = native_fixture()
  let record = sc.signal(7UL)
  node.bind_paint(() => {
    let v = record.get().to_int()
    Some({ ..@engine.PaintStyle::default(), bg: @nb.Color::rgb(v, v, v), })
  })
  assert_true(d.bind_record_key(node, () => Some(record.get())))
  assert_true(d.on_drag(node, _ => ()))
  let shaper = @engine.DeterministicMetricsShaper::new()
  assert_true(d.frame(shaper) is Staged(_))
  let r = d.scene().abs_rect(node.id()).unwrap()
  let hit = () => d.touch_target(r.x + 4, r.y + 4)
  let first = hit()
  assert_eq(first.axes, 0)
  assert_true(first.defer_press)
  record.set(8UL)
  assert_eq(hit(), first)
  assert_true(d.frame(shaper) is Staged(_))
  let next = hit()
  assert_eq(next.axes, 0)
  assert_true(next.defer_press)
  assert_true(next != first)
}
