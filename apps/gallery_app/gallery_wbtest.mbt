///|
/// Elm gallery_wbtest :91
test "the Basics page mounts with its controls, roles and states" {
  let r = rig()
  assert_false(r.g.dark())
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
  assert_false(r.driver().push_ax_action_packed(1, reset.packed))
  let last = r.node(role_text_field, "Last submitted")
  assert_false(flag(last, f_enabled) || flag(last, f_settable))
  assert_false(
    r.driver().push_ax_action_packed(3, last.packed, value="blocked"),
  )
  assert_true(flag(name, f_settable))
  assert_eq(name.value, "Ada")
  assert_eq(list.row_count, 24)
  let heading = r.node(role_static, "Buttons")
  let count = r.node(role_static, "Count: 0")
  assert_true(count.x > heading.x + heading.w + 10.0)
  let _ = r.node(role_static, "Current: Iris")
}

///|
/// Elm gallery_wbtest :91
test "Basics replays theme, name entry, the accent list and the counter in order" {
  let r = rig()
  let light = r.driver().staged_packet_digest()
  let scene = r.scene()
  let sort = r.node(role_button, "Sort")
  let list = r.node(role_list, "Accent colors")
  // Ui::divider has no key. Locate the horizontal line in the gap above the list.
  let lines = scene
    .collect_ax_scene_nodes()
    .filter(n => {
      let line = scene.abs_rect(n.id).unwrap()
      line.w > line.h &&
      line.h == 1.0 &&
      line.x < list.x + list.w &&
      line.x + line.w > list.x &&
      sort.y + sort.h <= line.y &&
      line.y + line.h <= list.y
    })
  assert_eq(lines.length(), 1)
  let divider = lines[0].id
  let light_divider = scene.resolved_paint(divider).unwrap().bg
  // The first Tab lands on the theme button, the second on the selected section tab.
  assert_eq(r.press(@engine.vk_tab), L4)
  assert_true(r.focus_is(role_button, "Dark theme"))
  assert_true(scene.is_focus_visible())
  assert_true(
    scene.resolved_paint(scene.focused_id()).unwrap().outline_width_pt > 0.0,
  )
  assert_eq(r.press(@engine.vk_space), L2_5)
  assert_true(r.g.dark())
  assert_true(r.focus_is(role_button, "Light theme"))
  assert_true(r.driver().staged_packet_digest() != light)
  assert_true(scene.resolved_paint(divider).unwrap().bg != light_divider)
  assert_eq(r.press(@engine.vk_tab), L4)
  assert_true(r.focus_is(role_tab, "Basics"))
  assert_eq(r.press(@engine.vk_tab), L4)
  assert_true(r.focus_is(role_button, "Add one"))
  assert_eq(r.press(@engine.vk_tab), L4)
  assert_true(r.focus_is(role_text_field, "Display name"))
  assert_true(r.driver().ime_session() != 0U)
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
  let reset = r.node(role_button, "Reset")
  assert_true(flag(reset, f_enabled | f_press))
  r.click(reset)
  assert_eq(r.g.count(), 0)
  assert_false(flag(r.node(role_button, "Reset"), f_enabled))
}

