///|
let line_h : Float = 22.0

///|
fn numbered(n : Int32) -> String {
  Array::makei(n, i => "line \{i}\n").join("")
}

///|
/// Presses, moves or lets go on the number in `row` of a pane, counted from its first row in view.
fn Fx::on_number(
  self : Fx,
  pane : @widgets.CodePane,
  row : Float,
  phase : @engine.PointerPhase,
  mods~ : UInt32 = 0U,
) -> Unit raise {
  let r = self.scene().abs_rect(pane.list.node().id()).unwrap()
  self.driver.push_pointer(r.x + 30.0, r.y + (row + 0.5) * line_h, phase, mods~)
  self.frame()
}

///|
fn Fx::pick_rows(
  self : Fx,
  pane : @widgets.CodePane,
  from : Float,
  to : Float,
) -> Unit raise {
  self.on_number(pane, from, Down)
  self.on_number(pane, to, Move)
  self.on_number(pane, to, Up)
}

///|
fn shown_lines(v : @widgets.DiffView) -> String {
  match v.selected_lines() {
    Some(r) =>
      "\{r.path} " +
      (if r.side is Before { "old" } else { "new" }) +
      " \{r.first}-\{r.last}"
    None => "none"
  }
}

///|
/// 80 equal lines around one that changed, with the first line changed as well.
fn long_pair() -> (String, String) {
  let mid = numbered(80)
  ("a\n" + mid + "b\n", "A\n" + mid + "B\n")
}

///|
fn Fx::lines_view(
  self : Fx,
  texts : () -> (String, String),
  layout? : () -> @widgets.DiffLayout,
  wrap? : () -> Bool,
  open? : (@widgets.DiffRange) -> Unit,
) -> @widgets.DiffView raise {
  let v = self.ui.diff_view(
    self.scope,
    self.root,
    2UL,
    () => Texts(texts().0, texts().1),
    viewport_h=220.0,
    context_lines=2,
    name="f",
    layout?,
    soft_wrap?=wrap,
    open_lines?=open,
  )
  self.frame()
  self.frame()
  v
}

///|
test "a press on a number selects the line, a drag and Shift a range that shrinks again" {
  let f = fx(w=800.0)
  let v = f.lines_view(() => long_pair())
  // Rows: the file, line 1 of both sides, lines 2 and 3, the fold bar, 80, 81, 82.
  f.pick_rows(v.left, 1.0, 1.0)
  assert_eq(shown_lines(v), "f old 1-1")
  f.pick_rows(v.right.unwrap(), 2.0, 1.0)
  assert_eq(shown_lines(v), "f new 1-2")
  f.pick_rows(v.right.unwrap(), 2.0, 3.0)
  f.on_number(v.right.unwrap(), 5.0, Down, mods=@engine.mod_shift)
  f.on_number(v.right.unwrap(), 5.0, Up)
  assert_eq(shown_lines(v), "f new 2-80")
  f.on_number(v.right.unwrap(), 1.0, Down, mods=@engine.mod_shift)
  f.on_number(v.right.unwrap(), 1.0, Up)
  assert_eq(shown_lines(v), "f new 1-2")
  // On the other side Shift has nothing to extend.
  f.on_number(v.left, 6.0, Down, mods=@engine.mod_shift)
  f.on_number(v.left, 6.0, Up)
  assert_eq(shown_lines(v), "f old 81-81")
}

///|
test "a cancelled drag gives the selection back, and a drag over the edge scrolls on" {
  let f = fx(w=800.0)
  let v = f.lines_view(() => long_pair())
  v.expand(1, All)
  f.frame()
  f.pick_rows(v.left, 2.0, 3.0)
  f.on_number(v.left, 5.0, Down)
  f.on_number(v.left, 7.0, Move)
  assert_eq(shown_lines(v), "f old 5-7")
  f.press(@engine.vk_escape) |> ignore
  f.frame()
  assert_eq(shown_lines(v), "f old 2-3")
  f.on_number(v.left, 5.0, Down)
  f.on_number(v.left, 30.0, Move)
  for ms in 0..<40 {
    f.at_ms(1000UL + 20UL * ms.to_uint64())
  }
  f.on_number(v.left, 30.0, Up)
  assert_true(v.left.scroll.offset().1 > 100.0)
  assert_eq(v.left.scroll.offset().1, v.right.unwrap().scroll.offset().1)
  let r = v.selected_lines().unwrap()
  assert_eq(r.first, 5)
  assert_true(r.last > 14)
}

