///|
test "spacing wire extension, inheritance, explicit zero and shape cache" {
  let style = ten_pt().with_format(letter_spacing=2)
  let scaled = TextRun::new(0, 1, scale=2)
  assert_eq(StyledText::new("abc", ten_pt(), -1, runs=[scaled]).packed(), [
    0U, 0U, 0U, 1U, 0U, 0x40000000U, 0U,
  ])
  let runs = [scaled, TextRun::new(1, 2, letter_spacing=0)]
  assert_eq(StyledText::new("abc", style, -1, runs~).packed(), [
    64U, 0U, 0x40000000U, 0U, 1U, 0U, 0x40000000U, 0U, 0x40800000U, 1U, 2U, 0U, 0x3F800000U,
    0U, 0U,
  ])
  let port = StylePort::new()
  let (scene, id) = style_scene("abc", style.with_runs(runs))
  style_frame(scene, port)
  assert_eq(scene.shaped_of(id).unwrap().width_pt, 30.0)
  assert_true(scene.set_text_style(id, style.with_format(letter_spacing=1)))
  style_frame(scene, port)
  assert_eq(scene.shaped_of(id).unwrap().width_pt, 27.0)
  assert_true(
    scene.set_text_runs(
      id,
      Some([scaled, TextRun::new(1, 2, letter_spacing=3)]),
    ),
  )
  style_frame(scene, port)
  assert_eq(scene.shaped_of(id).unwrap().width_pt, 30.0)
  assert_eq(port.reuse, [Some(0U), Some(0U), Some(0U)])
}

///|
test "letter spacing stays on the final cluster in wraps, ranges and cuts" {
  let style = ten_pt().with_format(letter_spacing=2)
  for
    (text, w) in [
      ("é", (8.0 : Float)),
      ("👩‍💻", (12.0 : Float)),
      ("🇮🇹", (12.0 : Float)),
      ("👍🏽", (12.0 : Float)),
    ] {
    let port = DeterministicMetricsShaper::new()
    let sp = TextLayoutPort::shape_styled(
      port,
      StyledText::new(text + "x", style, w),
    )
    let n = text.length()
    assert_eq(sp.lines.length(), 2)
    assert_eq(sp.lines[0].utf16_len, n)
    assert_eq(sp.lines[0].width_pt, w)
    assert_eq(port.caret_x_for_utf16(sp.shape_id, 0, n), Some(w))
    assert_eq(port.utf16_for_x(sp.shape_id, 0, w - 1), Some(n))
    assert_eq(
      TextLayoutPort::line_spans(port, SpanQuery::new(sp.shape_id, 0, 0, n)),
      [(0.0, w)],
    )
  }
  let cut = styled_shape(
    "abc",
    ten_pt(wrap=false).with_format(letter_spacing=2, ellipsis=true),
    16,
  )
  assert_eq(cut.lines[0].cut, Dotted)
  assert_eq(cut.lines[0].utf16_len, 1)
  assert_eq(cut.width_pt, 16.0)
}

///|
test "spaced RTL coordinates advance to the left" {
  let port = DeterministicMetricsShaper::new()
  let sp = TextLayoutPort::shape_styled(
    port,
    StyledText::new("אב", ten_pt().with_format(letter_spacing=2), -1),
  )
  assert_eq(port.caret_x_for_utf16(sp.shape_id, 0, 0), Some(16.0))
  assert_eq(port.utf16_for_x(sp.shape_id, 0, 1), Some(2))
  assert_eq(port.glyph_utf16_for_x(sp.shape_id, 0, 1), Some(1))
  assert_eq(
    TextLayoutPort::line_spans(port, SpanQuery::new(sp.shape_id, 0, 0, 1)),
    [(8.0, 16.0)],
  )
}

///|
test "background and underline cover each spaced cell through a soft wrap" {
  let bg = @nb.Color::rgb(10, 20, 30)
  for (spacing, width) in [((2.0 : Float), (16.0 : Float)), (-1.0, 10.0)] {
    let style = ten_pt().with_runs([
      TextRun::new(0, 3, background=bg, underline=true, letter_spacing=spacing),
    ])
    let (scene, id) = style_scene("abc", style, w=width)
    scene.layout(100, 100, DeterministicMetricsShaper::new())
    let runs = scene.text_styles[id.idx].format.runs.unwrap()
    assert_eq(runs.below.map(q => q.rect.w), [width, width / 2])
    assert_eq(runs.above.map(q => q.rect.w), [width, width / 2])
  }
}

///|
test "joining stretches override spacing without losing scale, face or color" {
  let style = ten_pt().with_format(letter_spacing=2)
  for
    word in ["سلام", "ܫܠܡܐ", "ߒߞߏ", "ᠮᠣᠩᠭᠣᠯ", "𞤀𞤣"] {
    let words = StyledText::new("a" + word + "b", style, -1).packed()
    assert_eq(words, [
      64U,
      0U,
      0x40000000U,
      1U,
      (1 + word.length()).reinterpret_as_uint(),
      0U,
      0x3F800000U,
      0U,
      0U,
    ])
  }
  let run = TextRun::new(
    0,
    4,
    scale=2,
    weight=Bold,
    color=@nb.Color::rgb(1, 2, 3),
  )
  let words = StyledText::new("aلاب", style, -1, runs=[run]).packed()
  assert_eq(words, [
    64U,
    0U,
    0x40000000U,
    0U,
    1U,
    19U,
    0x40000000U,
    run.ink.0,
    0x40800000U,
    1U,
    4U,
    19U,
    0x40000000U,
    run.ink.0,
    0U,
  ])
}
