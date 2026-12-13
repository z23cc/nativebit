///|
priv struct GalleryReplay {
  rt : @element.Runtime[State, Msg]
  shaper : @engine.DeterministicMetricsShaper
  mut now : UInt64
}

///|
fn GalleryReplay::frame(
  self : GalleryReplay,
  events : Array[@engine.HostEvent],
) -> Unit raise {
  self.now += 16_000_000UL
  let _ = self.rt.frame(events, self.now, self.shaper, _ => Accepted)
}

///|
fn GalleryReplay::key(
  self : GalleryReplay,
  code : UInt32,
  modifiers~ : UInt32 = 0U,
  interps~ : Array[@engine.KeyInterp] = [],
  seq~ : UInt64 = 0UL,
) -> Unit raise {
  let session = self.rt.ime_session_id()
  self.frame([
    Key(
      1U,
      self.now,
      code,
      modifiers,
      Down,
      false,
      false,
      session,
      seq,
      "",
      interps,
    ),
    Key(
      1U,
      self.now + 1UL,
      code,
      modifiers,
      Up,
      false,
      false,
      session,
      0UL,
      "",
      [],
    ),
  ])
}

///|
fn GalleryReplay::click(
  self : GalleryReplay,
  node : @element.AxSnapshotNode,
) -> Unit raise {
  let { x, y, w, h, } = node.rect
  assert_true(w > 0.0 && h > 0.0)
  let x = x + w / 2.0
  let y = y + h / 2.0
  let seq = (self.now / 16_000_000UL).to_uint()
  self.frame([
    Pointer(1U, self.now, seq, Down, Primary, 0U, x, y),
    Pointer(1U, self.now + 1UL, seq, Up, Primary, 0U, x, y),
  ])
}

///|
fn GalleryReplay::node(
  self : GalleryReplay,
  role : @element.AxRole,
  label : String,
) -> @element.AxSnapshotNode raise {
  let snapshot = self.rt.capture_ax_snapshot().unwrap()
  let matched = snapshot.nodes.filter(node => {
    node.role == role && node.label == label
  })
  assert_eq(
    matched.length(),
    1,
    msg="expected exactly one AX node named \{label}",
  )
  matched[0]
}

