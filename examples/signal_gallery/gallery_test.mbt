///|
test "the Basics page mounts with its controls, roles and states" {
  let r = rig()
  assert_false(r.g.mode().compact)
  let add = r.node(role_button, "Add one")
  let reset = r.node(role_button, "Reset")
  let name = r.node(role_text_field, "Display name")
  let list = r.node(role_list, "Accent colors")
  assert_eq(add.y, reset.y)
  assert_true(add.x + add.w < reset.x)
  assert_true(add.y + add.h < name.y)
  assert_true(flag(add, f_enabled | f_press))
  assert_false(flag(reset, f_enabled) || flag(reset, f_press))
  let last = r.node(role_text_field, "Last submitted")
  assert_false(flag(last, f_enabled) || flag(last, f_settable))
  assert_true(flag(name, f_settable))
  assert_eq(name.value, "Ada")
  assert_eq(list.row_count, 24)
  let _ = r.node(role_static, "Count: 0")
  let _ = r.node(role_static, "Current: Iris")
}

///|
test "Basics replays theme, name entry, the accent list and the counter in order" {
  let r = rig()
  let light = r.driver().staged_packet_digest()
  // The first Tab lands on the theme button, the second on the selected section tab.
  assert_eq(r.press(@engine.vk_tab), L4)
  assert_true(r.focus_is(role_button, "Dark theme"))
  assert_eq(r.press(@engine.vk_space), L2_5)
  assert_true(r.g.dark())
  assert_true(r.focus_is(role_button, "Light theme"))
  assert_true(r.driver().staged_packet_digest() != light)
  assert_eq(r.press(@engine.vk_tab), L4)
  assert_true(r.focus_is(role_tab, "Basics"))
  assert_eq(r.press(@engine.vk_tab), L4)
  assert_true(r.focus_is(role_button, "Add one"))
  assert_eq(r.press(@engine.vk_tab), L4)
  assert_true(r.focus_is(role_text_field, "Display name"))
  assert_true(
    r
    .driver()
    .push_ime_commit(
      "Grace",
      session=r.driver().ime_session(),
      replace_start=0,
      replace_len=3,
    ),
  )
  r.frame()
  assert_eq(r.g.input_text(), "Grace")
  assert_eq(r.g.submitted(), "")
  assert_eq(r.press(@engine.vk_return), L3)
  assert_eq(r.g.submitted(), "Grace")
  assert_eq(r.node(role_text_field, "Last submitted").value, "Grace")
  assert_eq(r.g.count(), 0)

  // The accent list: Down moves the cursor, Return selects, AX Press and a click select too.
  assert_eq(r.press(@engine.vk_tab), L4)
  assert_true(r.focus_is(role_button, "Sort"))
  assert_eq(r.press(@engine.vk_tab), L4)
  assert_true(r.focus_is(role_list, "Accent colors"))
  assert_eq(r.press(@engine.vk_down), L1a)
  assert_eq(r.g.list_rows(), (1, 0))
  assert_eq(r.press(@engine.vk_return), L2_5)
  assert_eq(r.g.list_rows(), (1, 1))
  assert_true(r.has_node(role_static, "Current: Ocean"))
  let iris = r.node(role_row, "Iris")
  assert_eq(iris.row_index, 0)
  assert_true(flag(iris, f_enabled | f_press))
  assert_true(r.driver().push_ax_action_packed(1, iris.packed))
  r.frame()
  assert_eq(r.g.list_rows().1, 0)
  r.click(r.node(role_row, "Ocean"))
  assert_eq(r.g.list_rows().1, 1)

  // The counter: click, Space, Return and AX Press fire; the disabled button never does.
  r.click(r.node(role_button, "Add one"))
  assert_eq(r.g.count(), 1)
  assert_eq(r.press(@engine.vk_space), L2_5)
  assert_eq(r.g.count(), 2)
  assert_eq(r.press(@engine.vk_return), L3)
  assert_eq(r.g.count(), 3)
  assert_true(
    r.driver().push_ax_action_packed(1, r.node(role_button, "Add one").packed),
  )
  r.frame()
  assert_eq(r.g.count(), 4)
  let disabled = r.node(role_button, "Disabled")
  assert_false(flag(disabled, f_enabled) || flag(disabled, f_press))
  assert_false(r.driver().push_ax_action_packed(1, disabled.packed))
  r.click(disabled)
  assert_eq(r.g.count(), 4)
  r.click(r.node(role_button, "Reset"))
  assert_eq(r.g.count(), 0)
  assert_false(flag(r.node(role_button, "Reset"), f_enabled))
}

