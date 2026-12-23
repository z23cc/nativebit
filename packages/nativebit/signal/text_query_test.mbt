///|
fn query_label(
  text : String,
  width : Float,
  format : @engine.TextFormat,
  runs~ : Array[@engine.TextRun] = [],
  height~ : Float = 100.0,
) -> (@signal.SceneDriver, @signal.NodeHandle) {
  let driver = @signal.SceneDriver::new(
    @signal.Graph::new(),
    viewport_w=width,
    viewport_h=height,
  )
  let root = driver
    .mount_root(1UL, layout={
      ..@engine.LayoutStyle::default().with_w(Pt(width)).with_h(Pt(height)),
      direction: Column,
      overflow: Clip,
    })
    .unwrap()
  let style : @engine.TextStyle = {
    ..@engine.TextStyle::default(),
    font_size_pt: 10.0,
    format,
  }
  let label = @signal.NodeHandle::text(
    root.scope().child(),
    driver.scene(),
    2UL,
    text,
    layout={
      ..@engine.LayoutStyle::default().with_w(Pt(width)),
      flex_shrink: 0.0,
    },
    style=style.with_runs(runs),
  )
  ignore(root.append(label))
  (driver, label)
}

///|
fn[T : @engine.TextLayoutPort] check_hit(
  driver : @signal.SceneDriver,
  shaper : T,
  label : @signal.NodeHandle,
  x : Float,
  y : Float,
  expected : Int32?,
) -> Unit raise {
  assert_eq(driver.scene().text_position_at(shaper, label.id(), x, y), expected)
  assert_eq(driver.text_position_at(label, x, y), expected)
}

///|
fn[T : @engine.TextLayoutPort] check_rects(
  driver : @signal.SceneDriver,
  shaper : T,
  label : @signal.NodeHandle,
  start : Int32,
  end : Int32,
  expected : Array[@nb.Rect],
) -> Unit raise {
  assert_eq(
    driver.scene().text_range_rects(shaper, label.id(), start, end),
    expected,
  )
  assert_eq(driver.text_range_rects(label, start, end), expected)
}

///|
test "centered text resolves outside points to the nearest line and caret" {
  let shaper = @engine.DeterministicMetricsShaper::new()
  let (driver, label) = query_label(
    "ab cd ef",
    18.0,
    @engine.TextFormat::new(align=Center),
  )
  assert_true(driver.frame(shaper) is Staged(_))
  check_hit(driver, shaper, label, -20.0, 14.0, Some(3))
  check_hit(driver, shaper, label, 90.0, 14.0, Some(6))
  check_hit(driver, shaper, label, 9.0, -10.0, Some(1))
  check_hit(driver, shaper, label, 9.0, 80.0, Some(7))
  assert_eq(driver.scene().text_range_at(label.id(), 4), Some((3, 5)))
  assert_eq(label.text_word_at(4), Some((3, 5)))
  assert_eq(
    driver.scene().text_range_at(label.id(), 3, line=true),
    Some((3, 6)),
  )
  assert_eq(label.text_line_at(3), Some((3, 6)))
  check_rects(driver, shaper, label, 1, 7, [
    @nb.Rect::new(9.0, 0.0, 9.5, 12.0),
    @nb.Rect::new(3.0, 12.0, 15.5, 12.0),
    @nb.Rect::new(3.0, 24.0, 6.0, 12.0),
  ])
  assert_false(label.is_text_truncated())
  assert_false(driver.scene().is_text_truncated(label.id()))
}

///|
test "point to position to rect uses the end-aligned run's actual size" {
  let shaper = @engine.DeterministicMetricsShaper::new()
  let (driver, label) = query_label(
    "abc",
    42.0,
    @engine.TextFormat::new(align=End),
    runs=[@engine.TextRun::new(1, 2, scale=2.0)],
  )
  assert_true(driver.frame(shaper) is Staged(_))
  check_hit(driver, shaper, label, 29.0, 20.0, Some(1))
  let pos = driver.text_position_at(label, 29.0, 20.0).unwrap()
  check_rects(driver, shaper, label, pos, pos + 1, [
    @nb.Rect::new(24.0, 0.0, 12.0, 24.0),
  ])
  check_hit(driver, shaper, label, 31.0, 20.0, Some(2))
}