///|
test "Gallery replays layout, theme, controls and accessibility together" {
  let rt = @element.Runtime::new(
    gallery_app(),
    initial_state(),
    960.0,
    720.0,
    1.0,
  )
  rt.set_host_caps(@engine.host_cap_all)
  rt.set_ax_capture(true)
  let replay : GalleryReplay = {
    rt,
    shaper: @engine.DeterministicMetricsShaper::new(),
    now: 0UL,
  }
  replay.frame([])
  assert_false(rt.state().dark)
  assert_false(rt.state().compact)
  let add = replay.node(Button, "Add one")
  let reset = replay.node(Button, "Reset")
  let name = replay.node(TextField, "Display name")
  let sort = replay.node(Button, "Sort")
  let list = replay.node(List, "Accent colors")
  assert_eq(add.rect.y, reset.rect.y)
  assert_true(add.rect.x + add.rect.w < reset.rect.x)
  assert_true(add.rect.y + add.rect.h < name.rect.y)
  let buttons_heading = replay.node(StaticText, "Buttons")
  let count_label = replay.node(StaticText, "Count: 0")
  assert_true(
    count_label.rect.x > buttons_heading.rect.x + buttons_heading.rect.w + 10.0,
  )
  let divider = rt
    .scene()
    .find_unique_by_key(@element.hash_key_str("palette-divider"))
  let line = rt.scene().abs_rect(divider).unwrap()
  assert_true(line.w > line.h && line.h > 0.0)
  assert_true(
    sort.rect.y + sort.rect.h <= line.y && line.y + line.h <= list.rect.y,
  )
  let light_divider = rt.scene().resolved_paint(divider).unwrap().bg

  assert_true(add.enabled && add.pressable)
  assert_false(reset.enabled || reset.pressable)
  assert_false(rt.apply_ax_action(Press(reset.packed_id)))
  let disabled_field = replay.node(TextField, "Last submitted")
  assert_false(disabled_field.enabled || disabled_field.settable)
  assert_false(
    rt.apply_ax_action(SetValue(disabled_field.packed_id, "blocked")),
  )
  assert_true(name.settable)
  assert_eq(name.value, "Ada")

  replay.key(@engine.vk_tab)
  assert_true(replay.node(Button, "Dark theme").focused)
  let theme_id = rt.scene().focused_id()
  assert_true(rt.scene().is_focus_visible())
  assert_true(
    rt.scene().resolved_paint(theme_id).unwrap().outline_width_pt > 0.0,
  )
  replay.key(@engine.vk_space)
  assert_true(rt.state().dark)
  assert_true(replay.node(Button, "Light theme").focused)
  assert_true(rt.scene().resolved_paint(divider).unwrap().bg != light_divider)

  replay.key(@engine.vk_tab)
  assert_true(replay.node(Tab(true), "Basics").focused)
  replay.key(@engine.vk_tab)
  assert_true(replay.node(Button, "Add one").focused)
  replay.key(@engine.vk_tab)
  assert_true(replay.node(TextField, "Display name").focused)
  assert_true(rt.ime_session_id() != 0U)
  replay.key(0U, seq=1UL, interps=[InsertText(0, 3, "Grace")])
  assert_eq(rt.state().input.edit.committed_text(), "Grace")
  assert_eq(rt.state().submitted, "")
  replay.key(@engine.vk_return, seq=2UL, interps=[
    Selector(@engine.sel_insert_newline),
  ])
  assert_eq(rt.state().submitted, "Grace")
  assert_eq(replay.node(TextField, "Last submitted").value, "Grace")
  assert_eq(rt.state().count, 0)

  replay.key(@engine.vk_tab, interps=[Selector(@engine.sel_insert_tab)])
  assert_true(replay.node(Button, "Sort").focused)
  replay.key(@engine.vk_return)
  assert_true(rt.state().menu.is_open())
  let most_used = replay.node(MenuItem, "Most used")
  assert_false(most_used.enabled || most_used.pressable)
  assert_false(rt.apply_ax_action(Press(most_used.packed_id)))
  replay.click(most_used)
  assert_true(rt.state().menu.is_open())
  assert_false(rt.state().reversed)
  replay.key(@engine.vk_down)
  assert_eq(rt.state().menu.levels[0].active, 2)
  replay.key(@engine.vk_return)
  assert_false(rt.state().menu.is_open())
  assert_true(rt.state().reversed)
  assert_eq(replay.node(Row, "Slate").row_index, 0)
  let _ = replay.node(StaticText, "Current: Iris")

  replay.click(replay.node(Button, "Sort"))
  replay.click(replay.node(MenuItem, "Palette order"))
  assert_false(rt.state().menu.is_open() || rt.state().reversed)
  assert_eq(replay.node(List, "Accent colors").row_count, 24)
  let ocean = replay.node(Row, "Ocean")
  assert_eq(ocean.row_index, 1)
  assert_eq(ocean.row_count, 24)
  assert_true(ocean.enabled && ocean.pressable)
  replay.key(@engine.vk_tab)
  assert_true(replay.node(List, "Accent colors").focused)
  replay.key(@engine.vk_down)
  assert_eq(rt.state().list.active, 1)
  assert_eq(rt.state().list.selected, 0)
  replay.key(@engine.vk_return)
  assert_eq(rt.state().list.selected, 1)
  let _ = replay.node(StaticText, "Current: Ocean")
  let iris = replay.node(Row, "Iris")
  assert_true(rt.apply_ax_action(Press(iris.packed_id)))
  replay.frame([])
  assert_eq(rt.state().list.selected, 0)
  replay.click(replay.node(Row, "Ocean"))
  assert_eq(rt.state().list.selected, 1)

  replay.click(replay.node(Button, "Add one"))
  assert_eq(rt.state().count, 1)
  replay.key(@engine.vk_space)
  assert_eq(rt.state().count, 2)
  replay.key(@engine.vk_return)
  assert_eq(rt.state().count, 3)
  assert_true(
    rt.apply_ax_action(Press(replay.node(Button, "Add one").packed_id)),
  )
  replay.frame([])
  assert_eq(rt.state().count, 4)
  let disabled = replay.node(Button, "Disabled")
  assert_false(disabled.enabled || disabled.pressable)
  assert_false(rt.apply_ax_action(Press(disabled.packed_id)))
  replay.click(disabled)
  assert_eq(rt.state().count, 4)
  let reset = replay.node(Button, "Reset")
  assert_true(reset.enabled && reset.pressable)
  replay.click(reset)
  assert_eq(rt.state().count, 0)
  assert_false(replay.node(Button, "Reset").enabled)

  replay.click(replay.node(Button, "Sort"))
  replay.click(replay.node(MenuItem, "Disable list"))
  let palette = replay.node(List, "Accent colors")
  assert_false(palette.enabled)
  for node in rt.capture_ax_snapshot().unwrap().nodes {
    if node.role is Row {
      assert_false(node.enabled || node.pressable)
    }
  }
  assert_true(replay.node(Button, "Sort").focused)
  replay.key(@engine.vk_tab)
  assert_true(replay.node(Button, "Light theme").focused)
  let iris = replay.node(Row, "Iris")
  assert_false(rt.apply_ax_action(Press(iris.packed_id)))
  replay.click(iris)
  assert_eq(rt.state().list.selected, 1)
  let _ = replay.node(StaticText, "Current: Ocean")

  replay.click(replay.node(Button, "Sort"))
  replay.click(replay.node(MenuItem, "Enable list"))
  assert_true(replay.node(List, "Accent colors").enabled)
  replay.key(@engine.vk_tab)
  assert_true(replay.node(List, "Accent colors").focused)
  let iris = replay.node(Row, "Iris")
  assert_true(iris.enabled && iris.pressable)
  replay.click(iris)
  assert_eq(rt.state().list.selected, 0)
  let _ = replay.node(StaticText, "Current: Iris")
  assert_true(rt.state().dark)
  assert_false(rt.state().reversed)
  assert_eq(rt.audit_last_accepted().hard_count(), 0)
}