///|
test "Choices keep keyboard focus and expose checked and disabled states" {
  let r = rig()
  assert_eq(r.press(@engine.vk_tab), L4)
  assert_eq(r.press(@engine.vk_tab), L4)
  assert_true(r.focus_is(role_tab, "Basics"))
  assert_eq(r.press(@engine.vk_right), L2_5)
  assert_true(r.focus_is(role_tab, "Choices"))
  assert_eq(r.g.section(), @gallery.choices)
  assert_eq(r.press(@engine.vk_tab), L4)
  assert_true(r.focus_is(role_switch, "Enable alerts"))
  assert_true(flag(r.node(role_switch, "Enable alerts"), f_checked))
  assert_eq(r.press(@engine.vk_space), L2_5)
  assert_false(flag(r.node(role_switch, "Enable alerts"), f_checked))
  assert_true(r.focus_is(role_switch, "Enable alerts"))
  // With alerts off the channels and the delivery choices are drawn but inert.
  let paused : Array[(UInt32, String)] = [
    (role_checkbox, "Email alerts"),
    (role_checkbox, "Desktop alerts"),
    (role_radio, "Instant"),
    (role_radio, "Hourly"),
    (role_radio, "Daily"),
  ]
  for p in paused {
    let node = r.node(p.0, p.1)
    assert_false(flag(node, f_enabled) || flag(node, f_press))
    assert_false(r.driver().push_ax_action_packed(1, node.packed))
  }
  assert_true(flag(r.node(role_checkbox, "Email alerts"), f_checked))
  assert_true(flag(r.node(role_radio, "Daily"), f_checked))
  let sound = r.node(role_switch, "Sound")
  assert_false(flag(sound, f_enabled) || flag(sound, f_press))
  r.click(r.node(role_switch, "Enable alerts"))
  for p in paused {
    let node = r.node(p.0, p.1)
    assert_eq(flag(node, f_enabled), p.1 != "Hourly")
    assert_eq(flag(node, f_press), flag(node, f_enabled))
  }
  assert_eq(r.press(@engine.vk_tab), L4)
  assert_true(r.focus_is(role_checkbox, "Email alerts"))
  assert_eq(r.press(@engine.vk_tab), L4)
  assert_true(r.focus_is(role_checkbox, "Desktop alerts"))
  assert_eq(r.press(@engine.vk_tab), L4)
  assert_true(r.focus_is(role_radio, "Daily"))
  let group = r.node(role_radio_group, "Delivery")
  let daily = r.node(role_radio, "Daily")
  assert_true(group.packed != daily.packed)
  assert_eq(r.press(@engine.vk_left), L2_5)
  assert_true(r.focus_is(role_radio, "Instant"))
  assert_true(flag(r.node(role_radio, "Instant"), f_checked))
  assert_eq(r.press(@engine.vk_space), L2_5)
  assert_true(flag(r.node(role_radio, "Instant"), f_checked))
  assert_eq(r.press(@engine.vk_tab), L4)
  assert_true(r.focus_is(role_button, "Dark theme"))
  assert_eq(r.press(@engine.vk_tab), L4)
  assert_eq(r.press(@engine.vk_left), L2_5)
  assert_true(r.focus_is(role_tab, "Basics"))
  assert_eq(r.press(@engine.vk_right), L2_5)
  assert_true(r.focus_is(role_tab, "Choices"))
  assert_true(flag(r.node(role_radio, "Instant"), f_enabled))
}

