///|
priv struct ControlsHarness[S, M] {
  rt : @element.Runtime[S, M]
  shaper : @engine.DeterministicMetricsShaper
  icons : @engine.DeterministicIconPort
  host : @element.RecordingHostOutbound
  clip : @element.MemoryClipboard
  mut time : UInt64
}

///|
fn[S, M] ControlsHarness::new(
  app : @element.App[S, M],
  state : S,
) -> ControlsHarness[S, M] raise {
  let rt = @element.Runtime::new(app, state, 320.0, 240.0, 1.0)
  rt.set_host_caps(@engine.host_cap_all)
  rt.set_ax_capture(true)
  let harness = {
    rt,
    shaper: @engine.DeterministicMetricsShaper::new(),
    icons: @engine.DeterministicIconPort::new(),
    host: @element.RecordingHostOutbound::new(),
    clip: @element.MemoryClipboard::new(),
    time: 1000UL,
  }
  harness.frame([])
  harness
}

///|
fn[S, M] ControlsHarness::frame(
  self : ControlsHarness[S, M],
  events : Array[@engine.HostEvent],
) -> Unit raise {
  let result = self.rt.frame_with_host_ext(
    events,
    self.time,
    self.shaper,
    self.icons,
    self.host,
    self.clip,
    fn(_, _) { Accepted },
  )
  assert_true(result is None || result is Some(Accepted))
  self.time += 1000UL
}

///|
fn[S, M] ControlsHarness::id(
  self : ControlsHarness[S, M],
  key : UInt64,
) -> @engine.StableId {
  self.rt.scene().find_unique_by_key(key)
}

///|
fn[S, M] ControlsHarness::rect(
  self : ControlsHarness[S, M],
  key : UInt64,
) -> @nb.Rect {
  self.rt.scene().abs_rect(self.id(key)).unwrap()
}

///|
fn[S, M] ControlsHarness::pointer_event(
  self : ControlsHarness[S, M],
  key : UInt64,
  phase : @engine.PointerPhase,
) -> @engine.HostEvent {
  let r = self.rect(key)
  Pointer(
    1U,
    self.time,
    1U,
    phase,
    Primary,
    0U,
    r.x + r.w / 2.0,
    r.y + r.h / 2.0,
  )
}

///|
fn[S, M] ControlsHarness::click(
  self : ControlsHarness[S, M],
  key : UInt64,
) -> Unit raise {
  self.frame([self.pointer_event(key, Down), self.pointer_event(key, Up)])
}

///|
fn[S, M] ControlsHarness::ax_node(
  self : ControlsHarness[S, M],
  label : String,
) -> @element.AxSnapshotNode raise {
  let snap = self.rt.capture_ax_snapshot().unwrap()
  let matches = snap.nodes.filter(fn(node) { node.label == label })
  assert_eq(matches.length(), 1)
  matches[0]
}

///|
fn p51_key(
  code : UInt32,
  modifiers~ : UInt32 = 0U,
  phase~ : @engine.KeyPhase = Down,
  composing_before~ : Bool = false,
  synthetic_ime_only~ : Bool = false,
  session~ : UInt32 = 0U,
  seq~ : UInt64 = 0UL,
  interps~ : Array[@engine.KeyInterp] = [],
) -> @engine.HostEvent {
  Key(
    1U, 1000UL, code, modifiers, phase, composing_before, synthetic_ime_only, session,
    seq, "", interps,
  )
}

///|
let p51_button_key : UInt64 = @element.hash_key_str("p51-button")

///|
let p51_disabled_key : UInt64 = @element.hash_key_str("p51-disabled")

///|
let p51_other_key : UInt64 = @element.hash_key_str("p51-other")

///|
#derive(Eq, Debug)
priv enum ButtonTestMsg {
  ActivateButton
  ActivateDisabled
  ClickParent
  DialogDefault
  DisableButton
}

///|
priv struct ButtonTestState {
  disabled : Bool
  messages : Array[ButtonTestMsg]
}