///|
test "Gallery choices retain keyboard focus and expose checked and disabled states" {
  let rt = @element.Runtime::new(
    gallery_app(),
    initial_state(),
    960.0,
    720.0,
    1.0,
  )
  rt.set_host_caps(@engine.host_cap_all)
  rt.set_ax_capture(true)
  let replay : GalleryReplay = {
    rt,
    shaper: @engine.DeterministicMetricsShaper::new(),
    now: 0UL,
  }
  replay.frame([])
  replay.key(@engine.vk_tab)
  replay.key(@engine.vk_tab)
  replay.key(@engine.vk_right)
  assert_true(replay.node(Tab(true), "Choices").focused)
  replay.key(@engine.vk_tab)
  assert_true(replay.node(Switch(true), "Enable alerts").focused)
  replay.key(@engine.vk_space)
  assert_true(replay.node(Switch(false), "Enable alerts").focused)

  let choices : Array[(@element.AxRole, String)] = [
    (CheckBox(true), "Email alerts"),
    (CheckBox(false), "Desktop alerts"),
    (RadioButton(false), "Instant"),
    (RadioButton(false), "Hourly"),
    (RadioButton(true), "Daily"),
  ]
  for choice in choices {
    let node = replay.node(choice.0, choice.1)
    assert_false(node.enabled || node.pressable)
    assert_false(rt.apply_ax_action(Press(node.packed_id)))
  }
  let desktop = replay.node(CheckBox(false), "Desktop alerts")
  replay.click(desktop)
  assert_false(replay.node(CheckBox(false), "Desktop alerts").enabled)
  let sound = replay.node(Switch(false), "Sound")
  assert_false(sound.enabled || sound.pressable)
  replay.click(replay.node(Switch(false), "Enable alerts"))
  for choice in choices {
    let node = replay.node(choice.0, choice.1)
    assert_eq(node.enabled, choice.1 != "Hourly")
    assert_eq(node.pressable, node.enabled)
  }

  replay.key(@engine.vk_tab)
  assert_true(replay.node(CheckBox(true), "Email alerts").focused)
  replay.key(@engine.vk_tab)
  assert_true(replay.node(CheckBox(false), "Desktop alerts").focused)
  replay.key(@engine.vk_tab)
  let daily = replay.node(RadioButton(true), "Daily")
  assert_true(daily.focused && daily.parent_idx >= 0)
  let snapshot = rt.capture_ax_snapshot().unwrap()
  assert_eq(
    snapshot.nodes[daily.parent_idx],
    replay.node(RadioGroup, "Delivery"),
  )
  replay.key(@engine.vk_left)
  assert_true(replay.node(RadioButton(true), "Instant").focused)
  replay.key(@engine.vk_space)
  assert_true(replay.node(RadioButton(true), "Instant").focused)
  replay.key(@engine.vk_tab)
  assert_true(replay.node(Button, "Dark theme").focused)
  replay.key(@engine.vk_tab)
  replay.key(@engine.vk_left)
  assert_true(replay.node(Tab(true), "Basics").focused)
  replay.key(@engine.vk_right)
  assert_true(replay.node(Tab(true), "Choices").focused)
  assert_true(replay.node(RadioButton(true), "Instant").enabled)
}

///|
fn gallery_replay(
  width~ : Float = 960.0,
  height~ : Float = 720.0,
) -> GalleryReplay raise {
  let rt = @element.Runtime::new(
    gallery_app(),
    initial_state(width~, height~),
    width,
    height,
    1.0,
  )
  rt.set_host_caps(@engine.host_cap_all)
  rt.set_shell_caps(
    @element.shell_cap_nbax_v2 |
    @element.shell_cap_nbax_v3 |
    @element.shell_cap_nbax_v4,
  )
  rt.set_ax_capture(true)
  let replay : GalleryReplay = {
    rt,
    shaper: @engine.DeterministicMetricsShaper::new(),
    now: 0UL,
  }
  replay.frame([])
  replay
}

///|
fn gallery_replay_at_sections() -> GalleryReplay raise {
  let replay = gallery_replay()
  replay.key(@engine.vk_tab)
  replay.key(@engine.vk_tab)
  assert_true(replay.node(Tab(true), "Basics").focused)
  replay
}

