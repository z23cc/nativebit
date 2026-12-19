///|
test "blur preserves manual scrolling and a new IME session reveals the caret again" {
  let (desktop, _, _, _, shaper) = ime_fixture()
  let driver = desktop.host().driver()
  let root = driver.root().unwrap()
  let field = driver
    .mount_text_field(
      root.scope(),
      root,
      88UL,
      @signal.TextBuffer::new(root.scope()),
      style={ ..@engine.TextStyle::default(), wrap: false, },
      layout=@engine.LayoutStyle::default().with_w(Pt(70.0)).with_h(Pt(24.0)),
    )
    .unwrap()
  assert_eq(desktop.step(shaper), 0)
  ime_click(desktop, field)
  assert_eq(desktop.step(shaper), 0)
  let scene = driver.scene()
  assert_eq(scene.focused_id(), field.id())
  let session = driver.ime_session()
  desktop.handle_events([
    typed(session, 1UL, "a long line with its caret well beyond the viewport"),
  ])
  assert_eq(desktop.step(shaper), 0)
  let offset = () => scene.scroll_offset_d(field.id()).unwrap().0
  let revealed = offset()
  assert_true(revealed > 0.0)
  assert_true(driver.ime_caret_rect() is Some(_))
  let r = scene.abs_rect(field.id()).unwrap()
  desktop.handle_events([
    Scroll(1U, 0UL, None, None, true, 0U, r.x + 5.0, r.y + 5.0, -1000.0, 0.0),
  ])
  assert_eq(desktop.step(shaper), 0)
  assert_eq(offset(), 0.0)
  desktop.handle_events([Signal(1U, 0UL, WindowFocusChanged(false))])
  assert_eq(desktop.step(shaper), 0)
  assert_eq(offset(), 0.0)
  assert_true(driver.ime_caret_rect() is None)
  assert_true(driver.ime_model() is None)
  let blurred = driver.ime_session()
  assert_true(blurred > session)
  desktop.handle_events([Signal(1U, 0UL, WindowFocusChanged(true))])
  assert_eq(desktop.step(shaper), 0)
  assert_true(driver.ime_session() > blurred)
  assert_true(driver.ime_model() is Some(_))
  assert_true(driver.ime_caret_rect() is Some(_))
  assert_eq(offset(), revealed)
}

///|
test "blur commits a marked prefix once and hides its caret until refocus" {
  let (desktop, _, buffer, _, shaper) = ime_fixture()
  let driver = desktop.host().driver()
  let session = driver.ime_session()
  desktop.handle_events([typed(session, 1UL, "!"), mark_ni(session, 2UL)])
  assert_eq(desktop.step(shaper), 0)
  assert_eq(buffer.marked(), "ni")
  desktop.handle_events([Signal(1U, 0UL, WindowFocusChanged(false))])
  assert_eq(desktop.step(shaper), 0)
  assert_eq((buffer.text(), buffer.marked()), ("ni!", ""))
  assert_true(driver.ime_caret_rect() is None)
  desktop.handle_events([Signal(1U, 0UL, WindowFocusChanged(true))])
  assert_eq(desktop.step(shaper), 0)
  assert_eq((buffer.text(), buffer.marked()), ("ni!", ""))
  assert_eq(driver.ime_caret_rect().unwrap().0, 2)
}
