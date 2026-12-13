///|
#derive(Eq, Debug)
priv enum P51B2Msg {
  Check
  Toggle
  Choose(Int32)
  ParentClick
  DialogDefault
  Mapped(Int32)
}

///|
let p51b2_panel : UInt64 = @element.hash_key_str("p51b2-panel")

///|
let p51b2_box : UInt64 = @element.hash_key_str("p51b2-box")

///|
let p51b2_switch : UInt64 = @element.hash_key_str("p51b2-switch")

///|
let p51b2_group : UInt64 = @element.hash_key_str("p51b2-group")

///|
let p51b2_after : UInt64 = @element.hash_key_str("p51b2-after")

///|
let p51b2_radios : Array[UInt64] = [
  @element.hash_key_str("p51b2-first"),
  @element.hash_key_str("p51b2-second"),
  @element.hash_key_str("p51b2-third"),
]

///|
let p51b2_radio_labels : Array[String] = ["First", "Second", "Third"]

///|
fn p51b2_run(
  view : () -> @element.Element[P51B2Msg],
) -> ControlsHarness[Array[P51B2Msg], P51B2Msg] raise {
  let app : @element.App[Array[P51B2Msg], P51B2Msg] = {
    update: fn(state, msg) { state + [msg] },
    view: fn(_) { view() },
    on_host: fn(_) { None },
  }
  ControlsHarness::new(app, [])
}

///|
fn p51b2_controls(
  theme : @base.Theme,
  selected~ : UInt64 = p51b2_radios[1],
  disable_rows~ : Bool = false,
  disabled_option~ : Int32 = -1,
  disable_group~ : Bool = false,
  switch_on~ : Bool = false,
) -> ControlsHarness[Array[P51B2Msg], P51B2Msg] raise {
  p51b2_run(fn() {
    @element.div()
    .key(p51b2_panel)
    .col()
    .w_pt(200.0)
    .align_items(Stretch)
    .ax(role=Dialog, label="Settings")
    .on_click(ParentClick)
    .keymap([(@engine.chord_key(0U, @engine.vk_return), 1U)], fn(_) {
      DialogDefault
    })
    .children([
      @base.checkbox(
        "Alerts",
        true,
        Check,
        theme,
        p51b2_box,
        disabled=disable_rows,
      ),
      @base.toggle_switch(
        "Sync",
        switch_on,
        Toggle,
        theme,
        p51b2_switch,
        disabled=disable_rows,
      ),
      @base.radio_group(
        "Mode",
        p51b2_radios.mapi((i, key) => {
          @base.RadioOption::new(
            key,
            p51b2_radio_labels[i],
            Choose(i),
            disabled=i == disabled_option,
          )
        }),
        selected,
        theme,
        p51b2_group,
        disabled=disable_group,
      ),
      @element.div().h_pt(8.0),
      @element.div().key(p51b2_after).h_pt(16.0).focusable(),
    ])
  })
}

///|
fn p51b2_click_at(
  h : ControlsHarness[Array[P51B2Msg], P51B2Msg],
  x : Float,
  y : Float,
) -> Unit raise {
  h.frame([
    Pointer(1U, h.time, 1U, Down, Primary, 0U, x, y),
    Pointer(1U, h.time, 1U, Up, Primary, 0U, x, y),
  ])
}

///|
fn p51b2_assert_radio_selection(
  h : ControlsHarness[Array[P51B2Msg], P51B2Msg],
  selected : Int32,
) -> Unit raise {
  for i, label in p51b2_radio_labels {
    assert_eq(
      h.ax_node(label).role,
      @element.AxRole::RadioButton(i == selected),
    )
  }
}

