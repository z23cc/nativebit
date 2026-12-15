///|
priv struct EditorShaper {
  inner : @engine.DeterministicMetricsShaper
  code_shapes : Map[UInt32, (String, Array[@engine.TextSpan])]
}

///|
impl @engine.TextLayoutPort for EditorShaper with fn font_epoch(self) {
  self.inner.current_font_epoch()
}

///|
impl @engine.TextLayoutPort for EditorShaper with fn shape_paragraph(
  self,
  text,
  size,
  width,
) {
  self.inner.shape_paragraph(text, size, width)
}

///|
impl @engine.TextLayoutPort for EditorShaper with fn shape_code(
  self,
  text,
  size,
  width,
  spans,
) {
  let shape = self.inner.shape_paragraph(text, size, width)
  self.code_shapes[shape.shape_id] = (text, spans.copy())
  shape
}

///|
impl @engine.TextLayoutPort for EditorShaper with fn release_shape(self, id) {
  self.code_shapes.remove(id)
  self.inner.release_shape(id)
}

///|
impl @engine.TextLayoutPort for EditorShaper with fn caret_x_for_utf16(
  self,
  id,
  line,
  index,
) {
  self.inner.caret_x_for_utf16(id, line, index)
}

///|
impl @engine.TextLayoutPort for EditorShaper with fn utf16_for_x(
  self,
  id,
  line,
  x,
) {
  self.inner.utf16_for_x(id, line, x)
}

///|
priv enum EditorTestMsg {
  Editor(@editor.Msg)
  RevealExternal(Int32, String)
}

///|
priv struct EditorFixture {
  runtime : @element.Runtime[@editor.State, EditorTestMsg]
  shaper : EditorShaper
  mut now : UInt64
}

///|
fn EditorFixture::new(
  state : @editor.State,
  height_pt~ : Float = 320.0,
  translate_y~ : Float = 0.0,
  opacity~ : Float = 1.0,
) -> EditorFixture {
  let app : @element.App[@editor.State, EditorTestMsg] = {
    update: fn(state, msg) {
      match msg {
        Editor(msg) => @editor.update(state, msg)
        RevealExternal(start, query) =>
          state.reveal_match(start, query).unwrap_or(state)
      }
    },
    view: fn(state) {
      @editor.view(
        state,
        81UL,
        fn(msg) { Editor(msg) },
        width_pt=640.0,
        height_pt~,
      )
      .translate(0.0, translate_y)
      .opacity(opacity)
    },
    on_host: fn(_) { None },
  }
  let runtime = @element.Runtime::new(app, state, 640.0, height_pt, 1.0)
  runtime.set_ax_capture(true)
  {
    runtime,
    shaper: {
      inner: @engine.DeterministicMetricsShaper::new(),
      code_shapes: Map([]),
    },
    now: 0UL,
  }
}

///|
fn EditorFixture::frame(
  self : EditorFixture,
  events : Array[@engine.HostEvent],
) -> Unit raise {
  self.now += 1_000UL
  ignore(self.runtime.frame(events, self.now, self.shaper, fn(_) { Accepted }))
}

///|
fn EditorFixture::click(
  self : EditorFixture,
  label : String,
  role~ : @element.AxRole = Button,
) -> Unit raise {
  let rect = self.node(label, role~).rect
  let x = rect.x + rect.w / 2.0
  let y = rect.y + rect.h / 2.0
  self.frame([
    Pointer(1U, self.now + 1UL, 1U, Down, Primary, 0U, x, y),
    Pointer(1U, self.now + 2UL, 1U, Up, Primary, 0U, x, y),
  ])
}

///|
fn EditorFixture::node(
  self : EditorFixture,
  label : String,
  role~ : @element.AxRole = TextArea,
) -> @element.AxSnapshotNode raise {
  let nodes = self.runtime.capture_ax_snapshot().unwrap().nodes.filter(fn(
    node,
  ) {
    node.label == label && node.role == role
  })
  assert_eq(nodes.length(), 1, msg="AX control \{label}")
  nodes[0]
}

