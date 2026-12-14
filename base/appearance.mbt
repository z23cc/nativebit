///|
#derive(Eq, Debug)
pub(all) enum ColorScheme {
  Light
  Dark
}

///|
#derive(Eq, Debug)
pub(all) enum Density {
  Regular
  Compact
}

///|
#derive(Eq, Debug)
pub(all) enum Accent {
  Teal
  Indigo
}

///|
#derive(Eq, Debug)
pub(all) enum Spacing {
  Xs
  Sm
  Md
  Lg
  Xl
}

///|
/// Resolve a palette and metrics together. Scheme and accent never change geometry.
pub fn Theme::resolve(
  scheme : ColorScheme,
  density~ : Density = Regular,
  accent~ : Accent = Teal,
) -> Theme {
  let base = match scheme {
    Light =>
      {
        ..Theme::light(),
        bg_surface: @nb.Color::rgb(242, 245, 247),
        bg_input: @nb.Color::rgb(247, 249, 251),
        border: @nb.Color::rgb(213, 221, 227),
        text_primary: @nb.Color::rgb(24, 40, 55),
        text_muted: @nb.Color::rgb(83, 101, 119),
        text_error: @nb.Color::rgb(179, 37, 54),
      }
    Dark =>
      {
        ..Theme::dark(),
        bg_surface: @nb.Color::rgb(16, 22, 31),
        bg_elevated: @nb.Color::rgb(26, 35, 47),
        bg_input: @nb.Color::rgb(20, 28, 39),
        border: @nb.Color::rgb(55, 70, 86),
        text_muted: @nb.Color::rgb(169, 186, 203),
        text_error: @nb.Color::rgb(255, 141, 150),
      }
  }
  let color = match (scheme, accent) {
    (Light, Teal) => @nb.Color::rgb(0, 107, 93)
    (Dark, Teal) => @nb.Color::rgb(98, 226, 202)
    (Light, Indigo) => @nb.Color::rgb(81, 69, 193)
    (Dark, Indigo) => @nb.Color::rgb(186, 182, 255)
  }
  let theme = {
    ..base,
    accent: color,
    focus_ring: color,
    bg_selected: mix_color(base.bg_elevated, color, 42),
    overlay_style: {
      ..base.overlay_style,
      caret_color: color,
      selection_bg: @nb.Color::rgba(color.r(), color.g(), color.b(), 64),
      underline_selected: color,
      underline_unselected: base.text_muted,
    },
  }
  match density {
    Regular => theme
    Compact =>
      {
        ..theme,
        padding_pt: 6.0,
        radius_pt: 6.0,
        font_size_pt: 13.0,
        row_h_pt: 24.0,
      }
  }
}

///|
pub fn Theme::space(self : Theme, step : Spacing) -> Float {
  self.padding_pt *
  (match step {
    Xs => 0.5
    Sm => 1.0
    Md => 1.5
    Lg => 2.0
    Xl => 3.0
  })
}

///|
#derive(Eq, Debug)
pub(all) enum BadgeTone {
  Neutral
  Highlight
  Negative
}

///|
/// A read-only status with a single accessible label. Include the outcome in the text.
pub fn[Msg] status_badge(
  label : String,
  tone : BadgeTone,
  theme : Theme,
) -> @element.Element[Msg] {
  let fg = match tone {
    Neutral => theme.text_muted
    Highlight => theme.accent
    Negative => theme.text_error
  }
  @element.div()
  .row()
  .ax(role=Status, label~)
  .align_items(Center)
  .gap(6.0)
  .padding_xy(theme.space(Sm), 0.0)
  .h_pt(theme.label_size_pt + theme.space(Md))
  .radius(12.0)
  .bg(mix_color(theme.bg_elevated, fg, 26))
  .children([
    @element.div().w_pt(6.0).h_pt(6.0).radius(3.0).bg(fg).ax_hidden(),
    @element.text(label, size_pt=theme.label_size_pt, color=fg, wrap=false).ax_hidden(),
  ])
}