///|
fn GalleryReplay::key_down(
  self : GalleryReplay,
  code : UInt32,
  offset : UInt64,
) -> @engine.HostEvent {
  Key(1U, self.now + offset, code, 0U, Down, false, false, 0U, 0UL, "", [])
}

///|
test "Gallery restores palette navigation to the first visible row after a page round trip" {
  let replay = gallery_replay_at_sections()
  replay.click(replay.node(Row, "Ocean"))
  replay.click(replay.node(Button, "Sort"))
  replay.key(@engine.vk_escape)
  replay.key(@engine.vk_tab)
  assert_true(replay.node(List, "Accent colors").focused)
  assert_eq(replay.rt.state().list.active, 1)
  for _ in 1..<23 {
    replay.key(@engine.vk_down)
  }
  assert_eq(replay.rt.state().list.active, 23)
  assert_eq(replay.rt.state().list.selected, 1)
  replay.click(replay.node(Tab(false), "Choices"))
  replay.click(replay.node(Tab(false), "Basics"))
  for _ in 0..<4 {
    replay.key(@engine.vk_tab)
  }
  let palette = replay.node(List, "Accent colors")
  assert_true(palette.focused)
  let first = replay.node(Row, "Iris")
  assert_true(
    first.rect.h > 0.0 &&
    first.rect.y >= palette.rect.y &&
    first.rect.y + first.rect.h <= palette.rect.y + palette.rect.h,
  )
  assert_eq(replay.rt.state().list.active, first.row_index)
  assert_eq(replay.rt.state().list.selected, 1)
  replay.key(@engine.vk_return)
  assert_eq(replay.rt.state().list.selected, first.row_index)
  let _ = replay.node(StaticText, "Current: Iris")
}

///|
test "Gallery processes page switch, Tab and Space in order within one frame" {
  let split = gallery_replay_at_sections()
  let keys = [@engine.vk_right, @engine.vk_tab, @engine.vk_space]
  for code in keys {
    split.frame([split.key_down(code, 0UL)])
  }
  let batched = gallery_replay_at_sections()
  batched.frame([
    batched.key_down(keys[0], 0UL),
    batched.key_down(keys[1], 1UL),
    batched.key_down(keys[2], 2UL),
  ])
  for replay in [split, batched] {
    assert_true(replay.node(Switch(false), "Enable alerts").focused)
    assert_false(replay.rt.state().dark)
  }
}

///|
test "Gallery rejects a click on a checkbox disabled earlier in the same frame" {
  let replay = gallery_replay_at_sections()
  replay.key(@engine.vk_right)
  replay.key(@engine.vk_tab)
  assert_true(replay.node(Switch(true), "Enable alerts").focused)
  let email = replay.node(CheckBox(true), "Email alerts")
  assert_true(email.enabled && email.pressable)
  let { x, y, w, h, } = email.rect
  assert_true(w > 0.0 && h > 0.0)
  let x = x + w / 2.0
  let y = y + h / 2.0
  replay.frame([
    replay.key_down(@engine.vk_space, 0UL),
    Pointer(1U, replay.now + 1UL, 1U, Down, Primary, 0U, x, y),
    Pointer(1U, replay.now + 2UL, 1U, Up, Primary, 0U, x, y),
  ])
  let _ = replay.node(Switch(false), "Enable alerts")
  let email = replay.node(CheckBox(true), "Email alerts")
  assert_false(email.enabled || email.pressable || email.focused)
  assert_eq(replay.rt.audit_last_accepted().hard_count(), 0)
}

///|
fn gallery_replay_with_open_zone() -> GalleryReplay raise {
  let replay = gallery_replay_at_sections()
  replay.click(replay.node(Tab(false), "Schedule"))
  replay.click(replay.time_zone("London"))
  let _ = replay.time_zone("London", active="London")
  replay
}

///|
test "Gallery handles Escape, Enter and an outside click in one frame without toggling the theme" {
  let replay = gallery_replay_with_open_zone()
  let { x, y, w, h, } = replay.node(Button, "Dark theme").rect
  let x = x + w / 2.0
  let y = y + h / 2.0
  let seq = (replay.now / 16_000_000UL).to_uint()
  replay.frame([
    replay.key_down(@engine.vk_escape, 0UL),
    replay.key_down(@engine.vk_return, 1UL),
    Pointer(1U, replay.now + 2UL, seq, Down, Primary, 0U, x, y),
    Pointer(1U, replay.now + 3UL, seq, Up, Primary, 0U, x, y),
  ])
  let _ = replay.time_zone("London")
  assert_false(replay.rt.state().dark)
}

///|
test "Gallery Ctrl+Tab closes the popup and focuses the theme button" {
  let replay = gallery_replay_with_open_zone()
  replay.key(@engine.vk_tab, modifiers=@engine.mod_ctrl)
  let _ = replay.time_zone("London")
  assert_true(replay.node(Button, "Dark theme").focused)
}

