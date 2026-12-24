///|
test "justification shares a word measurement across all lines and preserves selection offsets" {
  let text = "one two and four blue stars above our heads"
  for i in 0..<21 {
    let w = Float::from_int(72 + i * 3)
    let p = StylePort::new()
    let style = {
      ..ten_pt(),
      wrap: true,
      format: TextFormat::plain().with_flow(Justify, () => Some(p)),
    }
    let (s, id) = style_scene(text, style, w~)
    style_frame(s, p)
    let sp = s.shaped_of(id).unwrap()
    assert_eq(p.ids.length(), 2)
    assert_eq(p.live.length(), 1)
    assert_eq(s.text_of(id).unwrap().0, text)
    for j, line in sp.lines {
      let at = line.utf16_start
      let end = at + line.utf16_len
      if j + 1 < sp.lines.length() {
        assert_true(
          (line.width_pt - w).abs() < 0.1,
          msg="expected \{w}, got \{line.width_pt}",
        )
        assert_eq(text[end], 32)
      }
      for k in at..<end {
        let x = p.inner.caret_x_for_utf16(sp.shape_id, j, k).unwrap()
        assert_eq(p.inner.utf16_for_x(sp.shape_id, j, x), Some(k))
        let spans = TextLayoutPort::line_spans(
          p.inner,
          SpanQuery::new(sp.shape_id, j, k, k + 1),
        )
        assert_true(!spans.is_empty())
      }
    }
    style_frame(s, p)
    assert_eq(p.ids.length(), 2)
  }
}

///|
test "balance reduces a short last line, honors hard breaks and recomputes when switched" {
  let p = StylePort::new()
  let text = "aaa aaa aaa aaa\nbbb bbb"
  let make = mode => {
    ..ten_pt(),
    wrap: true,
    format: TextFormat::plain().with_flow(mode, () => Some(p)),
  }
  let (s, id) = style_scene(text, make(Justify), w=68)
  style_frame(s, p)
  let a = s.shaped_of(id).unwrap()
  assert_eq(a.lines.map(l => l.utf16_len), [11, 3, 7])
  s.set_text_style(id, make(Balance)) |> ignore
  style_frame(s, p)
  let b = s.shaped_of(id).unwrap()
  assert_eq(b.lines.map(l => l.utf16_len), [7, 7, 7])
  assert_eq(p.ids.length(), 4)
  assert_true(a.width_pt > b.width_pt)
}

///|
test "word measurements and final runs agree on the original base, distinct hard bases stay independent" {
  for flow in [ParagraphFlow::Balance, Justify] {
    let p = StylePort::new()
    for
      (text, base) in [
        ("42 שלום ABC שלום", WritingDirection::Rtl),
        ("42 ABC שלום", Ltr),
      ] {
      let req = StyledText::new(text, { ..ten_pt(), wrap: true, }, 57)
      let measured = []
      let plan = plan_words(req, flow, r => {
        measured.push(r.direction)
        TextLayoutPort::shape_styled(p, r).lines
      })
      assert_eq(measured, [Some(base)])
      assert_eq(plan.direction, Some(base))
    }
    let mixed = "שלום שלום ABC שלום\nHello שלום ABC"
    let req = StyledText::new(mixed, { ..ten_pt(), wrap: true, }, 57)
    let plan = plan_words(req, flow, _ => abort("mixed base"))
    assert_eq(plan.text, mixed)
    assert_eq(plan.direction, None)
  }
}

///|
test "pretty chooses the global minimum including the last line" {
  let p = StylePort::new()
  for width in 120..<220 {
    let w = Float::from_int(width) / 2
    let words = [
      "one", "two", "a", "three", "seven", "and", "four", "five", "six",
    ]
    let text = words.join(" ")
    fn best(a : Int32) -> Int32 {
      if a == words.length() {
        return 0
      }
      let mut result = 1000000
      let mut used = -7
      for i in a..<words.length() {
        used += words[i].length() * 12 + 7
        if used > width {
          break
        }
        let left = width - used
        result = result.min(width * width + left * left + best(i + 1))
      }
      result
    }
    let req = StyledText::new(text, { ..ten_pt(), wrap: true, }, w)
    let out = plan_words(req, Pretty, r => {
      TextLayoutPort::shape_styled(p, r).lines
    })
    let mut score = 0
    for line in out.text.split("\n") {
      let left = width -
        line.iter().fold(init=0, (a, c) => a + (if c == ' ' { 7 } else { 12 }))
      assert_true(left >= 0)
      score += width * width + left * left
    }
    assert_eq(score, best(0))
  }
}

///|
test "pretty Han line boundaries preserve source stops and punctuation, both edges justify" {
  let p = virtual_text_port()(DeterministicMetricsShaper::new())
  let text = "夜深了，月亮（又）出来了。\naaa aaa aaa aaa"
  let req = StyledText::new(text, { ..ten_pt(), wrap: true, }, 53)
  for flow in [ParagraphFlow::Pretty, PrettyJustify] {
    let req = plan_words(req, flow, r => p.shape_styled(r).lines)
    assert_eq(req.text, text)
    let s = p.shape_styled(req)
    defer p.release_shape(s.shape_id)
    assert_true(s.lines.length() > 3)
    for j, l in s.lines {
      let start = l.utf16_start
      let end = start + l.utf16_len
      assert_false(text[start] is ('，' | '。' | '）'))
      assert_true(text[end - 1] != '（')
      if flow == PrettyJustify && end < text.length() && text[end] != '\n' {
        assert_true((l.width_pt - 53).abs() < 0.01)
      }
      for k in start..<=end {
        let x = p.caret_x_for_utf16(s.shape_id, j, k).unwrap()
        assert_eq(p.utf16_for_x(s.shape_id, j, x), Some(k))
        if k < end {
          assert_false(
            p.line_spans(SpanQuery::new(s.shape_id, j, k, k + 1)).is_empty(),
          )
        }
      }
    }
  }
}

///|
test "pretty skips measurement over 2000 units and on unsupported input" {
  let text = "a ".repeat(1000) + "x"
  for t in [text, "a  b", "a\tb", "", " x", "x\n\ny"] {
    let req = StyledText::new(t, { ..ten_pt(), wrap: true, }, 60)
    assert_true(
      plan_words(req, Pretty, _ => abort("unexpected measurement")).wrap,
    )
  }
}
