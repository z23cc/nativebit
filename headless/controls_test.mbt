///|
priv struct ControlHarness {
  rt : @element.Runtime[Array[String], String]
  shaper : @engine.DeterministicMetricsShaper
  icons : @engine.DeterministicIconPort
  host : @element.RecordingHostOutbound
  clip : @element.MemoryClipboard
  mut time : UInt64
}

///|
fn ControlHarness::new(
  view : () -> @element.Element[String],
) -> ControlHarness raise {
  let app : @element.App[Array[String], String] = {
    update: (messages, msg) => messages + [msg],
    view: _ => view(),
    on_host: _ => None,
  }
  let rt = @element.Runtime::new(app, [], 320.0, 240.0, 1.0)
  rt.set_host_caps(@engine.host_cap_all)
  rt.set_ax_capture(true)
  let h = {
    rt,
    shaper: @engine.DeterministicMetricsShaper::new(),
    icons: @engine.DeterministicIconPort::new(),
    host: @element.RecordingHostOutbound::new(),
    clip: @element.MemoryClipboard::new(),
    time: 1000UL,
  }
  h.frame([])
  h
}

///|
fn ControlHarness::frame(
  self : ControlHarness,
  events : Array[@engine.HostEvent],
) -> Unit raise {
  let result = self.rt.frame_with_host_ext(
    events,
    self.time,
    self.shaper,
    self.icons,
    self.host,
    self.clip,
    (_, _) => Accepted,
  )
  assert_true(result is None || result is Some(Accepted))
  self.time += 1000UL
}

///|
fn ControlHarness::key(self : ControlHarness, code : UInt32) -> Unit raise {
  self.frame([Key(1U, self.time, code, 0U, Down, false, false, 0U, 0UL, "", [])])
}

///|
fn ControlHarness::click(self : ControlHarness, key : UInt64) -> Unit raise {
  let scene = self.rt.scene()
  let rect = scene.abs_rect(scene.find_unique_by_key(key)).unwrap()
  assert_true(rect.w > 0.0 && rect.h > 0.0)
  let x = rect.x + rect.w / 2.0
  let y = rect.y + rect.h / 2.0
  self.frame([
    Pointer(1U, self.time, 1U, Down, Primary, 0U, x, y),
    Pointer(1U, self.time, 1U, Up, Primary, 0U, x, y),
  ])
}

///|
fn ControlHarness::assert_focus(
  self : ControlHarness,
  key : UInt64,
) -> Unit raise {
  let scene = self.rt.scene()
  let id = scene.find_unique_by_key(key)
  assert_true(id.is_present())
  assert_eq(scene.focused_id(), id)
}

///|
fn compact_skin(state : @headless.ControlState) -> @element.Element[String] {
  @element.div()
  .row()
  .w_pt(84.0)
  .h_pt(28.0)
  .padding(4.0)
  .radius(3.0)
  .child(@element.text(state.label).ax_hidden())
}

///|
fn stacked_skin(state : @headless.ControlState) -> @element.Element[String] {
  @element.div()
  .col()
  .w_pt(96.0)
  .h_pt(48.0)
  .padding(6.0)
  .radius(8.0)
  .children([
    @element.text(state.label, size_pt=14.0).ax_hidden(),
    @element.text(
      if state.disabled {
        "Off"
      } else if state.selected {
        "On"
      } else {
        ""
      },
    ).ax_hidden(),
  ])
}

///|
test "headless button, checkbox and switch activate consistently across skins" {
  let key = @element.hash_key_str("control")
  let cases : Array[(String, @element.AxRole, Bool)] = [
    ("Save", Button, true),
    ("Alerts", CheckBox(true), false),
    ("Sync", Switch(false), false),
  ]
  for skin in [compact_skin, stacked_skin] {
    for (label, role, enter_activates) in cases {
      for disabled in [false, true] {
        let control = match role {
          Button => @headless.button(label, label, key, skin, disabled~)
          CheckBox(checked) =>
            @headless.checkbox(label, checked, label, key, skin, disabled~)
          Switch(checked) =>
            @headless.toggle_switch(label, checked, label, key, skin, disabled~)
          _ => abort("unexpected control role")
        }
        let h = ControlHarness::new(() => {
          @element.div()
          .col()
          .ax(role=Dialog, label="Control container")
          .on_click("parent")
          .child(control)
        })
        let nodes = h.rt.capture_ax_snapshot().unwrap().nodes
        let matching = nodes.filter(n => n.label == label)
        assert_eq(matching.length(), 1)
        let node = matching[0]
        assert_eq(node.role, role)
        assert_eq((node.enabled, node.pressable), (!disabled, !disabled))

        h.key(@engine.vk_tab)
        assert_eq(h.rt.state(), [])
        if disabled {
          assert_false(h.rt.scene().focused_id().is_present())
          h.click(key)
          h.key(@engine.vk_space)
          h.key(@engine.vk_return)
          assert_false(h.rt.apply_ax_action(Focus(node.packed_id)))
          assert_false(h.rt.apply_ax_action(Press(node.packed_id)))
          assert_false(h.rt.scene().focused_id().is_present())
          assert_eq(h.rt.state(), [])
        } else {
          h.assert_focus(key)
          h.key(@engine.vk_return)
          let before = if enter_activates { [label] } else { [] }
          assert_eq(h.rt.state(), before)
          h.key(@engine.vk_space)
          assert_eq(h.rt.state(), before + [label])
          h.click(key)
          h.assert_focus(key)
          assert_eq(h.rt.state(), before + [label, label])
          assert_true(h.rt.apply_ax_action(Press(node.packed_id)))
          assert_eq(h.rt.state(), before + [label, label, label])
        }
      }
    }
  }
}

