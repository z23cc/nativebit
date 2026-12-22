///|
/// A complete theme snapshot. Widgets subscribe to colours and geometry separately.
#derive(Eq, Debug)
pub(all) struct Theme {
  palette : Palette
  metrics : Metrics
}

///|
pub fn Theme::new(palette : Palette, metrics : Metrics) -> Theme {
  { palette, metrics, }
}

///|
/// Read both channels when deriving a child theme. In layout code read only metrics.
pub fn Ui::theme(self : Ui) -> Theme {
  Theme::new(self.palette.get(), self.metrics.get())
}

///|
pub fn Ui::set_theme(self : Ui, theme : Theme) -> Unit {
  self.driver
  .graph()
  .batch(() => {
    self.set_palette(theme.palette)
    self.set_metrics(theme.metrics)
  })
}

///|
/// Mount a reactive override in a child scope of this UI. Keys and focus still
/// belong to the same scene. Disposing the scope drops the override.
pub fn Ui::with_theme(
  self : Ui,
  scope : @signal.Scope,
  theme : () -> Theme,
) -> Ui {
  let child = {
    ..self,
    palette: scope.signal(self.palette.peek()),
    metrics: scope.signal(self.metrics.peek()),
  }
  scope.effect(() => child.set_theme(theme()))
  child
}

///|
/// Large controls and rows for touch input.
pub fn Metrics::touch() -> Metrics {
  {
    font_size_pt: 16.0,
    label_size_pt: 14.0,
    row_h_pt: 44.0,
    radius_pt: 10.0,
    padding_pt: 10.0,
  }
}

///|
#derive(Eq, Debug)
pub(all) enum Radius {
  Square
  Sm
  Md
  Lg
  Pill
}

///|
pub fn Metrics::radius(self : Metrics, step : Radius) -> Float {
  match step {
    Square => 0.0
    Sm => self.radius_pt * 0.5
    Md => self.radius_pt
    Lg => self.radius_pt * 1.5
    Pill => self.control_h() * 0.5
  }
}

///|
/// The same inset surrounds the track and offsets its outside corners.
fn Metrics::track_inset(self : Metrics) -> Float {
  self.space(Sm) * 0.375
}

///|
/// Input surfaces share the button state order while keeping their own fill.
pub fn Palette::input_style(
  self : Palette,
  disabled~ : Bool = false,
  invalid~ : Bool = false,
) -> ControlStyle {
  {
    ..self.control_style(Outline, disabled~),
    background: Some(self.bg_input),
    border: Some(if invalid { self.border_error } else { self.border }),
  }
}
