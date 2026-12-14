///|
/// Controlled popup search. The caller owns the selection and options.
/// Keep keys unique and stable across reordering and filtering.
pub struct ComboBoxModel {
  open : Bool
  query : EditField
  active_key : UInt64?
  top : Int32
  priv filter : String
}

///|
pub fn ComboBoxModel::closed() -> ComboBoxModel {
  {
    open: false,
    query: EditField::new(),
    active_key: None,
    top: 0,
    filter: "",
  }
}

///|
pub(all) enum ComboBoxEvent {
  Open
  Close
  Edit(@engine.TextEditState)
  Step(Int32)
  Edge(Bool)
  Page(Int32)
  Highlight(UInt64)
  Confirm
  Pick(UInt64)
}

///|
fn combo_matches(
  options : Array[SelectOption],
  filter : String,
) -> Array[SelectOption] {
  if filter.is_empty() {
    return options
  }
  let needle = filter.to_lower()
  options.filter(option => option.label.to_lower().contains(needle))
}

///|
fn combo_index(options : Array[SelectOption], key : UInt64?) -> Int32 {
  guard key is Some(id) else { return -1 }
  for i, option in options {
    if id == option.key && !option.disabled {
      return i
    }
  }
  -1
}

///|
/// Match committed substrings (ASCII case insensitive), keeping the previous
/// results during composition. A new filter highlights its first enabled match.
/// Use the same visible_rows in the view and reducer.
pub fn combo_box_update(
  model : ComboBoxModel,
  event : ComboBoxEvent,
  options : Array[SelectOption],
  selected : UInt64,
  visible_rows~ : Int32 = 8,
) -> (ComboBoxModel, SelectOutcome) {
  match event {
    Close =>
      return if model.open {
        (ComboBoxModel::closed(), Closed)
      } else {
        (model, Idle)
      }
    Edit(edit) if model.open => {
      let query = EditField::from_state(edit)
      if query.has_marked() || query.committed_text() == model.filter {
        return ({ ..model, query, }, Idle)
      }
      let filter = query.committed_text()
      let matches = combo_matches(options, filter)
      let first = select_edge(matches, false)
      let active_key = if first >= 0 { Some(matches[first].key) } else { None }
      return ({ ..model, query, filter, active_key, top: 0, }, Idle)
    }
    _ if model.query.has_marked() => return (model, Idle)
    _ => ()
  }
  let matches = combo_matches(options, model.filter)
  let active = combo_index(matches, model.active_key)
  let current : SelectModel = { open: model.open, active, top: model.top, }
  let action : SelectEvent = match event {
    Open => Open
    Confirm => Confirm
    Step(delta) => Step(delta)
    Edge(last) => Edge(last)
    Page(delta) => Page(delta)
    Pick(key) if model.open => Pick(key)
    Highlight(key) if model.open => {
      let index = combo_index(matches, Some(key))
      guard index >= 0 else { return (model, Idle) }
      let top = @headless.select_window_top(
        model.top,
        index,
        matches.length(),
        select_rows(visible_rows),
      )
      return ({ ..model, active_key: Some(key), top, }, Idle)
    }
    _ => return (model, Idle)
  }
  let (next, outcome) = select_update(
    current,
    action,
    matches,
    selected,
    visible_rows~,
  )
  if !next.open {
    return (ComboBoxModel::closed(), outcome)
  }
  let active_key = if next.active >= 0 {
    Some(matches[next.active].key)
  } else {
    None
  }
  ({ ..model, open: true, active_key, top: next.top, }, outcome)
}

///|
/// Searchable Select with a separate editor in an anchored popover. Mount the
/// optional entry in layer_stack. trigger_text only affects the visible caption.
pub fn[Msg] combo_box_view(
  model : ComboBoxModel,
  lift : (ComboBoxEvent) -> Msg,
  label : String,
  options : Array[SelectOption],
  selected : UInt64,
  theme : Theme,
  key : UInt64,
  placeholder~ : String = "",
  trigger_text? : String,
  search_label~ : String = "Filter options",
  empty_text~ : String = "No matches",
  disabled~ : Bool = false,
  visible_rows~ : Int32 = 8,
  width_pt~ : Float = 200.0,
  popup_width_pt? : Float,
  placement~ : @engine.Placement = BottomStart,
) -> (@element.Element[Msg], @element.OverlayEntry[Msg]?) {
  let open = model.open && !disabled
  let mut value = ""
  for option in options {
    if option.key == selected {
      value = option.label
      break
    }
  }
  let dispatch = fn(action : @headless.SelectAction) {
    lift(
      match action {
        Open => Open
        Close | Dismiss(_) => Close
        Confirm => Confirm
        Step(delta) => Step(delta)
        Edge(last) => Edge(last)
        Page(delta) => Page(delta)
        Pick(id) => Pick(id)
      },
    )
  }
  let trigger = @headless.select_trigger(
    label,
    key,
    value,
    open,
    disabled,
    dispatch,
    select_trigger_skin(
      trigger_text.unwrap_or(value),
      open,
      disabled,
      placeholder,
      width_pt,
      theme,
    ),
  )
  if !open {
    return (trigger, None)
  }
  let matches = combo_matches(options, model.filter)
  let active = combo_index(matches, model.active_key)
  let items = matches.map(o => {
    @headless.SelectItem::new(o.key, o.label, disabled=o.disabled)
  })
  let input = @element.text_input(
      model.query.edit,
      edit => lift(Edit(edit)),
      size_pt=theme.font_size_pt,
      color=theme.text_primary,
      multiline=false,
      overlay_style=theme.overlay_style,
    )
    .h_pt(control_row_height(theme))
    .flex_shrink(0.0)
    .padding(theme.padding_pt)
    .radius(theme.radius_pt)
    .bg(theme.bg_input)
    .border(1.0, theme.border)
    .focus_outline(1.0, theme.focus_ring)
  let editor = @headless.combo_box_input(
    input,
    search_label,
    key,
    items,
    active,
    theme.row_h_pt,
    id => lift(Highlight(id)),
    id => lift(Pick(id)),
  )
  let rows = @headless.select_list(
    label,
    key,
    items,
    selected,
    active,
    model.top,
    visible_rows,
    dispatch,
    (opt, selected, active) => select_option_skin(opt, selected, active, theme),
    (previous, enabled) => select_page_skin(previous, enabled, theme),
  )
  let panel = @element.div()
    .col()
    .w_pt(popup_width_pt.unwrap_or(width_pt))
    .padding(6.0)
    .gap(4.0)
    .radius(theme.radius_pt)
    .bg(theme.bg_elevated)
    .border(1.0, theme.border)
    .shadow(@nb.Color::rgba(0, 0, 0, 72), 12.0, offset_y_pt=4.0)
    .ax(role=Group)
    .focus_scope(trap=true)
    .on_click(lift(Open))
    .child(editor)
    .children(rows)
  if items.is_empty() {
    ignore(
      panel.child(
        @element.text(
          empty_text,
          size_pt=theme.font_size_pt,
          color=theme.text_muted,
        ).padding(theme.padding_pt),
      ),
    )
  }
  (
    trigger,
    Some(
      @headless.popover(
        label,
        panel,
        _ => lift(Close),
        key ^ 0x434F4D424F5F504FUL,
        key,
        placement~,
      ),
    ),
  )
}
