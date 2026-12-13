///|
test "5.1B3 Tabs AX names, selected flag and panel relation in NBAX v3" {
  for selected in [p51b3_tab_keys[1], 0UL] {
    let h = p51b3_run(fn() { p51b3_tabs_view(@base.Theme::light(), selected~) })
    assert_true(h.rt.requires_nbax_v3())
    let snap = h.rt.capture_ax_snapshot().unwrap()
    let bytes = h.rt.encode_next_ax_packet(snap, nbax_v3=true).bytes
    let wire = @element.decode_nbax_v3(bytes).unwrap().nodes
    let list = snap.nodes.search_by(n => n.role is TabList).unwrap()
    let panel = snap.nodes.search_by(n => n.role is TabPanel).unwrap()
    assert_eq(snap.nodes[list].label, "Sections")
    assert_eq(wire[list].role.to_u32(), 15U)
    assert_eq(wire[panel].role.to_u32(), 17U)
    let tabs = snap.nodes.filter(n => n.parent_idx == list)
    assert_eq(tabs.map(n => n.label), p51b3_tab_labels)
    let mut selected_idx = -1
    for i, label in p51b3_tab_labels {
      let idx = snap.nodes
        .search_by(n => n.label == label && n.role is Tab(_))
        .unwrap()
      let chosen = p51b3_tab_keys[i] == selected
      assert_eq(snap.nodes[idx].role, @element.AxRole::Tab(chosen))
      assert_eq(snap.nodes[idx].parent_idx, list)
      assert_eq(snap.nodes[idx].enabled, i != 2)
      assert_eq(snap.nodes[idx].pressable, i != 2)
      assert_eq(wire[idx].role.to_u32(), 16U)
      assert_eq(
        (wire[idx].flags & @element.ax_node_flag_selected) != 0U,
        chosen,
      )
      assert_eq(
        (wire[idx].flags & @element.ax_node_flag_focusable) != 0U,
        i != 2,
      )
      if chosen {
        selected_idx = idx
      }
    }
    assert_true(selected_idx < panel)
    assert_eq(
      snap.nodes[panel].label,
      if selected_idx >= 0 {
        "Choices"
      } else {
        ""
      },
    )
    assert_eq(snap.nodes[panel].row_index, selected_idx)
    assert_eq(wire[panel].row_index, selected_idx)
  }
}

