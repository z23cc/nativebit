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
  interps~ : Array[@engine.KeyInterp] = [],
  seq~ : UInt64 = 0UL,
) -> Unit raise {
  let session = self.rt.ime_session_id()
  self.frame([
    Key(1U, self.now, code, 0U, Down, false, false, session, seq, "", interps),
    Key(1U, self.now + 1UL, code, 0U, Up, false, false, session, 0UL, "", []),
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
