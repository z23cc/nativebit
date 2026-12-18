///|
/// D01: a cursor restored past the end of filtered data is read normalized; the grid neither
/// reads the key of a row that is not there nor loses the cursor.
test "rev D01: a grid cursor restored past the end after a filter reads the last row" {
  let g = make_grid()
  let f = g.f
  let list = g.grid.body
  f.driver.invoke_app(() => f.driver.set_list_cursor(list, 4))
  let saved = f.driver.list_cursor(list)
  g.rows.set([90UL, 70UL])
  f.frame()
  assert_eq(list.total_rows(), 2)
  assert_eq(saved, 4)
  f.driver.invoke_app(() => f.driver.set_list_cursor(list, saved))
  f.frame()
  assert_eq(f.driver.list_cursor(list), 1)
  assert_eq(g.cursor_key(), Some(70UL))
}

///|
/// D04: clearing the cursor clears its key, so a later re-sort does not bring the old row back
/// and Return activates nothing.
test "rev D04: a cleared grid cursor stays clear across a re-sort" {
  let g = make_grid()
  let f = g.f
  for _ in 0..<3 {
    f.press(@engine.vk_tab) |> ignore
  }
  f.press(@engine.vk_down) |> ignore
  let list = g.grid.body
  f.driver.invoke_app(() => f.driver.set_list_cursor(list, -1))
  assert_eq(f.driver.list_cursor(list), -1)
  g.rows.set([10UL, 30UL, 50UL, 70UL, 90UL])
  f.frame()
  f.press(@engine.vk_return) |> ignore
  assert_eq(f.driver.list_cursor(list), -1)
  assert_false(g.outcomes.val.any(o => o.has_prefix("activate")))
}

///|
/// D04: a re-sort and an explicit cursor write in one batch, in either order: the write wins.
test "rev D04: an explicit cursor write in the batch of a re-sort wins" {
  for stage in 0..<2 {
    let g = make_grid()
    let f = g.f
    let list = g.grid.body
    f.driver.invoke_app(() => f.driver.set_list_cursor(list, 0))
    f.driver.invoke_app(() => {
      if stage == 0 {
        g.rows.set([10UL, 30UL, 50UL, 70UL, 90UL])
      }
      f.driver.set_list_cursor(list, 2)
      if stage == 1 {
        g.rows.set([10UL, 30UL, 50UL, 70UL, 90UL])
      }
    })
    assert_eq(f.driver.list_cursor(list), 2)
    assert_eq(g.cursor_key(), Some(50UL))
  }
}

///|
/// D13: PageDown and PageUp move the grid cursor by the rows the body shows (Elm: 7, 13, 7).
test "rev D13: grid PageDown and PageUp move the cursor by a page" {
  let g = make_grid(rows=Array::makei(80, i => i.to_uint64()))
  let f = g.f
  for _ in 0..<3 {
    f.press(@engine.vk_tab) |> ignore
  }
  for _ in 0..<8 {
    f.press(@engine.vk_down) |> ignore
  }
  assert_eq(f.driver.list_cursor(g.grid.body), 7)
  assert_true(f.press(@engine.vk_page_down) is L3)
  assert_eq(f.driver.list_cursor(g.grid.body), 13)
  assert_true(f.press(@engine.vk_page_up) is L3)
  assert_eq(f.driver.list_cursor(g.grid.body), 7)
}

///|
/// D14: a press on a leaf's disclosure slot acts on the leaf row (Elm selects it).
test "rev D14: clicking a tree leaf's disclosure slot selects the leaf" {
  let t = make_tree()
  let spacer = part_key_of(40UL, 3UL ^ 0x545245455F444953UL)
  t.click_key(spacer)
  assert_eq(t.events.val.length(), 1)
  assert_eq(t.selected.get(), 3UL)
}

///|
/// D15: a held arrow keeps moving the tree cursor (Elm: 4 then 6); Return still acts once.
test "rev D15: a repeated arrow keeps moving the tree cursor" {
  let t = make_tree()
  let f = t.f
  f.press(@engine.vk_tab) |> ignore
  f.press(@engine.vk_tab) |> ignore
  f.press(@engine.vk_down) |> ignore
  f.press(@engine.vk_return) |> ignore
  assert_eq(t.selected.get(), 4UL)
  f.driver.push_key({ ..@signal.KeyInput::key(@engine.vk_down), repeat: true, })
  |> ignore
  f.press(@engine.vk_return) |> ignore
  assert_eq(t.selected.get(), 6UL)
}
