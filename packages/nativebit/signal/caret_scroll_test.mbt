///|
priv struct CaretScroll {
  driver : @signal.SceneDriver
  shaper : @engine.DeterministicMetricsShaper
  port : @signal.NodeHandle
  field : @signal.NodeHandle
}

///|
fn CaretScroll::new() -> CaretScroll raise {
  let (_, driver) = sig_driver()
  let root = driver.mount_root(1UL, layout=sig_root_layout()).unwrap()
  let scope = root.scope()
  let scene = driver.scene()
  let row = @engine.LayoutStyle::default().with_w(Pt(160))
  let port = @signal.NodeHandle::box(scope, scene, 2UL, layout={
    ..row.with_h(Pt(80)),
    direction: Column,
    overflow: Clip,
  })
  assert_true(root.append(port))
  let field = driver
    .mount_text_field(
      scope,
      port,
      3UL,
      @signal.TextBuffer::new(scope),
      style={ ..@engine.TextStyle::default(), wrap: false, },
      layout={ ..row.with_h(Pt(28)), flex_shrink: 0, },
    )
    .unwrap()
  let spacer = @signal.NodeHandle::box(scope, scene, 4UL, layout={
    ..row.with_h(Pt(300)),
    flex_shrink: 0,
  })
  assert_true(port.append(spacer))
  let shaper = @engine.DeterministicMetricsShaper::new()
  assert_true(driver.frame(shaper) is Staged(Accepted))
  assert_true(driver.focus_id(field.id()))
  assert_eq(driver.push_key(@signal.KeyInput::text("a")), L1)
  assert_true(driver.frame(shaper) is Staged(Accepted))
  assert_true(driver.ime_caret_visible())
  { driver, shaper, port, field, }
}

///|
fn CaretScroll::scroll_away(self : CaretScroll) -> Unit raise {
  let scene = self.driver.scene()
  assert_true(scene.apply_scroll_request(self.port.id(), 0, 64))
  assert_true(self.driver.frame(self.shaper) is Staged(Accepted))
  assert_eq(scene.scroll_offset_d(self.port.id()), Some((0.0, 64.0)))
  assert_false(self.driver.ime_caret_visible())
  assert_true(self.driver.frame(self.shaper) is Unchanged)
  assert_eq(scene.scroll_offset_d(self.port.id()), Some((0.0, 64.0)))
}

///|
test "reactivating the same single-line field preserves manual ancestor scroll" {
  let f = CaretScroll::new()
  f.scroll_away()
  let d = f.driver
  let before = d.ime_model().unwrap()
  // The field loses and regains input ownership between accepted frames.
  assert_true(d.set_hidden(f.field, true))
  assert_true(d.ime_model() is None)
  assert_true(d.set_hidden(f.field, false))
  assert_true(d.frame(f.shaper) is Staged(Accepted))
  let after = d.ime_model().unwrap()
  assert_true(after.session != before.session)
  assert_eq(after, { ..before, session: after.session, })
  assert_eq(d.scene().scroll_offset_d(f.port.id()), Some((0.0, 64.0)))
  assert_false(d.ime_caret_visible())
}

///|
test "an explicit request reveals a stationary caret through its ancestor only once" {
  let f = CaretScroll::new()
  f.scroll_away()
  let d = f.driver
  let before = d.ime_model().unwrap()
  d.request_caret_reveal()
  assert_true(d.frame(f.shaper) is Staged(Accepted))
  assert_eq(d.ime_model(), Some(before))
  assert_true(d.scene().scroll_offset_d(f.port.id()).unwrap().1 < 64)
  assert_true(d.ime_caret_visible())
  f.scroll_away()
}

///|
test "continued typing reveals the caret through a manually scrolled ancestor" {
  let f = CaretScroll::new()
  f.scroll_away()
  let d = f.driver
  let session = d.ime_session()
  assert_eq(d.push_key(@signal.KeyInput::text("b")), L1)
  assert_true(d.frame(f.shaper) is Staged(Accepted))
  assert_eq(d.ime_session(), session)
  assert_eq(d.ime_model().unwrap().text, "ab")
  assert_true(d.scene().scroll_offset_d(f.port.id()).unwrap().1 < 64)
  assert_true(d.ime_caret_visible())
}

///|
test "typed on the first frame of showing a field" {
  let f = CaretScroll::new()
  f.scroll_away()
  let d = f.driver
  assert_true(d.set_hidden(f.field, true))
  assert_true(d.frame(f.shaper) is Staged(Accepted))
  assert_true(d.set_hidden(f.field, false))
  assert_eq(d.push_key(@signal.KeyInput::text("b")), L1)
  assert_true(d.frame(f.shaper) is Staged(Accepted))
  assert_true(d.ime_caret_visible())
}

///|
test "typed in reactivated window" {
  let f = CaretScroll::new()
  f.scroll_away()
  let d = f.driver
  d.push_window_focus(false)
  assert_true(d.frame(f.shaper) is Staged(Accepted))
  d.push_window_focus(true)
  assert_eq(d.push_key(@signal.KeyInput::text("b")), L1)
  assert_true(d.frame(f.shaper) is Staged(Accepted))
  assert_true(d.ime_caret_visible())
}

///|
test "oversize field first edit with wrapping" {
  let (_, d) = sig_driver()
  let root = d.mount_root(1UL, layout=sig_root_layout()).unwrap()
  let scope = root.scope()
  let scene = d.scene()
  let row = @engine.LayoutStyle::default().with_w(Pt(160))
  let port = @signal.NodeHandle::box(scope, scene, 2UL, layout={
    ..row.with_h(Pt(80)),
    direction: Column,
    overflow: Clip,
  })
  assert_true(root.append(port))
  let field = d
    .mount_text_field(
      scope,
      port,
      3UL,
      @signal.TextBuffer::new(scope, multiline=true),
      layout={ ..row.with_h(Pt(220)), flex_shrink: 0, },
    )
    .unwrap()
  let shaper = @engine.DeterministicMetricsShaper::new()
  assert_true(d.frame(shaper) is Staged(Accepted))
  assert_true(d.focus_id(field.id()))
  assert_eq(d.push_key(@signal.KeyInput::text("a\nb\nc\nd\ne\nf\ng\nh")), L1)
  assert_true(d.frame(shaper) is Staged(Accepted))
  assert_true(d.ime_caret_visible())
}

///|
priv struct RevealAfterLayout {
  d : @signal.SceneDriver
}

///|
impl @signal.FrameWorkPort for RevealAfterLayout with fn ready(_, _, _) {
  true
}

///|
impl @signal.FrameWorkPort for RevealAfterLayout with fn deadline(_) {
  None
}

///|
impl @signal.FrameWorkPort for RevealAfterLayout with fn before_frame(_, _, _) {
  true
}

///|
impl @signal.FrameWorkPort for RevealAfterLayout with fn after_layout(self, _) {
  self.d.request_caret_reveal()
}

///|
impl @signal.FrameWorkPort for RevealAfterLayout with fn flush_commands(_) {
  true
}

///|
test "a viewport reveal issued after layout" {
  let f = CaretScroll::new()
  f.scroll_away()
  let d = f.driver
  let p : RevealAfterLayout = { d, }
  assert_true(d.install_frame_work(p))
  assert_true(d.frame(f.shaper) is Staged(Accepted))
  assert_true(d.ime_caret_visible())
}
