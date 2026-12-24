///|
priv struct Threads {
  view : @widgets.DiffView
  places : @signal.Signal[Array[@widgets.DiffComment]]
  heights : Map[UInt64, @signal.Signal[Float]]
  built : Array[UInt64]
  nodes : Map[UInt64, @signal.NodeHandle]
  drafts : Map[UInt64, @signal.TextBuffer]
}

///|
fn at_line(
  key : UInt64,
  side : @widgets.DiffSide,
  line : Int32,
  path~ : String = "f",
) -> @widgets.DiffComment {
  { key, path, side, line, }
}

///|
/// Threads of a height that the test sets, each with a text field.
fn Fx::threads(
  self : Fx,
  places : Array[@widgets.DiffComment],
  input~ : () -> @widgets.DiffInput = () => Texts(long_pair().0, long_pair().1),
  layout? : () -> @widgets.DiffLayout,
  viewport_h~ : Double = 330.0,
) -> Threads raise {
  let places = self.scope.signal(places)
  let heights : Map[UInt64, @signal.Signal[Float]] = Map([])
  let built = []
  let nodes : Map[UInt64, @signal.NodeHandle] = Map([])
  let drafts : Map[UInt64, @signal.TextBuffer] = Map([])
  for key in 1UL..<41UL {
    heights[key] = self.scope.signal((40.0 : Float))
  }
  let view = self.ui.diff_view(
    self.scope,
    self.root,
    2UL,
    input,
    viewport_h~,
    context_lines=2,
    name="f",
    layout?,
    comments=() => places.get(),
    comment=(sc, box, key) => {
      built.push(key)
      let body = self.ui.surface(sc, box)
      body.bind_layout(() => {
        ..@engine.LayoutStyle::default().with_h(
          Pt(heights.get(key).unwrap().get()),
        ),
        flex_shrink: 0.0,
      })
      nodes[key] = body
      let draft = @signal.TextBuffer::new(sc)
      drafts[key] = draft
      self.ui.text_input(sc, body, 500UL + key, draft, label="Reply") |> ignore
    },
  )
  for _ in 0..<4 {
    self.frame()
  }
  { view, places, heights, built, nodes, drafts, }
}

///|
/// The y of the text of a line in a pane, from the top of the view.
fn Fx::line_y(
  self : Fx,
  pane : @widgets.CodePane,
  label : String,
) -> Float raise {
  self.frame()
  let top = self.scene().abs_rect(pane.list.node().id()).unwrap().y
  let (lo, hi) = pane.list.window()
  for i in lo..<hi {
    let id = pane.list.row_id(i).unwrap()
    if self.row_label(id) is Some(s) && s.has_prefix(label) {
      return self.scene().abs_rect(id).unwrap().y - top
    }
  }
  fail("no row \{label}")
}

///|
fn Fx::row_label(self : Fx, id : @engine.StableId) -> String? {
  let scene = self.scene()
  let found = Ref(None)
  fn visit(node : @engine.StableId) -> Unit {
    if scene.text_of(node) is Some((t, _)) && t != "" {
      found.val = Some(found.val.unwrap_or("") + t)
    }
    for c in scene.children_ids(node) {
      visit(c)
    }
  }
  visit(id)
  found.val
}

///|
fn Fx::thread_y(self : Fx, t : Threads, key : UInt64) -> Float {
  let top = self.scene().abs_rect(t.view.left.list.node().id()).unwrap().y
  self.scene().abs_rect(t.nodes.get(key).unwrap().id()).unwrap().y - top
}