///|
test "Gallery Select drops a held trigger when Tab moves focus before release" {
  let replay = gallery_replay_at_sections()
  replay.click(replay.node(Tab(false), "Schedule"))
  let { x, y, w, h, } = replay.time_zone("London").rect
  let x = x + w / 2.0
  let y = y + h / 2.0
  let seq = (replay.now / 16_000_000UL).to_uint()
  replay.frame([Pointer(1U, replay.now, seq, Down, Primary, 0U, x, y)])
  assert_true(replay.time_zone("London").focused)
  replay.key(@engine.vk_tab)
  assert_true(replay.node(Button, "Dark theme").focused)
  replay.frame([Pointer(1U, replay.now, seq, Up, Primary, 0U, x, y)])
  let _ = replay.time_zone("London")
  assert_true(replay.node(Button, "Dark theme").focused)
}

///|
test "Gallery 390 by 480 scrolls the active palette row into view with the keyboard" {
  let replay = gallery_replay(width=390.0, height=480.0)
  let stops : Array[(@element.AxRole, String)] = [
    (Button, "Dark theme"),
    (Tab(true), "Basics"),
    (Button, "Add one"),
    (TextField, "Display name"),
    (Button, "Sort"),
    (List, "Accent colors"),
  ]
  for (role, label) in stops {
    replay.key(@engine.vk_tab)
    assert_true(replay.node(role, label).focused, msg="Tab must focus \{label}")
  }
  replay.key(@engine.vk_down)
  let ocean = replay.node(Row, "Ocean")
  let palette = replay.node(List, "Accent colors")
  assert_eq(replay.rt.state().list.active, ocean.row_index)
  assert_eq(replay.rt.state().list.selected, replay.node(Row, "Iris").row_index)
  assert_true(
    ocean.rect.w > 0.0 &&
    ocean.rect.h > 0.0 &&
    ocean.rect.y >= 0.0 &&
    ocean.rect.y >= palette.rect.y &&
    ocean.rect.y + ocean.rect.h <= 480.0 &&
    ocean.rect.y + ocean.rect.h <= palette.rect.y + palette.rect.h,
  )
  replay.key(@engine.vk_return)
  assert_eq(replay.rt.state().list.selected, ocean.row_index)
  let _ = replay.node(StaticText, "Current: Ocean")
}

///|
test "Gallery Schedule and its Select popup fit a 320 point viewport" {
  let replay = gallery_replay(width=320.0)
  replay.click(replay.node(Tab(false), "Schedule"))
  let combo = replay.time_zone("London")
  let panel = replay.node(TabPanel, "Schedule")
  let language = replay.node(ComboBox(false), "Language")
  for node in [panel, combo, language] {
    assert_true(
      node.rect.x + node.rect.w <= 320.0,
      msg="\{node.label} overflows",
    )
  }
  replay.click(combo)
  let _ = replay.time_zone("London", active="London")
  for node in replay.rt.capture_ax_snapshot().unwrap().nodes {
    if node.role is ListBox || node.role is ListOption(_, _) {
      assert_true(
        node.rect.x + node.rect.w <= 320.0,
        msg="\{node.label} overflows",
      )
    }
  }
}

///|
fn GalleryReplay::selected_tab(
  self : GalleryReplay,
  label : String,
) -> @element.AxSnapshotNode raise {
  let snapshot = self.rt.capture_ax_snapshot().unwrap()
  let tab = self.node(Tab(true), label)
  let panel = self.node(TabPanel, label)
  assert_eq(snapshot.nodes[tab.parent_idx], self.node(TabList, "Sections"))
  assert_eq(snapshot.nodes[panel.row_index], tab)
  assert_eq(snapshot.nodes.filter(node => node.role is Tab(true)).length(), 1)
  assert_eq(snapshot.nodes.filter(node => node.role is TabPanel).length(), 1)
  tab
}

///|
fn GalleryReplay::time_zone(
  self : GalleryReplay,
  value : String,
  active? : String,
) -> @element.AxSnapshotNode raise {
  let snapshot = self.rt.capture_ax_snapshot().unwrap()
  let lists = snapshot.nodes.filter(node => node.role is ListBox)
  let options = snapshot.nodes.filter(node => node.role is ListOption(_, _))
  let combo = self.node(ComboBox(active is Some(_)), "Time zone")
  assert_true(combo.enabled && combo.pressable && !combo.settable)
  assert_eq(combo.value, value)
  match active {
    None => {
      assert_eq(lists.length(), 0)
      assert_eq(options.length(), 0)
    }
    Some(active) => {
      assert_true(combo.focused)
      assert_eq(lists.length(), 1)
      let list = lists[0]
      assert_eq(snapshot.nodes[list.row_index], combo)
      assert_eq(options.map(node => node.label), [
        "London", "Paris", "Tokyo", "Sydney",
      ])
      for option in options {
        let enabled = option.label != "Paris"
        assert_eq(snapshot.nodes[option.parent_idx], list)
        assert_eq(option.enabled, enabled)
        assert_eq(option.pressable, enabled)
        assert_false(option.focused)
        assert_eq(
          option.role,
          ListOption(option.label == value, option.label == active),
        )
      }
    }
  }
  combo
}

