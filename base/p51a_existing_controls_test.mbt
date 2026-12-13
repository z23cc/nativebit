///|
let p51_input_key : UInt64 = @element.hash_key_str("p51-input")

///|
priv enum InputTestMsg {
  InputEvent(@base.TextInputEvent)
  DisableInput
  InputButton
  InputDefault
}

///|
priv struct InputTestState {
  input : @base.TextInputModel
  disabled : Bool
  button_count : Int32
  default_count : Int32
  submit_count : Int32
}

///|
fn p51_input(
  disabled~ : Bool = false,
) -> ControlsHarness[InputTestState, InputTestMsg] raise {
  let theme = @base.Theme::dark()
  let app : @element.App[InputTestState, InputTestMsg] = {
    update: fn(state, msg) {
      match msg {
        InputEvent(event) => {
          let (input, outcome) = @base.text_input_update(state.input, event)
          let submitted = if outcome is Submitted(_) { 1 } else { 0 }
          { ..state, input, submit_count: state.submit_count + submitted, }
        }
        DisableInput => { ..state, disabled: true, }
        InputButton => { ..state, button_count: state.button_count + 1, }
        InputDefault => { ..state, default_count: state.default_count + 1, }
      }
    },
    view: fn(state) {
      @base.column(
        [
          @base.text_input_view(
            state.input,
            fn(event) { InputEvent(event) },
            theme,
            p51_input_key,
            label="Query",
            disabled=state.disabled,
          ),
          @base.button("Search", InputButton, theme, p51_button_key),
        ],
        gap=8.0,
      )
      .w_pt(320.0)
      .h_pt(240.0)
      .keymap([(@engine.chord_key(0U, @engine.vk_return), 1U)], fn(_) {
        InputDefault
      })
    },
    on_host: fn(_) { None },
  }
  ControlsHarness::new(app, {
    input: @base.TextInputModel::new(text=""),
    disabled,
    button_count: 0,
    default_count: 0,
    submit_count: 0,
  })
}

///|
test "5.1A disabled text field rejects pointer, Tab and AX editing" {
  let h = p51_input(disabled=true)
  let fields = h.rt.capture_ax_snapshot().unwrap().nodes.filter(fn(node) {
    node.role is TextField
  })
  assert_eq(fields.length(), 1)
  let field = fields[0]
  assert_eq(field.label, "Query")
  assert_false(field.enabled || field.settable)
  assert_false(h.rt.apply_ax_action(SetValue(field.packed_id, "rejected")))
  assert_false(h.rt.apply_ax_action(Focus(field.packed_id)))
  assert_false(h.rt.scene().focused_id().is_present())
  h.host.clear()
  let session = h.rt.ime_session_id()
  h.click(p51_input_key)
  assert_false(h.rt.scene().focused_id().is_present())
  h.frame([p51_key(@engine.vk_tab)])
  assert_eq(h.rt.scene().focused_id(), h.id(p51_button_key))
  assert_eq(h.rt.ime_session_id(), session)
  assert_eq(h.host.geometry_sync_count, 0)
  assert_eq(h.host.discard_ime_count, 0)
  assert_false(
    h.host.calls.any(fn(call) {
      call is SyncImeModel(true, _, _, _, _, _, _, _)
    }),
  )
  assert_eq(h.rt.state().input.edit.committed_text(), "")
  assert_eq(h.rt.state().button_count, 0)
}

