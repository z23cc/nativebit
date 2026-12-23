///|
fn assert_contrast(
  fg : @nb.Color,
  bg : @nb.Color,
  label : String,
) -> Unit raise {
  assert_eq((fg.a(), bg.a()), (255, 255))
  let a = overlay_luminance(fg)
  let b = overlay_luminance(bg)
  let ratio = (a.max(b) + 0.05) / (a.min(b) + 0.05)
  assert_true(ratio >= 4.5, msg="\{label} contrast = \{ratio}:1")
}

///|
test "table headers and button tones meet 4.5 contrast on both palettes including hover and active fills" {
  let tones : Array[(String, @widgets.Tone)] = [
    ("Accent", Accent),
    ("Neutral", Neutral),
    ("Success", Success),
    ("Warning", Warning),
    ("Danger", Danger),
    ("Info", Info),
  ]
  let variants : Array[(String, @widgets.ControlVariant)] = [
    ("Solid", Solid),
    ("Soft", Soft),
    ("Outline", Outline),
    ("Ghost", Ghost),
  ]
  for
    theme in [
      ("light", @widgets.Palette::light()),
      ("dark", @widgets.Palette::dark()),
    ] {
    let (name, palette) = theme
    let demo = fx(palette~)
    let table = demo.ui.table(
      demo.scope,
      demo.root,
      30UL,
      [{ title: "Header", width: Share(1.0), align: Start, }],
      0,
      (_, _) => "",
    )
    demo.frame()
    let scene = demo.scene()
    let header = scene.children_ids(scene.children_ids(table.id())[0])[0]
    let (_, style) = scene.text_of(scene.children_ids(header)[0]).unwrap()
    assert_contrast(
      style.color,
      scene.resolved_paint(header).unwrap().bg,
      name + " table header",
    )
    for item in tones {
      let (color, tone) = item
      let label = "\{name} \{color}"
      let text = palette.tone_text(tone)
      let tint = palette.tone_soft(tone)
      assert_contrast(text, tint, "\{label} tint")
      assert_contrast(text, palette.bg_elevated, "\{label} elevated")
      assert_contrast(text, palette.bg_surface, "\{label} surface")
      assert_contrast(palette.text_primary, tint, "\{label} body")
      let f = fx(palette~)
      for i, entry in variants {
        let (face, variant) = entry
        f.ui.button(
          f.scope,
          f.root,
          i.to_uint64() + 10UL,
          () => face,
          () => (),
          variant~,
          tone~,
        )
        |> ignore
      }
      f.frame()
      for i, entry in variants {
        let (face, variant) = entry
        let key = i.to_uint64() + 10UL
        let style = palette.control_style(variant, tone~)
        let id = f.scene().find_unique_by_key(key)
        let (_, actual) = f
          .scene()
          .text_of(f.scene().children_ids(id)[0])
          .unwrap()
        assert_eq(actual.color, style.foreground)
        let bg = style.background.unwrap_or(palette.bg_surface)
        if !(variant is Ghost) {
          assert_eq(f.scene().resolved_paint(id).unwrap().bg, bg)
        }
        assert_contrast(actual.color, bg, "\{label} \{face}")
        if variant is Soft {
          assert_eq(actual.color, text)
          assert_eq(bg, tint)
        }
        if variant is (Solid | Soft) {
          assert_contrast(actual.color, style.hover, "\{label} \{face} hover")
          assert_contrast(actual.color, style.active, "\{label} \{face} active")
        }
      }
    }
  }
}