///|
test "a thread has whole rows under its line, and the other side leaves the same ones" {
  let f = fx(w=800.0)
  let t = f.threads([at_line(1UL, After, 2)])
  let left = t.view.left
  let right = t.view.right.unwrap()
  // The body of 40 and the frame around it are 66 high: 3 rows of 22.
  assert_eq(f.line_y(left, "2 "), 44.0)
  assert_eq(f.line_y(left, "3 "), 132.0)
  assert_eq(f.line_y(right, "3 "), 132.0)
  assert_true(f.thread_y(t, 1UL) > 66.0)
  assert_true(
    f.scene().abs_rect(t.nodes.get(1UL).unwrap().id()).unwrap().x > 400.0,
  )
  // It grows and shrinks with its content.
  t.heights.get(1UL).unwrap().set(41.0)
  assert_eq(f.line_y(left, "3 "), 154.0)
  assert_eq(f.line_y(right, "3 "), 154.0)
  t.heights.get(1UL).unwrap().set(90.0)
  assert_eq(f.line_y(right, "3 "), 198.0)
  t.heights.get(1UL).unwrap().set(10.0)
  assert_eq(f.line_y(right, "3 "), 110.0)
  // The taller side decides, and threads of one line stand below each other.
  t.places.set([
    at_line(1UL, After, 2),
    at_line(2UL, Before, 2),
    at_line(3UL, Before, 2),
  ])
  for _ in 0..<4 {
    f.frame()
  }
  assert_eq(f.line_y(right, "3 "), 66.0 + 6.0 * 22.0)
  assert_eq(f.thread_y(t, 1UL), f.thread_y(t, 2UL))
  assert_eq(f.thread_y(t, 3UL), f.thread_y(t, 2UL) + 66.0)
  assert_eq(t.built, [1UL, 2UL, 3UL])
}

///|
test "a draft and its focus outlive typing, scrolling, folding, new texts and the layout" {
  let f = fx(w=800.0)
  let unified = f.scope.signal(false)
  let texts = f.scope.signal(long_pair())
  let t = f.threads(
    [at_line(1UL, After, 2)],
    input=() => Texts(texts.get().0, texts.get().1),
    layout=() => if unified.get() { Unified } else { Split },
  )
  let field = f.scene().find_unique_by_key(501UL)
  f.driver.focus_id(field) |> ignore
  let draft = t.drafts.get(1UL).unwrap()
  let mut typed = ""
  let type_on = (c : String) => {
    f.driver.push_key(@signal.KeyInput::key(0U, chars=c)) |> ignore
    f.frame()
    f.frame()
    typed += c
    assert_eq(draft.text(), typed)
    assert_eq(f.focused(), field)
  }
  type_on("a")
  t.heights.get(1UL).unwrap().set(90.0)
  type_on("b")
  t.places.set([at_line(2UL, After, 1), at_line(1UL, After, 2)])
  f.frame()
  type_on("c")
  t.view.expand(1, All)
  f.frame()
  t.view.left.scroll.set_offset(0.0, 1500.0)
  f.frame()
  f.frame()
  assert_eq(t.view.left.scroll.offset().1, 1500.0)
  t.view.left.scroll.set_offset(0.0, 0.0)
  f.frame()
  type_on("d")
  unified.set(true)
  f.frame()
  type_on("e")
  let (old, new) = long_pair()
  texts.set((old, "top\n" + new))
  t.places.set([at_line(1UL, After, 3)])
  f.frame()
  type_on("f")
  t.view.toggle_file(0)
  f.frame()
  t.view.toggle_file(0)
  f.frame()
  type_on("g")
  assert_eq(t.built, [1UL, 2UL])
  t.places.set([])
  f.frame()
  assert_true(!f.scene().is_valid(field))
}

///|
test "the wheel over a thread scrolls the code, and the code beside it takes its presses" {
  let f = fx(w=800.0)
  let t = f.threads([at_line(1UL, After, 2)], viewport_h=154.0)
  let r = f.scene().abs_rect(t.nodes.get(1UL).unwrap().id()).unwrap()
  f.driver.push_scroll(r.x + 5.0, r.y + 5.0, 0.0, 22.0) |> ignore
  f.frame()
  // In the same frame, in both panes and in the thread.
  for pane in [t.view.left, t.view.right.unwrap()] {
    assert_eq(f.scene().scroll_offset_d(pane.list.id()), Some((0.0, 22.0)))
  }
  assert_eq(
    f.scene().abs_rect(t.nodes.get(1UL).unwrap().id()).unwrap().y,
    r.y - 22.0,
  )
  t.view.left.scroll.set_offset(0.0, 0.0)
  f.frame()
  f.pick_rows(t.view.right.unwrap(), 2.0, 6.0)
  assert_eq(shown_lines(t.view), "f new 2-3")
}

