///|
let p51b4_dialog_key : UInt64 = @element.hash_key_str("p51b4-dialog")

///|
let p51b4_opener_key : UInt64 = @element.hash_key_str("p51b4-opener")

///|
let p51b4_non_button_key : UInt64 = @element.hash_key_str("p51b4-non-button")

///|
let p51b4_tooltip_key : UInt64 = @element.hash_key_str("p51b4-tooltip")

///|
let p51b4_toast_key : UInt64 = @element.hash_key_str("p51b4-toast")

///|
#derive(Eq, Debug)
priv enum P51b4Msg {
  OpenDialog
  Dismiss(@element.DismissReason)
  CancelButton
  ConfirmButton
}

///|
fn p51b4_dialog(
  theme : @base.Theme,
  dismiss_on_outside~ : Bool = true,
) -> @element.OverlayEntry[P51b4Msg] {
  @base.dialog(
    "Discard changes?",
    @base.column(
      [
        @base.button("Cancel", CancelButton, theme, p51_button_key),
        @base.button("Discard", ConfirmButton, theme, p51_other_key),
        @element.div()
        .key(p51b4_non_button_key)
        .h_pt(16.0)
        .focusable()
        .ax(role=Group),
      ],
      gap=4.0,
    ),
    reason => Dismiss(reason),
    theme,
    p51b4_dialog_key,
    dismiss_on_outside~,
  )
}

///|
fn p51b4_dialog_harness(
  dismiss_on_outside~ : Bool = true,
) -> ControlsHarness[Array[P51b4Msg], P51b4Msg] raise {
  let theme = @base.Theme::dark()
  let app : @element.App[Array[P51b4Msg], P51b4Msg] = {
    update: (messages, msg) => messages + [msg],
    view: fn(messages) {
      let entries = if messages.last() is Some(OpenDialog) {
        [p51b4_dialog(theme, dismiss_on_outside~)]
      } else {
        []
      }
      let opener = @base.button(
        "Open dialog",
        OpenDialog,
        theme,
        p51b4_opener_key,
      )
      @element.layer_stack(opener, entries)
    },
    on_host: _ => None,
  }
  ControlsHarness::new(app, [])
}

///|
fn[S, M] p51b4_overlay_content(
  h : ControlsHarness[S, M],
  key : UInt64,
) -> (@engine.StableId, @engine.StableId) raise {
  let scene = h.rt.scene()
  let layer = h.id(key)
  assert_true(layer.is_present())
  let root = scene.children_ids(layer)[0]
  (root, scene.children_ids(root)[0])
}

///|
test "5.1B4 dialog names the modal and hides its duplicate title and background from AX" {
  let h = p51b4_dialog_harness()
  let opener = h.ax_node("Open dialog")
  h.click(p51b4_opener_key)

  let dialog = h.ax_node("Discard changes?")
  assert_true(dialog.role is ModalDialog)
  let nodes = h.rt.capture_ax_snapshot().unwrap().nodes
  assert_false(nodes.any(node => node.packed_id == opener.packed_id))
  for label in ["Cancel", "Discard"] {
    let button = h.ax_node(label)
    assert_true(button.role is Button)
    let mut parent = button.parent_idx
    while parent >= 0 && nodes[parent].packed_id != dialog.packed_id {
      parent = nodes[parent].parent_idx
    }
    assert_true(parent >= 0)
  }
}

