///|
/// A stable keyed option for a Select or another control with a ListBox.
pub struct SelectItem {
  key : UInt64
  label : String
  disabled : Bool
}

///|
pub fn SelectItem::new(
  key : UInt64,
  label : String,
  disabled~ : Bool = false,
) -> SelectItem {
  { key, label, disabled, }
}

///|
/// Messages emitted by Select parts. The caller owns their open and selection state.
#derive(Eq, Debug)
pub(all) enum SelectAction {
  Open
  Close
  Confirm
  Step(Int32)
  Edge(Bool)
  Page(Int32)
  Pick(UInt64)
  Dismiss(@element.DismissReason)
}

///|
/// Deterministic row key for the option `option_key` of the Select keyed `key`.
fn select_option_key(key : UInt64, option_key : UInt64) -> UInt64 {
  let mixed = ((key ^ 0x53454C5F4F50545FUL) * 0x100000001b3UL) ^ option_key
  if mixed == 0UL {
    1UL
  } else {
    mixed
  }
}

///|
let select_cmd_return : UInt32 = 1U

///|
let select_cmd_space : UInt32 = 3U

///|
let select_cmd_up : UInt32 = 4U

///|
let select_cmd_down : UInt32 = 5U

///|
let select_cmd_home : UInt32 = 6U

///|
let select_cmd_end : UInt32 = 7U

///|
let select_cmd_escape : UInt32 = 8U

///|
/// Enter/Space/arrows/Home/End are always bound; Esc only while open so a closed Select leaves
/// it to ancestors. Keypad Enter normalizes to the Return chord. Focus traversal (Tab,
/// Shift+Tab, Ctrl+Tab) closes an open Select through the trigger's live click in the runtime.
fn select_bindings(open : Bool) -> Array[(UInt32, UInt32)] {
  let b : Array[(UInt32, UInt32)] = [
    (@engine.chord_key(0U, @engine.vk_return), select_cmd_return),
    (@engine.chord_key(0U, @engine.vk_space), select_cmd_space),
    (@engine.chord_key(0U, @engine.vk_up), select_cmd_up),
    (@engine.chord_key(0U, @engine.vk_down), select_cmd_down),
    (@engine.chord_key(0U, @engine.vk_home), select_cmd_home),
    (@engine.chord_key(0U, @engine.vk_end), select_cmd_end),
  ]
  if open {
    b.push((@engine.chord_key(0U, @engine.vk_escape), select_cmd_escape))
  }
  b
}

///|
fn select_command(cmd : UInt32) -> SelectAction {
  if cmd == select_cmd_return || cmd == select_cmd_space {
    Confirm
  } else if cmd == select_cmd_up {
    Step(-1)
  } else if cmd == select_cmd_down {
    Step(1)
  } else if cmd == select_cmd_home {
    Edge(false)
  } else if cmd == select_cmd_end {
    Edge(true)
  } else {
    Close
  }
}

///|
/// Clamp the first visible row to the list and keep the active option in view.
/// Pass a positive row count and -1 when there is no active option.
pub fn select_window_top(
  top : Int32,
  active : Int32,
  n : Int32,
  rows : Int32,
) -> Int32 {
  let mut t = top
  if active >= 0 {
    if active < t {
      t = active
    } else if active >= t + rows {
      t = active - rows + 1
    }
  }
  let max_top = if n > rows { n - rows } else { 0 }
  if t > max_top {
    t = max_top
  }
  if t < 0 {
    t = 0
  }
  t
}

///|
/// Attach Select trigger behavior to a caller-supplied non-interactive surface.
pub fn[Msg] select_trigger(
  label : String,
  key : UInt64,
  value : String,
  open : Bool,
  disabled : Bool,
  lift : (SelectAction) -> Msg,
  surface : @element.Element[Msg],
) -> @element.Element[Msg] {
  let trigger = surface
    .key(key)
    .ax(role=ComboBox(open && !disabled), label~, value~)
  if disabled {
    return trigger.disabled()
  }
  trigger
  .focusable()
  .on_click(lift(if open { Close } else { Open }))
  .keymap(select_bindings(open), fn(cmd) { lift(select_command(cmd)) })
}

///|
fn[Msg] select_pager(
  key : UInt64,
  previous : Bool,
  enabled : Bool,
  lift : (SelectAction) -> Msg,
  skin : (Bool, Bool) -> @element.Element[Msg],
) -> @element.Element[Msg] {
  let button = skin(previous, enabled)
    .key(key)
    .ax(
      role=Button,
      label=if previous { "Previous options" } else { "Next options" },
    )
  if enabled {
    button.on_click(lift(Page(if previous { -1 } else { 1 })))
  } else {
    button.disabled()
  }
}