///|
fn p51_buttons(
  theme : @base.Theme,
  trap~ : Bool = false,
) -> ControlsHarness[ButtonTestState, ButtonTestMsg] raise {
  let app : @element.App[ButtonTestState, ButtonTestMsg] = {
    update: fn(state, msg) {
      match msg {
        DisableButton => { ..state, disabled: true, }
        _ => { ..state, messages: state.messages + [msg], }
      }
    },
    view: fn(state) {
      let group = @base.column(
          [
            @base.button(
              "Save",
              ActivateButton,
              theme,
              p51_button_key,
              disabled=state.disabled,
              primary=true,
            ),
            @base.button(
              "Delete",
              ActivateDisabled,
              theme,
              p51_disabled_key,
              disabled=true,
            ),
            @element.div().key(p51_other_key).h_pt(30.0).focusable(),
          ],
          gap=8.0,
        )
        .key_str("p51-dialog")
        .w_pt(220.0)
        .on_click(ClickParent)
        .keymap([(@engine.chord_key(0U, @engine.vk_return), 1U)], fn(_) {
          DialogDefault
        })
      let root = @element.div().col().w_pt(320.0).h_pt(240.0)
      if trap {
        root.children([
          @element.div().key_str("p51-outside").h_pt(24.0).focusable(),
          group.ax(role=Dialog).focus_scope(trap=true, restore=true),
        ])
      } else {
        root.child(group)
      }
    },
    on_host: fn(_) { None },
  }
  ControlsHarness::new(app, { disabled: false, messages: [], })
}

///|
test "5.1A button pointer press and disabled hit barrier" {
  let theme = @base.Theme::dark()
  let h = p51_buttons(theme)
  let scene = h.rt.scene()
  let enabled = h.id(p51_button_key)
  let disabled = h.id(p51_disabled_key)
  h.frame([h.pointer_event(p51_button_key, Down)])
  assert_eq(scene.focused_id(), enabled)
  assert_false(
    scene.node_state_mask(enabled).contains(@engine.StateMask::focus_visible()),
  )
  assert_eq(scene.resolved_paint(enabled).unwrap().outline_width_pt, 0.0)
  assert_eq(h.rt.state().messages, [])
  h.frame([h.pointer_event(p51_button_key, Up)])
  assert_eq(h.rt.state().messages, [ActivateButton])

  h.frame([h.pointer_event(p51_disabled_key, Move)])
  assert_false(
    scene.node_state_mask(disabled).contains(@engine.StateMask::hover()),
  )
  assert_eq(scene.resolved_paint(disabled).unwrap().bg, theme.bg_input)
  h.frame([h.pointer_event(p51_disabled_key, Down)])
  assert_false(
    scene.node_state_mask(disabled).contains(@engine.StateMask::active()),
  )
  assert_eq(scene.resolved_paint(disabled).unwrap().bg, theme.bg_input)
  h.frame([h.pointer_event(p51_disabled_key, Up)])
  assert_true(scene.focused_id() != disabled)
  assert_eq(h.rt.state().messages, [ActivateButton])

  // A click in the gap proves the parent can receive a click at this location.
  let top = h.rect(p51_button_key)
  let x = top.x + top.w / 2.0
  let y = top.y + top.h + 4.0
  h.frame([
    Pointer(1U, h.time, 1U, Down, Primary, 0U, x, y),
    Pointer(1U, h.time, 1U, Up, Primary, 0U, x, y),
  ])
  assert_eq(h.rt.state().messages, [ActivateButton, ClickParent])
}

