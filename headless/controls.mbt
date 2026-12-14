///|
/// Input to a skin. Return a fresh, non-interactive div with decorative children.
/// The control installs its key, accessibility role, focus and handlers on that div.
pub struct ControlState {
  key : UInt64
  label : String
  selected : Bool
  disabled : Bool
}

///|
pub struct Choice[Msg] {
  key : UInt64
  label : String
  msg : Msg
  disabled : Bool
}

///|
/// Use a non-zero, stable key unique in the view.
pub fn[Msg] Choice::new(
  key : UInt64,
  label : String,
  msg : Msg,
  disabled~ : Bool = false,
) -> Choice[Msg] {
  { key, label, msg, disabled, }
}

///|
fn[Msg] control(
  state : ControlState,
  role : @element.AxRole,
  msg : Msg,
  skin : (ControlState) -> @element.Element[Msg],
) -> @element.Element[Msg] {
  let el = skin(state).key(state.key).ax(role~, label=state.label)
  if state.disabled {
    return el.disabled()
  }
  let el = el.focusable().on_click(msg)
  match role {
    Button =>
      el.keymap([(@engine.chord_key(0U, @engine.vk_return), 1U)], _ => msg)
    RadioButton(_) | Tab(_) => el.roving_choice(state.selected)
    _ => el
  }
}

///|
/// Pointer, Space and Return. Set the focus outline in the skin.
pub fn[Msg] button(
  label : String,
  msg : Msg,
  key : UInt64,
  skin : (ControlState) -> @element.Element[Msg],
  disabled~ : Bool = false,
) -> @element.Element[Msg] {
  control({ key, label, selected: false, disabled, }, Button, msg, skin)
}

///|
/// Controlled checkbox. Space and click emit msg. Return can reach a dialog.
pub fn[Msg] checkbox(
  label : String,
  checked : Bool,
  msg : Msg,
  key : UInt64,
  skin : (ControlState) -> @element.Element[Msg],
  disabled~ : Bool = false,
) -> @element.Element[Msg] {
  control(
    { key, label, selected: checked, disabled, },
    CheckBox(checked),
    msg,
    skin,
  )
}

///|
pub fn[Msg] toggle_switch(
  label : String,
  checked : Bool,
  msg : Msg,
  key : UInt64,
  skin : (ControlState) -> @element.Element[Msg],
  disabled~ : Bool = false,
) -> @element.Element[Msg] {
  control(
    { key, label, selected: checked, disabled, },
    Switch(checked),
    msg,
    skin,
  )
}

///|
fn[Msg] choice_nodes(
  items : Array[Choice[Msg]],
  selected : UInt64,
  disabled : Bool,
  role : (Bool) -> @element.AxRole,
  skin : (ControlState) -> @element.Element[Msg],
) -> Array[@element.Element[Msg]] {
  items.map(item => {
    let state : ControlState = {
      key: item.key,
      label: item.label,
      selected: item.key == selected,
      disabled: disabled || item.disabled,
    }
    control(state, role(state.selected), item.msg, skin)
  })
}

///|
/// Both axes support roving selection. Set row/column and spacing on the returned group.
pub fn[Msg] radio_group(
  label : String,
  choices : Array[Choice[Msg]],
  selected : UInt64,
  key : UInt64,
  skin : (ControlState) -> @element.Element[Msg],
  disabled~ : Bool = false,
) -> @element.Element[Msg] {
  @element.div()
  .key(key)
  .ax(role=RadioGroup, label~)
  .focus_group(@engine.focus_group_roving_both)
  .children(
    choice_nodes(choices, selected, disabled, b => RadioButton(b), skin),
  )
  .disabled(enabled=disabled)
}

///|
fn part_key(key : UInt64, salt : UInt64) -> UInt64 {
  let mixed = (key ^ salt) * 0x100000001b3UL
  if mixed == 0UL {
    1UL
  } else {
    mixed
  }
}

///|
/// Return the horizontal roving TabList and its TabPanel separately for custom layout.
/// Selection is exact. Without a matching item there is no panel owner.
pub fn[Msg] tab_parts(
  label : String,
  choices : Array[Choice[Msg]],
  selected : UInt64,
  panel : @element.Element[Msg],
  key : UInt64,
  skin : (ControlState) -> @element.Element[Msg],
  disabled~ : Bool = false,
) -> (@element.Element[Msg], @element.Element[Msg]) {
  let mut owner = 0UL
  let mut panel_label = ""
  for item in choices {
    if item.key == selected {
      owner = item.key
      panel_label = item.label
      break
    }
  }
  let list = @element.div()
    .key(part_key(key, 0x5441424C4953545FUL))
    .ax(role=TabList, label~)
    .focus_group(@engine.focus_group_roving_h)
    .children(choice_nodes(choices, selected, disabled, b => Tab(b), skin))
    .disabled(enabled=disabled)
  let content = @element.div()
    .key(part_key(key, 0x54414250414E454CUL))
    .ax(role=TabPanel, label=panel_label, owner_key=owner)
    .child(panel)
  (list, content)
}