///|
test "a number is under a strip that lets the links, the wheel and the code through" {
  let f = fx(w=800.0)
  let v = f.lines_view(() => long_pair())
  let before = v.left.list.total_rows()
  // The arrow of the fold bar is inside the strip.
  f.on_number(v.left, 4.0, Down)
  f.on_number(v.left, 4.0, Up)
  assert_eq(shown_lines(v), "none")
  let r = f.scene().abs_rect(v.left.list.node().id()).unwrap()
  f.driver.push_pointer(r.x + 10.0, r.y + 4.5 * line_h, Down)
  f.driver.push_pointer(r.x + 10.0, r.y + 4.5 * line_h, Up)
  f.frame()
  assert_eq(v.left.list.total_rows(), before + 20)
  f.driver.push_scroll(r.x + 20.0, r.y + 40.0, 0.0, 44.0) |> ignore
  f.frame()
  assert_eq(v.left.scroll.offset().1, 44.0)
}

///|
test "folding, wrapping and the layout leave the selected lines alone" {
  let f = fx(w=800.0)
  let unified = f.scope.signal(false)
  let wrap = f.scope.signal(false)
  let v = f.lines_view(
    () => long_pair(),
    layout=() => if unified.get() { Unified } else { Split },
    wrap=() => wrap.get(),
  )
  assert_true(
    v.select_lines(Some({ path: "f", side: Before, first: 2, last: 60, })),
  )
  let check = () => {
    f.frame()
    f.frame()
    assert_eq(shown_lines(v), "f old 2-60")
  }
  check()
  v.expand(1, All)
  check()
  wrap.set(true)
  check()
  unified.set(true)
  check()
  v.toggle_file(0)
  check()
  v.toggle_file(0)
  check()
  assert_true(
    !v.select_lines(Some({ path: "f", side: Before, first: 2, last: 99, })),
  )
  assert_true(
    !v.select_lines(Some({ path: "g", side: Before, first: 2, last: 2, })),
  )
  assert_eq(shown_lines(v), "f old 2-60")
}

///|
test "new texts move the selected lines, or end the selection when these are not there any more" {
  let f = fx(w=800.0)
  let texts = f.scope.signal(long_pair())
  let v = f.lines_view(() => texts.get())
  let pick = () => {
    v.select_lines(Some({ path: "f", side: After, first: 3, last: 5, }))
    |> ignore
  }
  pick()
  let (old, new) = long_pair()
  texts.set((old, "top\nmore\n" + new))
  f.frame()
  assert_eq(shown_lines(v), "f new 5-7")
  texts.set((new, "top\nmore\n" + new))
  f.frame()
  assert_eq(shown_lines(v), "f new 5-7")
  texts.set((old, new.replace(old="line 2\n", new="line 2\nput in\n")))
  f.frame()
  assert_eq(shown_lines(v), "none")
}

///|
test "a wrapped line is one line, whichever of its rows is pressed" {
  let f = fx(w=400.0)
  let v = f.lines_view(
    () => ("", "x".repeat(200) + "\nend\n"),
    layout=() => Unified,
    wrap=() => true,
  )
  p36r_surface(f)
  f.p36r_ext(400.0)
  assert_true(v.left.list.total_rows() > 5)
  let press = (row : Float) => {
    f.on_number(v.left, row, Down)
    f.on_number(v.left, row, Up)
  }
  press(3.0)
  assert_eq(shown_lines(v), "f new 1-1")
  let last = Float::from_int(v.left.list.total_rows() - 1)
  press(last)
  assert_eq(shown_lines(v), "f new 2-2")
}

///|
test "the keyboard selects lines over a fold and says so" {
  let f = fx(w=800.0)
  let opened = []
  let v = f.lines_view(() => long_pair(), open=r => opened.push(r.first))
  f.on_number(v.right.unwrap(), 1.0, Down)
  f.on_number(v.right.unwrap(), 1.0, Up)
  let shift = @engine.mod_shift
  let key = (code : UInt32, mods : UInt32) => {
    f.press(code, mods~) |> ignore
    f.frame()
    shown_lines(v)
  }
  assert_eq(key(@engine.vk_down, 0U), "f new 2-2")
  assert_eq(key(@engine.vk_down, shift), "f new 2-3")
  assert_eq(key(@engine.vk_down, shift), "f new 2-80")
  assert_eq(key(@engine.vk_up, shift), "f new 2-3")
  assert_eq(key(@engine.vk_up, shift), "f new 2-2")
  assert_eq(key(@engine.vk_up, shift), "f new 1-2")
  assert_eq(key(@engine.vk_end, shift), "f new 2-82")
  assert_true(
    f.ax().iter().any(r => r.role == 22U && r.label == "After 2–82"),
  )
  assert_eq(key(@engine.vk_return, 0U), "f new 2-82")
  assert_eq(opened, [2])
  assert_eq(key(@engine.vk_left, 0U), "f old 82-82")
  assert_eq(key(@engine.vk_home, 0U), "f old 1-1")
  assert_eq(key(@engine.vk_page_down, 0U), "f old 82-82")
  assert_eq(key(@engine.vk_escape, 0U), "none")
  // Without a selection a key begins at the first line in view.
  v.left.scroll.set_offset(0.0, 0.0)
  f.frame()
  assert_eq(key(@engine.vk_down, 0U), "f new 1-1")
}