///|
/// Elm gallery_wbtest :269
test "Choices keep keyboard focus and expose checked and disabled states" {
  let r = rig()
  assert_eq(r.press(@engine.vk_tab), L4)
  assert_eq(r.press(@engine.vk_tab), L4)
  assert_true(flag(r.selected_tab("Basics"), f_focused))
  assert_eq(r.press(@engine.vk_right), L2_5)
  assert_true(flag(r.selected_tab("Choices"), f_focused))
  assert_eq(r.g.section(), choices)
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
    assert_eq(flag(node, f_checked), p.1 == "Email alerts" || p.1 == "Daily")
    assert_false(flag(node, f_enabled) || flag(node, f_press))
    assert_false(r.driver().push_ax_action_packed(1, node.packed))
  }
  r.click(r.node(role_checkbox, "Desktop alerts"))
  let desktop = r.node(role_checkbox, "Desktop alerts")
  assert_eq(desktop.flags & (f_enabled | f_checked), 0U)
  let sound = r.node(role_switch, "Sound")
  assert_eq(sound.flags & (f_enabled | f_press | f_checked), 0U)
  r.click(r.node(role_switch, "Enable alerts"))
  for p in paused {
    let node = r.node(p.0, p.1)
    assert_eq(flag(node, f_checked), p.1 == "Email alerts" || p.1 == "Daily")
    assert_eq(flag(node, f_enabled), p.1 != "Hourly")
    assert_eq(flag(node, f_press), flag(node, f_enabled))
  }
  assert_eq(r.press(@engine.vk_tab), L4)
  assert_true(r.focus_is(role_checkbox, "Email alerts"))
  assert_eq(r.press(@engine.vk_tab), L4)
  assert_true(r.focus_is(role_checkbox, "Desktop alerts"))
  assert_eq(r.press(@engine.vk_tab), L4)
  assert_true(r.focus_is(role_radio, "Daily"))
  let nodes = r.ax()
  let group = ax_node(nodes, role_radio_group, "Delivery")
  let daily = ax_node(nodes, role_radio, "Daily")
  assert_true(flag(daily, f_checked))
  assert_true(daily.parent_idx >= 0)
  assert_eq(nodes[daily.parent_idx].packed, group.packed)
  assert_eq(r.press(@engine.vk_left), L2_5)
  assert_true(r.focus_is(role_radio, "Instant"))
  assert_true(flag(r.node(role_radio, "Instant"), f_checked))
  assert_eq(r.press(@engine.vk_space), L2_5)
  assert_true(flag(r.node(role_radio, "Instant"), f_checked | f_focused))
  assert_eq(r.press(@engine.vk_tab), L4)
  assert_true(r.focus_is(role_button, "Dark theme"))
  assert_eq(r.press(@engine.vk_tab), L4)
  assert_eq(r.press(@engine.vk_left), L2_5)
  assert_true(flag(r.selected_tab("Basics"), f_focused))
  assert_eq(r.press(@engine.vk_right), L2_5)
  assert_true(flag(r.selected_tab("Choices"), f_focused))
  assert_true(flag(r.node(role_radio, "Instant"), f_enabled | f_checked))
}

///|
/// Elm gallery_wbtest :391
test "the accent list returns to its first row after a page round trip" {
  let r = rig()
  assert_eq(r.press(@engine.vk_tab), L4)
  assert_eq(r.press(@engine.vk_tab), L4)
  r.click(r.node(role_row, "Ocean"))
  assert_eq(r.g.list_rows(), (1, 1))
  assert_true(r.focus_is(role_list, "Accent colors"))
  r.click(r.node(role_button, "Sort"))
  r.press(@engine.vk_escape) |> ignore
  r.press(@engine.vk_tab) |> ignore
  assert_true(r.focus_is(role_list, "Accent colors"))
  assert_eq(r.g.list_rows(), (1, 1))
  for _ in 1..<23 {
    r.press(@engine.vk_down) |> ignore
  }
  assert_eq(r.g.list_rows(), (23, 1))
  r.click(r.node(role_tab, "Choices"))
  r.click(r.node(role_tab, "Basics"))
  assert_eq(r.g.list_rows(), (0, 1))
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
  assert_eq(r.g.list_rows(), (first.row_index, 1))
  assert_eq(r.press(@engine.vk_return), L2_5)
  assert_eq(r.g.list_rows().1, first.row_index)
  assert_true(r.has_node(role_static, "Current: Iris"))
}

///|
/// Elm gallery_wbtest :425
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
    assert_eq(r.g.section(), choices)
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
/// Elm gallery_wbtest :425
test "Right, Tab and Space toggle alerts in the same order in one frame or three" {
  let split = rig()
  let batched = rig()
  for r in [split, batched] {
    r.press(@engine.vk_tab) |> ignore
    r.press(@engine.vk_tab) |> ignore
    assert_true(r.focus_is(role_tab, "Basics"))
  }
  for code in [@engine.vk_right, @engine.vk_tab, @engine.vk_space] {
    split.press(code) |> ignore
    batched.driver().push_key(@signal.KeyInput::key(code)) |> ignore
  }
  batched.frame()
  for r in [split, batched] {
    assert_eq(r.g.section(), choices)
    assert_true(r.focus_is(role_switch, "Enable alerts"))
    assert_false(flag(r.node(role_switch, "Enable alerts"), f_checked))
    assert_false(r.g.channels().0)
    assert_false(r.g.dark())
  }
}

