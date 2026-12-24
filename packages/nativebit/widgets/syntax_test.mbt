///|
test "syntax colors meet contrast in both themes and markdown offsets use UTF-16" {
  let f = fx()
  let render = f.ui.syntax(@grammars.auto).markdown()
  for p in [@widgets.Palette::dark(), @widgets.Palette::light()] {
    let colors = []
    for
      (language, code) in [
        ("js", "😀\nconst Foo = a.call(123) + true // note\n'hi' + a.value"),
        ("html", "<p>"),
      ] {
      let runs = render({ language, code, open: false, }, p)
      if language == "js" {
        assert_eq(runs[0].start, 3)
      }
      for run in runs {
        let ink = run.color().unwrap()
        assert_contrast(ink, p.bg_input, language)
        if !colors.contains(ink) {
          colors.push(ink)
        }
      }
    }
    assert_eq(colors.length(), 9)
  }
}