///|
test "threads behind a fold or in a closed file are counted, and next opens them" {
  let f = fx(w=800.0)
  let t = f.threads(
    [
      at_line(1UL, After, 40),
      at_line(2UL, Before, 1),
      at_line(3UL, After, 42),
      at_line(4UL, After, 500),
    ],
    viewport_h=154.0,
  )
  let title = (row : Int32) => {
    t.view.left.list.row_id(row).bind(id => f.row_label(id)).unwrap_or("")
  }
  assert_eq(t.view.lost_comments(), [4UL])
  assert_true(title(7).contains("76 unchanged lines   2 comments"))
  assert_eq(t.built, [2UL])
  let settle = () => {
    for _ in 0..<4 {
      f.frame()
    }
  }
  t.view.next_comment()
  settle()
  t.view.next_comment()
  settle()
  assert_eq(f.line_y(t.view.left, "40 "), 0.0)
  assert_true(f.thread_y(t, 1UL) > 22.0 && f.thread_y(t, 1UL) < 50.0)
  t.view.toggle_file(0)
  settle()
  assert_true(title(0).contains("3 comments"))
  t.view.next_comment()
  settle()
  assert_eq(f.line_y(t.view.left, "42 "), 0.0)
  t.view.next_comment()
  settle()
  assert_eq(f.line_y(t.view.left, "1 "), 0.0)
  t.view.previous_comment()
  settle()
  assert_eq(f.line_y(t.view.left, "42 "), 0.0)
  assert_true(!t.view.go_to_comment(4UL))
  assert_true(!t.view.go_to_comment(9UL))
}

///|
test "what is in view stays when a thread above it comes, grows and goes" {
  let f = fx(w=800.0)
  let t = f.threads([at_line(1UL, After, 1)])
  t.view.expand(1, All)
  f.frame()
  t.view.left.scroll.set_offset(0.0, 800.0)
  let y = f.line_y(t.view.left, "40 ")
  t.heights.get(1UL).unwrap().set(300.0)
  f.frame()
  assert_eq(f.line_y(t.view.left, "40 "), y)
  t.places.set([at_line(1UL, After, 1), at_line(2UL, Before, 20)])
  f.frame()
  assert_eq(f.line_y(t.view.left, "40 "), y)
  t.places.set([])
  f.frame()
  assert_eq(f.line_y(t.view.left, "40 "), y)
}

///|
test "a field under the edge comes into view when it gets the focus and when it grows" {
  let f = fx(w=800.0)
  let t = f.threads([at_line(1UL, After, 3)], viewport_h=110.0)
  let port = f.scene().abs_rect(t.view.left.list.node().id()).unwrap()
  let field = f.scene().find_unique_by_key(501UL)
  let inside = () => {
    f.frame()
    f.frame()
    let r = f.scene().abs_rect(field).unwrap()
    r.y >= port.y && r.y + r.h <= port.y + port.h
  }
  assert_true(!inside())
  // The view cuts the thread off at its edge and does not scroll for it by itself.
  let r = f.scene().abs_rect(t.nodes.get(1UL).unwrap().id()).unwrap()
  assert_true(
    f.scene().hit_test_accepted(r.x + 5.0, port.y + port.h + 3.0) != field &&
    r.y + r.h > port.y + port.h,
  )
  let below = f.driver.push_scroll(r.x + 5.0, port.y + port.h + 10.0, 0.0, 22.0)
  assert_true(!below)
  assert_true(t.view.go_to_comment(1UL, focus=true))
  assert_true(inside())
  assert_eq(f.focused(), field)
  t.heights.get(1UL).unwrap().set(60.0)
  f.frame()
  assert_true(inside())
  // Whoever scrolls away is left alone.
  t.view.left.scroll.set_offset(0.0, 0.0)
  assert_true(!inside())
}

///|
test "in a patch a thread names its file, its side and the number in the file" {
  let f = fx(w=800.0)
  let files = @diff.parse_patch(
    "--- a1\n+++ a1\n@@ -10,2 +10,2 @@\n x\n-old\n+new\n" +
    "--- b1\n+++ b1\n@@ -10,2 +10,2 @@\n x\n-old\n+new\n",
  )
  let t = f.threads(
    [
      at_line(1UL, After, 11, path="b1"),
      at_line(2UL, Before, 11, path="a1"),
      at_line(3UL, After, 12, path="a1"),
      at_line(4UL, After, 1, path="c1"),
    ],
    input=() => Patch(files),
    layout=() => Unified,
  )
  assert_eq(t.view.lost_comments(), [3UL, 4UL])
  // The file, the hunk, line 10 and the old 11.
  assert_true(f.thread_y(t, 2UL) > 88.0 && f.thread_y(t, 2UL) < 110.0)
  assert_true(f.thread_y(t, 1UL) > f.thread_y(t, 2UL) + 150.0)
}

