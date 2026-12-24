///|
/// A page with a rich editor that has the focus.
fn rich_page(
  text : String,
) -> (SignalWebEntry[@runtime_abi.RuntimeHost], @widgets.RichEditor) raise {
  let entry = mounted_entry()
  let driver = entry.web.unwrap().driver()
  let images = @engine.MockImagePort::new()
  driver.set_surface_host(
    Some(@signal.SurfaceHost::new(@engine.MockPixelPort::new(), images~)),
  )
  driver.set_primary_mod(@engine.mod_ctrl)
  let root = driver.root().unwrap()
  let scope = root.scope()
  let document = @richdoc.read_text(text).document
  let editor = @widgets.RichEditor::new(driver, scope, document)
  let field = @widgets.Ui::new(driver, scope).rich_editor(
    scope,
    root,
    7UL,
    editor,
    height=() => 200.0,
  )
  assert_true(driver.focus_id(field.id()))
  rich_frame(entry, Accepted)
  (entry, editor)
}

///|
fn rich_frame(
  entry : SignalWebEntry[@runtime_abi.RuntimeHost],
  result : @engine.SubmitResult,
) -> Unit {
  ext_step_frame(entry.web.unwrap().driver(), 1_000_000_000UL, result) |> ignore
}

///|
test "a chord of the editor behind a frame in flight is claimed at once and runs once" {
  let (entry, editor) = rich_page("abc")
  let web = entry.web.unwrap()
  let key = (vk : Int32, mods : UInt32, text : String) => {
    web.push_key(vk, mods.reinterpret_as_int(), 0, 0, text, "", 0, 0)
  }
  let unknown = 0x7FFF
  assert_true(editor.run(SelectAll))
  rich_frame(entry, Retry)
  assert_true(web.driver().phase() is InFlight)
  assert_eq(key(unknown, @engine.mod_ctrl, "b"), 9)
  // Nothing of the editor: the browser may take it, and has to for a paste.
  assert_eq(key(unknown, @engine.mod_ctrl, "r"), 8)
  assert_eq(key(unknown, @engine.mod_ctrl, "v"), 8)
  assert_eq(key(unknown, @engine.mod_ctrl | @engine.mod_shift, "v"), 8)
  assert_eq(key(unknown, 0U, "b"), 8)
  assert_false(editor.style().bold)
  rich_frame(entry, Accepted)
  // A second run would take the style away again.
  assert_true(editor.style().bold)
  assert_true(editor.undo())
  assert_false(editor.can_undo())
  assert_eq(key(unknown, @engine.mod_ctrl, "b"), 5)
}
