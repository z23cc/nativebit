///|
/// Six-point characters with the Hebrew ones of a line drawn from right to left. `rtl` puts the
/// whole line in right-to-left order.
priv struct TwoWayPort {
  inner : DeterministicMetricsShaper
  text : String
  rtl : Bool
}

///|
/// The place of character `i` on `ln`, counted from the left.
fn TwoWayPort::cell(self : TwoWayPort, ln : ShapedLine, i : Int32) -> Int32 {
  let hebrew = (k : Int32) => self.text[k] is ('\u{5D0}'..<='\u{5EA}')
  let lo = ln.utf16_start
  let hi = lo + ln.utf16_len
  let cell = if hebrew(i) == self.rtl {
    i
  } else {
    let mut a = i
    while a > lo && hebrew(a - 1) == hebrew(i) {
      a -= 1
    }
    let mut b = i + 1
    while b < hi && hebrew(b) == hebrew(i) {
      b += 1
    }
    a + b - 1 - i
  }
  let cell = if self.rtl { lo + hi - 1 - cell } else { cell }
  cell - lo
}

///|
impl TextLayoutPort for TwoWayPort with fn font_epoch(self) {
  self.inner.current_font_epoch()
}

///|
impl TextLayoutPort for TwoWayPort with fn shape_paragraph(self, text, size, w) {
  self.inner.shape_paragraph(text, size, w)
}

///|
impl TextLayoutPort for TwoWayPort with fn shape_styled(self, req) {
  TextLayoutPort::shape_styled(self.inner, req)
}

///|
impl TextLayoutPort for TwoWayPort with fn release_shape(self, id) {
  self.inner.release_shape(id)
}

///|
/// The edge where the character after `pos` begins, and at the end of the line its reading end.
impl TextLayoutPort for TwoWayPort with fn caret_x_for_utf16(
  self,
  id,
  line,
  pos,
) {
  guard self.inner.shapes.get(id) is Some(entry) else { return None }
  let ln = entry.lines[line]
  let end = ln.utf16_start + ln.utf16_len
  guard pos >= ln.utf16_start && pos <= end else { return None }
  let edge = if pos == end {
    if self.rtl {
      0
    } else {
      ln.utf16_len
    }
  } else {
    let hebrew = self.text[pos] is ('\u{5D0}'..<='\u{5EA}')
    self.cell(ln, pos) + (if hebrew { 1 } else { 0 })
  }
  Some(Float::from_int(edge) * 6.0)
}

///|
impl TextLayoutPort for TwoWayPort with fn utf16_for_x(self, id, line, x) {
  self.inner.utf16_for_x(id, line, x)
}

///|
/// One stretch a character in reading order, which leaves the joining to the engine.
impl TextLayoutPort for TwoWayPort with fn line_spans(self, q) {
  guard self.inner.shapes.get(q.shape_id) is Some(entry) else { return [] }
  let ln = entry.lines[q.line]
  // The dots of a right-to-left line are on its left.
  let dots = if self.rtl {
    ln.width_pt - Float::from_int(ln.utf16_len) * 6.0
  } else {
    0.0
  }
  Array::makei(q.end - q.start, i => {
    let x = Float::from_int(self.cell(ln, q.start + i)) * 6.0 + dots
    (x, x + 6.0)
  })
}

///|
fn two_way_field(
  text : String,
  rtl~ : Bool = false,
) -> (Scene, StableId, TwoWayPort) {
  let (scene, id) = style_scene(text, ten_pt())
  ignore(scene.set_control_flags(id, ctrl_editable_text))
  let port : TwoWayPort = {
    inner: DeterministicMetricsShaper::new(),
    text,
    rtl,
  }
  scene.layout(100.0, 100.0, port)
  (scene, id, port)
}

///|
fn overlay_of(
  scene : Scene,
  id : StableId,
  port : TwoWayPort,
  edit : TextEditState,
) -> TextOverlay {
  ignore(
    scene.apply_text_edit_overlay(
      id,
      edit,
      TextOverlayStyle::default(),
      true,
      false,
      100.0,
      100.0,
      port,
    ),
  )
  scene.text_overlays.get(id.idx).unwrap()
}

