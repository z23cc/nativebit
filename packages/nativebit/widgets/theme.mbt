///|
/// The colours of a theme. Swapping a `Palette` in `Ui` repaints every control and
/// never changes a measurement.
#derive(Eq, Debug)
pub(all) struct Palette {
  bg_surface : @nb.Color
  bg_elevated : @nb.Color
  bg_input : @nb.Color
  bg_hover : @nb.Color
  bg_active : @nb.Color
  bg_selected : @nb.Color
  border : @nb.Color
  border_error : @nb.Color
  focus_ring : @nb.Color
  text_primary : @nb.Color
  text_muted : @nb.Color
  text_disabled : @nb.Color
  text_error : @nb.Color
  accent : @nb.Color
  success : @nb.Color
  warning : @nb.Color
  info : @nb.Color
}

///|
/// The sizes of a theme. Changing `Metrics` is a layout change by design.
#derive(Eq, Debug)
pub(all) struct Metrics {
  font_size_pt : Float
  label_size_pt : Float
  row_h_pt : Double
  radius_pt : Float
  padding_pt : Float
}

///|
pub fn Palette::dark() -> Palette {
  {
    bg_surface: @nb.Color::rgb(15, 23, 42),
    bg_elevated: @nb.Color::rgb(30, 41, 59),
    bg_input: @nb.Color::rgb(22, 30, 46),
    bg_hover: @nb.Color::rgb(51, 65, 85),
    bg_active: @nb.Color::rgb(71, 85, 105),
    bg_selected: @nb.Color::rgb(37, 99, 235),
    border: @nb.Color::rgb(51, 65, 85),
    border_error: @nb.Color::rgb(239, 68, 68),
    focus_ring: @nb.Color::rgb(96, 165, 250),
    text_primary: @nb.Color::rgb(241, 245, 249),
    text_muted: @nb.Color::rgb(148, 163, 184),
    text_disabled: @nb.Color::rgb(100, 116, 139),
    text_error: @nb.Color::rgb(248, 113, 113),
    accent: @nb.Color::rgb(59, 130, 246),
    success: @nb.Color::rgb(74, 222, 128),
    warning: @nb.Color::rgb(251, 191, 36),
    info: @nb.Color::rgb(56, 189, 248),
  }
}

///|
pub fn Palette::light() -> Palette {
  {
    bg_surface: @nb.Color::rgb(248, 250, 252),
    bg_elevated: @nb.Color::rgb(255, 255, 255),
    bg_input: @nb.Color::rgb(241, 245, 249),
    bg_hover: @nb.Color::rgb(226, 232, 240),
    bg_active: @nb.Color::rgb(203, 213, 225),
    bg_selected: @nb.Color::rgb(37, 99, 235),
    border: @nb.Color::rgb(203, 213, 225),
    border_error: @nb.Color::rgb(220, 38, 38),
    focus_ring: @nb.Color::rgb(37, 99, 235),
    text_primary: @nb.Color::rgb(15, 23, 42),
    text_muted: @nb.Color::rgb(100, 116, 139),
    text_disabled: @nb.Color::rgb(148, 163, 184),
    text_error: @nb.Color::rgb(220, 38, 38),
    accent: @nb.Color::rgb(37, 99, 235),
    success: @nb.Color::rgb(21, 128, 61),
    warning: @nb.Color::rgb(180, 83, 9),
    info: @nb.Color::rgb(3, 105, 161),
  }
}

///|
pub fn Metrics::regular() -> Metrics {
  {
    font_size_pt: 14.0,
    label_size_pt: 12.0,
    row_h_pt: 28.0,
    radius_pt: 8.0,
    padding_pt: 8.0,
  }
}