///|
test "5.1B2 whole-row pointer activation and disabled hit barriers" {
  let theme = @base.Theme::dark()
  let h = p51b2_controls(theme)
  let scene = h.rt.scene()
  let mut expected = []
  for
    (key, msg) in [
      (p51b2_box, Check),
      (p51b2_switch, Toggle),
      (p51b2_radios[2], Choose(2)),
    ] {
    let row = h.rect(key)
    p51b2_click_at(h, row.x + row.w - 1.0, row.y + 1.0)
    let id = h.id(key)
    expected = expected + [msg]
    assert_eq(h.rt.state(), expected)
    assert_eq(scene.focused_id(), id)
    assert_false(
      scene.node_state_mask(id).contains(@engine.StateMask::focus_visible()),
    )
    assert_eq(scene.resolved_paint(id).unwrap().outline_width_pt, 0.0)
  }
  assert_true(h.ax_node("Alerts").role is CheckBox(true))
  assert_true(h.ax_node("Sync").role is Switch(false))
  p51b2_assert_radio_selection(h, 1)

  let disabled = p51b2_controls(theme, disable_rows=true, disabled_option=1)
  let scene = disabled.rt.scene()
  for key in [p51b2_box, p51b2_switch, p51b2_radios[1]] {
    let row = disabled.rect(key)
    p51b2_click_at(disabled, row.x + row.w - 1.0, row.y + 1.0)
    assert_eq(disabled.rt.state(), [])
    assert_false(scene.focused_id().is_present())
  }

  // The unoccupied gap confirms that the ancestor's pointer action is reachable.
  let group = disabled.rect(p51b2_group)
  p51b2_click_at(disabled, group.x + group.w / 2.0, group.y + group.h + 4.0)
  assert_eq(disabled.rt.state(), [ParentClick])
}

///|
test "5.1B2 Tab, focus rings, Space, ancestor Enter and IME suppression" {
  let theme = @base.Theme::light()
  let h = p51b2_controls(theme)
  let scene = h.rt.scene()
  let mut expected = []
  for
    (key, msg) in [
      (p51b2_box, Check),
      (p51b2_switch, Toggle),
      (p51b2_radios[1], Choose(1)),
    ] {
    h.frame([p51_key(@engine.vk_tab)])
    let id = h.id(key)
    assert_eq(scene.focused_id(), id)
    assert_true(
      scene.node_state_mask(id).contains(@engine.StateMask::focus_visible()),
    )
    let outline = scene.resolved_paint(id).unwrap()
    assert_true(outline.outline_width_pt > 0.0)
    assert_eq(outline.outline_color, theme.focus_ring)
    assert_eq(h.rt.state(), expected)
    h.frame([p51_key(@engine.vk_space, composing_before=true)])
    assert_eq(h.rt.state(), expected)
    h.frame([p51_key(@engine.vk_space, synthetic_ime_only=true)])
    assert_eq(h.rt.state(), expected)
    h.frame([p51_key(@engine.vk_return)])
    expected = expected + [DialogDefault]
    assert_eq(h.rt.state(), expected)
    h.frame([p51_key(@engine.vk_space)])
    expected = expected + [msg]
    assert_eq(h.rt.state(), expected)
  }
  h.frame([p51_key(@engine.vk_tab)])
  assert_eq(scene.focused_id(), h.id(p51b2_after))
  h.frame([p51_key(@engine.vk_tab, modifiers=@engine.mod_shift)])
  assert_eq(scene.focused_id(), h.id(p51b2_radios[1]))
  assert_eq(h.rt.state(), expected)
}