///|
test "the accent list returns to its first row after a page round trip" {
  let r = rig()
  assert_eq(r.press(@engine.vk_tab), L4)
  assert_eq(r.press(@engine.vk_tab), L4)
  r.click(r.node(role_row, "Ocean"))
  assert_eq(r.g.list_rows(), (1, 1))
  assert_true(r.focus_is(role_list, "Accent colors"))
  for _ in 1..<23 {
    r.press(@engine.vk_down) |> ignore
  }
  assert_eq(r.g.list_rows(), (23, 1))
  r.click(r.node(role_tab, "Choices"))
  r.click(r.node(role_tab, "Basics"))
  assert_eq(r.g.list_rows(), (0, 1))
  r.click(r.node(role_tab, "Basics"))
  for _ in 0..<4 {
    r.press(@engine.vk_tab) |> ignore
  }
  let palette = r.node(role_list, "Accent colors")
  assert_true(r.focus_is(role_list, "Accent colors"))
  let first = r.node(role_row, "Iris")
  assert_true(
    first.h > 0.0 &&
    first.y >= palette.y &&
    first.y + first.h <= palette.y + palette.h,
  )
  assert_eq(r.g.list_rows().0, first.row_index)
  assert_eq(r.press(@engine.vk_return), L2_5)
  assert_eq(r.g.list_rows().1, first.row_index)
  assert_true(r.has_node(role_static, "Current: Iris"))
}

///|
test "a page switch and Tab queued together land on the new page in order" {
  let split = rig()
  let batched = rig()
  for r in [split, batched] {
    r.press(@engine.vk_tab) |> ignore
    r.press(@engine.vk_tab) |> ignore
    assert_true(r.focus_is(role_tab, "Basics"))
  }
  for code in [@engine.vk_right, @engine.vk_tab] {
    split.press(code) |> ignore
    batched.driver().push_key(@signal.KeyInput::key(code)) |> ignore
  }
  batched.frame()
  for r in [split, batched] {
    assert_true(r.focus_is(role_switch, "Enable alerts"))
    assert_eq(r.g.section(), @gallery.choices)
    assert_eq(r.g.count(), 0)
  }
  // Both routes end on the same switch and it toggles on the next Space.
  assert_eq(split.press(@engine.vk_space), L2_5)
  assert_false(split.g.channels().0)
  assert_true(batched.g.channels().0)
  assert_eq(batched.press(@engine.vk_space), L2_5)
  assert_false(batched.g.channels().0)
}

///|
test "a click on a checkbox disabled earlier in the same batch is rejected" {
  let r = rig()
  r.press(@engine.vk_tab) |> ignore
  r.press(@engine.vk_tab) |> ignore
  r.press(@engine.vk_right) |> ignore
  r.press(@engine.vk_tab) |> ignore
  assert_true(r.focus_is(role_switch, "Enable alerts"))
  let email = r.node(role_checkbox, "Email alerts")
  assert_true(flag(email, f_enabled | f_press))
  r.driver().push_key(@signal.KeyInput::key(@engine.vk_space)) |> ignore
  r.driver().push_pointer(email.x + 3.0, email.y + 3.0, Down)
  r.driver().push_pointer(email.x + 3.0, email.y + 3.0, Up)
  r.frame()
  let email = r.node(role_checkbox, "Email alerts")
  assert_false(flag(email, f_enabled) || flag(email, f_press))
  assert_true(flag(email, f_checked))
  let (alerts, on_email, _, _) = r.g.channels()
  assert_false(alerts)
  assert_true(on_email)
}

