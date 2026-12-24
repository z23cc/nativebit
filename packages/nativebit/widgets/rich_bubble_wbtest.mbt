///|
fn bubble_page(
  markdown : String,
  height~ : Float = 400.0,
  keys? : Array[(UInt32, RichAction)],
) -> RichPage raise {
  let page = RichPage(markdown, height~, keys?)
  let scope = page.driver.root_scope()
  assert_true(Ui::new(page.driver, scope).rich_bubble(scope, 30UL, page.editor))
  page.frame()
  page
}

///|
fn RichPage::part(self : RichPage, part : UInt64) -> @engine.StableId {
  self.driver.scene().find_by_key(part_key(30UL, part))
}

///|
fn RichPage::has_buttons(self : RichPage) -> Bool {
  self.part(0x52424254UL).is_present()
}

///|
fn RichPage::has_field(self : RichPage) -> Bool {
  self.part(0x52424649UL).is_present()
}

///|
fn RichPage::push_part(self : RichPage, part : UInt64) -> Unit raise {
  let r = self.driver.scene().window_rect(self.part(part)).unwrap()
  for phase in ([Down, Up] : Array[@engine.PointerPhase]) {
    self.driver.push_pointer(r.x + 5.0, r.y + 5.0, phase, now_ns=self.now_ns)
  }
  self.now_ns += 1000000000UL
  self.frame()
}

///|
fn RichPage::mark(
  self : RichPage,
  a : (Int32, Int32),
  b : (Int32, Int32),
) -> Unit raise {
  self.editor.pick(a, b)
  self.frame()
}

///|
let link_part : UInt64 = 0x52424254UL + 5UL

///|
test "the buttons are there for text that is selected, once the pointer has let go" {
  let page = bubble_page("abc def\n\n---\n\n```\ncode\n```\n\nxyz")
  let { editor, driver, .. } = page
  page.click((3, 1))
  assert_true(!page.has_buttons())
  page.pointer((0, 1), Down)
  page.pointer((0, 6), Move)
  page.frame()
  assert_eq(editor.draw(), "a‹bc de›f⏎\u{FFFC}⏎code⏎xyz")
  assert_true(!page.has_buttons())
  page.pointer((0, 6), Up)
  page.frame()
  assert_true(page.has_buttons())
  // The focus stays, and so do the buttons.
  page.push_part(0x52424254UL)
  assert_eq(editor.markdown().split("\n").next().unwrap(), "a**bc de**f")
  assert_eq(driver.scene().focused_id(), page.field.id())
  assert_true(page.has_buttons())
  // Escape hides them until something else is selected.
  for plain in [true, false] {
    page.press(@engine.vk_escape, @engine.sel_cancel_operation, plain)
    assert_true(!page.has_buttons())
    assert_eq(editor.draw(), "a‹bc de›f⏎\u{FFFC}⏎code⏎xyz")
    page.mark((0, 1), (0, 1))
    page.mark((0, 1), (0, 6))
    assert_true(page.has_buttons())
  }
  page.mark((1, 0), (1, 1))
  assert_true(!page.has_buttons())
  page.mark((2, 0), (2, 3))
  assert_true(!page.has_buttons())
  page.mark((2, 1), (3, 2))
  assert_true(page.has_buttons())
  page.locked.set(true)
  page.frame()
  assert_true(!page.has_buttons())
  page.locked.set(false)
  page.frame()
  assert_true(page.has_buttons())
  assert_true(driver.focus_id(page.around.id()))
  page.frame()
  assert_true(!page.has_buttons())
}