///|
test "the last visible character owns the ellipsis and hidden text has no hit area" {
  let shaper = @engine.DeterministicMetricsShaper::new()
  let (driver, label) = query_label(
    "abcdef",
    24.0,
    @engine.TextFormat::new(max_lines=1, ellipsis=true),
  )
  assert_true(driver.frame(shaper) is Staged(_))
  assert_true(label.is_text_truncated())
  assert_true(driver.scene().is_text_truncated(label.id()))
  for x in [18.0F, 21.0F, 24.0F, 100.0F] {
    check_hit(driver, shaper, label, x, 5.0, Some(3))
  }
  assert_eq(label.text_line_at(3), Some((0, 3)))
  check_rects(driver, shaper, label, 2, 3, [
    @nb.Rect::new(12.0, 0.0, 12.0, 12.0),
  ])
  check_rects(driver, shaper, label, 3, 6, [])
}

///|
test "a window has no answer about a node of another one" {
  let shaper = @engine.DeterministicMetricsShaper::new()
  let format = @engine.TextFormat::plain()
  let (driver, label) = query_label("abc", 24.0, format)
  let (other, foreign) = query_label("xyz", 24.0, format)
  assert_true(driver.frame(shaper) is Staged(_))
  assert_true(other.frame(shaper) is Staged(_))
  assert_eq(label.id(), foreign.id())
  assert_true(driver.text_position_at(label, 1.0, 1.0) is Some(_))
  assert_eq(driver.text_range_rects(label, 0, 1).length(), 1)
  assert_true(driver.text_position_at(foreign, 1.0, 1.0) is None)
  assert_eq(driver.text_range_rects(foreign, 0, 1), [])
}

///|
test "queries require a live node with current layout" {
  let shaper = @engine.DeterministicMetricsShaper::new()
  let (driver, label) = query_label(
    "abc",
    12.0,
    @engine.TextFormat::new(max_lines=1),
  )
  let empty = fn() -> Unit raise {
    check_hit(driver, shaper, label, 1.0, 1.0, None)
    check_rects(driver, shaper, label, 0, 1, [])
    assert_true(driver.scene().text_range_at(label.id(), 0) is None)
    assert_true(label.text_word_at(0) is None)
    assert_true(label.text_line_at(0) is None)
    assert_false(label.is_text_truncated())
  }
  empty()
  assert_true(driver.frame(shaper) is Staged(_))
  assert_true(label.is_text_truncated())
  assert_true(driver.scene().set_text(label.id(), "def"))
  empty()
  assert_true(driver.frame(shaper) is Staged(_))
  check_hit(driver, shaper, label, 1.0, 1.0, Some(0))
  assert_true(label.is_text_truncated())
  label.scope().dispose()
  assert_false(label.is_alive())
  empty()
}

///|
test "scrolling moves the queried rect and hit origin together" {
  let shaper = @engine.DeterministicMetricsShaper::new()
  let (driver, label) = query_label(
    "abcdef",
    12.0,
    @engine.TextFormat::plain(),
    height=12.0,
  )
  assert_true(driver.frame(shaper) is Staged(_))
  check_hit(driver, shaper, label, 1.0, 1.0, Some(0))
  check_rects(driver, shaper, label, 2, 4, [
    @nb.Rect::new(0.0, 12.0, 12.0, 12.0),
  ])
  driver.scene().set_scroll_offset(driver.root().unwrap().id(), 0.0, 12.0)
  check_hit(driver, shaper, label, 1.0, 1.0, Some(2))
  check_rects(driver, shaper, label, 2, 4, [@nb.Rect::new(0.0, 0.0, 12.0, 12.0)])
}

///|
/// The deterministic port has no bidi algorithm. Supply the visual order 0,1,3,2
/// for "abאב", keeping the real shape handle and metrics.
priv struct BidiPort {
  inner : @engine.DeterministicMetricsShaper
}

