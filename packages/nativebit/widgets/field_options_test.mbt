///|
test "a hint is painted separately and never becomes a name or value" {
  for multi in [true, false] {
    let f = fx()
    let b = @signal.TextBuffer::new(f.scope, multiline=multi)
    let n = f.ui.text_input(f.scope, f.root, 12UL, b)
    let hint = f.scope.signal("Search")
    f.ui.placeholder(f.scope, n, () => hint.get())
    f.frame()
    let child = f.scene().children_ids(n.id())[0]
    let painted = () => f.scene().text_of(child).unwrap().0
    assert_eq(painted(), "Search")
    assert_eq(b.text(), "")
    let field = f.ax_of(n)
    assert_eq(field.label, "")
    assert_eq(field.value, "")
    let bytes = f.driver.encode_ax_packet_v7(1U).unwrap()
    let ext = 32 + ax_i32(bytes, 16) * 72
    let off = ax_i32(bytes, 20) + ax_i32(bytes, ext)
    assert_eq(ax_utf16(bytes, off, ax_i32(bytes, ext + 4)), "Search")
    assert_true((field.flags & 0x80000U) != 0U)
    b.set_marked("a") |> ignore
    f.frame()
    assert_eq(painted(), "")
    b.commit("aa") |> ignore
    f.frame()
    assert_eq(painted(), "")
    hint.set("Find")
    b.set_text("") |> ignore
    f.frame()
    assert_eq(painted(), "Find")
  }
}

///|
test "field colors apply to the focused selection and caret" {
  let f = fx()
  let b = @signal.TextBuffer::new(f.scope, initial="abc")
  let n = f.ui.text_input(f.scope, f.root, 20UL, b)
  let red = @nb.Color::rgb(231, 22, 12)
  let blue = @nb.Color::rgb(16, 57, 182)
  f.ui.field_colors(f.scope, n, caret=() => red, selection=() => blue)
  let shaper = @engine.DeterministicMetricsShaper::new()
  f.driver.frame(shaper) |> ignore
  assert_true(f.driver.focus_id(n.id()))
  b.select_all() |> ignore
  f.driver.frame(shaper) |> ignore
  let quad = @engine.decode_packet(f.driver.staged_packet().unwrap()).quads
  assert_true(quad.any(q => q.fill == red) && quad.any(q => q.fill == blue))
}

///|
test "growing field clamps lines and scrolls its last caret into view" {
  let f = fx()
  let shaper = @engine.DeterministicMetricsShaper::new()
  let frame = () => f.driver.frame(shaper) |> ignore
  let b = @signal.TextBuffer::new(f.scope, multiline=true)
  let field = f.ui.text_input(f.scope, f.root, 845UL, b)
  f.ui.grow_lines(f.scope, field, min=1, max=3)
  frame()
  let scene = f.driver.scene()
  let id = field.id()
  let height = () => scene.abs_rect(id).unwrap().h
  let small = height()
  assert_true(f.driver.focus_id(id))
  b.insert_text("x\ny") |> ignore
  frame()
  let mid = height()
  b.insert_text("\nz\na\nb\nc") |> ignore
  frame()
  let big = height()
  let sy = scene.scroll_offset(id).unwrap().1
  assert_true(f.driver.ime_caret_rect() is Some(_))
  assert_true(
    small < mid && mid < big && sy > 0,
    msg="\{small}, \{mid}, \{big}, \{sy}",
  )
  b.insert_text("\nd") |> ignore
  frame()
  assert_eq(height(), big)
  b.set_text("") |> ignore
  frame()
  assert_eq(height(), small)
}

///|
test "dragging past a field edge keeps extending until release" {
  let f = fx()
  let shaper = @engine.DeterministicMetricsShaper::new()
  let frame = () => f.driver.frame(shaper) |> ignore
  let b = @signal.TextBuffer::new(f.scope, initial="0123456789".repeat(30))
  let n = f.ui.text_input(f.scope, f.root, 210UL, b, width=140.0)
  frame()
  let r = f.scene().abs_rect(n.id()).unwrap()
  let y = r.y + r.h / 2
  f.driver.push_pointer(r.x + 15, y, Down)
  f.driver.push_pointer(r.x + r.w + 20, y, Move)
  let first = b.selected_text().length()
  assert_true(first > 0)
  for _ in 0..<4 {
    frame()
  }
  let more = b.selected_text().length()
  assert_true(more > first, msg="\{first}, \{more}")
  f.driver.push_pointer(r.x + r.w + 20, y, Up)
  let last = b.selection()
  for _ in 0..<3 {
    frame()
  }
  assert_true(b.selection() == last)
}

///|
test "dragging below a multiline field advances over more than one line" {
  let f = fx()
  let shaper = @engine.DeterministicMetricsShaper::new()
  let frame = () => f.driver.frame(shaper) |> ignore
  let b = @signal.TextBuffer::new(
    f.scope,
    multiline=true,
    initial="abc\n".repeat(40),
  )
  let n = f.ui.text_input(f.scope, f.root, 211UL, b)
  f.ui.grow_lines(f.scope, n, min=2, max=3)
  frame()
  let r = f.scene().abs_rect(n.id()).unwrap()
  let x = r.x + 13
  f.driver.push_pointer(x, r.y + 13, Down)
  f.driver.push_pointer(x, r.y + r.h + 10, Move)
  let first = b.selected_text().length()
  for _ in 0..<4 {
    frame()
  }
  assert_true(b.selected_text().length() >= first + 8)
  f.driver.push_pointer(x, r.y - 10, Move)
  let back = b.selected_text().length()
  for _ in 0..<4 {
    frame()
  }
  assert_true(b.selected_text().length() < back)
}

///|
test "ordinary fields undo on Ctrl+Z and stop editing when disabled" {
  let f = fx()
  let b = @signal.TextBuffer::new(f.scope)
  let enabled = f.scope.signal(true)
  let n = f.ui.text_input(f.scope, f.root, 212UL, b, enabled=() => enabled.get())
  f.ui.grow_lines(f.scope, n, min=0, max=-1)
  f.driver.set_primary_mod(@engine.mod_ctrl)
  f.frame()
  assert_true(f.scene().abs_rect(n.id()).unwrap().h > 0)
  assert_true(f.driver.focus_id(n.id()))
  f.driver.push_key(@signal.KeyInput::text("Hi")) |> ignore
  let undo = @signal.KeyInput::chord(@engine.mod_ctrl, 'z')
  assert_eq(f.driver.push_key(undo), L2)
  assert_eq(b.text(), "")
  let redo = @signal.KeyInput::chord(@engine.mod_ctrl | @engine.mod_shift, 'z')
  assert_eq(f.driver.push_key(redo), L2)
  assert_eq(b.text(), "Hi")
  enabled.set(false)
  f.frame()
  f.driver.push_key(undo) |> ignore
  assert_eq(b.text(), "Hi")
}
