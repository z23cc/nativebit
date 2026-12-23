///|
priv struct StylePort {
  inner : DeterministicMetricsShaper
  ids : Array[UInt32]
  reuse : Array[UInt32?]
  released : Array[UInt32]
  live : Map[UInt32, Unit]
  /// What each styled shape was asked for, as a host reads it.
  words : Map[UInt32, Array[UInt32]]
}

///|
fn StylePort::new() -> StylePort {
  {
    inner: DeterministicMetricsShaper::new(),
    ids: [],
    reuse: [],
    released: [],
    live: Map([]),
    words: Map([]),
  }
}

///|
fn StylePort::record(
  self : StylePort,
  sp : ShapedParagraph,
  reuse : UInt32?,
) -> ShapedParagraph {
  self.ids.push(sp.shape_id)
  self.reuse.push(reuse)
  self.live[sp.shape_id] = ()
  sp
}

///|
impl TextLayoutPort for StylePort with fn font_epoch(self) {
  self.inner.current_font_epoch()
}

///|
impl TextLayoutPort for StylePort with fn shape_paragraph(
  self,
  text,
  size,
  width,
) {
  self.record(self.inner.shape_paragraph(text, size, width), None)
}

///|
impl TextLayoutPort for StylePort with fn shape_styled(self, req) {
  guard req.reuse == 0U || self.live.contains(req.reuse) else {
    abort("reuse of dead shape \{req.reuse}")
  }
  let sp = TextLayoutPort::shape_styled(self.inner, req)
  self.words[sp.shape_id] = req.packed()
  self.record(sp, Some(req.reuse))
}

///|
impl TextLayoutPort for StylePort with fn release_shape(self, id) {
  guard self.live.contains(id) else {
    abort("unknown or already released shape \{id}")
  }
  self.released.push(id)
  self.live.remove(id)
  self.inner.release_shape(id)
}

///|
impl TextLayoutPort for StylePort with fn caret_x_for_utf16(self, id, line, pos) {
  self.inner.caret_x_for_utf16(id, line, pos)
}

///|
impl TextLayoutPort for StylePort with fn utf16_for_x(self, id, line, x) {
  self.inner.utf16_for_x(id, line, x)
}

///|
impl TextLayoutPort for StylePort with fn glyph_utf16_for_x(self, id, line, x) {
  self.inner.glyph_utf16_for_x(id, line, x)
}

///|
fn style_scene(
  text : String,
  style : TextStyle,
  w~ : Float = 100.0,
) -> (Scene, StableId) {
  let scene = Scene::new()
  let root = scene.create_box(1UL, p1w_pt(100.0, 100.0))
  let id = scene.create_text(
    2UL,
    LayoutStyle::default().with_w(Pt(w)),
    text,
    style,
  )
  ignore(scene.set_root_node(root))
  ignore(scene.append_child(root, id))
  (scene, id)
}

///|
fn style_frame(scene : Scene, port : StylePort) -> Unit raise {
  scene.layout(100.0, 100.0, port)
  ignore(scene.encode(100.0, 100.0, 1.0, @nb.Color::transparent()))
  scene.on_submit_result(Accepted, 100.0, 100.0)
}

///|
test "plain styles have no layout ops and take only the paragraph path" {
  let plain = TextFormat::plain()
  let style = TextStyle::default()
  assert_eq(plain, TextFormat::plain())
  assert_eq(style.format, plain)
  assert_eq(plain, TextFormat::new())
  assert_not_eq(plain, TextFormat::new(weight=Bold))
  assert_true(plain.ops is None && style.format.ops is None)
  let port = StylePort::new()
  let (scene, _) = style_scene("hello", style)
  style_frame(scene, port)
  assert_eq(port.reuse, [None])
}

///|
fn color_run(i : Int32) -> TextRun {
  TextRun::new(0, 2, color=@nb.Color::rgb(i % 256, i / 256, 83))
}