///|
test "Gallery tabs skip History and relate the selected tab to its panel" {
  let replay = gallery_replay_at_sections()
  assert_true(replay.selected_tab("Basics").focused)
  let history = replay.node(Tab(false), "History")
  assert_false(history.enabled || history.pressable || history.focused)
  assert_false(replay.rt.apply_ax_action(Press(history.packed_id)))
  replay.click(history)
  let _ = replay.selected_tab("Basics")
  replay.key(@engine.vk_right)
  assert_true(replay.selected_tab("Choices").focused)
  replay.key(@engine.vk_right)
  assert_true(replay.selected_tab("Schedule").focused)
  replay.key(@engine.vk_right)
  assert_true(replay.selected_tab("Layers").focused)
  replay.key(@engine.vk_left)
  assert_true(replay.selected_tab("Schedule").focused)
  replay.key(@engine.vk_left)
  assert_true(replay.selected_tab("Choices").focused)
  let basics = replay.node(Tab(false), "Basics")
  assert_true(replay.rt.apply_ax_action(Press(basics.packed_id)))
  replay.frame([])
  let _ = replay.selected_tab("Basics")
  replay.click(replay.node(Tab(false), "Schedule"))
  assert_true(replay.selected_tab("Schedule").focused)
  replay.key(@engine.vk_tab)
  assert_true(replay.time_zone("London").focused)
}

///|
test "Gallery Select keeps combo focus and distinguishes active from selected" {
  let replay = gallery_replay_at_sections()
  replay.click(replay.node(Tab(false), "Schedule"))
  let language = replay.node(ComboBox(false), "Language")
  assert_eq(language.value, "English")
  assert_false(language.enabled || language.pressable || language.settable)
  assert_false(replay.rt.apply_ax_action(Press(language.packed_id)))
  assert_false(replay.rt.apply_ax_action(Expand(language.packed_id)))
  assert_false(replay.rt.apply_ax_action(Collapse(language.packed_id)))
  replay.click(language)
  let _ = replay.time_zone("London")
  replay.click(replay.node(Tab(true), "Schedule"))
  replay.key(@engine.vk_tab)
  assert_true(replay.time_zone("London").focused)
  replay.key(@engine.vk_space)
  let _ = replay.time_zone("London", active="London")
  replay.key(@engine.vk_down)
  let _ = replay.time_zone("London", active="Tokyo")
  let paris = replay.node(ListOption(false, false), "Paris")
  assert_false(replay.rt.apply_ax_action(Press(paris.packed_id)))
  replay.key(@engine.vk_escape)
  assert_true(replay.time_zone("London").focused)
  replay.key(@engine.vk_return)
  replay.key(@engine.vk_down)
  replay.key(@engine.vk_up)
  let _ = replay.time_zone("London", active="London")
  replay.key(@engine.vk_down)
  replay.key(@engine.vk_return)
  assert_true(replay.time_zone("Tokyo").focused)
  replay.key(@engine.vk_return)
  replay.key(@engine.vk_down)
  let _ = replay.time_zone("Tokyo", active="Sydney")
  replay.key(@engine.vk_tab)
  let _ = replay.time_zone("Tokyo")
  assert_true(replay.node(Button, "Dark theme").focused)

  let combo = replay.time_zone("Tokyo")
  assert_true(replay.rt.apply_ax_action(Expand(combo.packed_id)))
  assert_true(replay.rt.apply_ax_action(Expand(combo.packed_id)))
  replay.frame([])
  let combo = replay.time_zone("Tokyo", active="Tokyo")
  assert_true(replay.rt.apply_ax_action(Collapse(combo.packed_id)))
  assert_true(replay.rt.apply_ax_action(Collapse(combo.packed_id)))
  replay.frame([])
  let combo = replay.time_zone("Tokyo")
  assert_true(replay.rt.apply_ax_action(Press(combo.packed_id)))
  replay.frame([])
  let _ = replay.time_zone("Tokyo", active="Tokyo")
  let sydney = replay.node(ListOption(false, false), "Sydney")
  assert_true(replay.rt.apply_ax_action(Press(sydney.packed_id)))
  replay.frame([])
  assert_true(replay.time_zone("Sydney").focused)

  replay.click(replay.time_zone("Sydney"))
  let _ = replay.time_zone("Sydney", active="Sydney")
  replay.click(replay.node(ListOption(false, false), "Tokyo"))
  assert_true(replay.time_zone("Tokyo").focused)
  replay.click(replay.time_zone("Tokyo"))
  replay.key(@engine.vk_down)
  let _ = replay.time_zone("Tokyo", active="Sydney")
  let seq = (replay.now / 16_000_000UL).to_uint()
  replay.frame([
    Pointer(1U, replay.now, seq, Down, Primary, 0U, 1.0, 1.0),
    Pointer(1U, replay.now + 1UL, seq, Up, Primary, 0U, 1.0, 1.0),
  ])
  let _ = replay.time_zone("Tokyo")
  replay.click(replay.node(Tab(false), "Choices"))
  let _ = replay.selected_tab("Choices")
  replay.click(replay.node(Tab(false), "Schedule"))
  let _ = replay.selected_tab("Schedule")
  let _ = replay.time_zone("Tokyo")
  assert_eq(replay.rt.audit_last_accepted().hard_count(), 0)
}

