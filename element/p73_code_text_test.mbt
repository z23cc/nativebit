///|
priv struct CodeTestShaper {
  inner : @engine.DeterministicMetricsShaper
  calls : Map[UInt32, (String, Array[@engine.TextSpan]?)]
  released : Array[UInt32]
  hits : Array[UInt32]
  mut bump_on_code : Bool
}

///|
fn CodeTestShaper::new() -> CodeTestShaper {
  {
    inner: @engine.DeterministicMetricsShaper::new(),
    calls: Map([]),
    released: [],
    hits: [],
    bump_on_code: false,
  }
}

///|
impl @engine.TextLayoutPort for CodeTestShaper with fn font_epoch(self) {
  self.inner.current_font_epoch()
}

///|
impl @engine.TextLayoutPort for CodeTestShaper with fn shape_paragraph(
  self,
  text,
  size,
  width,
) {
  let shape = self.inner.shape_paragraph(text, size, width)
  self.calls[shape.shape_id] = (text, None)
  shape
}

///|
impl @engine.TextLayoutPort for CodeTestShaper with fn shape_code(
  self,
  text,
  size,
  width,
  spans,
) {
  if self.bump_on_code {
    self.bump_on_code = false
    ignore(self.inner.bump_font_epoch())
  }
  let shape = self.inner.shape_paragraph(text, size, width)
  self.calls[shape.shape_id] = (text, Some(spans.copy()))
  shape
}

///|
impl @engine.TextLayoutPort for CodeTestShaper with fn release_shape(self, id) {
  self.released.push(id)
  self.inner.release_shape(id)
}

///|
impl @engine.TextLayoutPort for CodeTestShaper with fn caret_x_for_utf16(
  self,
  id,
  line,
  index,
) {
  self.inner.caret_x_for_utf16(id, line, index)
}

///|
impl @engine.TextLayoutPort for CodeTestShaper with fn utf16_for_x(
  self,
  id,
  line,
  x,
) {
  self.hits.push(id)
  self.inner.utf16_for_x(id, line, x)
}

///|
fn code_label_app() -> @element.App[@nb.Color?, @nb.Color?] {
  {
    update: fn(_, color) { color },
    view: fn(color) {
      let code : Array[@engine.TextSpan]? = color.map(fn(color) {
        [
          { start: -1, end: 1, color, },
          { start: 1, end: 2, color, }, // Ends inside the surrogate pair.
          { start: 2, end: 3, color, }, // Starts inside the surrogate pair.
          { start: 1, end: 3, color, },
          { start: 1, end: 4, color, },
          { start: 3, end: 3, color, },
          { start: 3, end: 5, color, },
          { start: 3, end: 4, color, },
        ]
      })
      @element.text("A😀B", code?, wrap=false).key(73UL)
    },
    on_host: fn(_) { None },
  }
}

///|
test "code label validates UTF-16 spans and retires the same slot's recolored shape" {
  let shaper = CodeTestShaper::new()
  let red = @nb.Color::rgb(255, 0, 0)
  let blue = @nb.Color::rgb(0, 0, 255)
  let rt = @element.Runtime::new(code_label_app(), Some(red), 160.0, 48.0, 1.0)
  assert_true(rt.frame([], 1UL, shaper, fn(_) { Accepted }) is Some(Accepted))
  let scene = rt.scene()
  let id = scene.find_by_key(73UL)
  let first = scene.shaped_of(id).unwrap().shape_id
  assert_eq(
    shaper.calls[first],
    (
      "A😀B",
      Some([
        { start: 1, end: 3, color: red, },
        { start: 3, end: 4, color: red, },
      ]),
    ),
  )

  rt.dispatch_msg(Some(blue))
  assert_true(rt.frame([], 2UL, shaper, fn(_) { Accepted }) is Some(Accepted))
  assert_eq(scene.find_by_key(73UL), id)
  let second = scene.shaped_of(id).unwrap().shape_id
  assert_true(second != first)
  assert_eq(
    shaper.calls[second],
    (
      "A😀B",
      Some([
        { start: 1, end: 3, color: blue, },
        { start: 3, end: 4, color: blue, },
      ]),
    ),
  )
  assert_eq(shaper.released, [first])

  rt.dispatch_msg(None)
  assert_true(rt.frame([], 3UL, shaper, fn(_) { Accepted }) is Some(Accepted))
  let plain = scene.shaped_of(id).unwrap().shape_id
  assert_eq(shaper.calls[plain], ("A😀B", None))
  assert_eq(shaper.released, [first, second])
  rt.dispose(shaper, @engine.DeterministicIconPort::new())
  assert_eq(shaper.released, [first, second, plain])
}

