///|
fn p51_layout(theme : @base.Theme) -> ControlsHarness[Unit, Unit] raise {
  let app : @element.App[Unit, Unit] = {
    update: fn(_, _) { () },
    view: fn(_) {
      let row = @base.row(
        [
          @element.div().key_str("p51-left").w_pt(30.0).h_pt(26.0),
          @base.divider(theme, vertical=true).key_str("p51-vertical"),
          @base.spacer().key_str("p51-spacer"),
          @element.div().key_str("p51-right").w_pt(20.0),
        ],
        gap=5.0,
      ).key_str("p51-row")
      @base.column(
        [
          row,
          @base.divider(theme).key_str("p51-horizontal"),
          @base.button("Primary", (), theme, p51_button_key, primary=true),
          @base.button("Secondary", (), theme, p51_other_key),
          @base.button("Sized", (), theme, p51_disabled_key, disabled=true)
          .w_pt(83.0)
          .h_pt(41.0),
          @element.div()
          .key_str("p51-padding")
          .col()
          .w_pt(80.0)
          .h_pt(30.0)
          .padding_xy(13.0, 7.0)
          .child(@element.div().key_str("p51-padded-child").flex_grow(1.0)),
        ],
        gap=7.0,
      ).w_pt(180.0)
    },
    on_host: fn(_) { None },
  }
  ControlsHarness::new(app, ())
}

///|
test "5.1A row, column, spacer, dividers, button sizing and XY padding" {
  for theme in [@base.Theme::dark(), @base.Theme::light()] {
    let h = p51_layout(theme)
    let row = h.rect(@element.hash_key_str("p51-row"))
    let left = h.rect(@element.hash_key_str("p51-left"))
    let vertical_key = @element.hash_key_str("p51-vertical")
    let vertical = h.rect(vertical_key)
    let spacer = h.rect(@element.hash_key_str("p51-spacer"))
    let right = h.rect(@element.hash_key_str("p51-right"))
    let horizontal_key = @element.hash_key_str("p51-horizontal")
    let horizontal = h.rect(horizontal_key)
    assert_eq(row.h, 26.0)
    assert_eq(vertical.w, 1.0)
    assert_eq(vertical.h, row.h)
    assert_eq(vertical.y, row.y)
    assert_eq(vertical.x - (left.x + left.w), 5.0)
    assert_eq(spacer.x - (vertical.x + vertical.w), 5.0)
    assert_eq(right.x - (spacer.x + spacer.w), 5.0)
    assert_eq(spacer.w, 114.0)
    assert_eq(right.x + right.w, row.x + row.w)
    assert_eq(horizontal.y - (row.y + row.h), 7.0)
    assert_eq(horizontal.w, row.w)
    assert_eq(horizontal.h, 1.0)
    for key in [vertical_key, horizontal_key] {
      assert_eq(
        h.rt.scene().resolved_paint(h.id(key)).unwrap().bg,
        theme.border,
      )
    }

    let primary = h.rect(p51_button_key)
    assert_eq(primary.y - (horizontal.y + horizontal.h), 7.0)
    assert_eq(primary.h, 34.0)
    assert_eq(h.rect(p51_other_key).h, 34.0)
    let sized = h.rect(p51_disabled_key)
    assert_eq(sized.w, 83.0)
    assert_eq(sized.h, 41.0)
    let padding = h.rect(@element.hash_key_str("p51-padding"))
    let child = h.rect(@element.hash_key_str("p51-padded-child"))
    assert_eq(child.x - padding.x, 13.0)
    assert_eq(child.y - padding.y, 7.0)
    assert_eq(padding.x + padding.w - (child.x + child.w), 13.0)
    assert_eq(padding.y + padding.h - (child.y + child.h), 7.0)
  }
}

///|
fn p51_linear_srgb(channel : Int32) -> Double {
  let srgb = channel.to_double() / 255.0
  if srgb <= 0.04045 {
    srgb / 12.92
  } else {
    @math.pow((srgb + 0.055) / 1.055, 2.4)
  }
}

///|
fn p51_luminance(color : @nb.Color) -> Double {
  0.2126 * p51_linear_srgb(color.r()) +
  0.7152 * p51_linear_srgb(color.g()) +
  0.0722 * p51_linear_srgb(color.b())
}

///|
fn p51_assert_contrast(
  fg : @nb.Color,
  bg : @nb.Color,
  context : String,
) -> Unit raise {
  assert_eq(fg.a(), 255)
  assert_eq(bg.a(), 255)
  let a = p51_luminance(fg)
  let b = p51_luminance(bg)
  let ratio = (a.max(b) + 0.05) / (a.min(b) + 0.05)
  if ratio < 4.5 {
    fail("\{context} contrast is \{ratio}:1, expected at least 4.5:1")
  }
}

///|
test "5.1A active paint takes precedence over hover and button contrast meets WCAG AA" {
  let themes = [("dark", @base.Theme::dark()), ("light", @base.Theme::light())]
  for theme_case in themes {
    let (theme_name, theme) = theme_case
    let h = p51_layout(theme)
    let scene = h.rt.scene()
    let primary = h.id(p51_button_key)
    let secondary = h.id(p51_other_key)
    let disabled = h.id(p51_disabled_key)
    let (_, primary_text) = scene
      .text_of(scene.children_ids(primary)[0])
      .unwrap()
    let (_, secondary_text) = scene
      .text_of(scene.children_ids(secondary)[0])
      .unwrap()
    let (_, disabled_text) = scene
      .text_of(scene.children_ids(disabled)[0])
      .unwrap()

    let resting = scene.resolved_paint(primary).unwrap().bg
    let secondary_bg = scene.resolved_paint(secondary).unwrap().bg
    assert_eq(primary_text.color, theme.bg_surface)
    assert_eq(resting, theme.accent)
    assert_eq(secondary_text.color, theme.text_primary)
    assert_eq(secondary_bg, theme.bg_elevated)
    assert_eq(disabled_text.color, theme.text_disabled)
    p51_assert_contrast(primary_text.color, resting, "\{theme_name} primary")
    p51_assert_contrast(
      secondary_text.color,
      secondary_bg,
      "\{theme_name} secondary",
    )

    h.frame([h.pointer_event(p51_button_key, Move)])
    let hover = scene.resolved_paint(primary).unwrap().bg
    assert_true(hover != resting)
    p51_assert_contrast(
      primary_text.color,
      hover,
      "\{theme_name} primary hover",
    )
    h.frame([h.pointer_event(p51_button_key, Down)])
    let active = scene.resolved_paint(primary).unwrap().bg
    let primary_mask = scene.node_state_mask(primary)
    assert_true(primary_mask.contains(@engine.StateMask::hover()))
    assert_true(primary_mask.contains(@engine.StateMask::active()))
    assert_true(active != resting && active != hover)
    p51_assert_contrast(
      primary_text.color,
      active,
      "\{theme_name} primary active",
    )
    h.frame([h.pointer_event(p51_button_key, Up)])

    h.frame([h.pointer_event(p51_other_key, Move)])
    assert_eq(scene.resolved_paint(secondary).unwrap().bg, theme.bg_hover)
    h.frame([h.pointer_event(p51_other_key, Down)])
    let secondary_mask = scene.node_state_mask(secondary)
    assert_true(secondary_mask.contains(@engine.StateMask::hover()))
    assert_true(secondary_mask.contains(@engine.StateMask::active()))
    assert_eq(scene.resolved_paint(secondary).unwrap().bg, theme.bg_active)
  }
}