///|
test "5.1B3 Select AX combobox name, value, expanded flag and direct list children" {
  let options = p51b3_options(30)
  let h = p51b3_select_run(@base.Theme::dark(), options, selected=1UL)
  for expanded in [false, true] {
    if expanded {
      h.click(p51b3_select_trigger)
      h.frame([p51_key(@engine.vk_down)])
    }
    assert_true(h.rt.requires_nbax_v3())
    let snap = h.rt.capture_ax_snapshot().unwrap()
    let bytes = h.rt.encode_next_ax_packet(snap, nbax_v3=true).bytes
    let wire = @element.decode_nbax_v3(bytes).unwrap().nodes
    let combo = snap.nodes.search_by(n => n.role is ComboBox(_)).unwrap()
    let node = snap.nodes[combo]
    assert_eq(node.label, "Choose")
    assert_eq(node.value, options[0].label)
    assert_false(node.settable)
    assert_eq(node.role, @element.AxRole::ComboBox(expanded))
    assert_eq(wire[combo].role.to_u32(), 18U)
    assert_eq(wire[combo].inline_value, options[0].label)
    assert_eq(
      (wire[combo].flags & @element.ax_node_flag_expanded) != 0U,
      expanded,
    )
    assert_true((wire[combo].flags & @element.ax_node_flag_focusable) != 0U)
    if !expanded {
      assert_false(
        snap.nodes.any(n => n.role is ListBox || n.role is ListOption(_, _)),
      )
      continue
    }
    let list = snap.nodes.search_by(n => n.role is ListBox).unwrap()
    assert_true(combo < list)
    assert_eq(snap.nodes[list].label, "Choose")
    assert_eq(snap.nodes[list].row_index, combo)
    assert_eq(wire[list].role.to_u32(), 19U)
    assert_eq(wire[list].row_index, combo)
    let panel = snap.nodes[list].parent_idx
    assert_true(panel > combo && panel < list)
    assert_true(snap.nodes[panel].role is Group)
    assert_eq(snap.nodes[panel].label, "")
    assert_eq(
      snap.nodes[panel + 1:]
      .to_owned()
      .filter(n => n.role is Button)
      .map(n => n.label),
      ["Previous options", "Next options"],
    )
    let rows = snap.nodes.filter(n => n.role is ListOption(_, _))
    assert_eq(rows.length(), 8)
    assert_eq(snap.nodes.filter(n => n.parent_idx == list), rows)
    let actives = rows.filter(n => n.role is ListOption(_, true))
    assert_eq(actives.map(n => n.label), [options[1].label])
    assert_true(actives[0].enabled)
    for i, row in rows {
      let idx = snap.nodes.search_by(n => n.packed_id == row.packed_id).unwrap()
      assert_eq(row.label, options[i].label)
      assert_eq(row.role, @element.AxRole::ListOption(i == 0, i == 1))
      assert_eq(row.enabled, !options[i].disabled)
      assert_eq(row.pressable, !options[i].disabled)
      assert_eq(wire[idx].role.to_u32(), 20U)
      assert_eq(
        (wire[idx].flags & @element.ax_node_flag_selected) != 0U,
        i == 0,
      )
      assert_eq((wire[idx].flags & @element.ax_node_flag_active) != 0U, i == 1)
    }
    for label in ["Previous options", "Next options"] {
      let button = h.ax_node(label)
      assert_true(button.role is Button)
      assert_eq(button.parent_idx, panel)
    }
  }
}

///|
test "5.1B3 Select AX suppresses a disabled active option in a stale model" {
  let options = p51b3_options(5)
  let model : @base.SelectModel = { open: true, active: 2, top: 0, }
  let h = p51b3_select_run(@base.Theme::light(), options, model~, selected=3UL)
  let snap = h.rt.capture_ax_snapshot().unwrap()
  let disabled = h.ax_node(options[2].label)
  assert_false(disabled.enabled || disabled.pressable)
  assert_true(disabled.role is ListOption(true, false))
  assert_false(snap.nodes.any(n => n.role is ListOption(_, true)))
  let bytes = h.rt.encode_next_ax_packet(snap, nbax_v3=true).bytes
  let wire = @element.decode_nbax_v3(bytes).unwrap().nodes
  assert_false(wire.any(n => (n.flags & @element.ax_node_flag_active) != 0U))
}

///|
fn p51b3_ax_combo(
  h : ControlsHarness[P51B3SelectState, P51B3SelectMsg],
) -> @element.AxSnapshotNode raise {
  let snap = h.rt.capture_ax_snapshot().unwrap()
  let combos = snap.nodes.filter(n => n.role is ComboBox(_))
  assert_eq(combos.length(), 1)
  assert_eq(combos[0].label, "Choose")
  combos[0]
}

///|
test "5.1B3 Select AX Expand is idempotent before the next snapshot" {
  let h = p51b3_select_run(@base.Theme::light(), p51b3_options(5), selected=2UL)
  let combo = p51b3_ax_combo(h)
  assert_true(combo.role is ComboBox(false))
  assert_true(h.rt.apply_ax_action(Expand(combo.packed_id)))
  assert_eq(h.rt.state().messages, [Select(Open)])
  let opened = h.rt.state().model
  assert_eq(opened, { open: true, active: 1, top: 0, })

  assert_true(p51b3_ax_combo(h).role is ComboBox(false))
  assert_true(h.rt.apply_ax_action(Expand(combo.packed_id)))
  assert_eq(h.rt.state().model, opened)
  let messages = h.rt.state().messages
  assert_true(
    messages == [Select(Open)] || messages == [Select(Open), Select(Open)],
  )
  h.frame([])
  assert_true(p51b3_ax_combo(h).role is ComboBox(true))
}