///|
/// Elm gallery_wbtest :444
test "a click on a checkbox disabled earlier in the same batch is rejected" {
  let r = rig()
  r.press(@engine.vk_tab) |> ignore
  r.press(@engine.vk_tab) |> ignore
  r.press(@engine.vk_right) |> ignore
  r.press(@engine.vk_tab) |> ignore
  assert_true(r.focus_is(role_switch, "Enable alerts"))
  let email = r.node(role_checkbox, "Email alerts")
  assert_true(flag(r.node(role_switch, "Enable alerts"), f_checked))
  assert_true(flag(email, f_enabled | f_press | f_checked))
  assert_true(email.w > 0.0 && email.h > 0.0)
  r.driver().push_key(@signal.KeyInput::key(@engine.vk_space)) |> ignore
  r.click(email)
  let email = r.node(role_checkbox, "Email alerts")
  assert_false(flag(r.node(role_switch, "Enable alerts"), f_checked))
  assert_eq(email.flags & (f_enabled | f_press | f_focused), 0U)
  assert_true(flag(email, f_checked))
  let (alerts, on_email, _, _) = r.g.channels()
  assert_false(alerts)
  assert_true(on_email)
}

///|
/// Elm gallery_wbtest :632
test "tabs skip History and relate the selected tab to its panel" {
  let r = rig()
  r.press(@engine.vk_tab) |> ignore
  r.press(@engine.vk_tab) |> ignore
  assert_true(flag(r.selected_tab("Basics"), f_focused))
  let history = r.node(role_tab, "History")
  assert_eq(history.flags & (f_enabled | f_press | f_focused | f_selected), 0U)
  assert_false(r.driver().push_ax_action_packed(1, history.packed))
  r.click(history)
  let _ = r.selected_tab("Basics")
  for next in ["Choices", "Schedule", "Layers"] {
    r.press(@engine.vk_right) |> ignore
    assert_true(flag(r.selected_tab(next), f_focused))
  }
  for next in ["Schedule", "Choices"] {
    r.press(@engine.vk_left) |> ignore
    assert_true(flag(r.selected_tab(next), f_focused))
  }
  assert_true(
    r.driver().push_ax_action_packed(1, r.node(role_tab, "Basics").packed),
  )
  r.frame()
  let _ = r.selected_tab("Basics")
  r.click(r.node(role_tab, "Schedule"))
  assert_true(flag(r.selected_tab("Schedule"), f_focused))
  r.press(@engine.vk_tab) |> ignore
  assert_true(flag(r.time_zone("London"), f_focused))
}