///|
/// Return the ListBox and its optional paging buttons in display order.
/// The owner key links the ListBox to its control. Skins supply non-interactive
/// surfaces and receive (item, selected, active) or (previous, enabled).
pub fn[Msg] select_list(
  label : String,
  key : UInt64,
  options : Array[SelectItem],
  selected : UInt64,
  active : Int32,
  top : Int32,
  visible_rows : Int32,
  lift : (SelectAction) -> Msg,
  option_skin : (SelectItem, Bool, Bool) -> @element.Element[Msg],
  page_skin : (Bool, Bool) -> @element.Element[Msg],
) -> Array[@element.Element[Msg]] {
  let rows = if visible_rows < 1 { 1 } else { visible_rows }
  let n = options.length()
  let active = if active >= 0 && active < n && !options[active].disabled {
    active
  } else {
    -1
  }
  let top = select_window_top(top, active, n, rows)
  let end = if top + rows < n { top + rows } else { n }
  let option_els : Array[@element.Element[Msg]] = []
  for i = top; i < end; i = i + 1 {
    let opt = options[i]
    let is_selected = opt.key == selected
    let is_active = i == active
    let row = option_skin(opt, is_selected, is_active)
      .key(select_option_key(key, opt.key))
      .ax(role=ListOption(is_selected, is_active), label=opt.label)
    option_els.push(
      if opt.disabled {
        row.disabled()
      } else {
        row.on_click(lift(Pick(opt.key)))
      },
    )
  }
  let list = @element.div()
    .key(select_list_key(key))
    .ax(role=ListBox, label~, owner_key=key)
    .col()
    .flex_shrink(0.0)
    .children(option_els)
  if n <= rows {
    return [list]
  }
  [
    select_pager(
      part_key(key, 0x53454C5F50475550UL),
      true,
      top > 0,
      lift,
      page_skin,
    ),
    list,
    select_pager(
      part_key(key, 0x53454C5F5047444EUL),
      false,
      end < n,
      lift,
      page_skin,
    ),
  ]
}

///|
/// Controlled Select with a non-modal anchored overlay. Focus stays on the
/// trigger while open. Each skin returns a fresh non-interactive surface.
/// The trigger skin receives (selected value, open, disabled).
pub fn[Msg] select_view(
  label : String,
  key : UInt64,
  options : Array[SelectItem],
  selected : UInt64,
  open : Bool,
  active : Int32,
  top : Int32,
  lift : (SelectAction) -> Msg,
  trigger_skin : (String, Bool, Bool) -> @element.Element[Msg],
  option_skin : (SelectItem, Bool, Bool) -> @element.Element[Msg],
  page_skin : (Bool, Bool) -> @element.Element[Msg],
  panel_skin : () -> @element.Element[Msg],
  disabled~ : Bool = false,
  visible_rows~ : Int32 = 8,
) -> (@element.Element[Msg], @element.OverlayEntry[Msg]?) {
  let open = open && !disabled
  let mut value = ""
  for opt in options {
    if opt.key == selected {
      value = opt.label
      break
    }
  }
  let trigger = select_trigger(
    label,
    key,
    value,
    open,
    disabled,
    lift,
    trigger_skin(value, open, disabled),
  )
  if !open {
    return (trigger, None)
  }
  let panel = panel_skin()
    .key(part_key(key, 0x53454C5F524F4F54UL))
    // An unnamed Group keeps the click guard from being exported as a Button.
    .ax(role=Group)
    .col()
    .on_click(lift(Open))
    .children(
      select_list(
        label, key, options, selected, active, top, visible_rows, lift, option_skin,
        page_skin,
      ),
    )
  let overlay = @element.overlay_entry(
    part_key(key, 0x53454C5F4F564C59UL),
    panel,
    modal=false,
    dismiss_on_outside=true,
    autofocus=false,
    restore_focus=false,
    anchor_key=key,
    placement=BottomStart,
    gap_pt=4.0,
    margin_pt=8.0,
    on_dismiss=fn(reason) { lift(Dismiss(reason)) },
  )
  (trigger, Some(overlay))
}

///|
fn select_list_key(key : UInt64) -> UInt64 {
  part_key(key, 0x53454C5F4C495354UL)
}