///|
test "5.1B4 dialog traps focus, has no default Enter action, and restores focus after Escape" {
  let h = p51b4_dialog_harness()
  let scene = h.rt.scene()
  h.frame([p51_key(@engine.vk_tab)])
  let opener = h.id(p51b4_opener_key)
  assert_eq(scene.focused_id(), opener)
  h.click(p51b4_opener_key)
  assert_eq(scene.focused_id(), h.id(p51_button_key))

  for key in [p51_other_key, p51b4_non_button_key, p51_button_key] {
    h.frame([p51_key(@engine.vk_tab)])
    assert_eq(scene.focused_id(), h.id(key))
  }
  h.frame([p51_key(@engine.vk_tab, modifiers=@engine.mod_shift)])
  assert_eq(scene.focused_id(), h.id(p51b4_non_button_key))
  h.frame([p51_key(@engine.vk_return)])
  assert_eq(h.rt.state(), [OpenDialog])

  h.frame([p51_key(@engine.vk_escape)])
  assert_eq(h.rt.state(), [OpenDialog, Dismiss(Cancel)])
  h.frame([])
  assert_false(h.id(p51b4_dialog_key).is_present())
  assert_eq(scene.focused_id(), opener)
}

///|
test "5.1B4 Space that opens a dialog in one batch does not also press its focused Cancel" {
  let h = p51b4_dialog_harness()
  h.frame([p51_key(@engine.vk_tab)])
  assert_eq(h.rt.scene().focused_id(), h.id(p51b4_opener_key))
  h.frame([p51_key(@engine.vk_space), p51_key(@engine.vk_space, phase=Up)])
  assert_eq(h.rt.state(), [OpenDialog])
  assert_true(h.id(p51b4_dialog_key).is_present())
  assert_eq(h.rt.scene().focused_id(), h.id(p51_button_key))
  h.frame([])
  assert_eq(h.rt.state(), [OpenDialog])
  assert_eq(h.rt.scene().focused_id(), h.id(p51_button_key))
}

///|
test "5.1B4 Escape in the batch that opens a dialog dismisses it and restores the opener" {
  for open_key in [@engine.vk_return, @engine.vk_space] {
    let h = p51b4_dialog_harness()
    h.frame([p51_key(@engine.vk_tab)])
    let opener = h.id(p51b4_opener_key)
    h.frame([
      p51_key(open_key),
      p51_key(open_key, phase=Up),
      p51_key(@engine.vk_escape),
    ])
    assert_eq(h.rt.state(), [OpenDialog, Dismiss(Cancel)])
    h.frame([])
    assert_false(h.id(p51b4_dialog_key).is_present())
    assert_eq(h.rt.scene().focused_id(), opener)
    assert_eq(h.rt.state(), [OpenDialog, Dismiss(Cancel)])
  }
}

///|
test "5.1B4 dialog outside click dismisses only when enabled" {
  for dismiss_on_outside in [true, false] {
    let h = p51b4_dialog_harness(dismiss_on_outside~)
    h.click(p51b4_opener_key)
    let outside = h.rect(p51b4_opener_key)
    let dialog = h.rect(p51b4_dialog_key)
    assert_true(outside.y + outside.h <= dialog.y)
    h.click(p51b4_opener_key)
    let expected = if dismiss_on_outside {
      [OpenDialog, Dismiss(OutsideClick)]
    } else {
      [OpenDialog]
    }
    assert_eq(h.rt.state(), expected)
  }
}

///|
test "5.1B4 default dialog panel stays within the viewport margins at 320pt" {
  let h = p51b4_dialog_harness()
  h.click(p51b4_opener_key)
  let (_, panel) = p51b4_overlay_content(h, p51b4_dialog_key)
  let rect = h.rt.scene().abs_rect(panel).unwrap()
  assert_true(rect.w > 0.0 && rect.h > 0.0)
  assert_true(
    rect.x >= 12.0 && rect.x + rect.w <= 308.0,
    msg="dialog panel x=\{rect.x}, width=\{rect.w}",
  )
  assert_true(rect.y >= 12.0 && rect.y + rect.h <= 228.0)
}

///|
fn p51b4_tooltip_harness(
  theme : @base.Theme,
  trigger_y : Float,
) -> ControlsHarness[Array[Int32], Int32] raise {
  p51b3_run(fn() {
    let main = @base.column(
        [
          @base.button("Trigger", 1, theme, p51_button_key),
          @base.button("Next", 2, theme, p51_other_key),
        ],
        gap=48.0,
      )
      .padding_xy(24.0, trigger_y)
      .w_pt(320.0)
    let tip = @base.tooltip(
      "Open help", theme, p51b4_tooltip_key, p51_button_key,
    )
    @element.layer_stack(main, [tip])
  })
}