///|
test "headless radio groups and tab lists rove past disabled choices across skins" {
  let labels = ["First", "Unavailable", "Last"]
  let keys = labels.map(@element.hash_key_str)
  let group_key = @element.hash_key_str("choices")
  let after = @element.hash_key_str("after")
  let choices = labels.mapi((i, label) => {
    @headless.Choice::new(keys[i], label, label, disabled=i == 1)
  })
  for skin in [compact_skin, stacked_skin] {
    for tabs in [false, true] {
      for disabled in [false, true] {
        let h = ControlHarness::new(() => {
          let root = @element.div().col().on_click("parent")
          let next = @element.div().key(after).h_pt(12.0).focusable()
          if tabs {
            let (list, panel) = @headless.tab_parts(
              "Sections",
              choices,
              keys[2],
              @element.div().ax(role=Group, label="Section content").h_pt(32.0),
              group_key,
              skin,
              disabled~,
            )
            root.children([list.row(), panel, next])
          } else {
            let group = @headless.radio_group(
              "Mode",
              choices,
              keys[2],
              group_key,
              skin,
              disabled~,
            )
            root.children([group.col(), next])
          }
        })

        let nodes = h.rt.capture_ax_snapshot().unwrap().nodes
        let group_role : @element.AxRole = if tabs {
          TabList
        } else {
          RadioGroup
        }
        let group = nodes.search_by(n => n.role == group_role).unwrap()
        assert_eq(nodes[group].label, if tabs { "Sections" } else { "Mode" })
        assert_eq(nodes[group].enabled, !disabled)
        let rows = nodes.filter(n => n.parent_idx == group)
        assert_eq(rows.map(n => n.label), labels)
        for i, node in rows {
          let role : @element.AxRole = if tabs {
            Tab(i == 2)
          } else {
            RadioButton(i == 2)
          }
          let enabled = !disabled && i != 1
          assert_eq(node.role, role)
          assert_eq((node.enabled, node.pressable), (enabled, enabled))
          if !enabled {
            assert_false(h.rt.apply_ax_action(Press(node.packed_id)))
            assert_false(h.rt.apply_ax_action(Focus(node.packed_id)))
            h.click(keys[i])
            assert_false(h.rt.scene().focused_id().is_present())
            assert_eq(h.rt.state(), [])
          }
        }
        if tabs {
          let selected = nodes.search_by(n => n.role is Tab(true)).unwrap()
          let panel = nodes.search_by(n => n.role is TabPanel).unwrap()
          assert_eq(nodes[panel].label, labels[2])
          assert_eq(nodes[panel].row_index, selected)
          let content = nodes
            .search_by(n => n.label == "Section content")
            .unwrap()
          assert_eq(nodes[content].parent_idx, panel)
        }

        h.key(@engine.vk_tab)
        assert_eq(h.rt.state(), [])
        if disabled {
          h.assert_focus(after)
        } else {
          h.assert_focus(keys[2])
          h.key(@engine.vk_return)
          assert_eq(h.rt.state(), [])
          let previous = if tabs { @engine.vk_left } else { @engine.vk_up }
          let next = if tabs { @engine.vk_right } else { @engine.vk_down }
          h.key(previous)
          h.assert_focus(keys[0])
          assert_eq(h.rt.state(), [labels[0]])
          h.key(next)
          h.assert_focus(keys[2])
          assert_eq(h.rt.state(), [labels[0], labels[2]])
          h.key(@engine.vk_space)
          assert_eq(h.rt.state(), [labels[0], labels[2], labels[2]])
          h.click(keys[0])
          h.assert_focus(keys[0])
          assert_eq(h.rt.state(), [labels[0], labels[2], labels[2], labels[0]])
          h.click(keys[1])
          assert_true(
            h.rt.scene().focused_id() !=
            h.rt.scene().find_unique_by_key(keys[1]),
          )
          assert_eq(h.rt.state(), [labels[0], labels[2], labels[2], labels[0]])
          h.key(@engine.vk_tab)
          h.assert_focus(after)
        }
      }
    }
  }
}
