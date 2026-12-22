///|
test "a keyboard move writes the cursor signal, and a mirror that writes it back does not loop" {
  let (driver, list, _) = virtual_list_fixture()
  let shaper = @engine.DeterministicMetricsShaper::new()
  let cursor = driver.root_scope().signal(-1)
  driver.track_virtual_list(list, cursor~)
  driver.frame(shaper) |> ignore
  let heard : Array[Int32] = []
  driver
  .root_scope()
  .effect(() => {
    let row = cursor.get()
    heard.push(row)
    // An app mirroring the cursor into its own state writes the row back.
    driver.set_list_cursor(list, row)
  })
  driver.set_list_cursor(list, 5)
  driver.set_list_cursor(list, 9)
  driver.frame(shaper) |> ignore
  // The app's two writes settle together: the mirror hears the last one, once.
  assert_eq(heard, [-1, 9])
  assert_eq(driver.list_cursor(list), 9)
  let _ = driver.scene().try_restore_focus(list.id(), 300.0, 400.0)
  assert_eq(driver.push_key(@signal.KeyInput::key(@engine.vk_down)), L1a)
  assert_eq(driver.push_key(@signal.KeyInput::key(@engine.vk_down)), L1a)
  assert_eq(heard, [-1, 9, 10, 11])
  assert_eq(driver.graph().pending_effects(), 0)
}

///|
test "a reveal repeats on an unchanged row" {
  let (driver, list, _) = virtual_list_fixture()
  let shaper = @engine.DeterministicMetricsShaper::new()
  driver.frame(shaper) |> ignore
  driver.set_list_cursor(list, 400)
  driver.frame(shaper) |> ignore
  let (first, last) = list.window()
  assert_true(first <= 400 && 400 < last)
  driver.scene().apply_scroll_request(list.id(), 0.0, 0.0) |> ignore
  driver.frame(shaper) |> ignore
  assert_true(list.window().0 < 400 - 40)
  driver.set_list_cursor(list, 400)
  driver.frame(shaper) |> ignore
  let (first, last) = list.window()
  assert_true(first <= 400 && 400 < last)
}

///|
test "a cursor set before the first layout reveals its row once the list has a height" {
  let (driver, list, _) = virtual_list_fixture()
  let shaper = @engine.DeterministicMetricsShaper::new()
  assert_eq(list.window(), (0, 32))
  driver.set_list_cursor(list, 700)
  assert_eq(driver.list_cursor(list), 700)
  for _ in 0..<3 {
    driver.frame(shaper) |> ignore
  }
  let (first, last) = list.window()
  assert_true(first <= 700 && 700 < last, msg="window \{first}..\{last}")
}

///|
test "clearing the cursor cancels the reveal it replaced" {
  let (driver, list, _) = virtual_list_fixture()
  let shaper = @engine.DeterministicMetricsShaper::new()
  driver.set_list_cursor(list, 400)
  driver.set_list_cursor(list, -1)
  for _ in 0..<3 {
    driver.frame(shaper) |> ignore
  }
  assert_eq(driver.list_cursor(list), -1)
  assert_eq(list.window().0, 0)
}

///|
test "a cursor moved again from its own notification reveals the final row" {
  let (driver, list, _) = virtual_list_fixture()
  let shaper = @engine.DeterministicMetricsShaper::new()
  let cursor = driver.root_scope().signal(1)
  driver.track_virtual_list(list, cursor~)
  driver.frame(shaper) |> ignore
  driver
  .root_scope()
  .effect(() => if cursor.get() == 2 { driver.set_list_cursor(list, 500) })
  assert_true(driver.scene().try_restore_focus(list.id(), 300.0, 400.0))
  assert_eq(driver.push_key(@signal.KeyInput::key(@engine.vk_down)), L1a)
  driver.frame(shaper) |> ignore
  assert_eq(driver.list_cursor(list), 500)
  assert_true(list.row_id(500) is Some(_))
}

///|
test "the cursor reads as the last write held inside the rows, without rewriting it" {
  let (driver, list, total) = virtual_list_fixture()
  let shaper = @engine.DeterministicMetricsShaper::new()
  let cursor = driver.root_scope().signal(-1)
  driver.track_virtual_list(list, cursor~)
  driver.set_list_cursor(list, 50)
  driver.frame(shaper) |> ignore
  total.set(10)
  driver.frame(shaper) |> ignore
  assert_eq(driver.list_cursor(list), 9)
  assert_eq(cursor.peek(), 50)
  total.set(0)
  driver.frame(shaper) |> ignore
  assert_eq(driver.list_cursor(list), -1)
}

///|
test "a cursor set during Retry is due and revealed once Accepted reopens the gate" {
  let (driver, list, _) = virtual_list_fixture()
  let shaper = @engine.DeterministicMetricsShaper::new()
  for _ in 0..<3 {
    driver.frame(shaper) |> ignore
  }
  driver.scene().mark_dirty(@engine.dirty_paint)
  assert_true(
    driver.begin_frame(300.0, 400.0, 1.0, @nb.Color::rgb(0, 0, 0), shaper)
    is Staged(_),
  )
  driver.on_submit_result(Retry)
  driver.set_list_cursor(list, 500)
  driver.on_submit_result(Accepted)
  // R2: the host frames only when `needs_frame` says so.
  let due = driver.needs_frame()
  if due {
    driver.frame(shaper) |> ignore
  }
  assert_true(due)
  assert_eq(driver.list_cursor(list), 500)
  assert_true(list.row_id(500) is Some(_))
}