///|
test "of many threads only those that came near are made" {
  let f = fx(w=800.0)
  let text = numbered(8000)
  let t = f.threads(
    Array::makei(40, i => at_line(i.to_uint64() + 1UL, After, 1 + i * 200)),
    input=() => Texts(text, text + "end\n"),
  )
  assert_true(t.built.length() < 4)
  t.view.expand(0, All)
  for _ in 0..<4 {
    f.frame()
  }
  assert_true(t.built.length() < 4)
}

///|
test "a line that a fold above the view hides comes into view with its thread" {
  let f = fx(w=800.0)
  let t = f.threads([at_line(1UL, After, 9)], viewport_h=220.0)
  // The bar is in row 4, two rows above the view.
  t.view.toggle_file(0)
  f.frame()
  t.view.toggle_file(0)
  f.frame()
  t.view.expand(1, Up)
  f.frame()
  t.view.left.scroll.set_offset(0.0, 132.0)
  f.frame()
  f.frame()
  assert_true(t.view.go_to_comment(1UL))
  for _ in 0..<4 {
    f.frame()
  }
  let y = f.line_y(t.view.left, "9 ")
  assert_true(y >= 0.0 && f.thread_y(t, 1UL) + 40.0 <= 220.0)
}

///|
test "nothing around the threads scrolls, however far they reach over the edge" {
  let f = fx(w=800.0)
  let unified = f.scope.signal(false)
  let t = f.threads(
    [at_line(1UL, After, 1), at_line(2UL, Before, 2), at_line(3UL, After, 3)],
    layout=() => if unified.get() { Unified } else { Split },
    viewport_h=154.0,
  )
  t.heights.get(2UL).unwrap().set(400.0)
  let root = f.scene().find_unique_by_key(2UL)
  for u in [false, true] {
    unified.set(u)
    f.frame()
    f.frame()
    assert_eq(f.scene().scroll_limits(root), (0.0, 0.0))
  }
}

///|
test "a thread grows with the lines typed into it, on both sides and with its focus" {
  let f = fx(w=800.0)
  let draft = @signal.TextBuffer::new(f.scope, multiline=true)
  let (old, new) = long_pair()
  let view = f.ui.diff_view(
    f.scope,
    f.root,
    2UL,
    () => Texts(old, new),
    viewport_h=330.0,
    context_lines=2,
    name="f",
    comments=() => [at_line(1UL, After, 2)],
    comment=(sc, box, _) => {
      f.driver.mount_text_field(sc, box, 501UL, draft) |> ignore
    },
  )
  for _ in 0..<4 {
    f.frame()
  }
  let field = f.scene().find_unique_by_key(501UL)
  f.driver.focus_id(field) |> ignore
  let right = view.right.unwrap()
  let mut y = f.line_y(right, "3 ")
  let start = y
  let height = () => f.scene().abs_rect(field).unwrap().h
  let h = height()
  let step = () => {
    f.frame()
    f.frame()
    let now = f.line_y(right, "3 ")
    // Whole rows, the same on both sides, and never less than the field needs.
    assert_eq(now, f.line_y(view.left, "3 "))
    assert_eq(now % 22.0, 0.0)
    assert_true(now - start + 22.0 > height() - h)
    assert_eq(f.focused(), field)
    y = now
  }
  for _ in 0..<4 {
    assert_true(draft.insert_text("line\n"))
    step()
  }
  assert_true(height() > h * 3.0)
  assert_true(y >= start + 44.0)
  // A composition in the grown field is kept while the thread is laid out again.
  let high = y
  assert_true(draft.set_marked("ni"))
  step()
  assert_true(draft.is_composing())
  assert_true(draft.commit("你"))
  step()
  assert_eq(draft.text(), "line\nline\nline\nline\n你")
  assert_eq(y, high)
  assert_true(draft.select_all())
  assert_true(draft.delete_selection())
  step()
  assert_eq(y, start)
}

///|
/// Where something is in the view: how far below its top it starts and how far above its end it
/// stops. Neither is negative while all of it is shown.
fn Fx::room(
  self : Fx,
  view : @widgets.DiffView,
  r : @nb.Rect,
) -> (Float, Float) {
  let port = self.scene().abs_rect(view.left.list.node().id()).unwrap()
  (r.y - port.y, port.y + port.h - r.y - r.h)
}