///|
test "5.1A button keyboard activation, Tab order and focus outline" {
  let theme = @base.Theme::light()
  let h = p51_buttons(theme)
  let scene = h.rt.scene()
  let btn = h.id(p51_button_key)
  h.frame([p51_key(@engine.vk_tab)])
  assert_eq(scene.focused_id(), btn)
  assert_true(
    scene.node_state_mask(btn).contains(@engine.StateMask::focus_visible()),
  )
  let outline = scene.resolved_paint(btn).unwrap()
  assert_true(outline.outline_width_pt > 0.0)
  assert_eq(outline.outline_color, theme.focus_ring)

  h.frame([p51_key(@engine.vk_tab)])
  assert_eq(scene.focused_id(), h.id(p51_other_key))
  h.frame([p51_key(@engine.vk_return)])
  assert_eq(h.rt.state().messages, [DialogDefault])
  h.frame([p51_key(@engine.vk_tab, modifiers=@engine.mod_shift)])
  assert_eq(scene.focused_id(), btn)

  h.frame([p51_key(@engine.vk_space)])
  assert_eq(h.rt.state().messages, [DialogDefault, ActivateButton])
  h.frame([
    p51_key(@engine.vk_space, phase=Repeat),
    p51_key(@engine.vk_space, phase=Up),
    p51_key(@engine.vk_space, modifiers=@engine.mod_shift),
  ])
  assert_eq(h.rt.state().messages, [DialogDefault, ActivateButton])
  h.frame([p51_key(@engine.vk_return)])
  assert_eq(h.rt.state().messages, [
    DialogDefault,
    ActivateButton,
    ActivateButton,
  ])
  h.frame([p51_key(@engine.vk_keypad_enter)])
  assert_eq(h.rt.state().messages, [
    DialogDefault,
    ActivateButton,
    ActivateButton,
    ActivateButton,
  ])

  h.rt.dispatch_msg(DisableButton)
  h.frame([])
  assert_false(scene.focused_id().is_present())
  assert_false(
    scene.node_state_mask(btn).contains(@engine.StateMask::focus_visible()),
  )
  h.frame([p51_key(@engine.vk_return)])
  assert_eq(
    h.rt.state().messages.filter(fn(msg) { msg == ActivateButton }).length(),
    3,
  )
  assert_false(h.rt.state().messages.contains(ActivateDisabled))
}

///|
test "5.1A button consumes Enter inside a focus trap and ignores IME-only keys" {
  let h = p51_buttons(@base.Theme::dark(), trap=true)
  h.click(p51_button_key)
  h.frame([p51_key(@engine.vk_tab, modifiers=@engine.mod_shift)])
  assert_eq(h.rt.scene().focused_id(), h.id(p51_other_key))
  h.frame([p51_key(@engine.vk_tab)])
  assert_eq(h.rt.scene().focused_id(), h.id(p51_button_key))

  for code in [@engine.vk_return, @engine.vk_space] {
    h.frame([p51_key(code, composing_before=true)])
    assert_eq(h.rt.state().messages, [ActivateButton])
    h.frame([p51_key(code, synthetic_ime_only=true)])
    assert_eq(h.rt.state().messages, [ActivateButton])
  }
  h.frame([p51_key(@engine.vk_return)])
  assert_eq(h.rt.state().messages, [ActivateButton, ActivateButton])
}

///|
test "5.1A button AX role, label, NBAX v1 flags and actions" {
  let h = p51_buttons(@base.Theme::light())
  let enabled = h.ax_node("Save")
  let disabled = h.ax_node("Delete")
  assert_eq(enabled.role, @element.AxRole::Button)
  assert_eq(disabled.role, @element.AxRole::Button)
  assert_true(enabled.enabled && enabled.pressable && !enabled.settable)
  assert_false(disabled.enabled || disabled.pressable || disabled.settable)

  let snap = h.rt.capture_ax_snapshot().unwrap()
  let encoded = @element.encode_nbax_v1(snap, 1U, {})
  let decoded = @element.decode_nbax_v1(encoded.bytes).unwrap()
  let buttons = decoded.nodes.filter(fn(node) {
    node.label == "Save" || node.label == "Delete"
  })
  assert_eq(buttons.length(), 2)
  for node in buttons {
    assert_eq(node.role, @element.AxRole::Button)
    if node.packed_id == enabled.packed_id {
      assert_eq(node.label, "Save")
      assert_eq(
        node.flags,
        @element.ax_node_flag_enabled | @element.ax_node_flag_press,
      )
    } else {
      assert_eq(node.packed_id, disabled.packed_id)
      assert_eq(node.label, "Delete")
      assert_eq(node.flags, 0U)
    }
  }
  assert_true(h.rt.apply_ax_action(Press(enabled.packed_id)))
  assert_eq(h.rt.state().messages, [ActivateButton])
  assert_false(h.rt.apply_ax_action(Press(disabled.packed_id)))
  assert_false(h.rt.apply_ax_action(Focus(disabled.packed_id)))
  assert_false(h.rt.scene().focused_id().is_present())
  assert_eq(h.rt.state().messages, [ActivateButton])
}
