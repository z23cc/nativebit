///|
fn Fx::p36_copy(self : Fx, pane : @widgets.CodePane) -> String raise {
  let writes = []
  self.driver.set_clipboard_writer(
    Some((text, done) => {
      writes.push(text)
      done(Done)
    }),
  )
  pane.region.take_focus()
  self.frame()
  let mods = self.driver.primary_mod()
  self.driver.push_key(@signal.KeyInput::key(0x41U, chars="a", mods~)) |> ignore
  self.frame()
  self.driver.push_key(@signal.KeyInput::key(0x43U, chars="c", mods~)) |> ignore
  self.frame()
  assert_eq(writes.length(), 1)
  writes[0]
}

///|
test "P36 split copy stays on one side through spacers and hidden context" {
  let f = fx(w=800.0)
  let middle = Array::makei(48, i => "line \{i}\n").join("")
  let old = "before\n" + middle + "old"
  let new = "after\nadded\n" + middle + "new"
  let view = f.ui.diff_view(
    f.scope,
    f.root,
    2UL,
    () => Texts(old, new),
    viewport_h=210.0,
    context_lines=0,
  )
  f.frame()
  let right = view.right.unwrap()
  assert_eq(view.stats(), (3, 2))
  assert_eq(f.p36_copy(view.left), "before\nold")
  assert_eq(f.p36_copy(right), "after\nadded\nnew")
  assert_true(!view.left.region.has_selection())
  view.expand(1, Down)
  f.frame()
  assert_eq(
    f.p36_copy(view.left),
    "before\n" + Array::makei(20, i => "line \{i}\n").join("") + "old",
  )
  view.expand(1, Up)
  f.frame()
  assert_eq(
    f.p36_copy(right),
    "after\nadded\n" +
    Array::makei(20, i => "line \{i}\n").join("") +
    Array::makei(20, i => "line \{i + 28}\n").join("") +
    "new",
  )
  view.expand(1, All)
  f.frame()
  assert_eq(f.p36_copy(view.left), old)
  assert_eq(f.p36_copy(right), new)
  assert_eq(view.left.list.total_rows(), right.list.total_rows())
  view.toggle_file(0)
  f.frame()
  assert_eq(view.left.list.total_rows(), 1)
  assert_eq(right.list.total_rows(), 1)
  assert_true(!right.region.has_selection())
  view.toggle_file(0)
  f.frame()
  assert_eq(f.p36_copy(right), new)
}

///|
test "P36 unified patch collapse excludes just that file and skips headers" {
  let f = fx()
  let files = @diff.parse_patch(
    "--- a\n+++ a\n@@ -1 +1 @@\n-old\n+new\n" +
    "--- /dev/null\n+++ b\n@@ -0,0 +1 @@\n+second\n",
  )
  let view = f.ui.diff_view(
    f.scope,
    f.root,
    2UL,
    () => Patch(files),
    layout=() => Unified,
    viewport_h=240.0,
  )
  f.frame()
  assert_true(view.right is None)
  assert_eq(view.stats(), (2, 1))
  assert_eq(f.p36_copy(view.left), "old\nnew\nsecond")
  view.toggle_file(0)
  f.frame()
  assert_eq(f.p36_copy(view.left), "second")
  assert_eq(view.stats(), (2, 1))
}

///|
test "P36 accepting and reverting use the current reactive source" {
  let f = fx()
  let source = f.scope.signal(("a\nsame\nb", "A\nsame\nB"))
  let view = f.ui.diff_view(
    f.scope,
    f.root,
    2UL,
    () => {
      let (a, b) = source.get()
      Texts(a, b)
    },
    viewport_h=180.0,
    on_change=(a, b) => source.set((a, b)),
  )
  f.frame()
  view.accept_hunk(0)
  f.frame()
  assert_eq(source.peek(), ("A\nsame\nb", "A\nsame\nB"))
  assert_eq(view.stats(), (1, 1))
  view.revert_hunk(0)
  f.frame()
  assert_eq(source.peek(), ("A\nsame\nb", "A\nsame\nb"))
  assert_eq(view.stats(), (0, 0))
}

///|
fn check_p36_window(pane : @widgets.CodePane, total : Int32) -> Unit raise {
  assert_eq(pane.list.total_rows(), total)
  let n = pane.list.mounted_rows()
  assert_true(n > 0 && n <= 20)
  assert_true(pane.list.validate().is_empty())
}

///|
test "P36 100k changed lines stay virtualized on both sides while scrolling" {
  let f = fx(w=800.0)
  let a = "old\n".repeat(100000)
  let b = "new\n".repeat(100000)
  let view = f.ui.diff_view(
    f.scope,
    f.root,
    2UL,
    () => Texts(a, b),
    viewport_h=150.0,
  )
  f.frame()
  let right = view.right.unwrap()
  check_p36_window(view.left, 100001)
  check_p36_window(right, 100001)
  right.scroll.set_offset(0.0, 1100000.0)
  f.frame()
  assert_eq(view.left.list.window(), right.list.window())
  f.frame()
  assert_eq(view.left.scroll.offset().1, 1100000.0)
  assert_eq(view.left.list.window(), right.list.window())
  assert_true(view.left.list.row_id(50000) is Some(_))
  check_p36_window(view.left, 100001)
  check_p36_window(right, 100001)
}

