///|
test "the log viewer mounts 100000 virtual lines with its controls" {
  let r = rig()
  r.results(100000)
  r.visible_line(1)
  let _ = r.node(role_static, "Logbook")
  let _ = r.node(role_static, "All entries")
  let list = r.node(role_list, "Log entries")
  assert_eq(list.row_count, 100000)
  assert_true(r.scene().live_node_count() < 512)
  for name in ["Dark theme", "Append 100", "Search", "Copy line"] {
    assert_true((r.node(role_button, name).flags & f_enabled) != 0U)
  }
  for name in ["Next", "Clear"] {
    assert_true((r.node(role_button, name).flags & f_enabled) == 0U)
  }
}

///|
test "Tab visits the controls in page order and a row reports its index" {
  let r = rig()
  for name in ["Dark theme", "Append 100"] {
    r.press(@engine.vk_tab) |> ignore
    assert_true(r.focus_is(role_button, name))
  }
  r.press(@engine.vk_tab) |> ignore
  assert_true(r.focus_is(role_text_field, "Search logs"))
  assert_true((r.node(role_text_field, "Search logs").flags & f_focused) != 0U)
  r.press(@engine.vk_tab) |> ignore
  assert_true(r.focus_is(role_button, "Search"))
  r.press(@engine.vk_tab) |> ignore
  assert_true(r.focus_is(role_list, "Log entries"))
  r.press(@engine.vk_down) |> ignore
  r.visible_line(2)
  assert_eq(r.node(role_row, source(2)).row_index, 1)
  assert_false(r.has_node(role_static, "Copied"))
}

///|
test "a search, Next, Clear and copy run in order" {
  let r = rig()
  r.replace_search("超时")
  assert_eq(r.node(role_text_field, "Search logs").value, "超时")
  r.results(100000)
  r.click_node(role_button, "Search")
  r.results(1000)
  r.visible_line(100)
  let _ = r.node(role_static, "Filtered")
  r.click_node(role_button, "Next")
  r.visible_line(200)
  r.click_node(role_button, "Copy line")
  let _ = r.node(role_static, "Copying…")
  assert_eq(r.copies.length(), 1)
  assert_eq(r.copies[0].0, "#200 ERROR 请求超时 🚀")
  (r.copies[0].1)(Done)
  r.frame()
  let _ = r.node(role_static, "Copied")
  r.click_node(role_button, "Clear")
  r.results(100000)
  r.visible_line(200)
  assert_true(r.scroll_y() > 0.0)
  assert_eq(r.state().input.text(), "")
  let wide = r.node(role_list, "Log entries")
  r.resize(390.0, 600.0)
  r.visible_line(200)
  let narrow = r.node(role_list, "Log entries")
  assert_true(narrow.w < wide.w && narrow.x + narrow.w <= 390.0)
}
