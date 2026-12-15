///|
/// Thin controlled TextInput primitive (`docs/phase2-batch2-spec.md` §2.5).
/// Zero closures in `Model`; `Clear` is a strict no-op during active IME composition
/// so clicking Clear never triggers `discard_ime`.
#derive(Eq, Debug, ToJson, FromJson)
pub(all) struct TextInputModel {
  edit : EditField
}

///|
pub fn TextInputModel::new(text~ : String = "") -> TextInputModel {
  { edit: EditField::new(text~), }
}

///|
pub fn TextInputModel::normalize_for_persist(
  self : TextInputModel,
) -> TextInputModel {
  { edit: self.edit.normalize_for_persist(), }
}

///|
#derive(Eq, Debug)
pub(all) enum TextInputEvent {
  Edit(@engine.TextEditState)
  Clear
  Submit(String)
}

///|
#derive(Eq, Debug, ToJson, FromJson)
pub(all) enum TextInputOutcome {
  Idle
  Changed(String)
  Submitted(String)
}

///|
pub fn text_input_update(
  model : TextInputModel,
  ev : TextInputEvent,
) -> (TextInputModel, TextInputOutcome) {
  match ev {
    Edit(next_state) => {
      let next_field = EditField::from_state(next_state)
      let prev_committed = model.edit.committed_text()
      let next_committed = next_field.committed_text()
      let outcome : TextInputOutcome = if next_committed != prev_committed {
        Changed(next_committed)
      } else {
        Idle
      }
      ({ edit: next_field, }, outcome)
    }
    Clear =>
      // Never clobber an active IME composition (would trigger discard_ime in Runtime).
      if model.edit.has_marked() || model.edit.committed_text().length() == 0 {
        (model, Idle)
      } else {
        ({ edit: EditField::new(), }, Changed(""))
      }
    Submit(text) => (model, Submitted(text))
  }
}

///|
/// Render a styled TextInput. With show_label=false the label still names the field for AX.
/// `input_key` must be non-zero and unique within the view: the error text is associated with
/// this field by that key, so a shared or zero key points the error at the wrong control.
pub fn[Msg] text_input_view(
  model : TextInputModel,
  lift : (TextInputEvent) -> Msg,
  theme : Theme,
  input_key : UInt64,
  label~ : String = "",
  show_label~ : Bool = true,
  code? : Array[@engine.TextSpan],
  error~ : String = "",
  multiline~ : Bool = false,
  show_clear~ : Bool = false,
  disabled~ : Bool = false,
  width_pt~ : Float = 260.0,
  input_h_pt~ : Float = 34.0,
) -> @element.Element[Msg] {
  let has_err = error.length() > 0
  let border_c = if has_err { theme.border_error } else { theme.border }
  let fg_c = if disabled { theme.text_disabled } else { theme.text_primary }
  let kids : Array[@element.Element[Msg]] = []
  if show_label && label.length() > 0 {
    kids.push(
      @element.text(
        label,
        size_pt=theme.label_size_pt,
        color=theme.text_muted,
        wrap=false,
      )
      .flex_shrink(0.0)
      .overflow(Clip),
    )
  }
  let mut field = @element.text_input(
      model.edit.edit,
      fn(es) { lift(Edit(es)) },
      code?,
      size_pt=theme.font_size_pt,
      color=fg_c,
      multiline~,
      overlay_style=theme.overlay_style,
      on_submit=fn(s) { lift(Submit(s)) },
    )
    .key(input_key)
    .flex_grow(1.0)
    .h_pt(input_h_pt)
    .padding(theme.padding_pt)
    .radius(theme.radius_pt)
    .bg(theme.bg_input)
    .border(1.0, border_c)
    .focus_outline(2.0, theme.focus_ring, offset_pt=2.0)
  if label.length() > 0 {
    field = field.ax_label(label)
  }
  if has_err {
    // Publishes `ax_node_flag_invalid` and lets the error text below own this control
    // (`NBAX` v5); clearing `error` drops both the mark and the error node.
    field = field.ax_invalid(true)
  }
  if disabled {
    field = field.disabled()
  }
  let row_kids : Array[@element.Element[Msg]] = [field]
  if show_clear &&
    !disabled &&
    (model.edit.has_marked() || model.edit.committed_text().length() > 0) {
    // Non-focusable clear button; kept mounted (disabled & dimmed) during IME composition
    // so the input width and IME candidate window never jump mid-composition.
    let composing = model.edit.has_marked()
    let mut clear_btn = @element.div()
      .key(input_key ^ 0x434C4541525F4254UL)
      .w_pt(28.0)
      .h_pt(input_h_pt)
      .flex_shrink(0.0)
      .align_items(Center)
      .justify_content(Center)
      .radius(theme.radius_pt)
      .bg(theme.bg_elevated)
      .border(1.0, theme.border)
      .child(
        @element.text(
          "×",
          size_pt=theme.font_size_pt,
          color=if composing { theme.text_disabled } else { theme.text_muted },
          wrap=false,
        ),
      )
    if composing {
      clear_btn = clear_btn.disabled()
    } else {
      clear_btn = clear_btn.hover_bg(theme.bg_hover).on_click(lift(Clear))
    }
    row_kids.push(clear_btn)
  }
  kids.push(
    @element.div()
    .row()
    .w(Pct(100.0))
    .gap(6.0)
    .align_items(Center)
    .children(row_kids),
  )
  if has_err {
    kids.push(
      @element.text(
        error,
        size_pt=theme.label_size_pt,
        color=theme.text_error,
        wrap=false,
      )
      .flex_shrink(0.0)
      .overflow(Clip)
      .ax_error_for(input_key),
    )
  }
  @element.div().col().w_pt(width_pt).gap(4.0).children(kids)
}