///|
test "1000 recolors replace one live shape and removing the node retires the last id" {
  let port = StylePort::new()
  let (scene, id) = style_scene(
    "ab",
    TextStyle::default().with_runs([color_run(0)]),
  )
  style_frame(scene, port)
  assert_eq(port.reuse, [Some(0U)])
  for i in 1..<=1000 {
    assert_true(scene.set_text_runs(id, Some([color_run(i)])))
    style_frame(scene, port)
    assert_eq(port.ids.length(), i + 1)
    assert_eq(port.live.length(), 1)
    assert_eq(port.reuse[i], Some(port.ids[i - 1]))
    assert_eq(port.released.length(), i)
    assert_eq(port.released[i - 1], port.ids[i - 1])
    assert_true(port.live.contains(scene.shaped_of(id).unwrap().shape_id))
  }
  assert_true(scene.remove_subtree(id))
  style_frame(scene, port)
  assert_eq(port.live.length(), 0)
  assert_eq(port.released, port.ids)
}

///|
priv enum RecolorInterruption {
  RetryFrame
  ResetTable
  EpochMoved
}

///|
test "retry keeps the recolor alive and a table reset never releases or reuses obsolete ids" {
  for interruption in [RetryFrame, ResetTable, EpochMoved] {
    let port = StylePort::new()
    let (scene, id) = style_scene(
      "ab",
      TextStyle::default().with_runs([color_run(0)]),
    )
    style_frame(scene, port)
    for i in 1..<=1000 {
      let old = scene.shaped_of(id).unwrap().shape_id
      let before = port.inner.current_font_epoch()
      let count = port.ids.length()
      assert_true(scene.set_text_runs(id, Some([color_run(i)])))
      scene.layout(100.0, 100.0, port)
      ignore(scene.encode(100.0, 100.0, 1.0, @nb.Color::transparent()))
      assert_eq(port.ids.length(), count + 1)
      assert_eq(port.reuse[count], Some(old))
      assert_eq(port.released.length(), i)
      assert_eq(port.released[i - 1], old)
      assert_eq(port.live.length(), 1)
      if interruption is RetryFrame {
        scene.on_submit_result(Retry, 100.0, 100.0)
        assert_true(port.live.contains(port.ids[count]))
        scene.on_submit_result(Accepted, 100.0, 100.0)
        assert_eq(port.ids.length(), count + 1)
      } else {
        // The host discards its entire table, including the unaccepted recolor.
        ignore(port.inner.bump_font_epoch())
        port.live.clear()
        if interruption is ResetTable {
          scene.on_submit_result(NeedReshape, 100.0, 100.0)
        } else {
          assert_true(
            scene.discard_if_font_epoch_moved(port, before, 100.0, 100.0),
          )
        }
        assert_true(scene.shaped_of(id) is None)
        style_frame(scene, port)
        assert_eq(port.ids.length(), count + 2)
        assert_eq(port.reuse[count + 1], Some(0U))
      }
      assert_eq(port.live.length(), 1)
      assert_true(port.live.contains(scene.shaped_of(id).unwrap().shape_id))
    }
    assert_true(scene.remove_subtree(id))
    style_frame(scene, port)
    assert_eq(port.live.length(), 0)
  }
}

///|
test "paint-only changes keep the id while each face or size change shapes from scratch" {
  let port = StylePort::new()
  let (scene, id) = style_scene("ab", TextStyle::default())
  style_frame(scene, port)
  let bg = @nb.Color::rgb(1, 2, 3)
  for
    run in [
      TextRun::new(0, 2, background=bg),
      TextRun::new(0, 2, background=bg, underline=true),
      TextRun::new(0, 2, background=bg, underline=true, strikethrough=true),
    ] {
    assert_true(scene.set_text_runs(id, Some([run])))
    style_frame(scene, port)
    assert_eq(port.reuse, [None])
    assert_eq(port.released, [])
  }
  for
    i, run in [
      TextRun::new(0, 2, weight=Bold),
      TextRun::new(0, 2, weight=Bold, italic=true),
      TextRun::new(0, 2, weight=Bold, italic=true, family=Mono),
      TextRun::new(0, 2, weight=Bold, italic=true, family=Mono, scale=2.0),
    ] {
    assert_true(scene.set_text_runs(id, Some([run])))
    style_frame(scene, port)
    assert_eq(port.ids.length(), i + 2)
    assert_eq(port.reuse[i + 1], Some(0U))
    assert_eq(port.released[i], port.ids[i])
    assert_eq(port.live.length(), 1)
  }
}

///|
fn ten_pt(wrap~ : Bool = true) -> TextStyle {
  { ..TextStyle::default(), font_size_pt: 10.0, wrap, }
}

