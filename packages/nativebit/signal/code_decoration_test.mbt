///|
fn decorated_code(
  text : String,
  initial : Array[@engine.CodeDecoration],
) -> (CodeFx, @signal.Signal[Array[@engine.CodeDecoration]]) {
  let (_, driver) = sig_driver()
  let root = driver.mount_root(1UL, layout=sig_root_layout()).unwrap()
  let scope = root.scope()
  let buffer = @signal.TextBuffer::new(scope, initial=text, multiline=true)
  let decorations = scope.signal(initial)
  let ops = []
  let (_, field) = driver
    .mount_code_field(
      scope,
      root,
      2UL,
      buffer,
      layout=@engine.LayoutStyle::default().with_w(Pt(160.0)).with_h(Pt(30.0)),
      style={ ..@engine.TextStyle::default(), font_size_pt: 20.0, },
      on_edit_op=op => ops.push(op),
    )
    .unwrap()
  guard driver.bind_code_decorations(field, () => decorations.get()) else {
    abort("bind failed")
  }
  let fx : CodeFx = {
    driver,
    buffer,
    field,
    ops,
    shaper: @engine.DeterministicMetricsShaper::new(),
  }
  (fx, decorations)
}

///|
test "unfocused code squiggles track UTF-16 ranges and color inside the field clip" {
  let red = @nb.Color::rgb(204, 12, 24)
  let blue = @nb.Color::rgb(12, 24, 204)
  let (fx, decorations) = decorated_code("😀abcde\nx\nxyz", [
    Squiggle(2, 5, red),
    Squiggle(10, 13, blue),
    Secondary(2, 5),
  ])
  fx.frame()
  let packet = @engine.decode_packet(fx.driver.staged_packet().unwrap())
  // The deterministic shaper advances 20pt for the emoji and 12pt per Latin letter.
  let marks = packet.quads.filter(q => q.fill == red)
  assert_false(marks.is_empty())
  assert_true(
    marks.all(q => q.x >= 20.0 && q.x + q.w <= 56.0 && q.y >= 16.0 && q.h > 0.0),
  )
  assert_true(marks.any(q => q.x == 20.0))
  assert_true(marks.any(q => q.x + q.w == 56.0))
  // Off-screen lines may be culled or submitted under the box's clip.
  assert_true(packet.quads.all(q => q.fill == red || q.fill == blue))
  let mut clipped = false
  for cmd in packet.cmds {
    match cmd {
      PushClip(0, 0, 160, 30, _) => clipped = true
      PopClip => clipped = false
      DrawQuadRange(_, _) => assert_true(clipped)
      _ => ()
    }
  }
  decorations.set([Squiggle(2, 5, blue)])
  assert_true(fx.driver.frame(fx.shaper) is Staged(_))
  let recolored = field_packet_quads(fx.driver)
  assert_true(recolored.all(q => q.fill == blue))
  assert_eq(
    recolored.map(q => (q.x, q.y, q.w, q.h)),
    marks.map(q => (q.x, q.y, q.w, q.h)),
  )
  decorations.set([])
  assert_true(fx.driver.frame(fx.shaper) is Staged(_))
  assert_eq(field_packet_quads(fx.driver), [])
}

///|
test "secondary ranges paint a selection and endpoint carets without moving the primary" {
  let (fx, decorations) = decorated_code("😀abcde", [
    Secondary(5, 2),
    Secondary(6, 6),
  ])
  fx.frame()
  assert_eq(field_packet_quads(fx.driver), [])
  assert_eq(fx.driver.push_key(@signal.KeyInput::key(@engine.vk_tab)), L4)
  fx.frame()
  let style = @engine.TextOverlayStyle::default()
  let quads = field_packet_quads(fx.driver)
  let selections = quads.filter(q => q.fill == style.selection_bg)
  assert_eq(selections.map(q => (q.x, q.w)), [(20.0, 36.0)])
  let carets = quads.filter(q => q.fill == style.caret_color)
  assert_eq(carets.length(), 3)
  assert_eq(fx.buffer.selection(), (7, 7))
  let primary = fx.driver.ime_caret_rect().unwrap()
  assert_eq(primary.0, 7)
  decorations.set([])
  assert_true(fx.driver.frame(fx.shaper) is Staged(_))
  let single = field_packet_quads(fx.driver)
  assert_eq(single.map(q => q.x), [80.0])
  // Compare against the encoded primary caret since the packet rounds its width.
  let positions : Array[Float] = [20.0, 68.0, 80.0]
  for x in positions {
    assert_true(carets.contains({ ..single[0], x, }))
  }
  assert_eq(fx.driver.ime_caret_rect(), Some(primary))
  assert_true(fx.ops.is_empty())
}

///|
test "IME composition hides code decorations but keeps marked underline and primary caret" {
  let red = @nb.Color::rgb(204, 12, 24)
  let (fx, _) = decorated_code("abcde", [Squiggle(0, 3, red), Secondary(1, 3)])
  fx.frame()
  assert_eq(fx.driver.push_key(@signal.KeyInput::key(@engine.vk_tab)), L4)
  fx.frame()
  let style = @engine.TextOverlayStyle::default()
  let before = field_packet_quads(fx.driver)
  assert_true(before.any(q => q.fill == red))
  assert_true(before.any(q => q.fill == style.selection_bg))
  let session = fx.driver.ime_session()
  assert_true(fx.driver.push_ime_marked("中", session~))
  fx.frame()
  assert_true(fx.buffer.is_composing())
  assert_eq(field_packet_quads(fx.driver).map(q => q.fill), [
    style.underline_unselected,
    style.caret_color,
  ])
  assert_true(fx.driver.push_ime_unmark(session~))
  fx.frame()
  assert_false(fx.buffer.is_composing())
  let after = field_packet_quads(fx.driver)
  assert_true(after.any(q => q.fill == red))
  assert_true(after.any(q => q.fill == style.selection_bg))
  assert_eq(after.filter(q => q.fill == style.caret_color).length(), 2)
}