///|
test "code label falls back to plain shapes on ports without code support" {
  let shaper = @engine.DeterministicMetricsShaper::new()
  let rt = @element.Runtime::new(
    code_label_app(),
    Some(@nb.Color::rgb(255, 0, 0)),
    160.0,
    48.0,
    1.0,
  )
  assert_true(rt.frame([], 1UL, shaper, fn(_) { Accepted }) is Some(Accepted))
  let scene = rt.scene()
  let id = scene.find_by_key(73UL)
  let code = scene.shaped_of(id).unwrap()
  assert_true(scene.is_code_text(id))
  assert_true(shaper.caret_x_for_utf16(code.shape_id, 0, 3) is Some(_))
  rt.dispatch_msg(None)
  assert_true(rt.frame([], 2UL, shaper, fn(_) { Accepted }) is Some(Accepted))
  let plain = scene.shaped_of(id).unwrap()
  assert_eq(code.width_pt, plain.width_pt)
  assert_eq(code.height_pt, plain.height_pt)
  assert_eq(code.lines[0].utf16_len, 4)
  assert_true(shaper.caret_x_for_utf16(plain.shape_id, 0, 3) is Some(_))
  rt.dispose(shaper, @engine.DeterministicIconPort::new())
}

///|
test "code input hits and edits using retained shapes with current spans" {
  let color = @nb.Color::rgb(255, 0, 0)
  let typed_span : @engine.TextSpan = { start: 3, end: 4, color, }
  let app : @element.App[@engine.TextEditState, @engine.TextEditState] = {
    update: fn(_, edit) { edit },
    view: fn(edit) {
      let spans = if edit.text == "A😀B" { [] } else { [typed_span] }
      @element.text_input(edit, fn(next) { next }, code=spans).key(73UL)
    },
    on_host: fn(_) { None },
  }
  let initial = @engine.TextEditState::new(text="A😀B")
  let rt = @element.Runtime::new(app, initial, 160.0, 48.0, 1.0)
  let shaper = CodeTestShaper::new()
  assert_true(rt.frame([], 10UL, shaper, fn(_) { Accepted }) is Some(Accepted))
  let scene = rt.scene()
  let tid = scene.text_slot_of(scene.find_by_key(73UL))
  let first = scene.shaped_of(tid).unwrap().shape_id
  assert_eq(shaper.calls[first], ("A😀B", Some([])))

  let rect = scene.abs_rect(tid).unwrap()
  let x = rect.x + shaper.inner.caret_x_for_utf16(first, 0, 3).unwrap()
  let y = rect.y + rect.h / 2.0
  ignore(
    rt.frame(
      [
        Pointer(1U, 11UL, 1U, Down, Primary, 0U, x, y),
        Pointer(1U, 12UL, 1U, Up, Primary, 0U, x, y),
      ],
      13UL,
      shaper,
      fn(_) { Accepted },
    ),
  )
  assert_true(shaper.hits.contains(first))
  assert_eq(rt.state().selection_range(), (3, 3))

  // The line selector needs a layout with the new text and its updated spans.
  let session = rt.ime_session_id()
  ignore(
    rt.frame(
      [
        Key(1U, 14UL, 0U, 0U, Down, false, false, session, 1UL, "x", [
          InsertText(-1, 0, "x"),
          Selector(@engine.sel_move_to_beginning_of_line),
        ]),
      ],
      15UL,
      shaper,
      fn(_) { Accepted },
    ),
  )
  assert_eq(rt.state().text, "A😀xB")
  assert_eq(rt.state().selection_range(), (0, 0))
  let retained = scene.shaped_of(tid).unwrap().shape_id
  assert_eq(shaper.calls[retained], ("A😀xB", Some([typed_span])))
  let updated_shapes = shaper.calls
    .keys()
    .to_array()
    .filter(id => shaper.calls[id].0 == "A😀xB")
  assert_eq(updated_shapes, [retained])
  assert_false(shaper.released.contains(retained))
  assert_true(shaper.released.contains(first))
  rt.dispose(shaper, @engine.DeterministicIconPort::new())
  assert_true(shaper.released.contains(retained))
}