///|
fn Fx::shows(
  self : Fx,
  t : Threads,
  key : UInt64,
  frames~ : Int32 = 8,
) -> Bool raise {
  for _ in 0..<frames {
    self.frame()
  }
  guard t.nodes.get(key) is Some(node) &&
    self.scene().abs_rect(node.id()) is Some(r) else {
    return false
  }
  let (above, below) = self.room(t.view, r)
  above >= 0.0 && below >= 0.0
}

///|
test "a thread that grows above a press does not widen the selection" {
  let f = fx(w=800.0)
  let t = f.threads([at_line(1UL, After, 2)], viewport_h=220.0)
  f.on_number(t.view.left, 6.0, Down)
  let picked = shown_lines(t.view)
  assert_eq(picked, "f old 3-3")
  t.heights.get(1UL).unwrap().set(150.0)
  f.frame()
  f.frame()
  f.on_number(t.view.left, 6.0, Up)
  assert_eq(shown_lines(t.view), picked)
}

///|
test "next brings each of many threads under one line into view" {
  let f = fx(w=800.0)
  let t = f.threads(
    Array::makei(10, i => at_line(i.to_uint64() + 1UL, After, 2)),
    viewport_h=110.0,
  )
  for key in 1UL..<4UL {
    t.view.next_comment()
    assert_true(f.shows(t, key))
  }
  for focus in [false, true] {
    assert_true(t.view.go_to_comment(10UL, focus~))
    assert_true(f.shows(t, 10UL))
    assert_eq(f.focused() == f.scene().find_unique_by_key(510UL), focus)
    // A scroll right before the next call is no reason to drop that one.
    t.view.left.scroll.set_offset(0.0, 0.0)
  }
}

///|
test "a thread stays on its way while the cards around it get shorter" {
  // Under the first line, and at the end, where a shorter list pulls the view up with it.
  for at in [(2, 2, 2), (82, 5, 3), (82, 6, 4), (82, 12, 11)] {
    let (line, n, target) = at
    let f = fx(w=800.0)
    let t = f.threads(
      Array::makei(n, i => at_line(i.to_uint64() + 1UL, After, line)),
      viewport_h=110.0,
    )
    for key in 1UL..<13UL {
      t.heights.get(key).unwrap().set(10.0)
    }
    assert_true(t.view.go_to_comment(target.to_uint64()))
    assert_true(f.shows(t, target.to_uint64()))
  }
}

///|
test "a scroll, a press or another focus drops the thread that was on its way" {
  for act in 0..<4 {
    let f = fx(w=800.0)
    let t = f.threads(
      Array::makei(10, i => at_line(i.to_uint64() + 1UL, After, 2)),
      viewport_h=110.0,
    )
    let pane = t.view.left
    f.pick_rows(pane, 1.0, 1.0)
    let keys = f.focused()
    assert_true(t.view.go_to_comment(10UL, focus=true))
    match act {
      0 => pane.scroll.set_offset(0.0, 44.0)
      1 => f.on_number(pane, 1.0, Down)
      2 => pane.region.take_focus()
      _ => f.driver.push_scroll(200.0, 50.0, 0.0, 60.0) |> ignore
    }
    f.frame()
    let focus = f.focused()
    let y = pane.scroll.offset().1
    for _ in 0..<6 {
      f.frame()
    }
    assert_eq(pane.scroll.offset().1, y)
    assert_eq(f.focused(), focus)
    if act != 2 {
      assert_eq(focus, keys)
    }
    // Nor does it come when the user gets there later.
    for i in 1..<9 {
      pane.scroll.set_offset(0.0, i.to_double() * 110.0)
      f.frame()
      f.frame()
    }
    assert_true(t.nodes.contains(10UL))
    assert_eq(f.focused(), focus)
  }
}

///|
test "a focused field stays in view when the layout or a thread above moves it" {
  let f = fx(w=800.0)
  let unified = f.scope.signal(false)
  let t = f.threads(
    [at_line(1UL, Before, 2), at_line(2UL, After, 2)],
    viewport_h=110.0,
    layout=() => if unified.get() { Unified } else { Split },
  )
  assert_true(t.view.go_to_comment(2UL, focus=true))
  assert_true(f.shows(t, 2UL))
  unified.set(true)
  assert_true(f.shows(t, 2UL))
  t.heights.get(1UL).unwrap().set(200.0)
  assert_true(f.shows(t, 2UL))
  // Who scrolls away stays there, also when the thread grows out of view.
  t.view.left.scroll.set_offset(0.0, 0.0)
  assert_true(!f.shows(t, 2UL))
}