///|
/// Elm gallery_wbtest :661
test "Schedule select keeps focus on its combo and tells the active option from the selected one" {
  let r = rig()
  r.press(@engine.vk_tab) |> ignore
  r.press(@engine.vk_tab) |> ignore
  r.click(r.node(role_tab, "Schedule"))
  let language = r.node(role_combo, "Language")
  assert_eq(language.value, "English")
  assert_eq(
    language.flags & (f_enabled | f_press | f_settable | f_expanded),
    0U,
  )
  for action in [1, 4, 5] {
    assert_false(r.driver().push_ax_action_packed(action, language.packed))
  }
  r.click(language)
  assert_false(flag(r.node(role_combo, "Language"), f_expanded))
  let _ = r.time_zone("London")
  r.press(@engine.vk_tab) |> ignore
  assert_true(flag(r.time_zone("London"), f_focused))
  assert_eq(r.press(@engine.vk_down), L3)
  let _ = r.time_zone("London", active="London")
  assert_eq(r.press(@engine.vk_down), L3)
  let _ = r.time_zone("London", active="Tokyo")
  assert_false(
    r.driver().push_ax_action_packed(1, r.node(role_option, "Paris").packed),
  )
  assert_eq(r.press(@engine.vk_escape), L3)
  assert_true(flag(r.time_zone("London"), f_focused))
  assert_eq(r.press(@engine.vk_down), L3)
  assert_eq(r.press(@engine.vk_down), L3)
  assert_eq(r.press(@engine.vk_return), L3)
  assert_eq(r.g.zone(), 33UL)
  assert_true(flag(r.time_zone("Tokyo"), f_focused))
  assert_true(r.has_node(role_static, "Tokyo local time"))
  r.press(@engine.vk_return) |> ignore
  r.press(@engine.vk_down) |> ignore
  let _ = r.time_zone("Tokyo", active="Sydney")
  r.press(@engine.vk_tab) |> ignore
  let _ = r.time_zone("Tokyo")
  assert_true(r.focus_is(role_combo, "Date"))
  r.press(@engine.vk_space) |> ignore
  r.press(@engine.vk_right) |> ignore
  r.press(@engine.vk_return) |> ignore
  assert_true(r.focus_is(role_combo, "Date"))
  assert_eq(r.node(role_combo, "Date").value, "2026-12-23")
  r.press(@engine.vk_tab) |> ignore
  assert_true(r.focus_is(role_button, "Dark theme"))

  // Repeated Expand and Collapse requests must each leave the requested state.
  let combo = r.node(role_combo, "Time zone")
  for _ in 0..<2 {
    assert_true(r.driver().push_ax_action_packed(4, combo.packed))
  }
  r.frame()
  let combo = r.time_zone("Tokyo", active="Tokyo")
  for _ in 0..<2 {
    assert_true(r.driver().push_ax_action_packed(5, combo.packed))
  }
  r.frame()
  let combo = r.time_zone("Tokyo")
  assert_true(r.driver().push_ax_action_packed(1, combo.packed))
  r.frame()
  let _ = r.time_zone("Tokyo", active="Tokyo")
  let sydney = r.node(role_option, "Sydney")
  assert_true(r.driver().push_ax_action_packed(1, sydney.packed))
  r.frame()
  assert_eq(r.g.zone(), 34UL)
  assert_true(flag(r.time_zone("Sydney"), f_focused))
  r.click(r.node(role_combo, "Time zone"))
  let _ = r.time_zone("Sydney", active="Sydney")
  r.click(r.node(role_option, "Tokyo"))
  assert_eq(r.g.zone(), 33UL)
  assert_true(flag(r.time_zone("Tokyo"), f_focused))
  r.click(r.node(role_combo, "Time zone"))
  r.press(@engine.vk_down) |> ignore
  let _ = r.time_zone("Tokyo", active="Sydney")
  r.driver().push_pointer(1.0, 1.0, Down)
  r.driver().push_pointer(1.0, 1.0, Up)
  r.frame()
  let _ = r.time_zone("Tokyo")
  r.click(r.node(role_tab, "Choices"))
  let _ = r.selected_tab("Choices")
  r.click(r.node(role_tab, "Schedule"))
  let _ = r.selected_tab("Schedule")
  let _ = r.time_zone("Tokyo")
}

///|
/// Elm gallery_wbtest :661
test "Space opens the time zone list and the arrows skip Paris in both directions" {
  let r = rig()
  r.click(r.node(role_tab, "Schedule"))
  r.press(@engine.vk_tab) |> ignore
  assert_true(flag(r.time_zone("London"), f_focused))
  r.press(@engine.vk_space) |> ignore
  let _ = r.time_zone("London", active="London")
  r.press(@engine.vk_down) |> ignore
  let _ = r.time_zone("London", active="Tokyo")
  r.press(@engine.vk_escape) |> ignore
  assert_true(flag(r.time_zone("London"), f_focused))
  r.press(@engine.vk_return) |> ignore
  r.press(@engine.vk_down) |> ignore
  r.press(@engine.vk_up) |> ignore
  let _ = r.time_zone("London", active="London")
  r.press(@engine.vk_down) |> ignore
  r.press(@engine.vk_return) |> ignore
  assert_true(flag(r.time_zone("Tokyo"), f_focused))
}