///|
test "P36 log follows growth, preserves a paused row on eviction and jumps back" {
  let f = fx()
  let buffer = @terminal.LogBuffer::new(line_limit=20)
  let view = f.ui.log_view(f.scope, f.root, 2UL, buffer, viewport_h=120.0)
  f.frame()
  buffer.append_text(Array::makei(18, i => "line \{i}\n").join(""))
  f.frame()
  f.frame()
  let scroll = view.pane.scroll
  assert_true(view.follows_end() && scroll.at_edge().3)
  assert_true(scroll.offset().1 > 0.0)
  scroll.set_offset(0.0, 139.0)
  f.frame()
  f.frame()
  assert_true(!view.follows_end())
  assert_true(
    view.pane.region.select({ key: 7UL, offset: 0, }, { key: 7UL, offset: 6, }),
  )
  buffer.append_text("18\n19\n20\n21\n")
  f.frame()
  f.frame()
  assert_eq(buffer.first_key(), 3UL)
  assert_eq(scroll.offset().1, 95.0)
  assert_eq(view.pane.region.selected_text(), "line 6")
  assert_true(!view.follows_end())
  buffer.append_text("next\n".repeat(10))
  f.frame()
  f.frame()
  assert_true(!view.pane.region.has_selection())
  assert_true(scroll.offset().1 < 22.0 && !view.follows_end())
  view.jump_to_latest()
  f.frame()
  assert_true(view.follows_end() && scroll.at_edge().3)
  buffer.append_text("last\n")
  f.frame()
  assert_true(view.follows_end() && scroll.at_edge().3)
  assert_true(f.p36_copy(view.pane).has_suffix("\nlast"))
}

///|
test "P36 100k ANSI log rows stay virtualized and filtering copies plain text" {
  let f = fx()
  let buffer = @terminal.LogBuffer::new(line_limit=100000)
  buffer.append_text("x\n".repeat(99999) + "\u{1b}[31merror 界😀\u{1b}[0m\n")
  let query = f.scope.signal("")
  let view = f.ui.log_view(
    f.scope,
    f.root,
    2UL,
    buffer,
    viewport_h=150.0,
    filter=() => query.get(),
    line_numbers=true,
  )
  f.frame()
  f.frame()
  check_p36_window(view.pane, 100000)
  assert_true(view.pane.list.row_id(99999) is Some(_))
  query.set("error")
  f.frame()
  f.frame()
  assert_eq(view.pane.list.total_rows(), 1)
  assert_eq(f.p36_copy(view.pane), "error 界😀")
}

///|
test "P36 wrap copies a single line and horizontal scrolling mirrors both ways" {
  let code = "列😀 some very long content ".repeat(8)
  let f = fx(w=420.0)
  let log = @terminal.LogBuffer::new()
  log.append_text(code)
  let v = f.ui.log_view(f.scope, f.root, 2UL, log, viewport_h=150.0, soft_wrap=() => {
    true
  })
  f.frame()
  f.frame()
  assert_true(v.pane.list.total_rows() > 1)
  assert_eq(f.p36_copy(v.pane), code)
  let g = fx(w=420.0)
  let diff = g.ui.diff_view(
    g.scope,
    g.root,
    3UL,
    () => Texts("a" + code, "b" + code),
    viewport_h=150.0,
  )
  g.frame()
  let right = diff.right.unwrap()
  diff.left.horizontal.set_offset(64.0, 0.0)
  g.frame()
  g.frame()
  assert_eq(right.horizontal.offset().0, 64.0)
  right.horizontal.set_offset(32.0, 0.0)
  g.frame()
  g.frame()
  assert_eq(diff.left.horizontal.offset().0, 32.0)
}

///|
test "code rows default to 22 pt in both views" {
  let f = fx()
  let d = f.ui.diff_view(
    f.scope,
    f.root,
    2UL,
    () => Texts("a", "b"),
    viewport_h=110.0,
  )
  let log = @terminal.LogBuffer::new()
  log.append_text("one\ntwo\n")
  let l = f.ui.log_view(f.scope, f.root, 3UL, log, viewport_h=110.0)
  f.frame()
  for pane in [d.left, d.right.unwrap(), l.pane] {
    let a = f.scene().abs_rect(pane.list.row_id(0).unwrap()).unwrap()
    let b = f.scene().abs_rect(pane.list.row_id(1).unwrap()).unwrap()
    assert_eq((a.h, b.h, b.y - a.y), (22.0, 22.0, 22.0))
  }
}