///|
fn styled_shape(text : String, style : TextStyle, w : Float) -> ShapedParagraph {
  let (scene, id) = style_scene(text, style, w~)
  scene.layout(100.0, 100.0, DeterministicMetricsShaper::new())
  scene.shaped_of(id).unwrap()
}

///|
test "center and end ignore hanging blanks and follow a width-only change" {
  for
    (align, first, second) in [
      (TextAlign::Center, 3.0F, 6.0F),
      (TextAlign::End, 6.0F, 12.0F),
    ] {
    let style = ten_pt().with_format(align~)
    let wrapped = styled_shape("ab c", style, 18.0)
    assert_eq(wrapped.lines.map(l => (l.utf16_len, l.x_pt)), [
      (3, first),
      (1, second),
    ])
    let (scene, id) = style_scene("ab", style, w=18.0)
    let port = DeterministicMetricsShaper::new()
    scene.layout(100.0, 100.0, port)
    let before = scene.shaped_of(id).unwrap()
    assert_eq(before.lines[0].x_pt, first)
    assert_true(scene.set_layout(id, LayoutStyle::default().with_w(Pt(24.0))))
    scene.layout(100.0, 100.0, port)
    let after = scene.shaped_of(id).unwrap()
    assert_eq(after.shape_id, before.shape_id)
    assert_eq(after.lines[0].x_pt, second)
  }
}

///|
test "text that loses its format goes back to the left edge" {
  let port = DeterministicMetricsShaper::new()
  let (scene, id) = style_scene("ab", ten_pt().with_format(align=End))
  let line = () => {
    scene.layout(100.0, 100.0, port)
    scene.shaped[id.idx].unwrap().lines[0]
  }
  assert_eq(line().x_pt, 88.0)
  assert_true(scene.set_text_style(id, ten_pt()))
  let plain = line()
  assert_eq(
    (plain.x_pt, plain.ink_left_pt, plain.ink_right_pt),
    (0.0, 0.0, 12.0),
  )
}

///|
test "line height centers glyphs at natural, single and one-and-a-half pitch" {
  for
    (pitch, height, baselines) in [
      (0.0F, 24.0F, [8.0F, 20.0F]),
      (1.0F, 20.0F, [8.0F, 18.0F]),
      (1.5F, 30.0F, [10.5F, 25.5F]),
    ] {
    let shape = styled_shape(
      "a\nb",
      ten_pt().with_format(line_height=pitch),
      30.0,
    )
    assert_eq(shape.height_pt, height)
    assert_eq(shape.lines.map(l => l.baseline_y_pt), baselines)
  }
}

///|
test "line limits omit hidden text and count the dots only in the width" {
  let limited = ten_pt().with_format(max_lines=2)
  let dots = limited.with_format(ellipsis=true)
  let lines = (style : TextStyle) => {
    styled_shape("abcdefgh", style, 18.0).lines.map(l => {
      (l.utf16_start, l.utf16_len, l.width_pt)
    })
  }
  assert_eq(lines(limited), [(0, 3, 18.0), (3, 3, 18.0)])
  assert_eq(lines(dots), [(0, 3, 18.0), (3, 2, 18.0)])
  assert_eq(lines(dots.with_format(max_lines=4)), [
    (0, 3, 18.0),
    (3, 3, 18.0),
    (6, 2, 12.0),
  ])
}

///|
test "non-wrapping ellipsis respects exact fits, empty lines and UTF-16 pairs" {
  let style = ten_pt(wrap=false).with_format(ellipsis=true)
  for
    (text, width, units, advance) in [
      ("", 18.0F, 0, 0.0F),
      ("abc", 18.0F, 3, 18.0F),
      ("abcd", 18.0F, 2, 18.0F),
      ("a😀bc", 18.0F, 1, 12.0F),
      ("a😀bc", 22.0F, 3, 22.0F),
    ] {
    let shape = styled_shape(text, style, width)
    assert_eq(shape.lines.length(), 1)
    assert_eq(shape.lines[0].utf16_len, units)
    assert_eq(shape.width_pt, advance)
  }
}

///|
test "ellipsis cannot separate a combining mark from its base" {
  let style = ten_pt(wrap=false).with_format(ellipsis=true)
  let shape = styled_shape("ae\u{0301}bc", style, 18.0)
  assert_eq(shape.lines[0].utf16_len, 1)
  assert_eq(shape.width_pt, 12.0)
}