///|
/// Elm gallery_wbtest :661 and verifySchedule in bench/web/verify_gallery.mjs
test "AX Press toggles Time zone, rejects disabled controls and commits an option" {
  let r = rig(w=390.0, h=600.0)
  r.click(r.node(role_tab, "Schedule"))
  let language = r.node(role_combo, "Language")
  assert_false(r.driver().push_ax_action_packed(1, language.packed))
  let combo = r.time_zone("London")
  assert_true(r.driver().push_ax_action_packed(1, combo.packed))
  let combo = r.time_zone("London", active="London")
  assert_true(r.driver().push_ax_action_packed(1, combo.packed))
  let combo = r.time_zone("London")
  assert_true(r.driver().push_ax_action_packed(1, combo.packed))
  let _ = r.time_zone("London", active="London")
  let paris = r.node(role_option, "Paris")
  assert_false(r.driver().push_ax_action_packed(1, paris.packed))
  let _ = r.time_zone("London", active="London")
  let sydney = r.node(role_option, "Sydney")
  assert_true(r.driver().push_ax_action_packed(1, sydney.packed))
  assert_true(flag(r.time_zone("Sydney"), f_focused))
}

///|
/// Elm gallery_wbtest :518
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
    ocean.y >= 0.0 &&
    ocean.y >= palette.y &&
    ocean.y + ocean.h <= 480.0 &&
    ocean.y + ocean.h <= palette.y + palette.h,
  )
  assert_eq(r.press(@engine.vk_return), L2_5)
  assert_eq(r.g.list_rows().1, ocean.row_index)
  assert_true(r.has_node(role_static, "Current: Ocean"))
}

///|
/// Elm gallery_wbtest :551
test "Schedule and its list fit a 320 point window" {
  let r = rig(w=320.0, h=720.0)
  r.click(r.node(role_tab, "Schedule"))
  let combo = r.time_zone("London")
  let panel = r.node(role_tab_panel, "Schedule")
  let language = r.node(role_combo, "Language")
  assert_false(flag(language, f_expanded))
  for node in [panel, combo, language] {
    assert_true(node.x + node.w <= 320.0, msg="\{node.label} overflows")
  }
  r.click(combo)
  let _ = r.time_zone("London", active="London")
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
    assert_eq(r.g.input_text(), "!Ada")
  }
}

///|
/// Elm gallery_wbtest :476
test "Escape, Return and an outside click in one batch leave the theme alone" {
  let r = rig()
  r.click(r.node(role_tab, "Schedule"))
  r.click(r.node(role_combo, "Time zone"))
  let _ = r.time_zone("London", active="London")
  let theme = r.node(role_button, "Dark theme")
  let d = r.driver()
  d.push_key(@signal.KeyInput::key(@engine.vk_escape)) |> ignore
  d.push_key(@signal.KeyInput::key(@engine.vk_return)) |> ignore
  d.push_pointer(theme.x + theme.w / 2.0, theme.y + theme.h / 2.0, Down)
  d.push_pointer(theme.x + theme.w / 2.0, theme.y + theme.h / 2.0, Up)
  r.frame()
  assert_false(r.g.dark())
  let _ = r.time_zone("London")
}

///|
/// Elm gallery_wbtest :493
test "Ctrl+Tab closes the time zone list and moves to the date picker" {
  let r = rig()
  r.click(r.node(role_tab, "Schedule"))
  r.click(r.time_zone("London"))
  let _ = r.time_zone("London", active="London")
  r.press(@engine.vk_tab, mods=@engine.mod_ctrl) |> ignore
  let _ = r.time_zone("London")
  assert_true(r.focus_is(role_combo, "Date"))
  r.press(@engine.vk_tab) |> ignore
  assert_true(r.focus_is(role_button, "Dark theme"))
}

///|
/// Elm gallery_wbtest :501
test "Tab cancels a held time zone press before release" {
  let r = rig()
  r.click(r.node(role_tab, "Schedule"))
  let combo = r.time_zone("London")
  let x = combo.x + combo.w / 2.0
  let y = combo.y + combo.h / 2.0
  r.driver().push_pointer(x, y, Down)
  r.frame()
  assert_true(flag(r.time_zone("London"), f_focused))
  r.press(@engine.vk_tab) |> ignore
  assert_true(r.focus_is(role_combo, "Date"))
  r.driver().push_pointer(x, y, Up)
  r.frame()
  let _ = r.time_zone("London")
  assert_true(r.focus_is(role_combo, "Date"))
  r.press(@engine.vk_tab) |> ignore
  assert_true(r.focus_is(role_button, "Dark theme"))
}