///|
test "5.1B2 AX roles, names, hidden decoration, NBAX v2 flags and actions" {
  let theme = @base.Theme::light()
  for disabled in [false, true] {
    let h = p51b2_controls(
      theme,
      disable_rows=disabled,
      disabled_option=if disabled { 1 } else { -1 },
      switch_on=disabled,
    )
    let snap = h.rt.capture_ax_snapshot().unwrap()
    let bytes = h.rt.encode_next_ax_packet(snap, nbax_v2=true).bytes
    let decoded = @element.decode_nbax_v2(bytes).unwrap()
    let group = h.ax_node("Mode")
    let group_idx = snap.nodes
      .search_by(fn(node) { node.packed_id == group.packed_id })
      .unwrap()
    assert_true(group.role is RadioGroup)
    assert_true(group.enabled)
    assert_false(group.pressable)
    assert_eq(
      snap.nodes
      .filter(node => node.parent_idx == group_idx)
      .map(node => node.label),
      p51b2_radio_labels,
    )
    let cases : Array[(String, @element.AxRole, Bool, P51B2Msg)] = [
      ("Alerts", CheckBox(true), disabled, Check),
      ("Sync", Switch(disabled), disabled, Toggle),
      ("First", RadioButton(false), false, Choose(0)),
      ("Second", RadioButton(true), disabled, Choose(1)),
      ("Third", RadioButton(false), false, Choose(2)),
    ]
    let mut expected = []
    for (label, role, off, msg) in cases {
      let node = h.ax_node(label)
      let i = snap.nodes
        .search_by(fn(n) { n.packed_id == node.packed_id })
        .unwrap()
      assert_eq(node.role, role)
      assert_eq(node.enabled, !off)
      assert_eq(node.pressable, !off)
      assert_false(node.settable)
      assert_false(snap.nodes.any(n => n.parent_idx == i))
      let wire = decoded.nodes[i]
      assert_eq(wire.role, role)
      assert_eq(wire.label, label)
      let mut flags = if off {
        0U
      } else {
        @element.ax_node_flag_enabled |
        @element.ax_node_flag_press |
        @element.ax_node_flag_focusable
      }
      if role.checked() is Some(true) {
        flags = flags | @element.ax_node_flag_checked
      }
      assert_eq(wire.flags, flags)
      assert_eq(h.rt.apply_ax_action(Press(node.packed_id)), !off)
      if off {
        assert_false(h.rt.apply_ax_action(Focus(node.packed_id)))
      } else {
        expected = expected + [msg]
      }
      assert_eq(h.rt.state(), expected)
    }
    assert_eq(decoded.nodes[group_idx].role, @element.AxRole::RadioGroup)
    assert_eq(decoded.nodes[group_idx].label, "Mode")
    assert_eq(decoded.nodes[group_idx].flags, @element.ax_node_flag_enabled)
    assert_false(h.rt.scene().focused_id().is_present())
  }
}

///|
test "5.1B2 radio arrows on both axes, wraparound, Home and End" {
  let h = p51b2_controls(@base.Theme::dark())
  h.frame([
    p51_key(@engine.vk_tab),
    p51_key(@engine.vk_tab),
    p51_key(@engine.vk_tab),
  ])
  assert_eq(h.rt.scene().focused_id(), h.id(p51b2_radios[1]))
  let mut expected = []
  for
    (code, target) in [
      (@engine.vk_right, 2),
      (@engine.vk_down, 0),
      (@engine.vk_up, 2),
      (@engine.vk_left, 1),
      (@engine.vk_home, 0),
      (@engine.vk_left, 2),
      (@engine.vk_right, 0),
      (@engine.vk_down, 1),
      (@engine.vk_end, 2),
    ] {
    h.frame([p51_key(code)])
    assert_eq(h.rt.scene().focused_id(), h.id(p51b2_radios[target]))
    expected = expected + [Choose(target)]
    assert_eq(h.rt.state(), expected)
  }
  p51b2_assert_radio_selection(h, 1)
}