///|
test "5.1B4 tooltip is named, passive, and follows its anchor above or below" {
  let theme = @base.Theme::dark()
  let entry : @element.OverlayEntry[Int32] = @base.tooltip(
    "Open help", theme, p51b4_tooltip_key, p51_button_key,
  )
  assert_eq(entry.anchor_key, p51_button_key)
  assert_true(entry.placement is TopStart)
  assert_true(entry.on_dismiss is None)

  for (trigger_y, above) in [((72.0 : Float), true), (0.0, false)] {
    let h = p51b4_tooltip_harness(theme, trigger_y)
    let scene = h.rt.scene()
    assert_false(h.id(p51b4_tooltip_key).is_present())
    h.frame([p51_key(@engine.vk_tab)])
    assert_eq(scene.focused_id(), h.id(p51_button_key))
    let trigger = h.rect(p51_button_key)
    let tip = h.rect(p51b4_tooltip_key)
    assert_true(h.ax_node("Open help").role is Tooltip)
    assert_eq(tip.x, trigger.x)
    if above {
      assert_true(tip.y + tip.h < trigger.y)
    } else {
      assert_true(tip.y > trigger.y + trigger.h)
    }
    h.frame([p51_key(@engine.vk_tab)])
    assert_eq(scene.focused_id(), h.id(p51_other_key))
    assert_false(h.id(p51b4_tooltip_key).is_present())
    h.frame([p51_key(@engine.vk_tab)])
    assert_eq(scene.focused_id(), h.id(p51_button_key))
    assert_true(h.id(p51b4_tooltip_key).is_present())
    h.frame([p51_key(@engine.vk_escape)])
    assert_eq(h.rt.state(), [])
    assert_false(h.id(p51b4_tooltip_key).is_present())
    let clicked = p51b4_tooltip_harness(theme, trigger_y)
    clicked.frame([p51_key(@engine.vk_tab)])
    clicked.click(p51b4_tooltip_key)
    assert_eq(clicked.rt.state(), [])
  }
}

///|
fn p51b4_toast_harness(
  theme : @base.Theme,
  width_pt : Float,
) -> ControlsHarness[Bool, Bool] raise {
  let app : @element.App[Bool, Bool] = {
    update: (_, repeat) => repeat,
    view: fn(repeat) {
      let key = if repeat { p51b4_toast_key + 1UL } else { p51b4_toast_key }
      let main = @base.button("Repeat", true, theme, p51_button_key)
      @element.layer_stack(main, [@base.toast("Saved", theme, key, width_pt~)])
    },
    on_host: _ => None,
  }
  ControlsHarness::new(app, false)
}

///|
fn p51b4_inspector_key(
  h : ControlsHarness[Bool, Bool],
  id : @engine.StableId,
) -> UInt64 {
  let nodes = h.rt.capture_inspector_snapshot().unwrap().nodes
  nodes[nodes.search_by(node => node.id == id).unwrap()].key
}

///|
test "5.1B4 toast is a passive status and fits the bottom-right at both widths" {
  let theme = @base.Theme::dark()
  let entry : @element.OverlayEntry[Bool] = @base.toast(
    "Saved", theme, p51b4_toast_key,
  )
  assert_true(entry.on_dismiss is None)
  for width in [(256.0 : Float), 280.0] {
    let h = p51b4_toast_harness(theme, width)
    let status = h.ax_node("Saved")
    assert_true(status.role is Status)
    let nodes = h.rt.capture_ax_snapshot().unwrap().nodes
    assert_false(
      nodes.any(node => {
        node.parent_idx >= 0 &&
        nodes[node.parent_idx].packed_id == status.packed_id
      }),
    )

    let (_, card) = p51b4_overlay_content(h, p51b4_toast_key)
    let r = h.rt.scene().abs_rect(card).unwrap()
    assert_eq(r.w, width)
    assert_true(r.x >= 16.0 && r.y >= 16.0 && r.h > 0.0)
    assert_eq(r.x + r.w, 304.0)
    assert_eq(r.y + r.h, 224.0)

    for _ in 0..<2 {
      h.frame([p51_key(@engine.vk_tab)])
      assert_eq(h.rt.scene().focused_id(), h.id(p51_button_key))
    }
    h.click(p51b4_toast_key)
    h.frame([p51_key(@engine.vk_escape)])
    assert_false(h.rt.state())
  }
}