///|
test "tabs skip History and relate the selected tab to its panel" {
  let r = rig()
  r.press(@engine.vk_tab) |> ignore
  r.press(@engine.vk_tab) |> ignore
  let selected_tab = (label : String) => {
    let recs = r.ax()
    let tab = recs.filter(x => x.role == role_tab && x.label == label)[0]
    assert_true(flag(tab, f_selected))
    let panel = recs.filter(x => x.role == role_tab_panel)
    assert_eq(panel.length(), 1)
    assert_eq(panel[0].label, label)
    assert_eq(recs[panel[0].row_index].packed, tab.packed)
    assert_eq(
      recs.filter(x => x.role == role_tab && flag(x, f_selected)).length(),
      1,
    )
    assert_eq(recs.filter(x => x.role == role_tab_list).length(), 1)
    tab
  }
  assert_true(flag(selected_tab("Basics"), f_focused))
  let history = r.node(role_tab, "History")
  assert_false(flag(history, f_enabled) || flag(history, f_press))
  assert_false(r.driver().push_ax_action_packed(1, history.packed))
  r.click(history)
  let _ = selected_tab("Basics")
  for next in ["Choices", "Schedule", "Layers"] {
    r.press(@engine.vk_right) |> ignore
    assert_true(flag(selected_tab(next), f_focused))
  }
  for next in ["Schedule", "Choices"] {
    r.press(@engine.vk_left) |> ignore
    assert_true(flag(selected_tab(next), f_focused))
  }
  assert_true(
    r.driver().push_ax_action_packed(1, r.node(role_tab, "Basics").packed),
  )
  r.frame()
  let _ = selected_tab("Basics")
  r.click(r.node(role_tab, "Schedule"))
  assert_true(flag(selected_tab("Schedule"), f_focused))
  r.press(@engine.vk_tab) |> ignore
  assert_true(r.focus_is(role_combo, "Time zone"))
}

///|
test "Schedule select keeps focus on its combo and tells the active option from the selected one" {
  let r = rig()
  r.press(@engine.vk_tab) |> ignore
  r.press(@engine.vk_tab) |> ignore
  r.click(r.node(role_tab, "Schedule"))
  let language = r.node(role_combo, "Language")
  assert_eq(language.value, "English")
  assert_false(flag(language, f_enabled) || flag(language, f_press))
  assert_false(r.driver().push_ax_action_packed(1, language.packed))
  r.click(language)
  assert_false(flag(r.node(role_combo, "Language"), f_expanded))
  r.press(@engine.vk_tab) |> ignore
  assert_true(r.focus_is(role_combo, "Time zone"))
  assert_eq(r.node(role_combo, "Time zone").value, "London")
  assert_eq(r.press(@engine.vk_down), L3)
  let recs = r.ax()
  let combo = recs.filter(x => x.role == role_combo && x.label == "Time zone")[0]
  assert_true(flag(combo, f_expanded | f_focused))
  let options = recs.filter(x => x.role == role_option)
  assert_eq(options.map(o => o.label), ["London", "Paris", "Tokyo", "Sydney"])
  assert_eq(options.map(o => flag(o, f_selected)), [true, false, false, false])
  assert_eq(options.map(o => flag(o, 1024U)), [true, false, false, false])
  assert_eq(r.press(@engine.vk_down), L3)
  let options = r.ax().filter(x => x.role == role_option)
  assert_eq(options.map(o => flag(o, 1024U)), [false, false, true, false])
  assert_false(r.driver().push_ax_action_packed(1, options[1].packed))
  assert_eq(r.press(@engine.vk_escape), L3)
  assert_true(r.focus_is(role_combo, "Time zone"))
  assert_eq(r.node(role_combo, "Time zone").value, "London")
  assert_eq(r.press(@engine.vk_down), L3)
  assert_eq(r.press(@engine.vk_down), L3)
  assert_eq(r.press(@engine.vk_return), L3)
  assert_eq(r.g.zone(), 33UL)
  assert_true(r.focus_is(role_combo, "Time zone"))
  assert_eq(r.node(role_combo, "Time zone").value, "Tokyo")
  assert_true(r.has_node(role_static, "Tokyo local time"))
  // Collapse and expand through AX, and pick by pointer.
  assert_true(
    r.driver().push_ax_action_packed(1, r.node(role_combo, "Time zone").packed),
  )
  r.frame()
  assert_true(flag(r.node(role_combo, "Time zone"), f_expanded))
  let sydney = r.ax().filter(x => x.role == role_option && x.label == "Sydney")[0]
  assert_true(r.driver().push_ax_action_packed(1, sydney.packed))
  r.frame()
  assert_eq(r.g.zone(), 34UL)
  assert_true(r.focus_is(role_combo, "Time zone"))
  r.click(r.node(role_combo, "Time zone"))
  r.click(r.ax().filter(x => x.role == role_option && x.label == "Tokyo")[0])
  assert_eq(r.g.zone(), 33UL)
  r.click(r.node(role_tab, "Choices"))
  r.click(r.node(role_tab, "Schedule"))
  assert_false(flag(r.node(role_combo, "Time zone"), f_expanded))
  assert_eq(r.node(role_combo, "Time zone").value, "Tokyo")
}