///|
impl @engine.TextLayoutPort for BidiPort with fn font_epoch(self) {
  self.inner.current_font_epoch()
}

///|
impl @engine.TextLayoutPort for BidiPort with fn shape_paragraph(
  self,
  text,
  size,
  width,
) {
  self.inner.shape_paragraph(text, size, width)
}

///|
impl @engine.TextLayoutPort for BidiPort with fn shape_styled(self, req) {
  @engine.TextLayoutPort::shape_styled(self.inner, req)
}

///|
impl @engine.TextLayoutPort for BidiPort with fn release_shape(self, id) {
  self.inner.release_shape(id)
}

///|
impl @engine.TextLayoutPort for BidiPort with fn caret_x_for_utf16(
  self,
  id,
  line,
  pos,
) {
  self.inner.caret_x_for_utf16(id, line, if pos >= 2 { 6 - pos } else { pos })
}

///|
impl @engine.TextLayoutPort for BidiPort with fn utf16_for_x(self, id, line, x) {
  self.inner.utf16_for_x(id, line, if x >= 12.0 { 36.0 - x } else { x })
}

///|
impl @engine.TextLayoutPort for BidiPort with fn line_spans(self, q) {
  guard self.inner.caret_x_for_utf16(q.shape_id, q.line, q.start) is Some(_) else {
    return []
  }
  let spans = []
  if q.start < 2 {
    spans.push(
      (Float::from_int(q.start) * 6.0F, Float::from_int(q.end.min(2)) * 6.0F),
    )
  }
  if q.end > 2 {
    spans.push(
      (
        Float::from_int(6 - q.end) * 6.0F,
        Float::from_int(6 - q.start.max(2)) * 6.0F,
      ),
    )
  }
  spans
}

///|
test "one bidi range produces two aligned hit rects and two sets of decorations" {
  let shaper : BidiPort = { inner: @engine.DeterministicMetricsShaper::new(), }
  let bg = @nb.Color::rgb(10, 20, 30)
  let ink = @nb.Color::rgb(30, 20, 10)
  let (driver, label) = query_label(
    "abאב",
    36.0,
    @engine.TextFormat::new(align=End),
    runs=[
      @engine.TextRun::new(
        1,
        3,
        color=ink,
        background=bg,
        underline=true,
        strikethrough=true,
      ),
    ],
  )
  assert_true(driver.frame(shaper) is Staged(_))
  check_hit(driver, shaper, label, 35.0, 6.0, Some(2))
  check_rects(driver, shaper, label, 1, 3, [
    @nb.Rect::new(18.0, 0.0, 6.0, 12.0),
    @nb.Rect::new(30.0, 0.0, 6.0, 12.0),
  ])
  let packet = @engine.decode_packet(
    driver.scene().encode(36.0, 100.0, 1.0, @nb.Color::transparent()),
  )
  assert_eq(packet.quads.map(q => (q.x, q.y, q.w, q.h, q.fill)), [
    (18.0, 0.0, 6.0, 12.0, bg),
    (30.0, 0.0, 6.0, 12.0, bg),
    (18.0, 9.0, 6.0, 1.0, ink),
    (18.0, 5.0, 6.0, 1.0, ink),
    (30.0, 9.0, 6.0, 1.0, ink),
    (30.0, 5.0, 6.0, 1.0, ink),
  ])
}

///|
test "disposing a node scope unregisters its layout handler" {
  let shaper = @engine.DeterministicMetricsShaper::new()
  let (driver, label) = query_label("ab", 18.0, @engine.TextFormat::plain())
  let calls = Ref(0)
  assert_true(
    driver.on_layout(label, _ => {
      calls.val += 1
      false
    }),
  )
  assert_true(driver.frame(shaper) is Staged(_))
  assert_true(calls.val > 0)
  let before = calls.val
  let layouts = driver.layout_runs()
  label.scope().dispose()
  assert_true(driver.frame(shaper, viewport_w=30.0) is Staged(_))
  assert_true(driver.layout_runs() > layouts)
  assert_eq(calls.val, before)
}
