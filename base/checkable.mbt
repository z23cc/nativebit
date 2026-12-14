///|
/// Controlled checkboxes, radio groups and switches require NBAX v2 (Phase 5, §5).
/// The app owns `checked` / `selected` and every message. Controls only emit the supplied `msg`.
/// Rows are `max(34, theme.row_h_pt)` tall, hit-test as a whole and stretch to the parent's width.
/// Pointer click and Space (focused-control activation path) emit `msg`. Enter is not bound, so it
/// still reaches an ancestor keymap such as a Dialog default action.
/// Indicators are drawn with plain shapes.

///|
let checkable_indicator_pt : Float = 16.0

///|
let switch_track_w_pt : Float = 36.0

///|
let switch_track_h_pt : Float = 20.0

///|
let switch_knob_pt : Float = 14.0

///|
fn[Msg] checkable_label(
  label : String,
  theme : Theme,
  disabled : Bool,
) -> @element.Element[Msg] {
  let color = if disabled { theme.text_disabled } else { theme.text_primary }
  @element.text(label, size_pt=theme.font_size_pt, color~, wrap=false)
  .flex_shrink(1.0)
  .overflow(Clip)
  .ax_hidden()
}

///|
/// Shared row shell. Decorative children must already be `ax_hidden`.
fn[Msg] checkable_row(
  role : @element.AxRole,
  label : String,
  msg : Msg,
  theme : Theme,
  key : UInt64,
  disabled : Bool,
  children : Array[@element.Element[Msg]],
  roving_selected? : Bool,
) -> @element.Element[Msg] {
  let el = @element.div()
    .key(key)
    .ax(role~, label~)
    .row()
    .h_pt(control_row_height(theme))
    .flex_shrink(0.0)
    .padding_xy(theme.padding_pt, 0.0)
    .gap(theme.padding_pt)
    .align_items(Center)
    .radius(theme.radius_pt)
    .children(children)
  if disabled {
    return el.disabled()
  }
  let el = el
    .focusable()
    // Offset 0 keeps the ring inside stacked rows and inside clipped cards.
    .focus_outline(2.0, theme.focus_ring, offset_pt=0.0)
    // State patches resolve first-match per property, so Active must precede Hover.
    .active_bg(theme.bg_active)
    .hover_bg(theme.bg_hover)
  let el = match roving_selected {
    Some(selected) => el.roving_choice(selected)
    None => el
  }
  el.on_click(msg)
}

///|
/// Square (checkbox) or round (radio) indicator with an inner mark when checked.
fn[Msg] checkable_indicator(
  checked : Bool,
  round : Bool,
  theme : Theme,
  disabled : Bool,
) -> @element.Element[Msg] {
  let size = checkable_indicator_pt
  let mark_size : Float = if round { 8.0 } else { 6.0 }
  let (outer_radius, mark_radius) : (Float, Float) = if round {
    (size / 2.0, mark_size / 2.0)
  } else {
    (4.0, 1.0)
  }
  let on = if disabled { theme.text_disabled } else { theme.accent }
  // Checkbox: filled box with a contrasting inner mark. Radio: hollow ring with a filled dot.
  let (bg, border, mark) = if !checked {
    (
      theme.bg_input,
      if disabled {
        theme.border
      } else {
        theme.text_muted
      },
      None,
    )
  } else if round {
    (theme.bg_input, on, Some(on))
  } else {
    (on, on, Some(theme.bg_surface))
  }
  @element.div()
  .row()
  .w_pt(size)
  .h_pt(size)
  .flex_shrink(0.0)
  .align_items(Center)
  .justify_content(Center)
  .radius(outer_radius)
  .bg(bg)
  .border(1.5, border)
  .child_opt(
    mark.map(color => {
      @element.div()
      .w_pt(mark_size)
      .h_pt(mark_size)
      .radius(mark_radius)
      .bg(color)
    }),
  )
  .ax_hidden()
}

///|
fn[Msg] switch_track(
  on : Bool,
  theme : Theme,
  disabled : Bool,
) -> @element.Element[Msg] {
  let (track, border, knob) = match (on, disabled) {
    (true, false) => (theme.accent, theme.accent, theme.bg_surface)
    (true, true) => (theme.text_disabled, theme.text_disabled, theme.bg_input)
    (false, false) => (theme.bg_input, theme.text_muted, theme.text_muted)
    (false, true) => (theme.bg_input, theme.border, theme.text_disabled)
  }
  @element.div()
  .row()
  .w_pt(switch_track_w_pt)
  .h_pt(switch_track_h_pt)
  .flex_shrink(0.0)
  .padding_xy(2.0, 0.0)
  .align_items(Center)
  .justify_content(if on { End } else { Start })
  .radius(switch_track_h_pt / 2.0)
  .bg(track)
  .border(1.0, border)
  .child(
    @element.div()
    .w_pt(switch_knob_pt)
    .h_pt(switch_knob_pt)
    .radius(switch_knob_pt / 2.0)
    .bg(knob),
  )
  .ax_hidden()
}