///|
test "5.1B2 radio batched arrows skip disabled choices and preserve message order" {
  let h = p51b2_controls(
    @base.Theme::dark(),
    disable_rows=true,
    disabled_option=1,
  )
  h.frame([p51_key(@engine.vk_tab)])
  assert_eq(h.rt.scene().focused_id(), h.id(p51b2_radios[0]))
  assert_eq(h.rt.state(), [])
  h.frame([
    p51_key(@engine.vk_right),
    p51_key(@engine.vk_up),
    p51_key(@engine.vk_down),
    p51_key(@engine.vk_left),
    p51_key(@engine.vk_end),
  ])
  assert_eq(h.rt.state(), [
    Choose(2),
    Choose(0),
    Choose(2),
    Choose(0),
    Choose(2),
  ])
  assert_eq(h.rt.scene().focused_id(), h.id(p51b2_radios[2]))
  h.frame([p51_key(@engine.vk_tab)])
  assert_eq(h.rt.scene().focused_id(), h.id(p51b2_after))
  h.frame([p51_key(@engine.vk_tab, modifiers=@engine.mod_shift)])
  assert_true(h.rt.scene().focused_id() != h.id(p51b2_radios[1]))
  p51b2_assert_radio_selection(h, 1)
}

///|
test "5.1B2 radio Tab reentry prefers selection over last focus without dispatch" {
  let h = p51b2_controls(@base.Theme::light(), disable_rows=true)
  h.frame([p51_key(@engine.vk_tab)])
  assert_eq(h.rt.scene().focused_id(), h.id(p51b2_radios[1]))
  assert_eq(h.rt.state(), [])
  h.frame([p51_key(@engine.vk_down)])
  assert_eq(h.rt.scene().focused_id(), h.id(p51b2_radios[2]))
  h.frame([p51_key(@engine.vk_tab)])
  assert_eq(h.rt.scene().focused_id(), h.id(p51b2_after))
  h.frame([p51_key(@engine.vk_tab, modifiers=@engine.mod_shift)])
  assert_eq(h.rt.scene().focused_id(), h.id(p51b2_radios[1]))
  assert_eq(h.rt.state(), [Choose(2)])
}

///|
test "5.1B2 reactivating the selected radio emits its message and keeps selection" {
  let h = p51b2_controls(@base.Theme::light(), disable_rows=true)
  h.frame([p51_key(@engine.vk_tab)])
  assert_eq(h.rt.scene().focused_id(), h.id(p51b2_radios[1]))
  h.frame([p51_key(@engine.vk_space)])
  assert_eq(h.rt.state(), [Choose(1)])
  p51b2_assert_radio_selection(h, 1)
  h.frame([p51_key(@engine.vk_space)])
  h.click(p51b2_radios[1])
  assert_eq(h.rt.state(), [Choose(1), Choose(1), Choose(1)])
  p51b2_assert_radio_selection(h, 1)
}

///|
test "5.1B2 unmatched selection enters on the first enabled radio" {
  let h = p51b2_controls(
    @base.Theme::light(),
    selected=0UL,
    disable_rows=true,
    disabled_option=0,
  )
  p51b2_assert_radio_selection(h, -1)
  h.frame([p51_key(@engine.vk_tab)])
  assert_eq(h.rt.scene().focused_id(), h.id(p51b2_radios[1]))
  assert_eq(h.rt.state(), [])
}

///|
test "5.1B2 unmatched radio selection reenters on the first enabled option" {
  let h = p51b2_controls(
    @base.Theme::light(),
    selected=0UL,
    disable_rows=true,
    disabled_option=0,
  )
  h.frame([p51_key(@engine.vk_tab)])
  assert_eq(h.rt.scene().focused_id(), h.id(p51b2_radios[1]))
  h.frame([p51_key(@engine.vk_down)])
  assert_eq(h.rt.scene().focused_id(), h.id(p51b2_radios[2]))
  h.frame([p51_key(@engine.vk_tab)])
  assert_eq(h.rt.scene().focused_id(), h.id(p51b2_after))
  p51b2_assert_radio_selection(h, -1)
  assert_eq(h.rt.state(), [Choose(2)])
  h.frame([p51_key(@engine.vk_tab, modifiers=@engine.mod_shift)])
  assert_eq(h.rt.scene().focused_id(), h.id(p51b2_radios[1]))
  assert_eq(h.rt.state(), [Choose(2)])
}

