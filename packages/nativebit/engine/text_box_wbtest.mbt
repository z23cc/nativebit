///|
test "only the tallest part above and below the baseline moves later lines" {
  for pitch in [(0.0 : Float), 2.0] {
    let style = { ..TextStyle::default(), font_size_pt: 10.0, }.with_format(
      line_height=pitch,
    )
    let (s, id) = style_scene("\u{FFFC}\u{FFFC}\nx", style)
    let p = StylePort::new()
    let shape = fn(a, d) raise {
      let runs = [
        TextRun::inline_box(0, 16, a, 1),
        TextRun::inline_box(1, 8, 2, d),
      ]
      s.set_text_runs(id, Some(runs)) |> ignore
      style_frame(s, p)
      s.shaped_of(id).unwrap()
    }
    let small = shape(3, 1)
    assert_eq(small.height_pt, if pitch == 0 { 24.0 } else { 40.0 })
    let (up, shift) : (Float, Float) = if pitch == 0 {
      (12, 22)
    } else {
      (7, 12)
    }
    assert_eq(shape(20, 1).height_pt, small.height_pt + up)
    let tall = shape(20, 12)
    let line = tall.lines[0]
    assert_eq(
      (line.ascent_pt, line.descent_pt, line.baseline_y_pt),
      (20, 12, 20),
    )
    assert_eq(tall.height_pt, small.height_pt + shift)
    assert_eq(tall.lines[1].baseline_y_pt, small.lines[1].baseline_y_pt + shift)
    assert_eq(shape(20, 12).shape_id, tall.shape_id)
    assert_eq(p.ids.length(), 3)
  }
}

///|
test "box dimensions stay finite and even zero width reserves a caret step" {
  let nan : Float = 0.0 / 0.0
  for
    (v, expected) in [
      (nan, (0 : Float)),
      (1023, 1023),
      (1024, 1023),
      (-1, 0),
      (1.0 / 0.0, 0),
    ] {
    for w in [nan, 0.0] {
      let run = TextRun::inline_box(0, w, v, v)
      let (s, id) = style_scene(
        "\u{FFFC}",
        TextStyle::default().with_runs([run]),
      )
      let shaper = DeterministicMetricsShaper::new()
      s.layout(100, 100, shaper)
      let r = s.inline_box_rect(shaper, id, 0).unwrap()
      assert_eq((r.w, r.h), (1.0 / 64, expected * 2))
    }
  }
}

///|
test "only a single replacement character becomes a box on the host" {
  let box = i => TextRun::inline_box(i, 17, 10, 4)
  let request = fn(text, runs) raise {
    let style = TextStyle::default().with_runs(runs)
    let (s, id) = style_scene(text, style)
    let req = (text_ops.request)(text, s.text_styles[id.idx], 100, 0U)
    let direct = StyledText::new(text, style, 100)
    assert_eq((direct.text, direct.packed()), (req.text, req.packed()))
    req
  }
  for run in [box(1), box(2), box(0).with_range(0, 2)] {
    let req = request("\u{FFFC}x", [run])
    assert_eq(req.text, "\u{FFFC}x")
    assert_true(req.runs.is_empty())
  }
  // Marks, digits and signs have no direction, and what would join the letter goes.
  for
    (text, sent) in [
      ("❤️ \u{FFFC} abc", "❤️ I abc"),
      (
        "\u{66A}\u{663} \u{FFFC}\u{301}\u{200D}\u{1F3FD}b", "\u{66A}\u{663} I\u{2060}\u{2060}\u{2060}\u{2060}b",
      ),
      ("a\u{5B0} \u{FFFC}\u{FE0F}", "a\u{5B0} I\u{2060}"),
    ] {
    assert_eq(request(text, [box(text.find("\u{FFFC}").unwrap())]).text, sent)
  }
  let req = request(
    "a\u{FFFC}ב\u{FFFC}ג\nב\u{FFFC}x\u{FFFC}y\naב\u{FFFC}x\nבa\u{FFFC}ג",
    [box(1), box(3), box(7), box(9), box(14), box(19)],
  )
  assert_eq(req.text, "aIבאג\nבאxIy\naבIx\nבaאג")
  let words = req.packed()
  assert_eq(words[5] & 48U, 32U)
  assert_eq(words[7], 0U)
  assert_eq(words[8], (17.0 : Float).reinterpret_as_uint())
}

///|
test "centered boxes sit at the baseline and disappear where the line is cut" {
  let shaper = DeterministicMetricsShaper::new()
  let run = TextRun::inline_box(1, 20, 5, 3)
  let style = { ..TextStyle::default(), font_size_pt: 10.0, }.with_runs([run])
  let (s, id) = style_scene("(\u{FFFC}),", style.with_format(align=Center))
  s.layout(100, 100, shaper)
  assert_eq(s.inline_box_rect(shaper, id, 1), Some(@nb.Rect::new(37, 3, 20, 8)))
  assert_eq(s.text_range_at(id, 1), Some((1, 2)))
  // Boxes that have changed are nowhere until they are laid out.
  let wide = TextRun::inline_box(1, 40, 5, 3)
  s.set_text_runs(id, Some([TextRun::new(0, 1, scale=2), wide])) |> ignore
  assert_true(s.inline_box_rect(shaper, id, 1) is None)
  s.layout(100, 100, shaper)
  assert_eq(s.inline_box_rect(shaper, id, 1).map(r => r.w), Some(40))
  let (s, id) = style_scene("\n\u{FFFC}", style.with_format(max_lines=1))
  s.layout(100, 100, shaper)
  assert_true(s.inline_box_rect(shaper, id, 1) is None)
  for w in [(20.0 : Float), 36.0] {
    let cut = style.with_format(max_lines=1, ellipsis=true, letter_spacing=2)
    let (s, id) = style_scene("a\u{FFFC} tail", cut, w~)
    s.layout(100, 100, shaper)
    assert_eq(s.inline_box_rect(shaper, id, 1) is Some(_), w == 36)
    if w == 36 {
      let line = s.shaped_of(id).unwrap().lines[0]
      assert_eq((line.utf16_len, line.width_pt), (2, 36))
      assert_true(line.cut is Dotted)
    }
  }
}