///|
fn EditorFixture::insert(
  self : EditorFixture,
  text : String,
  start~ : Int32 = -1,
) -> Unit raise {
  self.frame([
    Key(
      1U,
      self.now + 1UL,
      0U,
      0U,
      Down,
      false,
      false,
      self.runtime.ime_session_id(),
      self.now + 1UL,
      text,
      [InsertText(start, 0, text)],
    ),
  ])
}

///|
fn EditorFixture::history_shortcut(
  self : EditorFixture,
  mods : UInt32,
  text : String,
) -> Unit raise {
  self.frame([
    Key(
      1U,
      self.now + 1UL,
      6U,
      mods,
      Down,
      false,
      false,
      self.runtime.ime_session_id(),
      0UL,
      text,
      [],
    ),
  ])
}

///|
fn EditorFixture::assert_keyword(
  self : EditorFixture,
  text : String,
  offset : Int32,
) -> Unit raise {
  let scene = self.runtime.scene()
  let nodes = scene
    .collect_ax_scene_nodes()
    .filter(fn(node) {
      node.kind is Text && node.text == text && scene.is_code_text(node.id)
    })
  assert_eq(nodes.length(), 1)
  let shape_id = scene.shaped_of(nodes[0].id).unwrap().shape_id
  let (shaped_text, spans) = self.shaper.code_shapes[shape_id]
  assert_eq(shaped_text, text)
  assert_true(
    spans.any(fn(span) { span.start == offset && span.end == offset + 3 }),
  )
}

///|
fn EditorFixture::assert_gutter(
  self : EditorFixture,
  numbers : String,
) -> Unit raise {
  let shape_id = self.gutter_shape(numbers)
  assert_eq(self.shaper.code_shapes[shape_id].0, numbers)
}

///|
fn EditorFixture::gutter_shape(
  self : EditorFixture,
  numbers : String,
) -> UInt32 raise {
  let scene = self.runtime.scene()
  let nodes = scene
    .collect_ax_scene_nodes()
    .filter(fn(node) {
      node.kind is Text && node.text == numbers && scene.is_code_text(node.id)
    })
  assert_eq(nodes.length(), 1)
  scene.shaped_of(nodes[0].id).unwrap().shape_id
}

///|
fn gutter_draws(
  packet : FixedArray[Byte],
  gutter_shape : UInt32,
) -> Array[(UInt32, UInt32, Float, Float, UInt32)] raise {
  let draws = []
  for cmd in @engine.decode_packet(packet).cmds {
    if cmd is DrawShape(shape, line, count, x, y, _, opacity, _) &&
      shape == gutter_shape {
      draws.push((line, count, x, y, opacity))
    }
  }
  draws
}

///|
test "extended and presented encoders preserve wrapped editor gutter origins" {
  let source = "abc ".repeat(50) + "\nsecond\nthird"
  let fixture = EditorFixture::new(@editor.State::new(source))
  fixture.frame([])
  let scene = fixture.runtime.scene()
  let gutter = fixture.gutter_shape("1\n2\n3")
  let clear = @nb.Color::transparent()
  let base = scene.encode(640.0, 320.0, 1.0, clear)
  let (extended, _, _) = scene.encode_ext(
    640.0, 320.0, 1.0, clear, @engine.host_cap_all,
  )
  let presented = scene.encode_presented(640.0, 320.0, 1.0, clear)
  let base_draws = gutter_draws(base, gutter)
  assert_eq(base_draws.map(fn(draw) { (draw.0, draw.1) }), [
    (0U, 1U),
    (1U, 1U),
    (2U, 1U),
  ])
  assert_eq(gutter_draws(extended, gutter), base_draws)
  assert_eq(gutter_draws(presented, gutter), base_draws)
  fixture.runtime.dispose(fixture.shaper, @engine.DeterministicIconPort::new())

  let shifted = EditorFixture::new(
    @editor.State::new(source),
    translate_y=23.0,
    opacity=0.5,
  )
  shifted.frame([])
  let scene = shifted.runtime.scene()
  let gutter = shifted.gutter_shape("1\n2\n3")
  let (extended, _, _) = scene.encode_ext(
    640.0, 320.0, 1.0, clear, @engine.host_cap_all,
  )
  let presented = scene.encode_presented(640.0, 320.0, 1.0, clear)
  let shifted_draws = gutter_draws(extended, gutter)
  assert_eq(gutter_draws(presented, gutter), shifted_draws)
  assert_eq(shifted_draws.length(), base_draws.length())
  for i, draw in shifted_draws {
    let (line, count, x, y, _) = base_draws[i]
    assert_eq((draw.0, draw.1, draw.2, draw.4), (line, count, x, 32768U))
    assert_true((draw.3 - y - 23.0).abs() < 0.001)
  }
  shifted.runtime.dispose(shifted.shaper, @engine.DeterministicIconPort::new())
}

