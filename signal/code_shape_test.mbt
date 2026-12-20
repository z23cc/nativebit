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
fn code_label() -> (
  @signal.SceneDriver,
  @signal.NodeHandle,
  @signal.Signal[@nb.Color?],
) {
  let driver = @signal.SceneDriver::new(
    @signal.Graph::new(),
    viewport_w=160.0,
    viewport_h=48.0,
  )
  let root = driver.mount_root(1UL).unwrap()
  let color = root.scope().signal(Some(@nb.Color::rgb(255, 0, 0)))
  let label = @signal.NodeHandle::text(
    root.scope(),
    driver.scene(),
    73UL,
    "A😀B",
  )
  label.bind_code_spans(() => {
    color
    .get()
    .map(fn(color) {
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
  })
  ignore(root.append(label))
  (driver, label, color)
}

///|
test "code label validates UTF-16 spans and retires the same slot's recolored shape" {
  let shaper = CodeTestShaper::new()
  let red = @nb.Color::rgb(255, 0, 0)
  let blue = @nb.Color::rgb(0, 0, 255)
  let (driver, _, color) = code_label()
  assert_true(driver.frame(shaper) is Staged(_))
  let scene = driver.scene()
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

  color.set(Some(blue))
  assert_true(driver.frame(shaper) is Staged(_))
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

  color.set(None)
  assert_true(driver.frame(shaper) is Staged(_))
  let plain = scene.shaped_of(id).unwrap().shape_id
  assert_eq(shaper.calls[plain], ("A😀B", None))
  assert_eq(shaper.released, [first, second])
  scene.release_all_shapes(shaper)
  assert_eq(shaper.released, [first, second, plain])
}

///|
test "code label falls back to plain shapes on ports without code support" {
  let shaper = @engine.DeterministicMetricsShaper::new()
  let (driver, _, color) = code_label()
  assert_true(driver.frame(shaper) is Staged(_))
  let scene = driver.scene()
  let id = scene.find_by_key(73UL)
  let code = scene.shaped_of(id).unwrap()
  assert_true(scene.is_code_text(id))
  assert_true(shaper.caret_x_for_utf16(code.shape_id, 0, 3) is Some(_))
  color.set(None)
  assert_true(driver.frame(shaper) is Staged(_))
  let plain = scene.shaped_of(id).unwrap()
  assert_eq(code.width_pt, plain.width_pt)
  assert_eq(code.height_pt, plain.height_pt)
  assert_eq(code.lines[0].utf16_len, 4)
  assert_true(shaper.caret_x_for_utf16(plain.shape_id, 0, 3) is Some(_))
  scene.release_all_shapes(shaper)
}

///|
fn shaped_code_input(
  text : String,
  width : Float,
  spans : (String) -> Array[@engine.TextSpan],
) -> (@signal.SceneDriver, @signal.TextBuffer, @engine.StableId) {
  let driver = @signal.SceneDriver::new(
    @signal.Graph::new(),
    viewport_w=160.0,
    viewport_h=60.0,
  )
  let root = driver.mount_root(1UL).unwrap()
  let buffer = @signal.TextBuffer::new(
    root.scope(),
    initial=text,
    multiline=true,
  )
  let (_, field) = driver
    .mount_code_field(
      root.scope(),
      root,
      73UL,
      buffer,
      layout=@engine.LayoutStyle::default().with_w(Pt(width)).with_h(Pt(60.0)),
      code=() => spans(buffer.display()),
    )
    .unwrap()
  (driver, buffer, field.id())
}

///|
fn insert_then_select_line(
  driver : @signal.SceneDriver,
  selector : UInt32,
) -> Unit {
  driver.push_host_key(
    Window,
    0U,
    0U,
    session=driver.ime_session(),
    seq=1UL,
    chars="x",
    interps=[InsertText(-1, 0, "x"), Selector(selector)],
  )
}

///|
test "code input hits and edits using retained shapes with current spans" {
  let color = @nb.Color::rgb(255, 0, 0)
  let typed_span : @engine.TextSpan = { start: 3, end: 4, color, }
  let (driver, buffer, tid) = shaped_code_input("A😀B", 160.0, text => {
    if text == "A😀B" {
      []
    } else {
      [typed_span]
    }
  })
  let shaper = CodeTestShaper::new()
  assert_true(driver.frame(shaper) is Staged(_))
  let scene = driver.scene()
  let first = scene.shaped_of(tid).unwrap().shape_id
  assert_eq(shaper.calls[first], ("A😀B", Some([])))

  let rect = scene.abs_rect(tid).unwrap()
  let x = rect.x + shaper.inner.caret_x_for_utf16(first, 0, 3).unwrap()
  let y = rect.y + rect.h / 2.0
  driver.push_pointer(x, y, Down, now_ns=11UL)
  driver.push_pointer(x, y, Up, now_ns=12UL)
  ignore(driver.frame(shaper))
  assert_true(shaper.hits.contains(first))
  assert_eq(buffer.selection(), (3, 3))
  insert_then_select_line(driver, @engine.sel_move_to_beginning_of_line)
  assert_true(driver.frame(shaper) is Staged(_))
  assert_eq(buffer.text(), "A😀xB")
  assert_eq(buffer.selection(), (0, 0))
  let retained = scene.shaped_of(tid).unwrap().shape_id
  assert_eq(shaper.calls[retained], ("A😀xB", Some([typed_span])))
  let updated_shapes = shaper.calls
    .keys()
    .to_array()
    .filter(id => shaper.calls[id].0 == "A😀xB")
  assert_eq(updated_shapes, [retained])
  assert_false(shaper.released.contains(retained))
  assert_true(shaper.released.contains(first))
  scene.release_all_shapes(shaper)
  assert_true(shaper.released.contains(retained))
}

///|
test "code shaping releases the abandoned shape when the font epoch changes" {
  let shaper = CodeTestShaper::new()
  shaper.bump_on_code = true
  let (driver, label, _) = code_label()
  assert_true(driver.frame(shaper) is Staged(_))
  let scene = driver.scene()
  assert_eq(scene.font_epoch(), shaper.inner.current_font_epoch())
  let shape = scene.shaped_of(label.id()).unwrap()
  assert_eq(shape.font_epoch, shaper.inner.current_font_epoch())
  assert_true(!shaper.released.is_empty())
  assert_true(!shaper.released.contains(shape.shape_id))
  scene.release_all_shapes(shaper)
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
  let (driver, buffer, tid) = shaped_code_input("abc", 32.0, _ => [])
  let shaper = CodeTestShaper::new()
  assert_true(driver.frame(shaper) is Staged(_))
  assert_eq(driver.push_key(@signal.KeyInput::key(@engine.vk_tab)), L4)
  ignore(driver.frame(shaper))
  shaper.bump_on_code = true
  insert_then_select_line(driver, @engine.sel_delete_to_beginning_of_line)
  assert_true(driver.frame(shaper) is Staged(_))
  assert_eq(buffer.text(), "abcx")
  let current = driver.scene().shaped_of(tid).unwrap()
  assert_eq(current.font_epoch, shaper.inner.current_font_epoch())
  assert_eq(shaper.calls[current.shape_id], ("abcx", Some([])))
  let abandoned = shaper.released.filter(id => shaper.calls[id].0 == "abcx")
  assert_false(
    abandoned.is_empty(),
    msg="forced layout must release its abandoned abcx shape",
  )
  assert_false(abandoned.contains(current.shape_id))
  for id, (text, _) in shaper.calls {
    if text == "abcx" && id != current.shape_id {
      assert_eq(abandoned.filter(released => released == id).length(), 1)
    }
  }
}
