///|
priv struct SyntaxFx {
  ui : Ui
  driver : @signal.SceneDriver
  scope : @signal.Scope
}

///|
fn syntax_fx() -> SyntaxFx {
  let driver = @signal.SceneDriver::new(@signal.Graph::new())
  let scope = driver.mount_root(1UL).unwrap().scope()
  { driver, scope, ui: Ui::new(driver, scope), }
}

///|
fn SyntaxFx::frame(self : SyntaxFx) -> Unit {
  self.driver.frame(@engine.DeterministicMetricsShaper::new()) |> ignore
}

///|
test "syntax rebuild drops line states, diff revisions own their tables, palettes recolor" {
  let f = syntax_fx()
  let lang = f.ui.syntax(@grammars.ruby)
  let ed = CodeEditor::new(f.driver, f.scope, "")
  lang.install(ed)
  let text = f.scope.signal("")
  let diff = lang.diff(f.scope, () => Texts("", text.get()))
  let render = lang.markdown()
  let mut resets = 0
  for i = 0; i < 280; i = i + 1 {
    let value = "stable\n<<EOF" + i.to_string() + "\nEOF0\nreturn 42"
    text.set(value)
    ed.buffer().set_text(value) |> ignore
    let fresh = render(
      { language: "ruby", code: value, open: false, },
      f.ui.palette.get(),
    )
    let spans = ed.display_spans()
    assert_eq(spans, fresh)
    if i > 1 && ed.last_relexed_lines() == 4 {
      resets += 1
    }
    if i > 1 && i < 260 {
      continue
    }
    let last = diff({ path: "x.rb", side: After, number: 4, text: "return 42", })
    assert_eq(
      last,
      fresh
      .filter(r => r.start >= value.length() - 9)
      .map(r => {
        r.with_range(r.start - value.length() + 9, r.end - value.length() + 9)
      }),
    )
  }
  assert_eq(resets, 1)
  let light = ed.display_spans()
  f.ui.set_palette(Palette::dark())
  assert_true(light != ed.display_spans())
  assert_eq(
    ed.display_spans(),
    render(
      { language: "ruby", code: text.get(), open: false, },
      f.ui.palette.get(),
    ),
  )
}

///|
test "syntax diff handles distant rows in slices and distinguishes both sides" {
  let f = syntax_fx()
  let js = f.ui.syntax(@grammars.auto)
  let source = "/*\n" + "a\n".repeat(1300) + "42"
  let read = js.diff(f.scope, () => Texts(source, "42"))
  let value = f.scope.signal(0)
  let mut lines = 0
  f.scope.effect(() => {
    let spans = read({ path: "a.js", side: Before, number: 1302, text: "42", })
    lines += 1
    if !spans.is_empty() {
      value.set(spans[0].color().unwrap().r())
    }
  })
  f.driver.set_frame_time(1UL)
  f.frame()
  assert_eq(value.get(), 0)
  for now in [20UL, 40UL, 60UL, 80UL] {
    f.driver.set_frame_time(now)
    f.frame()
  }
  assert_true(lines >= 3)
  let comment = js.markdown()(
    { language: "js", code: "//", open: false, },
    f.ui.palette.get(),
  )
  assert_eq(value.get(), comment[0].color().unwrap().r())
  assert_true(
    read({ path: "a.js", side: After, number: 1, text: "42", })[0].color() !=
    comment[0].color(),
  )
  assert_true(
    read({ path: "a.js", side: Before, number: 2, text: "a", })[0].color() ==
    comment[0].color(),
  )
}

///|
test "syntax patch uses adjacent context and starts afresh after a gap" {
  let f = syntax_fx()
  let patch = @diff.parse_patch(
    "--- a/a.js\n+++ b/a.js\n@@ -1 +1 @@\n /*\n@@ -2 +2 @@\n 42\n@@ -5 +5 @@\n 42\n",
  )
  let read = f.ui.syntax(@grammars.javascript).diff(f.scope, () => Patch(patch))
  let row = (n : Int32) => {
    read({
      path: patch[0].new_path,
      side: After,
      number: n,
      text: if n == 1 {
        "/*"
      } else {
        "42"
      },
    })[0].color()
  }
  let first = row(1)
  assert_true(first == row(2))
  assert_true(first != row(5))
}
