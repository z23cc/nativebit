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
