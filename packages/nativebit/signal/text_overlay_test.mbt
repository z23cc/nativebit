///|
fn field_packet_quads(
  driver : @signal.SceneDriver,
) -> Array[@engine.NbQuad] raise {
  @engine.decode_packet(driver.staged_packet().unwrap()).quads
}

///|
test "production field paints caret selection and marked underline, and commits geometry with the frame" {
  let (_, driver) = sig_driver()
  let scene = driver.scene()
  let root = driver.mount_root(1UL, layout=sig_root_layout()).unwrap()
  let scope = root.scope()
  let buffer = @signal.TextBuffer::new(scope, initial="abc")
  let field = driver
    .mount_text_field(
      scope,
      root,
      2UL,
      buffer,
      layout=@engine.LayoutStyle::default().with_w(Pt(160.0)).with_h(Pt(25.0)),
    )
    .unwrap()
  let button = @signal.NodeHandle::box(
    scope,
    scene,
    3UL,
    layout=@engine.LayoutStyle::default().with_w(Pt(160.0)).with_h(Pt(25.0)),
  )
  assert_true(root.append(button))
  assert_true(scene.set_control_flags(button.id(), @engine.ctrl_focusable))
  let shaper = @engine.DeterministicMetricsShaper::new()
  let style = @engine.TextOverlayStyle::default()
  assert_true(driver.frame(shaper) is Staged(_))
  assert_eq(field_packet_quads(driver), [])
  assert_true(driver.ime_caret_rect() is None)

  assert_eq(driver.push_key(@signal.KeyInput::key(@engine.vk_tab)), L4)
  assert_true(driver.frame(shaper) is Staged(_))
  assert_eq(scene.focused_id(), field.id())
  let first = driver.ime_caret_rect().unwrap()
  assert_eq(first.0, 3)
  assert_eq(field_packet_quads(driver).map(q => q.fill), [style.caret_color])

  assert_eq(
    driver.push_key(
      @signal.KeyInput::selector(@engine.sel_move_left_and_modify_selection),
    ),
    L1,
  )
  let (w, h) = driver.viewport()
  assert_true(
    driver.begin_frame(w, h, 1.0, @nb.Color::rgb(0, 0, 0), shaper) is Staged(_),
  )
  assert_eq(field_packet_quads(driver).map(q => q.fill), [
    style.selection_bg,
    style.caret_color,
  ])
  assert_eq(driver.ime_caret_rect(), Some(first))
  driver.on_submit_result(Retry)
  assert_eq(driver.ime_caret_rect(), Some(first))
  driver.on_submit_result(Accepted)
  let selected = driver.ime_caret_rect().unwrap()
  assert_eq(selected.0, 2)
  assert_true(selected.1.x < first.1.x)

  let session = driver.ime_session()
  assert_true(
    driver.push_ime_marked("中文", session~, sel_start=0, sel_len=1),
  )
  assert_true(driver.frame(shaper) is Staged(_))
  assert_eq(field_packet_quads(driver).map(q => q.fill), [
    style.selection_bg,
    style.underline_unselected,
    style.caret_color,
  ])

  let rect = scene.abs_rect(button.id()).unwrap()
  driver.push_pointer(rect.x + 2.0, rect.y + 2.0, Down)
  assert_true(driver.frame(shaper) is Staged(_))
  assert_eq(scene.focused_id(), button.id())
  // The composition replaced the selected `c`, so the committed value changed.
  // Rule L1: pressing the button is a handoff, so the field commits its
  // composition (the second edit) before the host session ends.
  assert_eq(driver.take_actions(), [
    TextEdited(2),
    TextEdited(2),
    DiscardIme(session),
  ])
  assert_eq(buffer.text(), "ab中文")
  assert_false(buffer.is_composing())
  assert_eq(field_packet_quads(driver), [])
  assert_true(driver.ime_caret_rect() is None)
}

///|
test "production field reveals after a batch of edits returns to its prior caret" {
  let (_, driver) = sig_driver()
  let scene = driver.scene()
  let root = driver.mount_root(1UL, layout=sig_root_layout()).unwrap()
  let scope = root.scope()
  let buffer = @signal.TextBuffer::new(scope, initial="abcdefghijklmnop")
  let field = driver
    .mount_text_field(
      scope,
      root,
      2UL,
      buffer,
      style={ ..@engine.TextStyle::default(), wrap: false, },
      layout=@engine.LayoutStyle::default().with_w(Pt(25.0)).with_h(Pt(25.0)),
    )
    .unwrap()
  let shaper = @engine.DeterministicMetricsShaper::new()
  assert_true(driver.frame(shaper) is Staged(_))
  assert_eq(driver.push_key(@signal.KeyInput::key(@engine.vk_tab)), L4)
  assert_true(driver.frame(shaper) is Staged(_))
  let revealed = scene.scroll_offset_d(field.id()).unwrap()
  assert_true(revealed.0 > 0.0)
  assert_true(scene.apply_scroll_request(field.id(), 0.0, 0.0))
  assert_true(driver.frame(shaper) is Staged(_))
  assert_eq(scene.scroll_offset_d(field.id()), Some((0.0, 0.0)))

  assert_eq(
    driver.push_key(@signal.KeyInput::selector(@engine.sel_move_left)),
    L1,
  )
  assert_eq(
    driver.push_key(@signal.KeyInput::selector(@engine.sel_move_right)),
    L1,
  )
  assert_true(driver.frame(shaper) is Staged(_))
  assert_eq(scene.scroll_offset_d(field.id()), Some(revealed))
}