///|
fn spans_of(quads : Array[OverlayQuad]) -> Array[(Float, Float)] {
  quads.map(q => (q.rect.x, q.rect.x + q.rect.w))
}

///|
test "a selection covers its characters in text of both directions" {
  let text = "ab\u{5D0}\u{5D1}\u{5D2}cd"
  for
    (a, b, want) in [
      (0, 2, [(0.0F, 12.0F)]),
      (2, 3, [(24.0F, 30.0F)]),
      (2, 4, [(18.0F, 30.0F)]),
      (3, 5, [(12.0F, 24.0F)]),
      (1, 3, [(6.0F, 12.0F), (24.0F, 30.0F)]),
      (4, 6, [(12.0F, 18.0F), (30.0F, 36.0F)]),
      (0, 7, [(0.0F, 42.0F)]),
    ] {
    let (scene, id, port) = two_way_field(text)
    let edit = TextEditState::new(text~)
    let ov = overlay_of(scene, id, port, { ..edit, anchor: a, focus: b, })
    assert_eq(spans_of(ov.selection_rects), want)
    let ov = overlay_of(scene, id, port, {
      ..edit,
      marked_start: a,
      marked_len: b - a,
    })
    assert_eq(spans_of(ov.marked_underlines), want)
  }
}

///|
test "a selected line break sits at the reading end of its line" {
  for
    (text, rtl, want) in [
      ("ab\nc", false, [(0.0F, 15.5F), (0.0F, 6.0F)]),
      ("\u{5D0}\u{5D1}\n\u{5D2}", true, [(-3.5F, 12.0F), (0.0F, 6.0F)]),
      ("a\u{5D0}\n\nb", false, [(0.0F, 15.5F), (0.0F, 3.5F), (0.0F, 6.0F)]),
    ] {
    let (scene, id, port) = two_way_field(text, rtl~)
    let edit = TextEditState::new(text~)
    let ov = overlay_of(scene, id, port, {
      ..edit,
      anchor: 0,
      focus: text.length(),
    })
    assert_eq(spans_of(ov.selection_rects), want)
  }
}

///|
test "the dots of a right-to-left line are its first rect from the left" {
  let text = "\u{5D0}\u{5D1}\u{5D2}\u{5D3} \u{5D4}"
  let style = ten_pt(wrap=false).with_format(ellipsis=true)
  let (scene, id) = style_scene(text, style, w=19.0)
  let port : TwoWayPort = {
    inner: DeterministicMetricsShaper::new(),
    text,
    rtl: true,
  }
  scene.layout(100.0, 100.0, port)
  assert_eq(scene.shaped_of(id).unwrap().lines[0].utf16_len, 2)
  let rects = (a : Int32, b : Int32) => {
    scene.text_range_rects(port, id, a, b).map(r => (r.x, r.w))
  }
  assert_eq(rects(0, 6), [(0.0, 18.0)])
  assert_eq(rects(0, 1), [(12.0, 6.0)])
  assert_eq(rects(1, 6), [(0.0, 12.0)])
}

///|
test "a query for hidden text answers with visible text" {
  let dots = ten_pt().with_format(max_lines=1, ellipsis=true)
  let port = DeterministicMetricsShaper::new()
  for text in ["abc\nhidden\n", "abc\r\nhidden\r\n", "abc\nhidden", "abc\n\n"] {
    let (scene, id) = style_scene(text, dots)
    scene.layout(100.0, 100.0, port)
    assert_true(scene.is_text_truncated(id))
    assert_eq(scene.shaped_of(id).unwrap().lines[0].utf16_len, 3)
    assert_eq(scene.text_position_at(port, id, 80.0, 80.0), Some(3))
    assert_eq(scene.text_range_at(id, text.length(), line=true), Some((0, 3)))
  }
  for text in ["abc", "abc\n", ""] {
    let (scene, id) = style_scene(text, dots)
    scene.layout(100.0, 100.0, port)
    assert_false(scene.is_text_truncated(id))
  }
}

///|
test "a limit without dots counts as truncation too" {
  let port = DeterministicMetricsShaper::new()
  for (text, cut) in [("ab cd ef", true), ("ab", false), ("a\n\nb", true)] {
    let (scene, id) = style_scene(
      text,
      ten_pt().with_format(max_lines=2),
      w=18.0,
    )
    scene.layout(100.0, 100.0, port)
    assert_eq(scene.is_text_truncated(id), cut)
  }
}