///|
test "in one pane the keyboard walks both sides, and Shift stays on its own" {
  let f = fx(w=800.0)
  let v = f.lines_view(() => ("a\nb\nc\n", "a\nB\nc\n"), layout=() => Unified)
  f.pick_rows(v.left, 1.0, 1.0)
  let key = (code : UInt32, mods : UInt32) => {
    f.press(code, mods~) |> ignore
    f.frame()
    shown_lines(v)
  }
  assert_eq(shown_lines(v), "f new 1-1")
  assert_eq(key(@engine.vk_down, 0U), "f old 2-2")
  assert_eq(key(@engine.vk_down, 0U), "f new 2-2")
  assert_eq(key(@engine.vk_up, @engine.mod_shift), "f new 1-2")
  assert_eq(key(@engine.vk_up, 0U), "f new 1-1")
  assert_eq(key(@engine.vk_left, 0U), "f old 1-1")
  assert_eq(key(@engine.vk_down, @engine.mod_shift), "f old 1-2")
  assert_eq(key(@engine.vk_down, @engine.mod_shift), "f old 1-3")
}

///|
test "in a patch a range ends with its hunk, and follows it to a new patch" {
  let f = fx(w=800.0)
  let hunk = "@@ -10,3 +10,3 @@\n a\n-b\n+B\n c\n"
  let patch = (head : String) => {
    @diff.parse_patch(
      "--- f\n+++ f\n" + head + hunk + "@@ -40,2 +40,2 @@\n x\n-y\n+Y\n",
    )
  }
  let source = f.scope.signal(patch(""))
  let v = f.ui.diff_view(
    f.scope,
    f.root,
    2UL,
    () => Patch(source.get()),
    viewport_h=300.0,
  )
  f.frame()
  // Rows: the file, the hunk, lines 10 to 12, the hunk, lines 40 and 41.
  f.pick_rows(v.right.unwrap(), 3.0, 7.0)
  assert_eq(shown_lines(v), "f new 11-12")
  source.set(patch("@@ -1 +1 @@\n-one\n+ONE\n"))
  f.frame()
  assert_eq(shown_lines(v), "f new 11-12")
  source.set(@diff.parse_patch("--- f\n+++ f\n@@ -10,2 +10,2 @@\n a\n-b\n+C\n"))
  f.frame()
  assert_eq(shown_lines(v), "none")
}

///|
test "only the selected lines are accepted or reverted" {
  let f = fx(w=800.0)
  let texts = f.scope.signal(("a\nb\nend\n", "A\nB\nC\nend\n"))
  let v = f.ui.diff_view(
    f.scope,
    f.root,
    2UL,
    () => Texts(texts.get().0, texts.get().1),
    viewport_h=220.0,
    name="f",
    on_change=(a, b) => texts.set((a, b)),
  )
  f.frame()
  v.accept_lines()
  assert_eq(texts.peek().0, "a\nb\nend\n")
  let pick = (side : @widgets.DiffSide, first : Int32, last : Int32) => {
    assert_true(v.select_lines(Some({ path: "f", side, first, last, })))
  }
  pick(After, 2, 2)
  v.accept_lines()
  f.frame()
  assert_eq(texts.peek(), ("a\nb\nB\nend\n", "A\nB\nC\nend\n"))
  // The new text did not change, so the selection stays; the line has nothing left to accept.
  assert_eq(shown_lines(v), "f new 2-2")
  v.accept_lines()
  assert_eq(texts.peek().0, "a\nb\nB\nend\n")
  pick(Before, 1, 2)
  v.accept_lines()
  f.frame()
  assert_eq(texts.peek().0, "B\nend\n")
  assert_eq(shown_lines(v), "none")
  pick(After, 3, 4)
  v.revert_lines()
  f.frame()
  assert_eq(texts.peek(), ("B\nend\n", "A\nB\nend\n"))
}

///|
test "a drag cancelled after new texts gives back the lines, not their old numbers" {
  let f = fx(w=800.0)
  let texts = f.scope.signal(long_pair())
  let v = f.lines_view(() => texts.get())
  f.pick_rows(v.right.unwrap(), 2.0, 3.0)
  assert_eq(shown_lines(v), "f new 2-3")
  f.on_number(v.right.unwrap(), 1.0, Down)
  texts.set((texts.peek().0, "top\n" + texts.peek().1))
  f.frame()
  f.press(@engine.vk_escape) |> ignore
  f.frame()
  assert_eq(shown_lines(v), "f new 3-4")
}
