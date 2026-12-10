///|
/// Pure-value design tokens shared across all `base/` primitives (`docs/phase2-batch2-spec.md` §2.4–§2.5).
/// Zero closures, zero hidden state; hot-swapping `Theme` in `UiState` incurs 0 layout runs when metrics match.
#derive(Eq, Debug)
pub(all) struct Theme {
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
  overlay_style : @engine.TextOverlayStyle
  font_size_pt : Float
  label_size_pt : Float
  row_h_pt : Double
  radius_pt : Float
  padding_pt : Float
}

///|
pub fn Theme::dark() -> Theme {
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
    overlay_style: @engine.TextOverlayStyle::default(),
    font_size_pt: 14.0,
    label_size_pt: 12.0,
    row_h_pt: 28.0,
    radius_pt: 8.0,
    padding_pt: 8.0,
  }
}

///|
pub fn Theme::light() -> Theme {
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
    overlay_style: {
      ..@engine.TextOverlayStyle::default(),
      caret_color: @nb.Color::rgb(15, 23, 42),
      selection_bg: @nb.Color::rgba(37, 99, 235, 64),
    },
    font_size_pt: 14.0,
    label_size_pt: 12.0,
    row_h_pt: 28.0,
    radius_pt: 8.0,
    padding_pt: 8.0,
  }
}
