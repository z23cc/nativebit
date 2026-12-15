///|
let background : @nb.Color = @nb.Color::rgb(18, 24, 34)

///|
let panel : @nb.Color = @nb.Color::rgb(27, 35, 48)

///|
let foreground : @nb.Color = @nb.Color::rgb(232, 239, 249)

///|
let muted : @nb.Color = @nb.Color::rgb(143, 165, 189)

///|
fn field(
  value : @engine.TextEditState,
  edit : (@engine.TextEditState) -> Msg,
  label : String,
  key : UInt64,
  submit : Msg,
  radius : Float,
) -> @element.Element[Msg] {
  @element.text_input(value, edit, color=foreground, on_submit=_ => submit)
  .key(key)
  .h_pt(30.0)
  .flex_grow(1.0)
  .padding_xy(9.0, 0.0)
  .bg(background)
  .radius(radius)
  .focus_outline(1.0, @nb.Color::rgb(129, 180, 250))
  .ax_label(label)
}

///|
fn key_command(command : UInt32) -> Msg {
  match command {
    1U => Undo
    2U => Redo
    3U => FindNext
    _ => FindPrevious
  }
}

///|
/// Install a single controlled editor in the parent application's view.
/// Use a stable, distinct key for each document and route its messages to `update`.
/// When the host provides undo and redo, pass find_open to show or hide
/// just the find and replace controls. Omit it for the full inline toolbar.
pub fn[Out] view(
  state : State,
  key : UInt64,
  route : (Msg) -> Out,
  width_pt~ : Float,
  height_pt~ : Float,
  controls_theme? : @base.Theme,
  find_open? : Bool,
) -> @element.Element[Out] {
  let theme = controls_theme.unwrap_or(@base.Theme::dark())
  let radius = if controls_theme is Some(_) {
    theme.radius_pt.min(15)
  } else {
    5.0F
  }
  let has_matches = state.match_count() > 0 && !state.edit.has_marked()
  let meta = @engine.mod_meta
  let ctrl = @engine.mod_ctrl
  let shift = @engine.mod_shift
  let shortcuts = [
    (@engine.chord_char(meta, 'z'), 1U),
    (@engine.chord_char(ctrl, 'z'), 1U),
    (@engine.chord_char(meta | shift, 'z'), 2U),
    (@engine.chord_char(ctrl | shift, 'z'), 2U),
    (@engine.chord_char(meta, 'g'), 3U),
    (@engine.chord_char(ctrl, 'g'), 3U),
    (@engine.chord_char(meta | shift, 'g'), 4U),
    (@engine.chord_char(ctrl | shift, 'g'), 4U),
  ]
  let document = @element.text_input(
      state.edit,
      edit => Edit(edit),
      code=state.display_spans(),
      size_pt=14.0,
      color=foreground,
      multiline=true,
      tab_inserts=true,
      line_number_color=muted,
      reveal_selection=state.reveal,
      on_edit_op=(edit, op) => EditWithHistory(edit, op),
    )
    .key(1UL)
    .flex_grow(1.0)
    .padding_xy(9.0, 8.0)
    .ax_label("Code editor")
    .keymap(shortcuts, key_command)
  let root = @element.div()
    .key(key)
    .w_pt(width_pt)
    .h_pt(height_pt)
    .col()
    .bg(background)
    .overflow(Clip)
    .child(document)
  if find_open is Some(false) {
    return root.map(route)
  }
  let edit_bar = @element.div().row().align_items(Center).gap(6.0)
  if find_open is None {
    ignore(
      edit_bar
      .child(@base.button("Undo", Undo, theme, 2UL, disabled=!state.can_undo()))
      .child(@base.button("Redo", Redo, theme, 3UL, disabled=!state.can_redo())),
    )
  }
  ignore(
    edit_bar.child(
      @element.text(
        if state.query.text.is_empty() {
          if find_open is Some(true) {
            "Find and replace"
          } else {
            ""
          }
        } else if state.match_count() == 1 {
          "1 match"
        } else {
          "\{state.match_count()} matches"
        },
        size_pt=12.0,
        color=muted,
      ),
    ),
  )
  let find_bar = @element.div()
    .row()
    .align_items(Center)
    .gap(6.0)
    .child(@element.text("Find", size_pt=12.0, color=muted).w_pt(50.0))
    .child(
      field(state.query, edit => EditQuery(edit), "Find", 4UL, FindNext, radius),
    )
    .child(
      @base.button("Previous", FindPrevious, theme, 5UL, disabled=!has_matches),
    )
    .child(@base.button("Next", FindNext, theme, 6UL, disabled=!has_matches))
  let replace_bar = @element.div()
    .row()
    .align_items(Center)
    .gap(6.0)
    .child(@element.text("Replace", size_pt=12.0, color=muted).w_pt(50.0))
    .child(
      field(
        state.replacement,
        edit => EditReplacement(edit),
        "Replace with",
        7UL,
        ReplaceCurrent,
        radius,
      ),
    )
    .child(
      @base.button("Replace", ReplaceCurrent, theme, 8UL, disabled=!has_matches),
    )
    .child(
      @base.button("Replace all", ReplaceAll, theme, 9UL, disabled=!has_matches),
    )
  let controls = @element.div()
    .col()
    .bg(if controls_theme is Some(_) { theme.bg_surface } else { panel })
    .gap(6.0)
    .padding(8.0)
    .flex_shrink(0.0)
    // Keep both text fields at stable positions while the count changes.
    .child(edit_bar)
    .child(find_bar)
    .child(replace_bar)
  if find_open is Some(true) {
    ignore(controls.focus_scope(autofocus=true))
  }
  root.child(controls).map(route)
}
