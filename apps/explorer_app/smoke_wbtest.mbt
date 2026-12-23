///|
test "smoke: mounts the sample workspace and switches pages from the keyboard" {
  let r = rig()
  assert_eq(r.s().page, File)
  assert_eq(r.s().rows.length(), 100000)
  assert_eq(r.app.cursor(), 0)
  r.press(@engine.vk_f4)
  assert_eq(r.s().page, Settings)
  r.press(@engine.vk_f2)
  assert_eq(r.s().page, File)
}

///|
test "smoke: End selects and reveals the last row, the menu copies it" {
  let r = rig(
    initial=with_files(initial_state(), [("a.log", "one\ntwo\nthree")]),
  )
  let list = r.app.table().unwrap()
  assert_true(r.driver().focus_id(list.node().id()))
  r.tick()
  r.press(@engine.vk_end)
  assert_eq(r.app.cursor(), 2)
  assert_eq(r.s().grid.selected_key, Some(r.s().rows[2].to_uint64() + 1UL))
  r.press(@engine.vk_up)
  assert_eq(r.app.cursor(), 1)
  r.app.send(Context(0, 40.0, 200.0)) |> ignore
  r.tick()
  assert_true(r.app.menu_open())
  assert_eq(r.app.cursor(), 0)
  r.app.send(MenuPick(1U)) |> ignore
  r.tick()
  assert_true(r.s().copy_status is Finished(_))
  assert_true(r.s().pending.is_empty())
}

///|
test "smoke: a search runs in frame steps and commits its matches" {
  let r = rig()
  r.app.send(Search("Indexed")) |> ignore
  for _ in 0..<200 {
    if r.s().search is None {
      break
    }
    r.tick()
  }
  assert_true(r.s().search is None)
  assert_eq(r.s().page, Matches)
  assert_eq(r.s().rows.length(), 100000 / 6 + 1)
}

///|
test "Shift+F10 opens the cursor menu even when wheel scrolling unmounts that row" {
  for dist in [0.0F, 1600.0F] {
    let r = rig(initial=initial_state())
    let first = r.visible_row(0)
    r.click(first)
    let { x, y, w, h, } = first.rect
    if dist > 0.0 {
      assert_true(
        r
        .driver()
        .push_scroll(x + w / 2.0, y + h / 2.0, 0.0, dist, precise=true),
      )
      r.tick(settle=true)
    }
    let table = r.app.table().unwrap()
    let mounted = table.row_id(0) is Some(_)
    let tier = r
      .driver()
      .push_key(@signal.KeyInput::key(@engine.vk_f10, mods=@engine.mod_shift))
    r.tick(settle=true)
    assert_eq(mounted, dist == 0.0)
    assert_true(tier is L3)
    assert_true(r.app.menu_open())
    assert_eq(r.app.cursor(), 0)
    assert_eq(r.s().grid.selected_key, Some(1UL))
  }
}