///|
test "a card without the focus grows without a scroll" {
  let f = fx(w=800.0)
  let t = f.threads([at_line(1UL, After, 2)], viewport_h=154.0)
  assert_true(t.view.go_to_comment(1UL))
  assert_true(f.shows(t, 1UL))
  let y = t.view.left.scroll.offset().1
  t.heights.get(1UL).unwrap().set(100.0)
  assert_true(!f.shows(t, 1UL))
  assert_eq(t.view.left.scroll.offset().1, y)
}

///|
test "the caret stays in view in a field that is higher than the view" {
  let f = fx(w=800.0)
  let draft = @signal.TextBuffer::new(f.scope, multiline=true)
  let view = f.ui.diff_view(
    f.scope,
    f.root,
    2UL,
    () => Texts("a\n", "b\n"),
    viewport_h=110.0,
    name="f",
    comments=() => [at_line(1UL, After, 1)],
    comment=(sc, card, _) => {
      f.driver.mount_text_field(sc, card, 501UL, draft) |> ignore
    },
  )
  // As a host does: a frame for the input, and more only while the view asks for them.
  let caret = () => {
    f.frame()
    while f.scene().dirty_flags() != 0U || f.scene().needs_layout() {
      f.frame()
    }
    guard f.driver.ime_caret_rect() is Some((_, r)) else {
      return draft.text().is_empty()
    }
    let (above, below) = f.room(view, r)
    above >= 0.0 && below >= 0.0
  }
  for _ in 0..<4 {
    f.frame()
  }
  assert_true(view.go_to_comment(1UL, focus=true))
  assert_true(caret())
  for _ in 0..<14 {
    assert_true(draft.insert_text("line\n"))
    assert_true(caret())
  }
  assert_true(f.key_rect(501UL).h > 110.0)
  for _ in 0..<14 {
    f.press(@engine.vk_up) |> ignore
    assert_true(caret())
  }
}

///|
test "a thread is named after its line, and its rows are no list items" {
  let f = fx(w=800.0)
  let t = f.threads([
    at_line(1UL, After, 2),
    at_line(2UL, Before, 2),
    at_line(3UL, Before, 2),
  ])
  let names = () => {
    f
    .ax()
    .filter(n => n.role == 1U && n.label.contains("omment"))
    .map(n => n.label)
  }
  assert_eq(names(), [
    "Comment f After 2", "Comment f Before 2", "Comment f Before 2",
  ])
  let items = f.ax().filter(n => n.role == 7U)
  let size = items[0].row_count
  for i, n in items {
    assert_eq(n.row_count, size)
    assert_true(
      i == 0 || items[i - 1].row_index + 1 == n.row_index || n.row_index == 1,
    )
  }
  // A thread takes no number, so without the threads it is the same list.
  t.places.set([])
  f.frame()
  f.frame()
  let bare = f.ax().filter(n => n.role == 7U)
  assert_eq(bare[0].row_count, size)
}

///|
test "a control that goes away with its press leaves the focus to the thread it opened" {
  // Disabled by its own press, or removed by it.
  for removed in [false, true] {
    let f = fx(w=800.0)
    let open = f.scope.signal(false)
    let go : Ref[() -> Unit] = Ref(() => ())
    let press = () => {
      open.set(true)
      (go.val)()
    }
    @signal.show_in(f.scope, f.root, () => !removed || !open.get(), scope => {
      let box = f.ui.new_box(scope, 700UL)
      f.ui.link(scope, box, 701UL, () => "Edit", press, enabled=() => {
        !open.get()
      })
      |> ignore
      box
    })
    let t = f.threads([at_line(1UL, After, 2)])
    let places = t.places
    places.set([])
    f.frame()
    go.val = () => {
      places.set([at_line(2UL, After, 2)])
      t.view.go_to_comment(2UL, focus=true) |> ignore
    }
    let link = f.key_rect(701UL)
    f.driver.push_pointer(link.x + 3.0, link.y + 3.0, Down)
    f.frame()
    f.driver.push_pointer(link.x + 3.0, link.y + 3.0, Up)
    assert_true(f.shows(t, 2UL))
    assert_eq(f.focused(), f.scene().find_unique_by_key(502UL))
  }
}
