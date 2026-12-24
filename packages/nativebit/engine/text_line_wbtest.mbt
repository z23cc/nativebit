///|
test "patterned text lines are paint only, clip their last segment and share a budget" {
  let ink = @nb.Color::rgb(10, 20, 30)
  let clear = @nb.Color::transparent()
  for
    (kind, n) in [(Solid, 1), (Double, 2), (Wavy, 4), (Dashed, 2), (Dotted, 4)] {
    let run = TextRun::new(0, 4)
      .with_underline(kind, thickness=2, color=ink)
      .with_strikethrough(kind, thickness=1, color=clear)
    let out = []
    let left = push_line(out, 0, 13, 0, 1, clear, run.under, 10)
    assert_eq(out.length(), n)
    assert_true(
      out.all(q => q.color == ink && q.rect.h == 2 && q.rect.x + q.rect.w <= 13),
    )
    assert_true(run.underline() && run.strikethrough())
    assert_eq(push_line(out, 0, 13, 0, 1, clear, run.through, left), left)
    assert_eq(out.length(), n)
    assert_eq(
      StyledText::new("test", TextStyle::default(), -1, runs=[run]).packed(),
      [0U, 0U],
    )
  }
  let out = []
  let tiny = TextRun::new(0, 1).with_underline(Wavy, thickness=0.0F / 0.0F)
  assert_eq(push_line(out, 0, 1000000000, 0, 1, ink, tiny.under, 5), 0)
  assert_eq(out.length(), 5)
  assert_eq(out.map(q => q.rect.y), [0, 1, 0, 1, 0])
}

///|
test "changing only the two lines reuses the shape and keeps their colors separate" {
  let port = StylePort::new()
  let (scene, id) = style_scene(
    "word",
    TextStyle::default().with_runs([TextRun::new(0, 4, underline=true)]),
  )
  style_frame(scene, port)
  let red = @nb.Color::rgb(255, 0, 0)
  let blue = @nb.Color::rgb(0, 0, 255)
  let run = TextRun::new(0, 4)
    .with_underline(Double, color=blue, thickness=2)
    .with_strikethrough(Solid, color=red, thickness=1)
  assert_true(scene.set_text_runs(id, Some([run])))
  style_frame(scene, port)
  assert_eq(port.ids.length(), 1)
  let lines = scene.text_styles[id.idx].format.runs.unwrap().above
  assert_eq(lines.map(q => q.color), [blue, blue, red])
  assert_eq(lines.map(q => q.rect.h), [2, 2, 1])
  assert_true(
    lines[2].rect.y < lines[0].rect.y && lines[0].rect.y < lines[1].rect.y,
  )
}