///|
test "typing into the editor updates the document, gutter, syntax and history" {
  let original = "let x = 1\nlet y = 2"
  let inserted = "// 😀\n"
  let fixture = EditorFixture::new(
    @editor.State::new(original, language=MoonBit),
  )
  fixture.frame([])
  fixture.assert_gutter("1\n2")
  fixture.assert_keyword(original, 0)

  fixture.click("Code editor", role=TextArea)
  assert_true(fixture.node("Code editor").focused)
  fixture.insert(inserted, start=0)
  assert_eq(fixture.runtime.state().text(), inserted + original)
  assert_eq(fixture.runtime.state().selection_range(), (6, 6))
  assert_true(fixture.runtime.state().can_undo())
  fixture.assert_gutter("1\n2\n3")
  fixture.assert_keyword(inserted + original, 6)

  for primary in [@engine.mod_meta, @engine.mod_ctrl] {
    fixture.runtime.set_primary_mod(primary)
    fixture.history_shortcut(primary, "z")
    assert_eq(fixture.node("Code editor").value, original)
    fixture.assert_gutter("1\n2")
    assert_true(fixture.runtime.state().can_redo())

    fixture.history_shortcut(primary | @engine.mod_shift, "Z")
    assert_eq(fixture.node("Code editor").value, inserted + original)
    fixture.assert_gutter("1\n2\n3")
    assert_false(fixture.runtime.state().can_redo())
  }
  fixture.runtime.dispose(fixture.shaper, @engine.DeterministicIconPort::new())
}

///|
test "find and replace controls update the document through runtime events" {
  let original = "😀 let x\nlet y"
  let fixture = EditorFixture::new(@editor.State::new(original))
  fixture.frame([])
  fixture.click("Find", role=TextField)
  fixture.insert("let")
  assert_eq(fixture.runtime.state().match_count(), 2)
  assert_eq(fixture.node("Code editor").value, original)

  fixture.click("Next")
  let document = fixture.node("Code editor")
  assert_eq((document.sel_start, document.sel_len), (3, 3))
  fixture.click("Previous")
  assert_eq(fixture.runtime.state().selection_range(), (9, 12))

  fixture.click("Replace with", role=TextField)
  fixture.insert("val")
  fixture.click("Replace")
  assert_eq(fixture.node("Code editor").value, "😀 let x\nval y")
  assert_eq(fixture.runtime.state().selection_range(), (3, 6))
  fixture.click("Replace all")
  assert_eq(fixture.node("Code editor").value, "😀 val x\nval y")
  assert_eq(fixture.runtime.state().match_count(), 0)

  fixture.click("Undo")
  assert_eq(fixture.node("Code editor").value, "😀 let x\nval y")
  fixture.click("Redo")
  assert_eq(fixture.node("Code editor").value, "😀 val x\nval y")
  fixture.runtime.dispose(fixture.shaper, @engine.DeterministicIconPort::new())
}

