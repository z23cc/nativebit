///|
#derive(Eq, Debug)
pub(all) enum ControlVariant {
  Outline
  Solid
  Ghost
}

///|
#derive(Eq, Debug)
pub(all) enum ControlSize {
  Small
  Medium
  Large
}

///|
/// Resolved appearance only. The headless control owns the behavior.
#derive(Eq, Debug)
pub struct ControlStyle {
  height_pt : Float
  font_size_pt : Float
  padding_x_pt : Float
  radius_pt : Float
  foreground : @nb.Color
  background : @nb.Color?
  border : @nb.Color?
  hover : @nb.Color
  active : @nb.Color
  focus : @nb.Color
  disabled : Bool
}

///|
pub fn Theme::control_style(
  self : Theme,
  variant : ControlVariant,
  size~ : ControlSize = Medium,
  disabled~ : Bool = false,
) -> ControlStyle {
  let (height_pt, font_size_pt, padding_x_pt) = match size {
    Small => (30.0F, self.font_size_pt.min(13.0), self.padding_pt)
    Medium => (control_row_height(self), self.font_size_pt, self.space(Md))
    Large =>
      (control_row_height(self).max(40.0), self.font_size_pt, self.space(Lg))
  }
  let (background, border) = match (variant, disabled) {
    (Ghost, _) => (None, None)
    (_, true) => (Some(self.bg_input), Some(self.border))
    (Solid, false) => (Some(self.accent), Some(self.accent))
    (Outline, false) => (Some(self.bg_elevated), Some(self.border))
  }
  let solid = variant == Solid && !disabled
  {
    height_pt,
    font_size_pt,
    padding_x_pt,
    radius_pt: self.radius_pt,
    foreground: if disabled {
      self.text_disabled
    } else if solid {
      self.bg_surface
    } else {
      self.text_primary
    },
    background,
    border,
    hover: if solid {
      mix_color(self.accent, self.text_primary, 40)
    } else {
      self.bg_hover
    },
    active: if solid {
      mix_color(self.accent, self.text_primary, 72)
    } else {
      self.bg_active
    },
    focus: self.focus_ring,
    disabled,
  }
}

///|
fn[Msg] ControlStyle::interaction(
  self : ControlStyle,
  el : @element.Element[Msg],
  offset : Float,
) -> @element.Element[Msg] {
  if self.disabled {
    return el
  }
  // State patches resolve first-match per property.
  el
  .focus_outline(2.0, self.focus, offset_pt=offset)
  .active_bg(self.active)
  .hover_bg(self.hover)
}

///|
/// Empty horizontal surface. Supply decorative children, then attach control semantics.
pub fn[Msg] ControlStyle::surface(self : ControlStyle) -> @element.Element[Msg] {
  let el = @element.div()
    .row()
    .h_pt(self.height_pt)
    .flex_shrink(0.0)
    .padding_xy(self.padding_x_pt, 0.0)
    .align_items(Center)
    .justify_content(Center)
    .radius(self.radius_pt)
  if self.background is Some(bg) {
    ignore(el.bg(bg))
  }
  if self.border is Some(color) {
    ignore(el.border(1.0, color))
  }
  self.interaction(el, 2.0)
}