///|
test "at 390 by 480 the keyboard scrolls the active accent row into view" {
  let r = rig(w=390.0, h=480.0)
  assert_true(r.g.mode().compact)
  let stops : Array[(UInt32, String)] = [
    (role_button, "Dark theme"),
    (role_tab, "Basics"),
    (role_button, "Add one"),
    (role_text_field, "Display name"),
    (role_button, "Sort"),
    (role_list, "Accent colors"),
  ]
  for stop in stops {
    assert_eq(r.press(@engine.vk_tab), L4)
    assert_true(r.focus_is(stop.0, stop.1), msg="Tab must focus \{stop.1}")
  }
  assert_eq(r.press(@engine.vk_down), L1a)
  let ocean = r.node(role_row, "Ocean")
  let palette = r.node(role_list, "Accent colors")
  assert_eq(r.g.list_rows().0, ocean.row_index)
  assert_eq(r.g.list_rows().1, r.node(role_row, "Iris").row_index)
  assert_true(
    ocean.w > 0.0 &&
    ocean.h > 0.0 &&
    ocean.y >= palette.y &&
    ocean.y + ocean.h <= 480.0 &&
    ocean.y + ocean.h <= palette.y + palette.h,
  )
  assert_eq(r.press(@engine.vk_return), L2_5)
  assert_eq(r.g.list_rows().1, ocean.row_index)
  assert_true(r.has_node(role_static, "Current: Ocean"))
}

///|
test "Schedule and its list fit a 320 point window" {
  let r = rig(w=320.0, h=720.0)
  r.click(r.node(role_tab, "Schedule"))
  let combo = r.node(role_combo, "Time zone")
  let panel = r.node(role_tab_panel, "Schedule")
  let language = r.node(role_combo, "Language")
  for node in [panel, combo, language] {
    assert_true(node.x + node.w <= 320.0, msg="\{node.label} overflows")
  }
  r.click(combo)
  for node in r.ax() {
    if node.role == role_list_box || node.role == role_option {
      assert_true(node.x + node.w <= 320.0, msg="\{node.label} overflows")
    }
  }
}

///|
test "a window resize swaps the layout without touching the theme or the state" {
  let r = rig()
  r.click(r.node(role_button, "Add one"))
  assert_eq(r.g.count(), 1)
  let wide_mode = r.g.mode()
  assert_false(wide_mode.compact)
  let narrow = { ..r, w: 390.0, h: 480.0, }
  narrow.frame()
  assert_true(r.g.mode().compact)
  assert_eq(r.g.count(), 1)
  assert_true(r.has_node(role_static, "Count: 1"))
}

///|
test "at 960 by 720 the Language select does not cover the open time zone list" {
  let r = rig()
  r.click(r.node(role_tab, "Schedule"))
  r.click(r.node(role_combo, "Time zone"))
  let sydney = r.ax().filter(x => x.role == role_option && x.label == "Sydney")[0]
  let language = r.node(role_combo, "Language")
  assert_true(
    language.y >= sydney.y + sydney.h || sydney.y >= language.y + language.h,
    msg="Language \{language.y}+\{language.h} overlaps Sydney \{sydney.y}+\{sydney.h}",
  )
  r.click(sydney)
  assert_eq(r.g.zone(), 34UL)
}