///|
test "5.1B3 Select AX Collapse closes only an expanded list" {
  let h = p51b3_select_run(@base.Theme::dark(), p51b3_options(5))
  let combo = p51b3_ax_combo(h)
  let closed = @base.SelectModel::closed()
  assert_true(h.rt.apply_ax_action(Collapse(combo.packed_id)))
  assert_eq(h.rt.state().model, closed)
  assert_eq(h.rt.state().messages, [])

  assert_true(h.rt.apply_ax_action(Expand(combo.packed_id)))
  h.frame([])
  let opened_combo = p51b3_ax_combo(h)
  assert_true(opened_combo.role is ComboBox(true))
  assert_true(h.rt.apply_ax_action(Collapse(opened_combo.packed_id)))
  assert_eq(h.rt.state().messages, [Select(Open), Select(Close)])
  assert_eq(h.rt.state().model, closed)
  h.frame([])
  assert_true(p51b3_ax_combo(h).role is ComboBox(false))
  let snap = h.rt.capture_ax_snapshot().unwrap()
  assert_false(snap.nodes.any(n => n.role is ListBox))
}

///|
test "5.1B3 Select AX ComboBox Press toggles the live state" {
  let h = p51b3_select_run(@base.Theme::light(), p51b3_options(5))
  let combo = p51b3_ax_combo(h)
  assert_true(h.rt.apply_ax_action(Press(combo.packed_id)))
  assert_eq(h.rt.state().messages, [Select(Open)])
  assert_true(h.rt.state().model.open)

  h.frame([])
  let opened_combo = p51b3_ax_combo(h)
  assert_true(opened_combo.role is ComboBox(true))
  assert_true(h.rt.apply_ax_action(Press(opened_combo.packed_id)))
  assert_eq(h.rt.state().messages, [Select(Open), Select(Close)])
  assert_eq(h.rt.state().model, @base.SelectModel::closed())
}

///|
test "5.1B3 Select AX option Press picks only enabled options and preserves trigger focus" {
  let options = p51b3_options(5)
  let h = p51b3_select_run(@base.Theme::dark(), options)
  assert_true(h.rt.apply_ax_action(Expand(p51b3_ax_combo(h).packed_id)))
  h.frame([])
  let trigger = h.id(p51b3_select_trigger)
  assert_eq(h.rt.scene().focused_id(), trigger)
  let opened = h.rt.state().model

  let disabled = h.ax_node(options[2].label)
  assert_true(disabled.role is ListOption(_, _))
  assert_false(h.rt.apply_ax_action(Press(disabled.packed_id)))
  assert_eq(h.rt.state().messages, [Select(Open)])
  assert_eq(h.rt.state().model, opened)
  assert_eq(h.rt.scene().focused_id(), trigger)

  let enabled = h.ax_node(options[1].label)
  assert_true(enabled.role is ListOption(_, _))
  assert_true(h.rt.apply_ax_action(Press(enabled.packed_id)))
  assert_eq(h.rt.state().messages, [Select(Open), Select(Pick(options[1].key))])
  assert_eq(h.rt.state().model, @base.SelectModel::closed())
  h.frame([])
  assert_eq(h.rt.scene().focused_id(), trigger)
  assert_true(p51b3_ax_combo(h).role is ComboBox(false))
}

///|
test "5.1B3 Tabs AX Press emits the target tab message" {
  let h = p51b3_run(fn() { p51b3_tabs_view(@base.Theme::light()) })
  let tab = h.ax_node(p51b3_tab_labels[3])
  assert_true(tab.role is Tab(false))
  assert_true(h.rt.apply_ax_action(Press(tab.packed_id)))
  assert_eq(h.rt.state(), [3])
}