///|
test "5.1A marked text blocks Enter and disabling the text field releases IME ownership" {
  let h = p51_input()
  h.frame([p51_key(@engine.vk_tab)])
  assert_eq(h.rt.scene().focused_id(), h.id(p51_input_key))
  let session = h.rt.ime_session_id()
  assert_true(
    h.host.calls.any(fn(call) {
      call is SyncImeModel(true, _, _, _, _, _, _, _)
    }),
  )
  h.frame([
    p51_key(45U, session~, seq=1UL, interps=[
      SetMarkedText(-1, 0, 1, 0, "中", []),
    ]),
  ])
  assert_true(h.rt.state().input.edit.has_marked())
  assert_eq(h.rt.state().input.edit.committed_text(), "")
  h.frame([
    p51_key(@engine.vk_return, composing_before=true, session~, seq=2UL, interps=[
      Selector(@engine.sel_insert_newline),
    ]),
  ])
  assert_true(h.rt.state().input.edit.has_marked())
  h.frame([p51_key(@engine.vk_return, session~, seq=3UL)])
  assert_true(h.rt.state().input.edit.has_marked())
  assert_eq(h.rt.state().submit_count, 0)
  assert_eq(h.rt.state().default_count, 0)
  assert_eq(h.rt.state().button_count, 0)

  h.host.clear()
  h.rt.dispatch_msg(DisableInput)
  h.frame([])
  assert_false(h.rt.scene().focused_id().is_present())
  let inactive_session = h.rt.ime_session_id()
  assert_true(inactive_session > session)
  assert_true(
    h.host.calls.any(fn(call) {
      call is SyncImeModel(false, s, _, _, _, _, _, _) && s == inactive_session
    }),
  )
  assert_eq(h.host.discard_ime_count, 0)
  assert_eq(h.host.geometry_sync_count, 0)
  assert_false(h.rt.state().input.edit.has_marked())
  assert_eq(h.rt.state().input.edit.committed_text(), "中")
}

///|
let p51_menu_id : UInt64 = @element.hash_key_str("p51-menu")

///|
let p51_menu_anchor : UInt64 = @element.hash_key_str("p51-menu-anchor")

///|
fn p51_menu_items(id : UInt64) -> Array[@base.MenuItem] {
  if id == p51_menu_id {
    [
      @base.menu_action(1UL, "Unavailable", 10U, disabled=true),
      @base.menu_action(2UL, "Available", 20U),
    ]
  } else {
    []
  }
}

///|
priv struct P51MenuState {
  menu : @base.MenuModel
  picked : Array[UInt32]
}

///|
test "5.1A disabled menu item rejects pointer, AX Press and active-descendant Return" {
  let theme = @base.Theme::dark()
  let app : @element.App[P51MenuState, @base.MenuEvent] = {
    update: fn(state, msg) {
      let (menu, outcome) = @base.menu_update(state.menu, msg, p51_menu_items)
      let picked = if outcome is Picked(cmd) {
        state.picked + [cmd]
      } else {
        state.picked
      }
      { menu, picked, }
    },
    view: fn(state) {
      let root = @element.div()
        .w_pt(320.0)
        .h_pt(240.0)
        .child(@element.div().key(p51_menu_anchor).w_pt(80.0).h_pt(30.0))
      @element.layer_stack(
        root,
        @base.menu_view(
          state.menu,
          fn(event) { event },
          theme,
          p51_menu_anchor,
          p51_menu_items,
        ),
      )
    },
    on_host: fn(_) { None },
  }
  // A controlled active row can become disabled after it was selected.
  let h = ControlsHarness::new(app, {
    menu: {
      levels: [{ menu_id: p51_menu_id, active: 0, parent_item_id: 0UL, }],
    },
    picked: [],
  })
  let rows = h.rt.capture_ax_snapshot().unwrap().nodes.filter(fn(node) {
    node.role is MenuItem && node.label == "Unavailable"
  })
  assert_eq(rows.length(), 1)
  let disabled = rows[0]
  assert_false(disabled.enabled || disabled.pressable)
  h.click(@base.menu_item_key(p51_menu_id, 1UL))
  assert_eq(h.rt.state().picked, [])
  assert_false(h.rt.apply_ax_action(Press(disabled.packed_id)))
  assert_eq(h.rt.state().picked, [])

  let snap = h.rt.capture_ax_snapshot().unwrap()
  assert_true(snap.focused_idx >= 0)
  assert_eq(snap.nodes[snap.focused_idx].role, @element.AxRole::Menu)
  assert_eq(h.rt.state().menu.levels[0].active, 0)
  h.frame([p51_key(@engine.vk_return)])
  assert_eq(h.rt.state().picked, [])

  h.rt.dispatch_msg(SetActive(0, 1))
  h.frame([])
  assert_eq(h.rt.state().menu.levels[0].active, 1)
  h.frame([p51_key(@engine.vk_return)])
  assert_eq(h.rt.state().picked, [20U])
}
