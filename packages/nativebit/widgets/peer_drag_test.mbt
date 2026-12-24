///|
test "a typed drag never selects a foreign row at the same stable id" {
  let a = fx(w=240.0)
  let b = fx(w=240.0)
  let group = @widgets.DragGroup::new()
  let received = []
  let source = p33_slot(a, 10UL)
  p33_slot(a, 20UL) |> ignore
  p33_slot(b, 10UL) |> ignore
  let over = b.ui.drop_target(p33_slot(b, 20UL), group, _ => true, n => {
    received.push(n)
  })
  assert_true(a.ui.draggable(source, group, () => 23))
  a.frame()
  b.frame()
  p33_drag_to(a, 10UL, 20UL)
  assert_false(over())
  p33_release(a, 20UL)
  assert_true(received.is_empty())
}

///|
test "typed drag visits another scene, rechecks acceptance and stops on teardown" {
  let a = fx(w=240.0)
  let b = fx(w=240.0)
  assert_true(a.driver.bind_window(1U))
  assert_true(b.driver.bind_window(2U))
  let group = @widgets.DragGroup::new()
  let received = []
  let source = p33_slot(a, 10UL)
  p33_slot(a, 20UL) |> ignore
  let target = p33_slot(b, 10UL)
  let enabled = Ref(true)
  let closing = Ref(false)
  let over = b.ui.drop_target(
    target,
    group,
    _ => {
      if closing.val {
        b.driver.detach_window(b.driver.window_serial()) |> ignore
      }
      enabled.val
    },
    n => received.push(n),
  )
  assert_true(a.ui.draggable(source, group, () => 23))
  a.frame()
  b.frame()
  a.driver.set_drag_picker(
    Some((mode, x, y) => {
      if mode == 0 && x < 0 {
        (0, 2U, x + 240, y)
      } else {
        (-1, 0U, 0.0, 0.0)
      }
    }),
  )
  let enter = fn() raise {
    p33_drag_to(a, 10UL, 20UL)
    a.p33_pointer(-230, 20, Move)
    assert_true(over())
  }
  enter()
  a.p33_pointer(30, 20, Move)
  assert_false(over())
  a.p33_pointer(-230, 20, Move)
  enabled.val = false
  a.p33_pointer(-230, 20, Up)
  assert_false(over())
  assert_true(received.is_empty())
  enabled.val = true
  enter()
  a.p33_pointer(-230, 20, Up)
  assert_false(over())
  assert_eq(received, [23])
  enter()
  a.step_key(@engine.vk_escape)
  assert_false(over())
  enter()
  closing.val = true
  a.p33_pointer(-230, 20, Up)
  assert_false(over())
  assert_eq(received, [23])
}

///|
test "a compositor handoff keeps the typed value until drop or source close" {
  let a = fx(w=240.0)
  let b = fx(w=240.0)
  assert_true(a.driver.bind_window(1U))
  assert_true(b.driver.bind_window(2U))
  let group = @widgets.DragGroup::new()
  let received = []
  let source = p33_slot(a, 10UL)
  p33_slot(a, 20UL) |> ignore
  let over = b.ui.drop_target(p33_slot(b, 10UL), group, _ => true, n => {
    received.push(n)
  })
  assert_true(a.ui.draggable(source, group, () => 29))
  let status = Ref(0)
  a.driver.set_drag_picker(
    Some((mode, _, _) => {
      match mode {
        1 => (2, 0U, 0.0, 0.0)
        2 => (status.val, 2U, 15.0, 20.0)
        _ => (-1, 0U, 0.0, 0.0)
      }
    }),
  )
  a.frame()
  b.frame()
  for result in [1, -1, 0] {
    status.val = 0
    p33_drag_to(a, 10UL, 20UL)
    a.p33_pointer(-230, 20, Move)
    a.driver.cancel_drag() |> ignore
    assert_true(a.driver.drag_pending())
    a.driver.poll_drag()
    assert_true(over())
    if result == 0 {
      assert_true(a.driver.detach_window(a.driver.window_serial()))
    } else {
      status.val = result
    }
    a.driver.poll_drag()
    assert_false(over())
    assert_false(a.driver.drag_pending())
    assert_eq(received, [29])
  }
}
