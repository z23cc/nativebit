///|
test "source line reveal opens folded context without changing selection or focus" {
  for layout in [@widgets.DiffLayout::Split, Unified] {
    let f = fx(w=560)
    let (a, b) = long_pair()
    let view = f.ui.diff_view(
      f.scope,
      f.root,
      2UL,
      () => Texts(a, b),
      name="doc",
      viewport_h=88,
      layout=() => layout,
      context_lines=1,
      soft_wrap=() => true,
    )
    f.frame()
    assert_false(view.reveal_line(0))
    assert_false(view.reveal_line(83))
    assert_false(view.reveal_line(20, path="missing"))
    assert_true(
      view.select_lines(Some({ path: "doc", side: Before, first: 1, last: 1, })),
    )
    view.toggle_file(0)
    f.frame()
    assert_eq(view.left.list.total_rows(), 1)
    let id = f.focused()
    assert_true(view.reveal_line(31))
    f.frame()
    assert_eq(id, f.focused())
    assert_eq(shown_lines(view), "doc old 1-1")
    let y = view.left.scroll.offset().1
    assert_true(y > 400, msg="y=\{y}")
    if view.right is Some(r) {
      assert_eq(y, r.scroll.offset().1)
    }
    f.on_number(view.right.unwrap_or(view.left), 0, Down)
    f.on_number(view.right.unwrap_or(view.left), 0, Up)
    assert_eq(shown_lines(view), "doc new 31-31")
    assert_true(view.reveal_line(1, side=Before, path="doc"))
    f.frame()
    assert_eq(view.left.scroll.offset().1, 22)
  }
}

///|
test "a patch exposes only loaded source lines and totals agree without a view" {
  let f = fx()
  let files = @diff.parse_patch(
    "--- a\n+++ a\n@@ -11 +11 @@\n-old\n+new\n" +
    "--- /dev/null\n+++ b\n@@ -0,0 +1 @@\n+second\n",
  )
  let input = f.scope.signal(@widgets.DiffInput::Patch([]))
  let v = f.ui.diff_view(
    f.scope,
    f.root,
    2UL,
    () => input.get(),
    overview=true,
    viewport_h=66,
  )
  f.frame()
  assert_false(v.reveal_line(11, path="a"))
  assert_eq(input.peek().stats(), (0, 0))
  input.set(Patch(files))
  f.frame()
  assert_eq(input.peek().stats(), (2, 1))
  assert_eq(v.stats(), input.peek().stats())
  assert_false(v.reveal_line(11))
  assert_false(v.reveal_line(10, path="a"))
  assert_true(v.reveal_line(11, path="a", side=Before))
  f.frame()
  assert_true(v.reveal_line(1, path="b"))
  f.frame()
  assert_true(v.left.scroll.offset().1 > 44)
  input.set(Patch([]))
  assert_false(v.reveal_line(1, path="b"))
  f.frame()
  assert_false(v.reveal_line(1, path="b"))
  let texts = @widgets.DiffInput::Texts("old text", "old  text")
  assert_eq(texts.stats(), (1, 1))
  assert_eq(texts.stats(ignore_whitespace=true), (0, 0))
}

///|
test "one localized overview target supports pointer keys and assistive steps" {
  let f = fx(w=620)
  let (a, b) = long_pair()
  let localized = f.scope.signal(false)
  let ui = f.ui.with_words((key, english) => {
    if !localized.get() {
      return english
    }
    match key {
      DiffOverview => "概览"
      DiffChanges(n) => "\{n} 处更改"
      _ => english
    }
  })
  let after = f.scope.signal(b)
  let view = ui.diff_view(
    f.scope,
    f.root,
    2UL,
    () => Texts(a, after.get()),
    overview=true,
    viewport_h=110,
    context_lines=90,
  )
  f.frame()
  let overview = (label : String) => f.ax().filter(n => n.label == label)
  assert_eq(overview("Change overview").length(), 1)
  assert_eq(overview("Change overview")[0].value, "2 changes")
  localized.set(true)
  f.frame()
  let node = overview("概览")[0]
  assert_eq(node.role, 28U)
  assert_eq(node.value, "2 处更改")
  view.toggle_file(0)
  f.frame()
  assert_eq(view.left.list.total_rows(), 1)
  let r = f.key_rect(2UL)
  let x = r.x + r.w - 6
  let y = r.y + r.h - 5
  f.driver.push_pointer(x, y, Down)
  f.driver.push_pointer(x, y, Up)
  f.frame()
  let offset = () => view.left.scroll.offset().1
  assert_true(offset() > 1500, msg="offset=\{offset()}")
  f.step_key(@engine.vk_up)
  assert_eq(offset(), 22)
  f.step_key(@engine.vk_end)
  assert_true(offset() > 1500)
  assert_true(f.driver.push_ax_action_packed(8, node.packed, position=0))
  f.frame()
  assert_eq(offset(), 22)
  assert_true(f.driver.push_ax_action_packed(6, node.packed))
  f.frame()
  assert_true(offset() > 1500)
  after.set(a)
  f.frame()
  assert_eq(overview("概览")[0].value, "0 处更改")
  assert_false(has_any(overview("概览")[0].flags, ax_enabled))
}

///|
test "line reveal follows wrapping and measured comments ahead of a deletion" {
  let f = fx(w=480)
  let first = "a".repeat(100) + "\n"
  let tail = numbered(20)
  let s = first + "gone\n" + tail
  let v = f.ui.diff_view(
    f.scope,
    f.root,
    2UL,
    () => Texts(s, first + tail),
    name="f",
    overview=true,
    viewport_h=110,
    soft_wrap=() => true,
    context_lines=30,
    comments=() => [at_line(1UL, Before, 1)],
    comment=(sc, box, _) => {
      f.ui.surface(
        sc,
        box,
        layout=@engine.LayoutStyle::default().with_h(Pt(130)),
      )
      |> ignore
    },
  )
  for _ in 0..<3 {
    f.frame()
  }
  assert_true(v.reveal_line(2, side=Before))
  f.frame()
  assert_true(v.left.scroll.offset().1 > 200)
  f.on_number(v.left, 0, Down)
  f.on_number(v.left, 0, Up)
  assert_eq(shown_lines(v), "f old 2-2")
  assert_eq(
    f.ax().filter(node => node.label == "Change overview")[0].value,
    "1 change",
  )
}