///|
test "the palette pages by visible rows and leaves modified arrow chords alone" {
  let r = rig()
  r.click(r.node(role_row, "Ocean"))
  for mods in [@engine.mod_meta, @engine.mod_ctrl, @engine.mod_alt] {
    r
    .driver()
    .push_key({
      ..@signal.KeyInput::key(@engine.vk_down),
      mods,
      selector: @engine.sel_move_down,
    })
    |> ignore
    r.frame()
    assert_eq(r.g.list_rows(), (1, 1))
  }
  assert_eq(r.press(@engine.vk_page_down), L1a)
  assert_eq(r.g.list_rows(), (8, 1))
  assert_eq(r.press(@engine.vk_page_up), L1a)
  assert_eq(r.g.list_rows(), (1, 1))
}

///|
test "short Schedule keeps the language and committed city visible while browsing zones" {
  let r = rig(w=320.0, h=480.0)
  r.click(r.node(role_tab, "Schedule"))
  r.click(r.time_zone("London"))
  r.press(@engine.vk_down) |> ignore
  let _ = r.time_zone("London", active="Tokyo")
  for
    node in [
      r.node(role_combo, "Language"),
      r.node(role_static, "London local time"),
    ] {
    assert_true(
      node.y >= 0.0 && node.y + node.h <= 480.0,
      msg="\{node.label} at \{node.y} + \{node.h}",
    )
  }
}

///|
test "Schedule date and calendar days are reachable on short and wide windows" {
  let sizes : Array[(Float, Float)] = [
    (320.0, 480.0),
    (390.0, 600.0),
    (960.0, 720.0),
  ]
  for size in sizes {
    let (w, h) = size
    let r = rig(w~, h~)
    r.click(r.node(role_tab, "Schedule"))
    let date = r.node(role_combo, "Date")
    assert_true(
      date.y + date.h <= h && date.x + date.w <= w && date.h >= 24.0,
      msg="date \{date.x},\{date.y} \{date.w}x\{date.h} on \{w}x\{h}",
    )
    r.click(date)
    for day in ["2026-12-01", "2026-12-31"] {
      let d = r.node(role_option, day)
      assert_true(
        d.x >= 0.0 &&
        d.y >= 0.0 &&
        d.x + d.w <= w &&
        d.y + d.h <= h &&
        d.h > 0.0,
      )
    }
    r.click(r.node(role_option, "2026-12-31"))
    assert_eq(r.node(role_combo, "Date").value, "2026-12-31")
    assert_true(r.focus_is(role_combo, "Date"))
  }
}

///|
test "Unicode whitespace cannot overwrite the last submitted name" {
  let role_error_message = 24U
  for blank in ["   ", "\u00a0", "\u3000"] {
    let r = rig()
    r.click(r.node(role_text_field, "Display name"))
    r.press(@engine.vk_return) |> ignore
    let s = r.g.state.unwrap()
    s.input.select_all() |> ignore
    assert_true(r.driver().push_paste(blank))
    r.frame()
    r.press(@engine.vk_return) |> ignore
    assert_eq(r.g.input_text(), blank)
    assert_eq(r.g.submitted(), "Ada")
    assert_true(r.has_node(role_error_message, "Enter a name"))
  }
}

///|
test "Tab from an expanded time zone list reaches Date on a compact window" {
  for (w, h) in [(320.0F, 480.0F), (390.0F, 480.0F), (390.0F, 600.0F)] {
    let r = rig(w~, h~)
    r.click(r.node(role_tab, "Schedule"))
    r.press(@engine.vk_tab) |> ignore
    assert_true(r.focus_is(role_combo, "Time zone"))
    r.press(@engine.vk_space) |> ignore
    let _ = r.time_zone("London", active="London")
    let date = r.node(role_combo, "Date")
    let city = r.node(role_static, "London local time")
    assert_true(
      date.y + date.h <= h && date.x + date.w <= w && city.x + city.w <= date.x,
    )
    r.press(@engine.vk_tab) |> ignore
    assert_true(r.focus_is(role_combo, "Date"))
    r.press(@engine.vk_return) |> ignore
    assert_true(r.has_node(role_option, "2026-12-22"))
    assert_false(r.g.dark())
  }
}