///|
test "5.1B4 repeating toast text with a different key changes the content key" {
  let h = p51b4_toast_harness(@base.Theme::dark(), 256.0)
  h.rt.set_inspector_capture(true)
  h.frame([])
  let (before, _) = p51b4_overlay_content(h, p51b4_toast_key)
  let before_key = p51b4_inspector_key(h, before)
  let before_status = h.ax_node("Saved")

  h.click(p51_button_key)
  assert_false(h.id(p51b4_toast_key).is_present())
  let (after, _) = p51b4_overlay_content(h, p51b4_toast_key + 1UL)
  let after_key = p51b4_inspector_key(h, after)
  assert_true(before_key != 0UL && after_key != 0UL && before_key != after_key)
  assert_true(h.ax_node("Saved").packed_id != before_status.packed_id)
}

///|
fn[S, M] p51b4_overlay_contrast(
  h : ControlsHarness[S, M],
  key : UInt64,
  text : String,
  theme_name : String,
) -> Unit raise {
  let (_, surface) = p51b4_overlay_content(h, key)
  let scene = h.rt.scene()
  let labels = scene
    .children_ids(surface)
    .filter_map(id => {
      match scene.text_of(id) {
        Some((label, style)) if label == text => Some(style.color)
        _ => None
      }
    })
  assert_eq(labels.length(), 1)
  let bg = scene.resolved_paint(surface).unwrap().bg
  p51_assert_contrast(labels[0], bg, "\{theme_name} \{text}")
}

///|
test "5.1B4 overlay entry keys stay unique and text meets 4.5:1 contrast in both themes" {
  for
    (name, theme) in [
      ("dark", @base.Theme::dark()),
      ("light", @base.Theme::light()),
    ] {
    let dialog = p51b3_run(fn() {
      @element.layer_stack(@element.div(), [p51b4_dialog(theme)])
    })
    p51b4_overlay_contrast(dialog, p51b4_dialog_key, "Discard changes?", name)

    let tip = p51b4_tooltip_harness(theme, 72.0)
    tip.frame([p51_key(@engine.vk_tab)])
    p51b4_overlay_contrast(tip, p51b4_tooltip_key, "Open help", name)

    let toast = p51b4_toast_harness(theme, 256.0)
    p51b4_overlay_contrast(toast, p51b4_toast_key, "Saved", name)
  }
}