///|
fn GalleryReplay::check_layer_roles(
  self : GalleryReplay,
  tooltip~ : Bool = false,
  dialog~ : Bool = false,
  status~ : Bool = false,
) -> Unit raise {
  let nodes = self.rt.capture_ax_snapshot().unwrap().nodes
  let roles : Array[(@element.AxRole, Bool)] = [
    (Tooltip, tooltip),
    (ModalDialog, dialog),
    (Status, status),
  ]
  for (role, expected) in roles {
    let matches = nodes.filter(node => node.role == role)
    assert_eq(matches.length(), if expected { 1 } else { 0 })
    for node in matches {
      assert_false(node.focused || node.pressable || node.settable)
      assert_false(self.rt.apply_ax_action(Press(node.packed_id)))
      assert_false(self.rt.apply_ax_action(Focus(node.packed_id)))
    }
  }
}

///|
fn GalleryReplay::move_mouse(
  self : GalleryReplay,
  x : Float,
  y : Float,
) -> Unit raise {
  self.frame([Pointer(1U, self.now, 0U, Move, Primary, 0U, x, y)])
}

///|
test "Gallery tooltip describes its opener and Escape suppresses both activation paths" {
  let replay = gallery_replay_at_sections()
  assert_true(replay.rt.requires_nbax_v3())
  assert_false(replay.rt.requires_nbax_v4())
  replay.click(replay.node(Tab(false), "Layers"))
  replay.check_layer_roles()
  assert_false(replay.rt.requires_nbax_v4())
  let review = replay.node(Button, "Review changes")
  let { x, y, w, h, } = review.rect
  let x = x + w / 2.0
  let y = y + h / 2.0

  replay.key(@engine.vk_tab)
  replay.check_layer_roles(tooltip=true)
  let tip = replay.node(Tooltip, "Preview before saving")
  let nodes = replay.rt.capture_ax_snapshot().unwrap().nodes
  assert_eq(nodes[tip.row_index], replay.node(Button, "Review changes"))
  assert_true(replay.rt.requires_nbax_v4())
  replay.move_mouse(x, y)
  replay.key(@engine.vk_escape)
  replay.check_layer_roles()
  assert_true(replay.node(Button, "Review changes").focused)

  replay.move_mouse(1.0, 1.0)
  replay.move_mouse(x, y)
  replay.check_layer_roles()
  replay.key(@engine.vk_tab)
  assert_true(replay.node(Button, "Show toast").focused)
  replay.check_layer_roles()
  replay.move_mouse(1.0, 1.0)
  replay.move_mouse(x, y)
  replay.check_layer_roles(tooltip=true)
  assert_true(replay.node(Button, "Show toast").focused)
  replay.move_mouse(1.0, 1.0)
  replay.check_layer_roles()
}