///|
test "5.1B2 entire disabled radio group has no actions or Tab stop" {
  let h = p51b2_controls(@base.Theme::dark(), disable_group=true)
  let scene = h.rt.scene()
  let group = h.ax_node("Mode")
  assert_true(group.role is RadioGroup)
  assert_false(group.enabled || group.pressable)
  assert_false(h.rt.apply_ax_action(Press(group.packed_id)))
  assert_false(h.rt.apply_ax_action(Focus(group.packed_id)))
  for i, label in p51b2_radio_labels {
    let node = h.ax_node(label)
    assert_eq(node.role, @element.AxRole::RadioButton(i == 1))
    assert_false(node.enabled || node.pressable)
    assert_false(h.rt.apply_ax_action(Press(node.packed_id)))
    assert_false(h.rt.apply_ax_action(Focus(node.packed_id)))
    h.click(p51b2_radios[i])
    assert_false(scene.focused_id().is_present())
  }
  h.frame([p51_key(@engine.vk_tab)])
  assert_eq(scene.focused_id(), h.id(p51b2_box))
  h.frame([p51_key(@engine.vk_tab)])
  assert_eq(scene.focused_id(), h.id(p51b2_switch))
  h.frame([p51_key(@engine.vk_tab)])
  assert_eq(scene.focused_id(), h.id(p51b2_after))
  h.frame([p51_key(@engine.vk_space), p51_key(@engine.vk_down)])
  assert_eq(h.rt.state(), [])
}

///|
test "5.1B2 radio navigation stays within the focused group" {
  let theme = @base.Theme::dark()
  let left = @element.hash_key_str("p51b2-left")
  let right = @element.hash_key_str("p51b2-right")
  let h = p51b2_run(fn() {
    @element.div()
    .col()
    .w_pt(200.0)
    .children([
      @base.radio_group(
        "Mode",
        [
          @base.RadioOption::new(p51b2_radios[0], "First", Choose(0)),
          @base.RadioOption::new(p51b2_radios[1], "Second", Choose(1)),
        ],
        p51b2_radios[1],
        theme,
        p51b2_group,
      ),
      @base.radio_group(
        "Side",
        [
          @base.RadioOption::new(left, "Left", Choose(2)),
          @base.RadioOption::new(right, "Right", Choose(3)),
        ],
        left,
        theme,
        @element.hash_key_str("p51b2-side"),
      ),
    ])
  })
  let scene = h.rt.scene()
  h.frame([p51_key(@engine.vk_tab), p51_key(@engine.vk_right)])
  assert_eq(scene.focused_id(), h.id(p51b2_radios[0]))
  assert_eq(h.rt.state(), [Choose(0)])
  assert_true(h.ax_node("Left").role is RadioButton(true))
  assert_true(h.ax_node("Right").role is RadioButton(false))
  h.frame([p51_key(@engine.vk_tab)])
  assert_eq(scene.focused_id(), h.id(left))
  h.frame([p51_key(@engine.vk_up)])
  assert_eq(scene.focused_id(), h.id(right))
  assert_eq(h.rt.state(), [Choose(0), Choose(3)])
  assert_true(h.ax_node("First").role is RadioButton(false))
  assert_true(h.ax_node("Second").role is RadioButton(true))
}

