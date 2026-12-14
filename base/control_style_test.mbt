///|
fn control_dimensions(
  style : @base.ControlStyle,
) -> (Float, Float, Float, Float) {
  (style.height_pt, style.font_size_pt, style.padding_x_pt, style.radius_pt)
}

///|
test "control variants resolve theme colors and disabled foreground" {
  for scheme in [@base.Theme::light(), @base.Theme::dark()] {
    let custom = { ..scheme, accent: @nb.Color::rgb(180, 47, 90), }
    for theme in [scheme, custom] {
      let solid = theme.control_style(Solid)
      assert_eq(solid.background, Some(theme.accent))
      assert_eq(solid.foreground, theme.bg_surface)
      let outline = theme.control_style(Outline)
      assert_eq(outline.background, Some(theme.bg_elevated))
      for disabled in [false, true] {
        let ghost = theme.control_style(Ghost, disabled~)
        assert_eq(ghost.background, None)
        assert_eq(ghost.border, None)
      }
      for variant in [@base.ControlVariant::Solid, Outline, Ghost] {
        assert_eq(
          theme.control_style(variant, disabled=true).foreground,
          theme.text_disabled,
        )
      }
    }
  }
}

///|
test "control sizes have stable dimensions across themes and states" {
  let light = @base.Theme::light()
  let dark = @base.Theme::dark()
  let accent = @nb.Color::rgb(180, 47, 90)
  let themes = [light, dark, { ..light, accent, }, { ..dark, accent, }]
  let tall = { ..light, row_h_pt: 46.0, }
  for variant in [@base.ControlVariant::Solid, Outline, Ghost] {
    let small = light.control_style(variant, size=Small)
    let medium = light.control_style(variant, size=Medium)
    let large = light.control_style(variant, size=Large)
    assert_eq(small.height_pt, 30.0)
    assert_eq(medium.height_pt, 34.0)
    assert_eq(large.height_pt, 40.0)
    assert_eq(tall.control_style(variant, size=Small).height_pt, 30.0)
    assert_eq(tall.control_style(variant, size=Medium).height_pt, 46.0)
    assert_eq(tall.control_style(variant, size=Large).height_pt, 46.0)
    for theme in themes {
      assert_eq(
        control_dimensions(theme.control_style(variant)),
        control_dimensions(medium),
      )
      for
        (size, expected) in [
          (@base.ControlSize::Small, small),
          (Medium, medium),
          (Large, large),
        ] {
        for disabled in [false, true] {
          assert_eq(
            control_dimensions(theme.control_style(variant, size~, disabled~)),
            control_dimensions(expected),
          )
        }
      }
    }
  }
}