///|
test "Gallery modal traps focus and toasts can be dismissed and sent again" {
  let viewports : Array[(Float, Float)] = [(320.0, 480.0), (960.0, 720.0)]
  for (width, height) in viewports {
    let replay = gallery_replay(width~, height~)
    replay.click(replay.node(Tab(false), "Layers"))
    let review = replay.node(Button, "Review changes")
    let dismiss = replay.node(Button, "Dismiss toast")
    assert_false(dismiss.enabled || dismiss.pressable)
    assert_false(replay.rt.apply_ax_action(Press(dismiss.packed_id)))

    replay.key(@engine.vk_tab)
    replay.key(@engine.vk_space)
    replay.check_layer_roles(dialog=true)
    let dialog = replay.node(ModalDialog, "Save changes?")
    let cancel = replay.node(Button, "Cancel")
    let save = replay.node(Button, "Save")
    for node in [dialog, cancel, save] {
      let { x, y, w, h, } = node.rect
      assert_true(w > 0.0 && h > 0.0 && x >= 0.0 && y >= 0.0)
      assert_true(x + w <= width && y + h <= height)
    }
    let nodes = replay.rt.capture_ax_snapshot().unwrap().nodes
    assert_false(nodes.any(node => node.packed_id == review.packed_id))
    assert_false(replay.rt.apply_ax_action(Press(review.packed_id)))
    assert_true(cancel.focused)
    replay.key(@engine.vk_tab, modifiers=@engine.mod_shift)
    assert_true(replay.node(Button, "Save").focused)
    replay.key(@engine.vk_tab)
    assert_true(replay.node(Button, "Cancel").focused)
    replay.key(@engine.vk_escape)
    assert_true(replay.node(Button, "Review changes").focused)
    replay.check_layer_roles(tooltip=true)

    replay.key(@engine.vk_return)
    assert_true(replay.node(Button, "Cancel").focused)
    replay.key(@engine.vk_return)
    assert_true(replay.node(Button, "Review changes").focused)
    replay.check_layer_roles(tooltip=true)

    replay.click(replay.node(Button, "Review changes"))
    replay.check_layer_roles(dialog=true)
    let seq = (replay.now / 16_000_000UL).to_uint()
    replay.frame([
      Pointer(1U, replay.now, seq, Down, Primary, 0U, 1.0, 1.0),
      Pointer(1U, replay.now + 1UL, seq, Up, Primary, 0U, 1.0, 1.0),
    ])
    assert_true(replay.node(Button, "Review changes").focused)
    replay.check_layer_roles(tooltip=true)

    replay.key(@engine.vk_return)
    replay.click(replay.node(Button, "Save"))
    assert_true(replay.node(Button, "Review changes").focused)
    replay.check_layer_roles(status=true)
    let _ = replay.node(Status, "Changes saved")
    assert_true(replay.node(Button, "Dismiss toast").enabled)

    replay.click(replay.node(Button, "Show toast"))
    replay.check_layer_roles(status=true)
    let first = replay.node(Status, "Preview ready")
    let { x, y, w, h, } = first.rect
    assert_true(w > 0.0 && h > 0.0 && x >= 0.0 && y >= 0.0)
    assert_true(x + w <= width && y + h <= height)
    assert_true(replay.node(Button, "Show toast").focused)
    replay.key(@engine.vk_space)
    replay.check_layer_roles(status=true)
    let second = replay.node(Status, "Preview ready")
    assert_true(first.packed_id != second.packed_id)
    assert_true(replay.node(Button, "Show toast").focused)
    replay.click(replay.node(Button, "Dismiss toast"))
    replay.check_layer_roles()
    assert_false(replay.node(Button, "Dismiss toast").enabled)

    replay.click(replay.node(Button, "Show toast"))
    replay.click(replay.node(Button, "Review changes"))
    replay.check_layer_roles(dialog=true)
    replay.click(replay.node(Button, "Cancel"))
    replay.check_layer_roles(tooltip=true)
    replay.click(replay.node(Button, "Show toast"))
    replay.click(replay.node(Tab(false), "Schedule"))
    replay.check_layer_roles()
    replay.click(replay.node(Tab(false), "Layers"))
    replay.check_layer_roles()
    assert_false(replay.node(Button, "Dismiss toast").enabled)
    assert_eq(replay.rt.audit_last_accepted().hard_count(), 0)
  }
}

///|
test "Gallery restores Review focus after opening by AX Press from Show toast" {
  let replay = gallery_replay()
  replay.click(replay.node(Tab(false), "Layers"))
  replay.click(replay.node(Button, "Show toast"))
  assert_true(replay.node(Button, "Show toast").focused)
  replay.check_layer_roles(status=true)
  let review = replay.node(Button, "Review changes")
  assert_true(replay.rt.apply_ax_action(Press(review.packed_id)))
  replay.frame([])
  replay.check_layer_roles(dialog=true)
  assert_true(replay.node(Button, "Cancel").focused)
  replay.key(@engine.vk_escape)
  assert_true(replay.node(Button, "Review changes").focused)
  replay.check_layer_roles(tooltip=true)
}

///|
test "Gallery restores Review focus after opening on release with focus moved" {
  let replay = gallery_replay()
  replay.click(replay.node(Tab(false), "Layers"))
  let { x, y, w, h, } = replay.node(Button, "Review changes").rect
  let x = x + w / 2.0
  let y = y + h / 2.0
  let seq = 7U
  replay.frame([Pointer(1U, replay.now, seq, Down, Primary, 0U, x, y)])
  assert_true(replay.node(Button, "Review changes").focused)
  replay.key(@engine.vk_tab)
  assert_true(replay.node(Button, "Show toast").focused)
  replay.frame([Pointer(1U, replay.now, seq, Up, Primary, 0U, x, y)])
  replay.check_layer_roles(dialog=true)
  assert_true(replay.node(Button, "Cancel").focused)
  replay.key(@engine.vk_escape)
  assert_true(replay.node(Button, "Review changes").focused)
  replay.check_layer_roles(tooltip=true)
}