///|
test "decorations follow each visible stretch, excluding the blank at the wrap" {
  let bg = @nb.Color::rgb(1, 2, 3)
  let ink = @nb.Color::rgb(4, 5, 6)
  let style = ten_pt()
    .with_format(align=End)
    .with_runs([
      TextRun::new(
        0,
        4,
        color=ink,
        background=bg,
        underline=true,
        strikethrough=true,
      ),
    ])
  let (scene, id) = style_scene("ab c", style, w=18.0)
  scene.layout(100.0, 100.0, DeterministicMetricsShaper::new())
  let runs = scene.text_styles[id.idx].format.runs.unwrap()
  assert_eq(runs.below.map(q => (q.rect, q.color)), [
    (@nb.Rect::new(6.0, 0.0, 12.0, 12.0), bg),
    (@nb.Rect::new(12.0, 12.0, 6.0, 12.0), bg),
  ])
  assert_eq(runs.above.map(q => (q.rect, q.color)), [
    (@nb.Rect::new(6.0, 9.0, 12.0, 1.0), ink),
    (@nb.Rect::new(6.0, 5.0, 12.0, 1.0), ink),
    (@nb.Rect::new(12.0, 21.0, 6.0, 1.0), ink),
    (@nb.Rect::new(12.0, 17.0, 6.0, 1.0), ink),
  ])
}

///|
test "blanks typed before a line break keep their background" {
  let bg = @nb.Color::rgb(1, 2, 3)
  let style = ten_pt().with_runs([TextRun::new(0, 6, background=bg)])
  let (scene, id) = style_scene("ab \ncd", style)
  scene.layout(100.0, 100.0, DeterministicMetricsShaper::new())
  let runs = scene.text_styles[id.idx].format.runs.unwrap()
  assert_eq(runs.below.map(q => q.rect.w), [15.5, 12.0])
}

///|
test "nodes given one style keep their own decorations and colors" {
  let bg = @nb.Color::rgb(1, 2, 3)
  let style = ten_pt()
    .with_format(align=End)
    .with_runs([TextRun::new(0, 2, background=bg, underline=true)])
  let (scene, a) = style_scene("ab", style, w=20.0)
  let b = scene.create_text(
    3UL,
    LayoutStyle::default().with_w(Pt(50.0)),
    "ab",
    style,
  )
  ignore(scene.append_child(scene.root_id(), b))
  let port = DeterministicMetricsShaper::new()
  scene.layout(100.0, 100.0, port)
  let left = (id : StableId) => {
    let runs = scene.text_styles[id.idx].format.runs.unwrap()
    (runs.below.map(q => q.rect.x), runs.below.map(q => q.color))
  }
  assert_eq(left(a), ([8.0], [bg]))
  assert_eq(left(b), ([38.0], [bg]))
  let other = @nb.Color::rgb(9, 9, 9)
  assert_true(
    scene.set_text_runs(a, Some([TextRun::new(0, 2, background=other)])),
  )
  scene.layout(100.0, 100.0, port)
  assert_eq(left(a), ([8.0], [other]))
  assert_eq(left(b), ([38.0], [bg]))
}

///|
test "the constructors for code give what the full ones give" {
  let color = @nb.Color::rgb(9, 8, 7)
  assert_eq(TextRun::colored(1, 3, color), TextRun::new(1, 3, color~))
  let style = ten_pt().with_format(align=End, line_height=1.5, weight=Bold)
  for family in [FontFamily::Mono, Ui] {
    let next = style.with_family(family)
    assert_eq(next, style.with_format(family~))
    assert_eq(next.with_family(Ui), style)
  }
}

///|
test "underline with no ink takes the current paragraph tint when encoded" {
  let style = ten_pt().with_runs([TextRun::new(0, 2, underline=true)])
  let (scene, id) = style_scene("ab", style)
  scene.layout(100.0, 100.0, DeterministicMetricsShaper::new())
  let tint = @nb.Color::rgb(99, 77, 55)
  assert_true(scene.set_text_style(id, { ..style, color: tint, }))
  let packet = decode_packet(
    scene.encode(100.0, 100.0, 1.0, @nb.Color::transparent()),
  )
  assert_eq(packet.quads.map(q => (q.x, q.y, q.w, q.h, q.fill)), [
    (0.0, 9.0, 12.0, 1.0, tint),
  ])
}