///|
/// Controlled checkbox with the indicator on the left and label on the right.
/// `disabled=true` keeps drawing `checked` but drops click, focus and Tab stop.
pub fn[Msg] checkbox(
  label : String,
  checked : Bool,
  msg : Msg,
  theme : Theme,
  key : UInt64,
  disabled~ : Bool = false,
) -> @element.Element[Msg] {
  checkable_row(CheckBox(checked), label, msg, theme, key, disabled, [
    checkable_indicator(checked, false, theme, disabled),
    checkable_label(label, theme, disabled),
  ])
}

///|
/// Controlled switch with the label on the left and track on the right.
pub fn[Msg] toggle_switch(
  label : String,
  checked : Bool,
  msg : Msg,
  theme : Theme,
  key : UInt64,
  disabled~ : Bool = false,
) -> @element.Element[Msg] {
  checkable_row(Switch(checked), label, msg, theme, key, disabled, [
    checkable_label(label, theme, disabled).flex_grow(1.0),
    switch_track(checked, theme, disabled),
  ])
}

///|
/// One choice of a `radio_group`. `key` must be non-zero and unique within the view;
/// `msg` selects this option (re-selecting the selected option re-emits it).
pub struct RadioOption[Msg] {
  key : UInt64
  label : String
  msg : Msg
  disabled : Bool
}

///|
pub fn[Msg] RadioOption::new(
  key : UInt64,
  label : String,
  msg : Msg,
  disabled~ : Bool = false,
) -> RadioOption[Msg] {
  { key, label, msg, disabled, }
}

///|
/// Controlled single-choice group laid out vertically. The `label`
/// names the group for AX only. Use unique, stable option keys. An option is checked
/// when its key equals `selected`. When no key matches, none is checked.
/// Tab enters on the selected option if enabled, otherwise the first enabled one.
/// Arrows, Home and End move focus and emit the target option's `msg`,
/// skipping disabled options. `disabled=true` disables every option.
pub fn[Msg] radio_group(
  label : String,
  options : Array[RadioOption[Msg]],
  selected : UInt64,
  theme : Theme,
  key : UInt64,
  disabled~ : Bool = false,
) -> @element.Element[Msg] {
  choice_group(label, options, selected, theme, key, disabled, segmented=false)
}

///|
/// A horizontal radio group with short labels. Keys and navigation follow radio_group.
pub fn[Msg] segmented_control(
  label : String,
  options : Array[RadioOption[Msg]],
  selected : UInt64,
  theme : Theme,
  key : UInt64,
  disabled~ : Bool = false,
) -> @element.Element[Msg] {
  choice_group(label, options, selected, theme, key, disabled, segmented=true)
}

///|
fn[Msg] choice_group(
  label : String,
  options : Array[RadioOption[Msg]],
  selected : UInt64,
  theme : Theme,
  key : UInt64,
  disabled : Bool,
  segmented~ : Bool,
) -> @element.Element[Msg] {
  let rows = options.map(opt => {
    let checked = opt.key == selected
    let off = disabled || opt.disabled
    let parts = if segmented {
      let fg = if off {
        theme.text_disabled
      } else if checked {
        theme.accent
      } else {
        theme.text_muted
      }
      [
        @element.text(
          opt.label,
          size_pt=theme.font_size_pt,
          color=fg,
          wrap=false,
        ).ax_hidden(),
      ]
    } else {
      [
        checkable_indicator(checked, true, theme, off),
        checkable_label(opt.label, theme, off),
      ]
    }
    let row = checkable_row(
      RadioButton(checked),
      opt.label,
      opt.msg,
      theme,
      opt.key,
      off,
      parts,
      roving_selected=checked,
    )
    if !segmented {
      row
    } else {
      let segment = row.justify_content(Center).padding_xy(theme.space(Md), 0.0)
      if checked {
        segment.bg(theme.bg_elevated).border(1.0, theme.border)
      } else {
        segment
      }
    }
  })
  let group = @element.div()
    .key(key)
    .ax(role=RadioGroup, label~)
    .flex_shrink(0.0)
    .focus_group(@engine.focus_group_roving_both)
    .children(rows)
  let el = if segmented {
    group
    .row()
    .padding(3.0)
    .radius(theme.radius_pt + 3.0)
    .bg(theme.bg_input)
    .border(1.0, theme.border)
  } else {
    group.col()
  }
  if disabled {
    el.disabled()
  } else {
    el
  }
}