///|
test "the shortcut hints follow the page" {
  let r = rig()
  assert_true(r.has_node(role_static, "Navigate"))
  assert_false(r.has_node(role_static, "Browse"))
  r.click(r.node(role_tab, "Schedule"))
  assert_true(r.has_node(role_static, "Browse"))
  assert_true(r.has_node(role_static, "Choose"))
  assert_true(r.has_node(role_static, "Cancel"))
  assert_false(r.has_node(role_static, "Navigate"))
  r.click(r.node(role_tab, "Choices"))
  assert_true(r.has_node(role_static, "First / last"))
  assert_false(r.has_node(role_static, "Browse"))
}

///|
test "a resize keeps focus, composition and the list position, and applies at once" {
  let r = rig()
  r.click(r.node(role_text_field, "Display name"))
  assert_true(r.focus_is(role_text_field, "Display name"))
  let session = r.driver().ime_session()
  assert_true(r.driver().push_ime_marked("ni", session~))
  r.frame()
  let narrow = { ..r, w: 390.0, h: 480.0, }
  narrow.frame()
  assert_true(r.g.mode().compact)
  assert_true(r.focus_is(role_text_field, "Display name"))
  assert_eq(r.driver().ime_session(), session)
  assert_true(r.driver().push_ime_unmark(session~))
  r.frame()
  assert_eq(r.node(role_text_field, "Display name").value, "Adani")
  // The list keeps its row while the window changes size again.
  narrow.press(@engine.vk_tab) |> ignore
  narrow.press(@engine.vk_tab) |> ignore
  for _ in 0..<22 {
    narrow.press(@engine.vk_down) |> ignore
  }
  let rows = r.g.list_rows()
  let tall = { ..r, w: 960.0, h: 720.0, }
  tall.frame()
  assert_false(r.g.mode().compact)
  assert_eq(rows.0, 22)
  assert_eq(r.g.list_rows().0, 22)
  assert_true(r.focus_is(role_list, "Accent colors"))
  assert_true(r.has_node(role_row, "Slate"))
}

///|
test "the text fields keep their size and take a click at every window size" {
  let sizes : Array[(Float, Float)] = [
    (960.0, 720.0),
    (390.0, 480.0),
    (320.0, 720.0),
  ]
  for size in sizes {
    let (w, h) = size
    let r = rig(w~, h~)
    let n = r.node(role_text_field, "Display name")
    let other = r.node(role_text_field, "Last submitted")
    assert_eq(n.h, 36.0)
    assert_eq(other.h, 36.0)
    assert_true(n.w > 100.0 && other.w > 100.0)
    r.driver().push_pointer(n.x + 9.0, n.y + 18.0, Down)
    r.driver().push_pointer(n.x + 9.0, n.y + 18.0, Up)
    r.frame()
    r.driver().push_key(@signal.KeyInput::text("!")) |> ignore
    r.frame()
    assert_true(r.focus_is(role_text_field, "Display name"))
    assert_eq(r.g.input_text(), "Ada!")
  }
}

///|
test "Escape, Return and an outside click in one batch leave the theme alone" {
  let r = rig()
  r.click(r.node(role_tab, "Schedule"))
  r.click(r.node(role_combo, "Time zone"))
  let theme = r.node(role_button, "Dark theme")
  let d = r.driver()
  d.push_key(@signal.KeyInput::key(@engine.vk_escape)) |> ignore
  d.push_key(@signal.KeyInput::key(@engine.vk_return)) |> ignore
  d.push_pointer(theme.x + theme.w / 2.0, theme.y + theme.h / 2.0, Down)
  d.push_pointer(theme.x + theme.w / 2.0, theme.y + theme.h / 2.0, Up)
  r.frame()
  assert_false(r.g.dark())
  assert_false(flag(r.node(role_combo, "Time zone"), f_expanded))
}
