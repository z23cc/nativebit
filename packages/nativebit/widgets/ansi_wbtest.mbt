///|
test "ANSI overrides snapshot their indices and fall back to the theme" {
  let p = Palette::light()
  let ink = @nb.Color::rgb(0, 22, 77)
  let paper = @nb.Color::rgb(255, 250, 245)
  let indices = [ink]
  let palette = AnsiPalette::new(indexed=indices, background=paper)
  indices.clear()
  let b = @terminal.LogBuffer::new()
  b.append_text("\u001b[30ma\u001b[31mb")
  let line = b.line(0).unwrap()
  let runs = log_runs(line, "", p, palette~)
  assert_true(runs[0].color() == Some(ink))
  assert_true(runs[0].background == paper)
  assert_true(runs[1].color() == Some(readable(p.text_error, paper)))
}