///|
test "submitting Find reveals an offscreen match and preserves later manual scrolling" {
  let prefix = "plain line\n".repeat(64)
  let fixture = EditorFixture::new(
    @editor.State::new(prefix + "needle\n" + prefix),
    height_pt=200.0,
  )
  fixture.frame([])
  fixture.click("Code editor", role=TextArea)
  let scene = fixture.runtime.scene()
  let document_id = scene.focused_id()
  fixture.click("Find", role=TextField)
  fixture.insert("needle")
  assert_true(fixture.node("Find", role=TextField).focused)
  assert_eq(scene.scroll_offset(document_id), Some((0.0, 0.0)))

  let before_find = scene.accepted_frame_id()
  fixture.frame([
    Key(
      1U,
      fixture.now + 1UL,
      36U,
      0U,
      Down,
      false,
      false,
      fixture.runtime.ime_session_id(),
      fixture.now + 1UL,
      "\n",
      [Selector(@engine.sel_insert_newline)],
    ),
  ])
  assert_true(scene.accepted_frame_id() > before_find)
  assert_true(fixture.node("Find", role=TextField).focused)
  let hit = (prefix.length(), prefix.length() + "needle".length())
  assert_eq(fixture.runtime.state().selection_range(), hit)
  let (_, revealed_y) = scene.scroll_offset(document_id).unwrap()
  assert_true(revealed_y > 0.0)

  let rect = fixture.node("Code editor").rect
  fixture.frame([
    Scroll(
      1U,
      fixture.now + 1UL,
      None,
      Changed,
      true,
      0U,
      rect.x + rect.w / 2.0,
      rect.y + rect.h / 2.0,
      0.0,
      -revealed_y - 1.0,
    ),
  ])
  assert_eq(scene.scroll_offset(document_id), Some((0.0, 0.0)))
  fixture.click("Replace with", role=TextField)
  fixture.insert("replacement")
  assert_eq(fixture.runtime.state().selection_range(), hit)
  assert_eq(scene.scroll_offset(document_id), Some((0.0, 0.0)))
  fixture.runtime.dispose(fixture.shaper, @engine.DeterministicIconPort::new())
}

///|
test "external search reveals its offscreen hit while Find retains focus and query" {
  let prefix = "plain line\n".repeat(64) + "😀"
  let text = prefix + "needle"
  let fixture = EditorFixture::new(@editor.State::new(text), height_pt=200.0)
  fixture.frame([])
  fixture.click("Code editor", role=TextArea)
  let scene = fixture.runtime.scene()
  let document_id = scene.focused_id()
  fixture.click("Find", role=TextField)
  fixture.insert("plain")
  assert_eq(scene.scroll_offset(document_id), Some((0.0, 0.0)))
  assert_eq(fixture.runtime.state().match_count(), 64)

  let hit = @editor.search_text(text, "needle", 1)[0]
  let before = scene.accepted_frame_id()
  fixture.runtime.dispatch_msg(RevealExternal(hit.start, "needle"))
  fixture.frame([])
  assert_true(scene.accepted_frame_id() > before)
  assert_eq(
    fixture.runtime.state().selection_range(),
    (prefix.length(), text.length()),
  )
  let (_, y) = scene.scroll_offset(document_id).unwrap()
  assert_true(y > 0.0)
  let find = fixture.node("Find", role=TextField)
  assert_true(find.focused)
  assert_eq(find.value, "plain")
  assert_eq(fixture.runtime.state().match_count(), 64)
  assert_false(fixture.runtime.state().can_undo())
  fixture.runtime.dispose(fixture.shaper, @engine.DeterministicIconPort::new())
}

///|
test "external reveal refuses while a document or search field holds marked text" {
  let fields : Array[(String, @element.AxRole)] = [
    ("Code editor", TextArea),
    ("Find", TextField),
    ("Replace with", TextField),
  ]
  for (label, role) in fields {
    let fixture = EditorFixture::new(@editor.State::new("needle at the start"))
    fixture.frame([])
    fixture.click(label, role~)
    fixture.frame([
      Key(
        1U,
        fixture.now + 1UL,
        0U,
        0U,
        Down,
        false,
        false,
        fixture.runtime.ime_session_id(),
        fixture.now + 1UL,
        "ni",
        [SetMarkedText(-1, 0, 2, 0, "ni", [])],
      ),
    ])
    let state = fixture.runtime.state()
    assert_true(state.is_composing(), msg=label)
    assert_eq(state.text(), "needle at the start")
    assert_true(state.reveal_match(0, "needle") is None, msg=label)
    fixture.runtime.dispose(
      fixture.shaper,
      @engine.DeterministicIconPort::new(),
    )
  }
}