///|
pub fn Metrics::compact() -> Metrics {
  {
    font_size_pt: 13.0,
    label_size_pt: 12.0,
    row_h_pt: 24.0,
    radius_pt: 6.0,
    padding_pt: 6.0,
  }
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
pub fn Metrics::space(self : Metrics, step : Spacing) -> Float {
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
/// The height of a button, a check row or a tab strip: `max(34, row_h_pt)`.
pub fn Metrics::control_h(self : Metrics) -> Float {
  let h = Float::from_double(self.row_h_pt)
  if h > 34.0 {
    h
  } else {
    34.0
  }
}

///|
pub fn mix_color(a : @nb.Color, b : @nb.Color, t_256 : Int32) -> @nb.Color {
  let lerp = fn(x : Int32, y : Int32) { x + (y - x) * t_256 / 256 }
  @nb.Color::rgba(
    lerp(a.r(), b.r()),
    lerp(a.g(), b.g()),
    lerp(a.b(), b.b()),
    lerp(a.a(), b.a()),
  )
}

///|
/// The text colour for a row filled with `bg_selected`. A theme may set that to a pale tint, to a
/// strong colour or to a translucent one, which the row shows over `under`, so this is the primary
/// text or the surface, whichever stands out more from what is seen.
pub fn Palette::text_selected(
  self : Palette,
  under~ : @nb.Color = self.bg_surface,
) -> @nb.Color {
  // Squares stand in for the sRGB curve: the two candidates are far apart.
  let light = (c : @nb.Color) => {
    let part = (v : Int32, w : Float) => {
      let x = Float::from_int(v) / 255.0
      x * x * w
    }
    part(c.r(), 0.2126) + part(c.g(), 0.7152) + part(c.b(), 0.0722) + 0.05
  }
  let bg = self.bg_selected
  let fill = light(
    mix_color(under, @nb.Color::rgb(bg.r(), bg.g(), bg.b()), bg.a() * 256 / 255),
  )
  let contrast = (c : @nb.Color) => {
    let l = light(c)
    l.max(fill) / l.min(fill)
  }
  if contrast(self.text_primary) >= contrast(self.bg_surface) {
    self.text_primary
  } else {
    self.bg_surface
  }
}

///|
#derive(Eq, Debug)
pub(all) enum ControlVariant {
  Outline
  Solid
  Ghost
  /// A light tint of the tone, without a border.
  Soft
}

///|
/// What a colour says. `Accent` is the default action; on `Outline` and `Ghost`
/// controls it keeps the primary text colour.
#derive(Eq, Debug)
pub(all) enum Tone {
  Accent
  Neutral
  Success
  Warning
  Danger
  Info
}

///|
/// The strong colour of `tone`: the fill of a `Solid` control, text and marks elsewhere.
pub fn Palette::tone(self : Palette, tone : Tone) -> @nb.Color {
  match tone {
    Accent => self.accent
    Neutral => self.text_primary
    Success => self.success
    Warning => self.warning
    Danger => self.text_error
    Info => self.info
  }
}

///|
/// `tone` for text. The strong colour alone falls under a contrast of 4.5:1 on its own tint.
pub fn Palette::tone_text(self : Palette, tone : Tone) -> @nb.Color {
  mix_color(self.tone(tone), self.text_primary, 96)
}

///|
/// A tint of `tone` that primary text and `tone_text` stay readable on.
pub fn Palette::tone_soft(self : Palette, tone : Tone) -> @nb.Color {
  mix_color(self.bg_elevated, self.tone(tone), 28)
}

///|
/// The fill behind selected read-only text. It lets the surface through, so text keeps its own
/// color on it in light and dark. Hosts that blend in linear light show the same share of the
/// accent far brighter on a dark surface, where links in the accent would drown in it.
pub fn Palette::selection(self : Palette) -> @nb.Color {
  let dark = self.text_primary.g() > self.bg_surface.g()
  self.accent.with_opacity(if dark { 0.18 } else { 0.3 })
}

///|
/// Resolved appearance of a control surface. Behaviour is the control's.
#derive(Eq, Debug)
pub struct ControlStyle {
  foreground : @nb.Color
  background : @nb.Color?
  border : @nb.Color?
  hover : @nb.Color
  active : @nb.Color
  focus : @nb.Color
  disabled : Bool
}

///|
pub fn Palette::control_style(
  self : Palette,
  variant : ControlVariant,
  disabled~ : Bool = false,
  tone~ : Tone = Accent,
) -> ControlStyle {
  let strong = self.tone(tone)
  let (background, border) = match (variant, disabled) {
    (Ghost, _) => (None, None)
    (Soft, true) => (Some(self.bg_input), None)
    (_, true) => (Some(self.bg_input), Some(self.border))
    (Solid, false) => (Some(strong), Some(strong))
    (Soft, false) => (Some(self.tone_soft(tone)), None)
    (Outline, false) => (Some(self.bg_elevated), Some(self.border))
  }
  // A neutral solid is already the primary text colour, so it moves toward the surface.
  let toward = if tone is Neutral { self.bg_surface } else { self.text_primary }
  let (hover, active) = match (variant, disabled) {
    (Solid, false) =>
      (mix_color(strong, toward, 40), mix_color(strong, toward, 72))
    (Soft, false) =>
      (
        mix_color(self.bg_elevated, strong, 40),
        mix_color(self.bg_elevated, strong, 56),
      )
    _ => (self.bg_hover, self.bg_active)
  }
  {
    foreground: if disabled {
      self.text_disabled
    } else {
      match (variant, tone) {
        (Solid, _) => self.bg_surface
        (Outline | Ghost, Accent) => self.text_primary
        _ => self.tone_text(tone)
      }
    },
    background,
    border,
    hover,
    active,
    focus: self.focus_ring,
    disabled,
  }
}

///|
/// The paint of the surface, with its border colour. The border width is a layout input.
pub fn ControlStyle::paint(
  self : ControlStyle,
  radius : Float,
) -> @engine.PaintStyle {
  let base = @engine.PaintStyle::default()
  {
    ..base,
    bg: match self.background {
      Some(c) => c
      None => base.bg
    },
    border_color: match self.border {
      Some(c) => c
      None => base.border_color
    },
    radius: @nb.Corners::all(radius),
  }
}

///|
/// Hover, active and focus-visible deltas. A disabled control has none. State patches
/// resolve first-match per property, so Active precedes Hover.
pub fn ControlStyle::deltas(
  self : ControlStyle,
  offset : Float,
) -> Array[@engine.StateDelta] {
  if self.disabled {
    return []
  }
  [
    {
      mask: @engine.StateMask::focus_visible(),
      patch: @engine.patch().outline(2.0, self.focus, offset_pt=offset),
    },
    {
      mask: @engine.StateMask::active(),
      patch: @engine.patch().bg(self.active),
    },
    { mask: @engine.StateMask::hover(), patch: @engine.patch().bg(self.hover), },
  ]
}
