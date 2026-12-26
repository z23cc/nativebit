///|
priv struct EditorShaper {
  inner : @engine.DeterministicMetricsShaper
  mut calls : Int32
  code_shapes : Map[UInt32, (String, Array[@engine.TextRun])]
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
impl @engine.TextLayoutPort for EditorShaper with fn shape_styled(self, req) {
  self.calls += 1
  let shape = @engine.TextLayoutPort::shape_styled(self.inner, req)
  self.code_shapes[shape.shape_id] = (req.text, req.runs.copy())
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
priv struct EditorFixture {
  f : Fx
  ed : @widgets.CodeEditor
  field : @signal.NodeHandle
  box : @engine.StableId
  shaper : EditorShaper
  open : @signal.Signal[Bool]
}

///|
fn EditorFixture::new(
  text : String,
  height~ : Float = 320.0,
  toggle~ : Bool = false,
) -> EditorFixture raise {
  let f = fx(w=640.0, h=height)
  let ed = @widgets.CodeEditor::new(f.driver, f.scope, text, language=MoonBit)
  let open = f.scope.signal(false)
  let field = f.ui.code_editor(
    f.scope,
    f.root,
    81UL,
    ed,
    width=640.0,
    height~,
    find_open?=if toggle { Some(() => open.get()) } else { None },
  )
  let shaper : EditorShaper = {
    inner: @engine.DeterministicMetricsShaper::new(),
    calls: 0,
    code_shapes: Map([]),
  }
  assert_true(
    f.driver.frame(shaper, viewport_w=640.0, viewport_h=height)
    is Staged(Accepted),
  )
  let box = f.scene().find_unique_by_key(part_key_of(81UL, 0x434F4445UL))
  assert_true(f.scene().is_valid(box))
  { f, ed, field, box, shaper, open, }
}

///|
fn EditorFixture::frame(self : EditorFixture) -> Unit raise {
  assert_true(
    self.f.driver.frame(self.shaper) is (Staged(Accepted) | Unchanged),
  )
}

///|
fn EditorFixture::ax(self : EditorFixture, label : String) -> AxView raise {
  let records = ax_view(self.f.driver.encode_ax_packet_v7(1U).unwrap())
  for item in records {
    if item.label == label && has_any(item.flags, ax_settable | ax_press) {
      return item
    }
  }
  fail("missing editor control " + label)
}

///|
fn EditorFixture::control(
  self : EditorFixture,
  label : String,
) -> @engine.StableId raise {
  let pk = self.ax(label).packed
  { idx: pk.to_uint().reinterpret_as_int(), gen: (pk >> 32).to_uint(), }
}

///|
fn EditorFixture::click(self : EditorFixture, label : String) -> Unit raise {
  let id = self.control(label)
  let rect = self.f.scene().abs_rect(id).unwrap()
  self.f.driver.push_pointer(rect.x + 3.0, rect.y + 3.0, Down)
  self.f.driver.push_pointer(rect.x + 3.0, rect.y + 3.0, Up)
  self.frame()
}

///|
fn EditorFixture::insert(self : EditorFixture, text : String) -> Unit raise {
  assert_eq(self.f.driver.push_key(@signal.KeyInput::text(text)), L1)
  self.frame()
}

///|
fn EditorFixture::assert_keyword(
  self : EditorFixture,
  text : String,
  offset : Int32,
) -> Unit raise {
  let scene = self.f.scene()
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
  let shape_id = self.gutter_shape(numbers).shape_id
  assert_eq(self.shaper.code_shapes[shape_id].0, numbers)
}

///|
fn EditorFixture::gutter_shape(
  self : EditorFixture,
  numbers : String,
) -> @engine.ShapedParagraph raise {
  let scene = self.f.scene()
  let nodes = scene
    .collect_ax_scene_nodes()
    .filter(fn(node) {
      node.kind is Text && node.text == numbers && scene.is_code_text(node.id)
    })
  assert_eq(nodes.length(), 1)
  scene.shaped_of(nodes[0].id).unwrap()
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
  let fixture = EditorFixture::new(source)
  let scene = fixture.f.scene()
  let numbers = fixture.gutter_shape("1\n2\n3")
  let gutter = numbers.shape_id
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
  // DrawShape positions the whole paragraph. Add each label's own baseline.
  let baseline = (i : Int32) => base_draws[i].3 + numbers.lines[i].baseline_y_pt
  let first_gap = baseline(1) - baseline(0)
  let second_gap = baseline(2) - baseline(1)
  assert_true(first_gap > second_gap && second_gap > 0.0)
  assert_eq(gutter_draws(extended, gutter), base_draws)
  assert_eq(gutter_draws(presented, gutter), base_draws)

  // Signal exposes paint on handles. Attach the root transform using
  // the engine's presentation metadata without replacing the live tree.
  fixture.f.root.bind_paint(() => {
    Some({ ..@engine.PaintStyle::default(), opacity: 0.5, })
  })
  fixture.frame()
  let arena = @engine.FrameArena::new()
  let root = arena.push_box(
    -1,
    1UL,
    @engine.LayoutStyle::default(),
    None,
    -1,
    -1,
  )
  arena.set_root(root)
  arena.set_transform(
    root,
    { ..@engine.TransformStyle::default(), translate_y_pt: 23.0, },
    [],
  )
  scene.sync_springs_after_reconcile(arena)
  scene.sync_spring_targets(1UL)
  ignore(scene.evaluate_springs_and_xforms(1UL))
  let gutter = fixture.gutter_shape("1\n2\n3").shape_id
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
}

///|
test "typing into the editor updates the document, gutter, syntax and history" {
  let original = "let x = 1\nlet y = 2"
  let inserted = "// 😀\n"
  let v = EditorFixture::new(original)
  v.assert_gutter("1\n2")
  v.assert_keyword(original, 0)
  v.click("Code editor")
  assert_true(v.f.is_focused(v.field))
  assert_true(
    v.f.driver.push_ime_commit(
      inserted,
      session=v.f.driver.ime_session(),
      replace_start=0,
      replace_len=0,
    ),
  )
  v.frame()
  assert_eq(v.ed.text(), inserted + original)
  assert_eq(v.ed.selection_range(), (6, 6))
  assert_true(v.ed.can_undo())
  v.assert_gutter("1\n2\n3")
  v.assert_keyword(inserted + original, 6)
  for primary in [@engine.mod_meta, @engine.mod_ctrl] {
    v.f.driver.set_primary_mod(primary)
    assert_eq(v.f.driver.push_key(@signal.KeyInput::chord(primary, 'z')), L3)
    v.frame()
    assert_eq(v.ax("Code editor").value, original)
    v.assert_gutter("1\n2")
    assert_true(v.ed.can_redo())
    assert_eq(
      v.f.driver.push_key(
        @signal.KeyInput::chord(primary | @engine.mod_shift, 'z'),
      ),
      L3,
    )
    v.frame()
    assert_eq(v.ax("Code editor").value, inserted + original)
    v.assert_gutter("1\n2\n3")
    assert_false(v.ed.can_redo())
  }
}

///|
test "find and replace controls update the document through runtime events" {
  let original = "😀 let x\nlet y"
  let v = EditorFixture::new(original)
  v.click("Find")
  v.insert("let")
  assert_eq(v.ed.match_count(), 2)
  assert_eq(v.ax("Code editor").value, original)
  v.click("Next")
  assert_eq(v.ed.selection_range(), (3, 6))
  v.click("Previous")
  assert_eq(v.ed.selection_range(), (9, 12))
  v.click("Replace with")
  v.insert("val")
  v.click("Replace")
  assert_eq(v.ax("Code editor").value, "😀 let x\nval y")
  assert_eq(v.ed.selection_range(), (3, 6))
  v.click("Replace all")
  assert_eq(v.ax("Code editor").value, "😀 val x\nval y")
  assert_eq(v.ed.match_count(), 0)
  v.click("Undo")
  assert_eq(v.ax("Code editor").value, "😀 let x\nval y")
  v.click("Redo")
  assert_eq(v.ax("Code editor").value, "😀 val x\nval y")
}

///|
test "submitting Find reveals an offscreen match and preserves later manual scrolling" {
  let prefix = "plain line\n".repeat(64)
  let v = EditorFixture::new(prefix + "needle\n" + prefix, height=200.0)
  let scene = v.f.scene()
  v.click("Code editor")
  v.click("Find")
  v.insert("needle")
  let find = v.control("Find")
  assert_eq(v.f.focused(), find)
  assert_eq(scene.scroll_offset(v.box), Some((0.0, 0.0)))
  let before = scene.accepted_frame_id()
  v.f.driver.push_host_key(
    Window,
    @engine.vk_return,
    0U,
    session=v.f.driver.ime_session(),
    seq=1UL,
    chars="\n",
    interps=[Selector(@engine.sel_insert_newline)],
  )
  v.frame()
  assert_true(scene.accepted_frame_id() > before)
  assert_eq(v.f.focused(), find)
  let hit = (prefix.length(), prefix.length() + 6)
  assert_eq(v.ed.selection_range(), hit)
  let (_, y) = scene.scroll_offset(v.box).unwrap()
  assert_true(y > 0.0)
  let r = scene.abs_rect(v.box).unwrap()
  assert_true(
    v.f.driver.push_scroll(
      r.x + r.w / 2.0,
      r.y + r.h / 2.0,
      0.0,
      -y - 1.0,
      precise=true,
    ),
  )
  v.frame()
  assert_eq(scene.scroll_offset(v.box), Some((0.0, 0.0)))
  v.click("Replace with")
  v.insert("replacement")
  assert_eq(v.ed.selection_range(), hit)
  assert_eq(scene.scroll_offset(v.box), Some((0.0, 0.0)))
}

///|
test "external search reveals its offscreen hit while Find retains focus and query" {
  let prefix = "plain line\n".repeat(64) + "😀"
  let text = prefix + "needle"
  let v = EditorFixture::new(text, height=200.0)
  let scene = v.f.scene()
  v.click("Code editor")
  v.click("Find")
  v.insert("plain")
  assert_eq(scene.scroll_offset(v.box), Some((0.0, 0.0)))
  assert_eq(v.ed.match_count(), 64)
  let before = scene.accepted_frame_id()
  let hit = @widgets.search_text(text, "needle", 1)[0]
  assert_true(v.ed.reveal_range(hit.start, "needle"))
  v.frame()
  assert_true(scene.accepted_frame_id() > before)
  assert_eq(v.ed.selection_range(), (prefix.length(), text.length()))
  assert_true(scene.scroll_offset(v.box).unwrap().1 > 0.0)
  assert_eq(v.f.focused(), v.control("Find"))
  assert_eq(v.ax("Find").value, "plain")
  assert_eq(v.ed.match_count(), 64)
  assert_false(v.ed.can_undo())
}

///|
test "external reveal refuses while a document or search field holds marked text" {
  for label in ["Code editor", "Find", "Replace with"] {
    let v = EditorFixture::new("needle at the start")
    v.click(label)
    assert_eq(v.f.focused(), v.control(label))
    assert_true(
      v.f.driver.push_ime_marked("ni", session=v.f.driver.ime_session()),
    )
    v.frame()
    assert_true(v.ed.is_composing(), msg=label)
    assert_eq(v.ed.text(), "needle at the start")
    let selection = v.ed.selection_range()
    assert_false(v.ed.reveal_range(0, "needle"), msg=label)
    assert_eq(v.ed.selection_range(), selection)
    assert_true(v.ed.is_composing())
  }
}

///|
test "find_open mounts only search controls and focuses Find on each opening" {
  let v = EditorFixture::new("hello", toggle=true)
  for i in 0..<2 {
    let records = ax_view(v.f.driver.encode_ax_packet_v7(1U).unwrap())
    assert_false(
      records.any(a => a.label == "Find" || a.label == "Replace with"),
    )
    v.click("Code editor")
    assert_true(v.f.is_focused(v.field))
    v.open.set(true)
    v.frame()
    assert_eq(v.f.focused(), v.control("Find"))
    assert_true(v.control("Replace with").is_present())
    let records = ax_view(v.f.driver.encode_ax_packet_v7(1U).unwrap())
    assert_false(records.any(a => a.label == "Undo" || a.label == "Redo"))
    if i == 0 {
      v.insert("hello")
    }
    assert_eq(v.ax("Find").value, "hello")
    v.open.set(false)
    v.frame()
  }
}

///|
test "code editor keeps its committed source through a composition and its discard" {
  let v = EditorFixture::new("Hello World")
  v.click("Code editor")
  assert_true(v.ed.set_query("World"))
  assert_true(v.ed.reveal_range(6, "World"))
  let d = v.f.driver
  assert_true(d.push_ime_marked("n", session=d.ime_session()))
  v.frame()
  assert_eq(v.ed.text(), "Hello World")
  assert_eq(v.ed.match_count(), 1)
  assert_true(d.set_hidden(v.field, true))
  v.frame()
  assert_eq(v.ed.text(), "Hello World")
  assert_eq(v.ed.buffer().state().text, "Hello World")
  assert_false(v.ed.is_composing())
}

///|
test "unmounting a composing code editor loses no unsaved text" {
  let f = fx(w=640.0, h=200.0)
  let e = @widgets.CodeEditor::new(f.driver, f.scope, "")
  let sc = f.scope.child()
  let field = f.ui.code_editor(sc, f.root, 81UL, e, width=640.0, height=200.0, find_open=() => {
    false
  })
  f.frame()
  let d = f.driver
  assert_true(d.focus_id(field.id()))
  ignore(d.push_key(@signal.KeyInput::text("unsaved")))
  assert_true(e.reveal_range(0, "unsaved"))
  assert_true(d.push_ime_marked("n", session=d.ime_session()))
  sc.dispose()
  f.frame()
  assert_eq(e.text(), "unsaved")
  assert_eq(e.selection_range(), (0, 7))
  assert_true(e.can_undo())
  // Mounted again, the document and its history carry on.
  let field = f.ui.code_editor(
    f.scope,
    f.root,
    81UL,
    e,
    width=640.0,
    height=200.0,
    find_open=() => false,
  )
  f.frame()
  assert_true(d.focus_id(field.id()))
  ignore(d.push_key(@signal.KeyInput::text("!")))
  assert_eq(e.text(), "!")
  assert_true(e.undo())
  assert_eq(e.text(), "unsaved")
}

///|
test "a reload behind the history's back starts a new history" {
  let v = EditorFixture::new("old")
  v.click("Code editor")
  assert_true(v.ed.reveal_range(0, "old"))
  ignore(
    v.f.driver.push_key(@signal.KeyInput::selector(@engine.sel_delete_backward)),
  )
  assert_eq(v.ed.text(), "")
  assert_true(v.f.driver.reload_text(v.ed.buffer(), "new"))
  assert_false(v.ed.can_undo())
  assert_false(v.ed.undo())
  assert_eq(v.ed.text(), "new")
  // What is typed after it is undoable again.
  v.insert("!")
  assert_true(v.ed.undo())
  assert_eq(v.ed.text(), "new")
  // A reveal or a find after a reload does not bring the old history back.
  for find in [false, true] {
    let v = EditorFixture::new("old")
    v.click("Code editor")
    assert_true(v.ed.reveal_range(0, "old"))
    ignore(
      v.f.driver.push_key(
        @signal.KeyInput::selector(@engine.sel_delete_backward),
      ),
    )
    assert_true(v.f.driver.reload_text(v.ed.buffer(), "new"))
    if find {
      assert_true(v.ed.set_query("new"))
      assert_true(v.ed.find_next())
    } else {
      assert_true(v.ed.reveal_range(0, "new"))
    }
    assert_false(v.ed.can_undo())
    assert_false(v.ed.undo())
    assert_eq(v.ed.text(), "new")
  }
}

///|
test "code editor undo and replace take effect immediately after Retry" {
  let v = EditorFixture::new("hello")
  v.click("Code editor")
  ignore(v.f.driver.push_key(@signal.KeyInput::text("!")))
  let d = v.f.driver
  assert_true(
    d.frame(v.shaper, clear_color=@nb.Color::transparent(), submit=_ => Retry)
    is Staged(Retry),
  )
  assert_eq(v.ed.text(), "!hello")
  assert_true(v.ed.can_undo())
  assert_false(v.ed.can_redo())
  assert_true(v.ed.undo())
  assert_eq(v.ed.text(), "hello")
  assert_true(d.frame(v.shaper) is Staged(Accepted))
  assert_eq(v.ed.text(), "hello")
  assert_true(v.ed.redo())
  assert_eq(v.ed.text(), "!hello")
  let v = EditorFixture::new("aa")
  assert_true(v.ed.set_query("aa"))
  assert_true(v.ed.set_replacement("bb"))
  let d = v.f.driver
  assert_true(
    d.frame(v.shaper, clear_color=@nb.Color::transparent(), submit=_ => Retry)
    is Staged(Retry),
  )
  assert_eq(v.ed.text(), "aa")
  assert_false(v.ed.can_undo())
  assert_true(v.ed.replace_all())
  assert_eq(v.ed.text(), "bb")
  assert_true(v.ed.can_undo())
  assert_true(d.frame(v.shaper) is Staged(Accepted))
  assert_eq(v.ed.text(), "bb")
}

///|
test "code editor replaces nothing while its replacement composes" {
  let v = EditorFixture::new("foo foo")
  assert_true(v.ed.set_query("foo"))
  assert_true(v.ed.set_replacement("bar"))
  v.frame()
  let replace_all = v.ax("Replace all").packed
  v.click("Replace with")
  let d = v.f.driver
  assert_true(d.push_ime_marked("x", session=d.ime_session()))
  v.frame()
  assert_true(v.ed.is_composing())
  assert_false(v.ed.replace_all())
  assert_false(v.ed.replace_current())
  ignore(d.push_ax_action_packed(1, replace_all))
  v.frame()
  assert_eq(v.ed.text(), "foo foo")
}

///|
test "a reveal asked before the editor mounts scrolls in its first frame" {
  for autofocus in [false, true] {
    let p = "test\n".repeat(80)
    let f = fx(w=640.0, h=200.0)
    let e = @widgets.CodeEditor::new(f.driver, f.scope, p + "needle")
    assert_true(e.reveal_range(p.length(), "needle"))
    let field = f.ui.code_editor(
      f.scope,
      f.root,
      81UL,
      e,
      width=640.0,
      height=200.0,
      find_open=() => false,
    )
    if autofocus {
      @widgets.focus_scope(f.root, autofocus=true)
    }
    let shaper : EditorShaper = {
      inner: @engine.DeterministicMetricsShaper::new(),
      calls: 0,
      code_shapes: Map([]),
    }
    ignore(f.driver.frame(shaper, viewport_w=640.0, viewport_h=200.0))
    let box = f.scene().find_unique_by_key(part_key_of(81UL, 0x434F4445UL))
    let first = f.scene().scroll_offset(box).unwrap().1
    assert_true(first > 1000.0)
    assert_eq(f.is_focused(field), autofocus)
    ignore(f.driver.frame(shaper, viewport_w=640.0, viewport_h=200.0))
    assert_eq(f.scene().scroll_offset(box).unwrap().1, first)
  }
}

///|
test "code editor undoes repeated typing at the start in one step" {
  let v = EditorFixture::new("abc")
  v.click("Code editor")
  v.f.driver.set_edit_state(v.ed.buffer(), {
    ..v.ed.buffer().state(),
    anchor: 0,
    focus: 0,
  })
  |> ignore
  assert_eq(v.ed.selection_range(), (0, 0))
  v.insert("a")
  v.insert("b")
  assert_eq(v.ed.text(), "ababc")
  assert_true(v.ed.undo())
  assert_eq(v.ed.text(), "abc")
}

///|
test "the code editor's line numbers follow the palette" {
  let v = EditorFixture::new("a\nb")
  let scene = v.f.scene()
  let gutter = scene
    .collect_ax_scene_nodes()
    .filter(n => n.kind is Text && n.text == "1\n2")[0].id
  let dark = @widgets.Palette::dark()
  assert_true(scene.text_of(gutter).unwrap().1.color != dark.text_muted)
  v.f.ui.set_palette(dark)
  v.frame()
  assert_eq(scene.text_of(gutter).unwrap().1.color, dark.text_muted)
}

///|
test "code editor follows its size signals without replacing the focused field" {
  let f = fx(w=640.0, h=400.0)
  let w = f.scope.signal(560.0F)
  let h = f.scope.signal(320.0F)
  let ed = @widgets.CodeEditor::new(f.driver, f.scope, "draft")
  let field = f.ui.code_editor(
    f.scope,
    f.root,
    81UL,
    ed,
    width=640,
    height=400,
    size=() => (w.get(), h.get()),
  )
  f.frame()
  let scene = f.scene()
  let root = scene.find_unique_by_key(81UL)
  let before = scene.layout_rect(root).unwrap()
  assert_eq((before.w, before.h), (560.0, 320.0))
  let id = field.id()
  assert_true(f.driver.focus_id(id))
  w.set(480.0)
  h.set(240.0)
  f.frame()
  let after = scene.layout_rect(root).unwrap()
  assert_eq((after.w, after.h), (480.0, 240.0))
  assert_eq(f.focused(), id)
  assert_true(field.is_alive())
}

///|
test "Find and Replace keep tabs and long replacements but reject line breaks" {
  let v = EditorFixture::new("a\tb, a\tb")
  v.click("Find")
  v.insert("a\tb")
  assert_eq(v.ed.query(), "a\tb")
  assert_eq(v.ed.match_count(), 2)
  v.click("Replace with")
  let replacement = "a\tb".repeat(400) + "!"
  v.insert(replacement)
  assert_eq(v.ed.replacement_buffer().text(), replacement)
  v.click("Replace all")
  assert_eq(v.ed.text(), replacement + ", " + replacement)
  for field in [v.ed.query_buffer(), v.ed.replacement_buffer()] {
    let before = field.text()
    assert_true(field.insert_text("\r\n"))
    assert_eq(field.text(), before + " ")
  }
}

///|
test "Find follows language changes for visible and spoken labels without losing the draft" {
  let f = fx(w=800, h=420)
  let localized = f.scope.signal(false)
  let ui = f.ui.with_words((_, en) => {
    if localized.get() {
      "«" + en + "»"
    } else {
      en
    }
  })
  let editor = @widgets.CodeEditor::new(f.driver, f.scope, "cat CAT")
  ui.code_editor(f.scope, f.root, 81UL, editor, width=800, height=420) |> ignore
  editor.find_options(ignore_case=true, regex=true)
  editor.set_query("[") |> ignore
  f.frame()
  let option = part_key_of(81UL, 0x464c4100UL)
  let id = f.scene().find_unique_by_key(option)
  assert_eq(f.ax_by_key(option).label, "Ignore case")
  localized.set(true)
  f.frame()
  assert_eq(f.ax_by_key(option).label, "«Ignore case»")
  assert_eq(id, f.scene().find_unique_by_key(option))
  let label = f.scene().find_unique_by_key(part_key_of(option, 0x4C41424CUL))
  assert_true(f.scene().text_of(label) is Some(("«Ignore case»", _)))
  let count = f.scene().find_unique_by_key(part_key_of(81UL, 0x434E5420UL))
  assert_true(f.scene().text_of(count) is Some(("«Invalid regex»", _)))
  assert_eq(editor.query(), "[")
  editor.set_query("cat") |> ignore
  f.frame()
  assert_true(f.scene().text_of(count) is Some(("«2 matches»", _)))
}

///|
test "growing code editor fits its lines then scrolls its last caret at the cap" {
  let f = fx(w=640, h=480)
  let shaper = @engine.DeterministicMetricsShaper::new()
  let ed = @widgets.CodeEditor::new(f.driver, f.scope, "")
  let cap = f.scope.signal(120.0F)
  let field = f.ui.code_editor(
    f.scope,
    f.root,
    81UL,
    ed,
    width=640,
    height=48,
    max_height=() => cap.get(),
    find_open=() => false,
  )
  let height = () => {
    f.driver.frame(shaper) |> ignore
    f.key_rect(81UL).h
  }
  assert_eq(height(), 48)
  let box = f.scene().find_unique_by_key(part_key_of(81UL, 0x434F4445UL))
  let scroll = () => f.scene().scroll_offset(box).unwrap().1
  assert_true(f.driver.focus_id(field.id()))
  ed.buffer().insert_text("1\n2\n3") |> ignore
  let mid = height()
  assert_true(mid > 48 && mid < 120, msg="mid=\{mid}")
  assert_eq(scroll(), 0)
  ed.buffer().insert_text("\nmore".repeat(12)) |> ignore
  assert_eq(height(), 120)
  assert_true(scroll() > 0)
  assert_true(f.driver.ime_caret_rect() is Some(_))
  cap.set(150)
  assert_eq(height(), 150)
  cap.set(0.0 / 0.0)
  assert_eq(height(), 48)
  cap.set(120)
  ed.buffer().set_text("") |> ignore
  assert_eq(height(), 48)
  assert_eq(scroll(), 0)
}