///|
test "an empty range has no rect" {
  let port = DeterministicMetricsShaper::new()
  let (scene, id) = style_scene("a😀b", ten_pt())
  scene.layout(100.0, 100.0, port)
  for (a, b) in [(2, 2), (1, 1), (0, 0), (4, 4), (3, 1)] {
    assert_eq(scene.text_range_rects(port, id, a, b), [])
  }
  // Half of a pair stands for the whole character.
  assert_eq(scene.text_range_rects(port, id, 1, 2).map(r => (r.x, r.w)), [
    (6.0, 10.0),
  ])
}

///|
test "dots that do not fit are left out and one character always stays" {
  let nowrap = ten_pt(wrap=false).with_format(ellipsis=true)
  let one_line = ten_pt().with_format(max_lines=1, ellipsis=true)
  for
    (style, width, units, advance) in [
      (nowrap, 0.0F, 1, 6.0F),
      (nowrap, 7.0F, 1, 6.0F),
      (nowrap, 12.0F, 1, 12.0F),
      (one_line, 0.0F, 1, 6.0F),
      (one_line, 11.0F, 1, 6.0F),
      (one_line, 13.0F, 1, 12.0F),
    ] {
    let shape = styled_shape("abc def", style, width)
    assert_eq(shape.lines.length(), 1)
    assert_eq((shape.lines[0].utf16_len, shape.width_pt), (units, advance))
  }
}

///|
test "the dots are fitted in the font of the character they follow" {
  let style = ten_pt(wrap=false)
    .with_format(ellipsis=true)
    .with_runs([TextRun::new(4, 5, scale=4.0)])
  let shape = styled_shape("aaaaibb", style, 32.0)
  assert_eq((shape.lines[0].utf16_len, shape.width_pt), (4, 30.0))
}

///|
test "line height follows the text on the line" {
  let pitch = (text : String, runs : Array[TextRun]) => {
    styled_shape(
      text,
      ten_pt().with_format(line_height=2.0).with_runs(runs),
      90.0,
    ).lines.map(l => l.ascent_pt + l.descent_pt)
  }
  assert_eq(pitch("abc", [TextRun::new(0, 3, scale=0.5)]), [10.0])
  assert_eq(
    pitch("abc", [TextRun::new(0, 1, scale=0.5), TextRun::new(1, 3, scale=0.8)]),
    [16.0],
  )
  assert_eq(pitch("abc", [TextRun::new(0, 2, scale=0.5)]), [20.0])
  assert_eq(pitch("a\n\nbc", [TextRun::new(0, 5, scale=0.5)]), [
    10.0, 20.0, 10.0,
  ])
  assert_eq(pitch("abc", [TextRun::new(1, 2, scale=3.0)]), [60.0])
}

///|
test "a line drawn in the color of transparent text is transparent" {
  let clear = @nb.Color::transparent()
  let tint = @nb.Color::rgb(9, 8, 7)
  for (color, want) in [(Some(clear), []), (None, [tint, tint])] {
    let style = { ..ten_pt(), color: tint, }.with_runs([
      TextRun::new(0, 2, color?, underline=true, strikethrough=true),
    ])
    let (scene, _) = style_scene("abcdef", style)
    scene.layout(100.0, 100.0, DeterministicMetricsShaper::new())
    let packet = decode_packet(scene.encode(100.0, 100.0, 1.0, clear))
    assert_eq(packet.quads.filter(q => q.fill.a() != 0).map(q => q.fill), want)
  }
}

///|
test "a request takes the runs of its style unless it is given others" {
  let run = TextRun::new(0, 2, scale=2.0)
  let style = ten_pt().with_runs([run])
  assert_eq(StyledText::new("ab", style, 100.0).runs, [run])
  assert_eq(StyledText::new("a", style, 100.0).runs, [])
  let other = TextRun::new(0, 1, weight=Bold)
  assert_eq(StyledText::new("ab", style, 100.0, runs=[other]).runs, [other])
  assert_eq(StyledText::new("ab", style, 100.0, runs=[]).runs, [])
}