///|
test "5.1B2 checkable layout stretches rows and places text beside indicators" {
  let dark = @base.Theme::dark()
  let light = @base.Theme::light()
  let cases : Array[(@base.Theme, Float)] = [
    (dark, 34.0),
    (light, 34.0),
    ({ ..light, row_h_pt: 42.0, }, 42.0),
  ]
  for (theme, row_h) in cases {
    let h = p51b2_controls(theme)
    let scene = h.rt.scene()
    let panel = h.rect(p51b2_panel)
    let group = h.rect(p51b2_group)
    assert_eq(group.w, panel.w)
    assert_eq(group.h, 3.0 * row_h)
    for i, key in p51b2_radios {
      assert_eq(h.rect(key).y, group.y + Float::from_int(i) * row_h)
    }
    for
      key in [
        p51b2_box,
        p51b2_switch,
        p51b2_radios[0],
        p51b2_radios[1],
        p51b2_radios[2],
      ] {
      let row = h.rect(key)
      assert_eq(row.h, row_h)
      assert_eq((row.x, row.w), (panel.x, panel.w))
      let children = scene.children_ids(h.id(key))
      assert_eq(children.length(), 2)
      let first = scene.abs_rect(children[0]).unwrap()
      let second = scene.abs_rect(children[1]).unwrap()
      assert_true(first.x + first.w <= second.x)
      let text = if key == p51b2_switch { children[0] } else { children[1] }
      assert_true(scene.text_of(text) is Some(_))
      if key == p51b2_switch {
        assert_eq(second.x + second.w, row.x + row.w - theme.padding_pt)
      }
    }
  }
}

///|
test "5.1B2 disabled checkables still draw their checked state" {
  let theme = @base.Theme::dark()
  let h = p51b2_controls(
    theme,
    disable_rows=true,
    disabled_option=1,
    switch_on=true,
  )
  let scene = h.rt.scene()
  let box = scene.children_ids(h.id(p51b2_box))[0]
  let radio = scene.children_ids(h.id(p51b2_radios[1]))[0]
  for indicator in [box, radio] {
    let marks = scene.children_ids(indicator)
    assert_eq(marks.length(), 1)
    assert_true(scene.resolved_paint(marks[0]).unwrap().has_quad)
  }

  for checked in [false, true] {
    let h = p51b2_controls(theme, disable_rows=true, switch_on=checked)
    let scene = h.rt.scene()
    let track = scene.children_ids(h.id(p51b2_switch))[1]
    let knob = scene.children_ids(track)[0]
    let track_rect = scene.abs_rect(track).unwrap()
    let knob_rect = scene.abs_rect(knob).unwrap()
    assert_true(scene.resolved_paint(knob).unwrap().has_quad)
    assert_eq(
      knob_rect.x + knob_rect.w / 2.0 > track_rect.x + track_rect.w / 2.0,
      checked,
    )
  }
}

///|
test "5.1B2 map transforms pointer, Space and radio navigation messages" {
  let theme = @base.Theme::light()
  let h = p51b2_run(fn() {
    @element.div()
    .col()
    .w_pt(200.0)
    .children([
      @base.checkbox("Alerts", false, 11, theme, p51b2_box).map(n => Mapped(n)),
      @base.toggle_switch("Sync", true, 22, theme, p51b2_switch).map(n => {
        Mapped(n)
      }),
      @base.radio_group(
        "Mode",
        p51b2_radios.mapi((i, key) => {
          @base.RadioOption::new(key, p51b2_radio_labels[i], 30 + i)
        }),
        p51b2_radios[1],
        theme,
        p51b2_group,
      ).map(n => Mapped(n)),
    ])
  })
  h.frame([
    p51_key(@engine.vk_tab),
    p51_key(@engine.vk_tab),
    p51_key(@engine.vk_tab),
  ])
  assert_eq(h.rt.scene().focused_id(), h.id(p51b2_radios[1]))
  assert_eq(h.rt.state(), [])
  for key in [p51b2_box, p51b2_switch, p51b2_radios[0]] {
    h.click(key)
    h.frame([p51_key(@engine.vk_space)])
  }
  h.frame([p51_key(@engine.vk_right), p51_key(@engine.vk_down)])
  assert_eq(h.rt.scene().focused_id(), h.id(p51b2_radios[2]))
  assert_eq(h.rt.state(), [
    Mapped(11),
    Mapped(11),
    Mapped(22),
    Mapped(22),
    Mapped(30),
    Mapped(30),
    Mapped(31),
    Mapped(32),
  ])
}
