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