///|
test "code shaping releases the abandoned shape when the font epoch changes" {
  let shaper = CodeTestShaper::new()
  shaper.bump_on_code = true
  let rt = @element.Runtime::new(
    code_label_app(),
    Some(@nb.Color::rgb(255, 0, 0)),
    160.0,
    48.0,
    1.0,
  )
  assert_true(rt.frame([], 1UL, shaper, fn(_) { Accepted }) is Some(Accepted))
  let scene = rt.scene()
  let shape = scene.shaped_of(scene.find_by_key(73UL)).unwrap()
  assert_eq(shape.font_epoch, shaper.inner.current_font_epoch())
  assert_true(!shaper.released.is_empty())
  assert_true(!shaper.released.contains(shape.shape_id))
  rt.dispose(shaper, @engine.DeterministicIconPort::new())
  for id, call in shaper.calls {
    assert_eq(call, shaper.calls[shape.shape_id])
    assert_eq(
      shaper.released.filter(fn(released) { released == id }).length(),
      1,
    )
  }
}

///|
test "line editing discards a forced layout if its font epoch changes" {
  let app : @element.App[@engine.TextEditState, @engine.TextEditState] = {
    update: (_, next) => next,
    view: edit => {
      @element.text_input(edit, next => next, multiline=true, code=[]).w_pt(
        32.0,
      )
    },
    on_host: _ => None,
  }
  let rt = @element.Runtime::new(
    app,
    @engine.TextEditState::new(text="abc"),
    160.0,
    60.0,
    1.0,
  )
  let shaper = CodeTestShaper::new()
  ignore(rt.frame([], 1UL, shaper, _ => Accepted))
  ignore(
    rt.frame(
      [Key(1U, 2UL, @engine.vk_tab, 0U, Down, false, false, 0U, 0UL, "", [])],
      2UL,
      shaper,
      _ => Accepted,
    ),
  )
  shaper.bump_on_code = true
  assert_eq(
    rt.frame(
      [
        Key(
          1U,
          3UL,
          0U,
          0U,
          Down,
          false,
          false,
          rt.ime_session_id(),
          1UL,
          "x",
          [
            InsertText(-1, 0, "x"),
            Selector(@engine.sel_delete_to_beginning_of_line),
          ],
        ),
      ],
      3UL,
      shaper,
      _ => Accepted,
    ),
    Some(Accepted),
  )
  assert_eq(rt.state().text, "abcx")
  let scene = rt.scene()
  let current = scene.shaped_of(scene.text_slot_of(scene.root_id())).unwrap()
  assert_eq(current.font_epoch, shaper.inner.current_font_epoch())
  assert_eq(shaper.calls[current.shape_id], ("abcx", Some([])))
  let abandoned = shaper.released.filter(id => shaper.calls[id].0 == "abcx")
  assert_false(abandoned.is_empty())
  assert_false(abandoned.contains(current.shape_id))
  for id, (text, _) in shaper.calls {
    if text == "abcx" && id != current.shape_id {
      assert_eq(abandoned.filter(released => released == id).length(), 1)
    }
  }
}