///|
test "a link is set, changed and taken off in its field" {
  // Higher than the page, which must not scroll when the focus comes back.
  let page = bubble_page("abc def", height=620.0)
  let { editor, driver, .. } = page
  let k = () => page.host_key(0U, driver.primary_mod(), chars="k")
  let enter = () => {
    page.press(@engine.vk_return, @engine.sel_insert_newline, false)
  }
  page.click((0, 1))
  // There is no link here to change.
  k()
  assert_true(!page.has_field())
  page.mark((0, 0), (0, 3))
  let before = page.point((0, 0))
  page.push_part(link_part)
  assert_true(page.has_field() && !page.has_buttons())
  // What is linked can still be seen.
  let color = @engine.TextOverlayStyle::default().selection_bg
  assert_true(page.quads().iter().any(quad => quad.fill == color))
  assert_eq(driver.scene().focused_id(), page.part(0x52424649UL))
  page.type_text("javascript:x")
  enter()
  assert_true(page.has_field())
  assert_eq(editor.markdown(), "abc def")
  page.host_key(0U, driver.primary_mod(), chars="a")
  page.type_text("example.com/a")
  enter()
  assert_true(!page.has_field() && page.has_buttons())
  assert_eq(editor.markdown(), "[abc](https://example.com/a) def")
  assert_eq(editor.draw(), "‹abc› def")
  assert_eq(driver.scene().focused_id(), page.field.id())
  assert_eq(page.point((0, 0)), before)
  // At a caret it is the whole link. The address is there and is selected.
  page.mark((0, 1), (0, 1))
  k()
  page.type_text("a@b.com")
  enter()
  assert_eq(editor.markdown(), "[abc](mailto:a@b.com) def")
  k()
  page.push_part(0x5242524DUL)
  assert_eq((editor.markdown(), page.has_field()), ("abc def", false))
}

///|
test "the chord of the link field is the app's when it has a use for it" {
  let primary = RichPage("").driver.primary_mod()
  let page = bubble_page("abc", keys=[
    (@engine.chord_char(primary, 'k'), Run(Toggle(Bold))),
  ])
  page.click((0, 0))
  page.mark((0, 0), (0, 3))
  page.host_key(0U, primary, chars="k")
  assert_eq((page.editor.markdown(), page.has_field()), ("**abc**", false))
}

///|
test "the focus is in the editor of a dialog again, whatever closes the field of a link" {
  let { driver, .. } as page = RichPage("")
  let scope = driver.root_scope()
  let ui = Ui::new(driver, scope)
  let editor = RichEditor::new(
    driver,
    scope,
    @richdoc.read_text("abc").document,
  )
  let mut field = page.field
  ui.dialog(
    scope,
    50UL,
    () => true,
    "Edit",
    (sc, panel) => {
      field = ui.rich_editor(sc, panel, 11UL, editor, height=() => 120.0)
      ui.rich_bubble(sc, 30UL, editor) |> ignore
    },
    _ => (),
  )
  |> ignore
  page.frame()
  assert_true(driver.focus_id(field.id()))
  let page = { ..page, editor, field, }
  page.mark((0, 0), (0, 3))
  let ways : Array[() -> Unit raise] = [
    () => page.press(@engine.vk_escape, @engine.sel_cancel_operation, false),
    () => {
      page.type_text("a.b")
      page.press(@engine.vk_return, @engine.sel_insert_newline, false)
    },
    () => page.pointer((0, 3), Down),
  ]
  for close in ways {
    page.push_part(link_part)
    assert_true(page.has_field())
    close()
    // The buttons come back with the focus, and are drawn in the frame after it.
    page.frame()
    assert_true(!page.has_field() && page.has_buttons())
    assert_eq(driver.scene().focused_id(), field.id())
  }
  assert_eq(editor.markdown(), "[abc](https://a.b)")
}

///|
test "the field of a link goes with its text" {
  let lines = Array::makei(40, i => "line \{i}")
  let page = bubble_page(lines.join("\n\n"), height=200.0)
  page.click((0, 0))
  page.mark((0, 0), (0, 4))
  page.push_part(link_part)
  assert_true(page.has_field())
  let scroll = dy => {
    page.driver.push_scroll(400.0, 150.0, 0.0, dy) |> ignore
    page.frame()
  }
  scroll(300.0)
  assert_true(!page.has_field())
  scroll(-300.0)
  assert_true(!page.has_field() && page.has_buttons())
  // The chord brings the text back into sight.
  scroll(300.0)
  assert_true(!page.has_buttons())
  page.host_key(0U, page.driver.primary_mod(), chars="k")
  assert_true(page.has_field())
  assert_eq(page.driver.scene().focused_id(), page.part(0x52424649UL))
}

///|
test "an address is read as people type it" {
  let url = text => typed_link(text).map_or("", link => link.url)
  assert_eq(url("example.com"), "https://example.com")
  assert_eq(url("http://a.b/c"), "http://a.b/c")
  assert_eq(url("a@b.com"), "mailto:a@b.com")
  assert_eq(url("/docs"), "/docs")
  assert_eq(url("two words"), "")
  assert_eq(url("javascript:alert(1)"), "")
}