///|
test "file, gap and action controls keep focus rings and hits inside their row" {
  let f = fx(w=800.0)
  let prefix = "same\n".repeat(40)
  let mut accepted = false
  let v = f.ui.diff_view(
    f.scope,
    f.root,
    2UL,
    () => Texts(prefix + "a", prefix + "b"),
    viewport_h=110.0,
    context_lines=0,
    on_change=(a, b) => accepted = a == b,
    actions=(sc, row, h) => {
      f.ui.link(sc, row, 102UL, () => "Accept", h.accept, embedded=true)
      |> ignore
    },
  )
  f.frame()
  f.step_key(@engine.vk_tab)
  for i in [0, 1, 1, 1, 2] {
    f.step_key(@engine.vk_tab)
    let r = f.scene().abs_rect(v.left.list.row_id(i).unwrap()).unwrap()
    let hit = f.scene().abs_rect(f.focused()).unwrap()
    let paint = f.scene().resolved_paint(f.focused()).unwrap()
    let reach = paint.outline_width_pt + paint.outline_offset_pt
    assert_eq(paint.outline_width_pt, 2.0)
    assert_true(
      hit.h == 22.0 &&
      hit.y - reach >= r.y &&
      hit.y + hit.h + reach <= r.y + r.h,
    )
    assert_true(hit.x - reach >= r.x && hit.x + hit.w + reach <= r.x + r.w)
  }
  let target = f.key_rect(102UL)
  f.click_at(target.x + target.w / 2.0, target.y + target.h - 1.0)
  f.frame()
  assert_true(accepted)
  let header = f.scene().abs_rect(v.left.list.row_id(0).unwrap()).unwrap()
  for count in [1, 4] {
    f.click_at(header.x + 70.0, header.y + 1.0)
    f.frame()
    assert_eq(v.left.list.total_rows(), count)
  }
  f.click_at(header.x + 130.0, header.y + header.h + 1.0)
  f.frame()
  assert_eq(v.left.list.total_rows(), 43)
}

///|
test "a selection cannot come back after its end was filtered out between frames" {
  let f = fx()
  let log = @terminal.LogBuffer::new()
  log.append_text("one\ntwo\n")
  let query = f.scope.signal("")
  let pane = f.ui.log_view(f.scope, f.root, 2UL, log, viewport_h=110.0, filter=() => {
      query.get()
    }).pane
  f.frame()
  pane.region.select_all()
  f.scope.graph().flush() |> ignore
  assert_eq(pane.region.selected_text(), "one\ntwo")
  query.set("one")
  f.scope.graph().flush() |> ignore
  query.set("")
  f.scope.graph().flush() |> ignore
  assert_true(pane.region.selection() is None)
}

///|
test "right-hand selection survives growth of the independent left source" {
  let f = fx()
  let before = f.scope.signal("old")
  let v = f.ui.diff_view(
    f.scope,
    f.root,
    2UL,
    () => Texts(before.get(), "new"),
    viewport_h=110.0,
  )
  f.frame()
  let region = v.right.unwrap().region
  region.select_all()
  f.frame()
  before.set("old\nsecond")
  f.frame()
  assert_eq(region.selected_text(), "new")
}

///|
test "log item identity survives toggling wrapping of short lines" {
  let f = fx()
  let log = @terminal.LogBuffer::new()
  log.append_text("one\ntwo\n")
  let wrap = f.scope.signal(false)
  let pane = f.ui.log_view(f.scope, f.root, 2UL, log, viewport_h=110.0, soft_wrap=() => {
      wrap.get()
    }).pane
  f.frame()
  pane.region.select_all()
  f.frame()
  wrap.set(true)
  f.frame()
  assert_eq(pane.region.selected_text(), "one\ntwo")
}

///|
test "wrapped selection handles an eviction before the next frame" {
  let f = fx()
  let log = @terminal.LogBuffer::new(line_limit=1)
  log.append_text("abc".repeat(90) + "\n")
  let pane = f.ui.log_view(f.scope, f.root, 2UL, log, viewport_h=110.0, soft_wrap=() => {
      true
    }).pane
  f.frame()
  pane.region.select_all()
  f.frame()
  log.append_text("two\n")
  assert_eq(pane.region.selected_text(), "")
}

///|
test "expanding a gap keeps a selection on its line until the file closes" {
  let f = fx()
  let gap = "same\n".repeat(48)
  let view = f.ui.diff_view(
    f.scope,
    f.root,
    2UL,
    () => Texts(gap + "old", gap + "new"),
    context_lines=0,
    viewport_h=180.0,
  )
  f.frame()
  let region = view.left.region
  region.select_all()
  f.frame()
  assert_eq(region.selected_text(), "old")
  view.expand(0, All)
  f.frame()
  assert_eq(region.selected_text(), "old")
  view.toggle_file(0)
  f.scope.graph().flush() |> ignore
  view.toggle_file(0)
  f.frame()
  assert_true(region.selection() is None)
}
