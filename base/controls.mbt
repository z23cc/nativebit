///|
/// Phase 5.1A layout helpers and controlled button (`docs/phase5-spec.md` §5).
/// Layout helpers keep the default `align_items: Stretch` so `divider(vertical=true)` fills the
/// row's cross axis without a `Pct` height (which resolves to `Auto` inside Auto-height parents).

///|
/// Horizontal flex container.
pub fn[Msg] row(
  children : Array[@element.Element[Msg]],
  gap~ : Float = 0.0,
) -> @element.Element[Msg] {
  @element.div().row().gap(gap).children(children)
}

///|
/// Vertical flex container.
pub fn[Msg] column(
  children : Array[@element.Element[Msg]],
  gap~ : Float = 0.0,
) -> @element.Element[Msg] {
  @element.div().col().gap(gap).children(children)
}

///|
/// Flexible filler that absorbs the remaining main-axis space of its `row` / `column`.
pub fn[Msg] spacer() -> @element.Element[Msg] {
  @element.div().flex_grow(1.0)
}

///|
/// 1pt hairline in `theme.border`. Horizontal by default (for a `column`); `vertical=true` for a `row`.
pub fn[Msg] divider(
  theme : Theme,
  vertical~ : Bool = false,
) -> @element.Element[Msg] {
  let d = @element.div().flex_shrink(0.0).bg(theme.border)
  if vertical {
    d.w_pt(1.0)
  } else {
    d.h_pt(1.0)
  }
}

///|
fn control_row_height(theme : Theme) -> Float {
  let row_h = Float::from_double(theme.row_h_pt)
  if row_h > 34.0 {
    row_h
  } else {
    34.0
  }
}

///|
let button_enter_cmd : UInt32 = 1U

///|
fn mix_color(a : @nb.Color, b : @nb.Color, t_256 : Int32) -> @nb.Color {
  let lerp = fn(x : Int32, y : Int32) { x + (y - x) * t_256 / 256 }
  @nb.Color::rgba(
    lerp(a.r(), b.r()),
    lerp(a.g(), b.g()),
    lerp(a.b(), b.b()),
    lerp(a.a(), b.a()),
  )
}

///|
/// Controlled push button. The app owns `label` and `msg`; the button only emits `msg`.
///
/// - Pointer click and Space (focused-control activation path) emit `msg`.
/// - Return / keypad Enter are bound on the button's own keymap (L3), so when the button is
///   focused it consumes Enter before any ancestor (e.g. a Dialog default action) can match.
///   Both keys are suppressed while an IME is composing.
/// - `disabled=true`: no click/keymap, not focusable (Tab skips it), AX `enabled=false`.
/// - `primary=true`: `theme.accent` fill with a `theme.bg_surface` label (≥ 4.5:1 in both
///   built-in themes). Hover/active blend the fill away from the label colour.
/// - Height defaults to `max(34, theme.row_h_pt)`; callers may override `.w` / `.h`.
///   Calling `.keymap(...)` on the result replaces the Enter binding.
pub fn[Msg] button(
  label : String,
  msg : Msg,
  theme : Theme,
  key : UInt64,
  disabled~ : Bool = false,
  primary~ : Bool = false,
) -> @element.Element[Msg] {
  let (bg, fg, border) = if disabled {
    (theme.bg_input, theme.text_disabled, theme.border)
  } else if primary {
    (theme.accent, theme.bg_surface, theme.accent)
  } else {
    (theme.bg_elevated, theme.text_primary, theme.border)
  }
  let el = @element.div()
    .key(key)
    .ax(role=Button, label~)
    .row()
    .h_pt(control_row_height(theme))
    .flex_shrink(0.0)
    .padding_xy(theme.padding_pt * 1.5, 0.0)
    .align_items(Center)
    .justify_content(Center)
    .radius(theme.radius_pt)
    .bg(bg)
    .border(1.0, border)
    .child(
      @element.text(label, size_pt=theme.font_size_pt, color=fg, wrap=false)
      .overflow(Clip)
      .ax_hidden(),
    )
  if disabled {
    return el.disabled()
  }
  let (hover_bg, active_bg) = if primary {
    (
      mix_color(theme.accent, theme.text_primary, 40),
      mix_color(theme.accent, theme.text_primary, 72),
    )
  } else {
    (theme.bg_hover, theme.bg_active)
  }
  el
  .focusable()
  .focus_outline(2.0, theme.focus_ring, offset_pt=2.0)
  // State patches resolve first-match per property, so Active must precede Hover.
  .active_bg(active_bg)
  .hover_bg(hover_bg)
  .on_click(msg)
  .keymap([(@engine.chord_key(0U, @engine.vk_return), button_enter_cmd)], fn(
    _,
  ) {
    msg
  })
}