///|
test "5.1B3 closed Select with AX focus bubbles Escape to its ancestor" {
  let h = p51b3_select_run(@base.Theme::light(), p51b3_options(5))
  let combo = p51b3_ax_combo(h)
  assert_true(h.rt.apply_ax_action(Focus(combo.packed_id)))
  assert_eq(h.rt.scene().focused_id(), h.id(p51b3_select_trigger))
  assert_eq(h.rt.state().messages, [])
  h.frame([p51_key(@engine.vk_escape)])
  assert_eq(h.rt.state().messages, [AncestorEscape])
  assert_eq(h.rt.state().model, @base.SelectModel::closed())
}

///|
fn p51b3_assert_page_ax(
  h : ControlsHarness[P51B3SelectState, P51B3SelectMsg],
  options : Array[@base.SelectOption],
  top : Int32,
  active : Int32,
) -> Unit raise {
  assert_eq(h.rt.state().model, { open: true, active, top, })
  let snap = h.rt.capture_ax_snapshot().unwrap()
  let list = snap.nodes.search_by(n => n.role is ListBox).unwrap()
  let rows = snap.nodes.filter(n => n.parent_idx == list)
  let visible = options[top:top + 8].to_owned()
  assert_eq(rows.map(row => row.label), visible.map(option => option.label))
  for i, row in rows {
    let option = visible[i]
    assert_eq(row.role, @element.AxRole::ListOption(false, active == top + i))
    assert_eq(row.enabled, !option.disabled)
    assert_eq(row.pressable, !option.disabled)
  }
  let bytes = h.rt.encode_next_ax_packet(snap, nbax_v3=true).bytes
  let wire = @element.decode_nbax_v3(bytes).unwrap()
  let actives = wire.nodes
    .filter(n => (n.flags & @element.ax_node_flag_active) != 0U)
    .map(n => n.label)
  assert_eq(actives, if active < 0 { [] } else { [options[active].label] })
}

///|
test "5.1B3 Select pointer pages update the AX window even when whole pages are disabled" {
  for disabled_tail in [false, true] {
    let options = p51b3_options(24).mapi((i, option) => {
      ..option,
      disabled: option.disabled || (disabled_tail && i >= 8),
    })
    let h = p51b3_select_run(@base.Theme::dark(), options)
    h.click(p51b3_select_trigger)
    p51b3_assert_page_ax(h, options, 0, 0)
    for
      (label, pages, top, active) in [
        ("Next options", 1, 8, if disabled_tail { -1 } else { 8 }),
        ("Next options", 1, 16, if disabled_tail { -1 } else { 16 }),
        ("Previous options", -1, 8, if disabled_tail { -1 } else { 15 }),
        ("Previous options", -1, 0, 7),
      ] {
      let before = h.rt.state().messages
      p51b3_click_rect(h, h.ax_node(label).rect)
      assert_eq(h.rt.state().messages, before + [Select(Page(pages))])
      p51b3_assert_page_ax(h, options, top, active)
      if pages == 1 && top == 8 {
        let before = h.rt.state().messages
        if disabled_tail {
          let model = h.rt.state().model
          assert_eq(
            @base.select_update(model, Confirm, options, 0UL),
            (model, Idle),
          )
          h.frame([p51_key(@engine.vk_return)])
          p51b3_assert_page_ax(h, options, top, -1)
          p51b3_click_rect(h, h.ax_node(options[top].label).rect)
          assert_eq(h.rt.state().messages, before + [Select(Confirm)])
          p51b3_assert_page_ax(h, options, top, -1)
        } else {
          h.frame([p51_key(@engine.vk_down)])
          assert_eq(h.rt.state().messages, before + [Select(Step(1))])
          p51b3_assert_page_ax(h, options, top, 9)
        }
      }
    }
  }
}