///|
test "5.1B4 Escape with focus on one tooltip trigger and hover on another hides both without cycling" {
  let theme = @base.Theme::dark()
  let tip_a = @element.hash_key_str("p51b4-tip-a")
  let tip_b = @element.hash_key_str("p51b4-tip-b")
  let h = p51b3_run(fn() {
    let main = @base.column(
        [
          @base.button("A", 1, theme, p51_button_key),
          @base.button("B", 2, theme, p51_other_key),
        ],
        gap=60.0,
      )
      .padding_xy(16.0, 40.0)
      .w_pt(320.0)
    @element.layer_stack(main, [
      @base.tooltip("A tip", theme, tip_a, p51_button_key),
      @base.tooltip("B tip", theme, tip_b, p51_other_key),
    ])
  })
  let shown = fn() { (h.id(tip_a).is_present(), h.id(tip_b).is_present()) }
  let away = fn() -> @engine.HostEvent {
    Pointer(1U, h.time, 1U, Move, Primary, 0U, 300.0, 230.0)
  }
  h.frame([p51_key(@engine.vk_tab)])
  assert_eq(h.rt.scene().focused_id(), h.id(p51_button_key))
  assert_eq(shown(), (true, false))
  h.frame([h.pointer_event(p51_other_key, Move)])
  assert_eq(shown(), (false, true))

  // The first Escape dismisses the hovered B tip and may reveal focused A; the second
  // dismisses A, and neither may come back while both triggers keep hover and focus.
  h.frame([p51_key(@engine.vk_escape)])
  assert_false(shown().1)
  for _ in 0..<3 {
    h.frame([p51_key(@engine.vk_escape)])
    assert_eq(shown(), (false, false))
    h.frame([])
    assert_eq(shown(), (false, false))
  }
  assert_eq(h.rt.state(), [])

  // B is released once the pointer leaves it; A stays latched while it keeps focus.
  h.frame([away()])
  assert_eq(shown(), (false, false))
  h.frame([h.pointer_event(p51_other_key, Move)])
  assert_eq(shown(), (false, true))
  h.frame([away()])
  assert_eq(shown(), (false, false))

  // A is released once focus leaves it.
  h.frame([p51_key(@engine.vk_tab)])
  assert_eq(h.rt.scene().focused_id(), h.id(p51_other_key))
  assert_eq(shown(), (false, true))
  h.frame([p51_key(@engine.vk_tab, modifiers=@engine.mod_shift)])
  assert_eq(h.rt.scene().focused_id(), h.id(p51_button_key))
  assert_eq(shown(), (true, false))
  assert_eq(h.rt.state(), [])
}

///|
test "5.1B4 modal handoff commits composition once and rejects late input" {
  let t = @base.Theme::dark()
  let app : @element.App[InputTestState, InputTestMsg] = {
    update: fn(s, m) {
      match m {
        InputEvent(ev) => {
          let (input, _) = @base.text_input_update(s.input, ev)
          { ..s, input, }
        }
        InputButton => { ..s, button_count: 1, }
        _ => { ..s, button_count: 0, }
      }
    },
    view: fn(s) {
      let main = @base.text_input_view(
        s.input,
        ev => InputEvent(ev),
        t,
        p51_input_key,
      )
      let layers = if s.button_count == 1 {
        [
          @base.dialog(
            "Dialog",
            @base.button("Cancel", InputDefault, t, p51_other_key),
            _ => InputDefault,
            t,
            701UL,
          ),
        ]
      } else {
        [@base.tooltip("Help", t, 700UL, p51_input_key)]
      }
      @element.layer_stack(main, layers)
    },
    on_host: _ => None,
  }
  let h = ControlsHarness::new(app, {
    input: @base.TextInputModel::new(),
    disabled: false,
    button_count: 0,
    default_count: 0,
    submit_count: 0,
  })
  h.frame([p51_key(@engine.vk_tab)])
  let session = h.rt.ime_session_id()
  h.frame([
    p51_key(45U, session~, seq=1UL, interps=[
      SetMarkedText(-1, 0, 1, 0, "中", []),
    ]),
  ])
  assert_true(h.rt.state().input.edit.has_marked())
  h.frame([p51_key(@engine.vk_escape, session~, composing_before=true)])
  assert_true(h.id(700UL).is_present())
  h.rt.dispatch_msg(InputButton)
  h.frame([p51_key(45U, session~, seq=2UL, interps=[InsertText(-1, 0, "late")])])
  assert_true(h.rt.ime_session_id() > session)
  assert_false(h.rt.state().input.edit.has_marked())
  assert_eq(h.rt.state().input.edit.committed_text(), "中")
  assert_eq(h.rt.scene().focused_id(), h.id(p51_other_key))
  h.frame([p51_key(@engine.vk_escape)])
  assert_eq(h.rt.scene().focused_id(), h.id(p51_input_key))
}
