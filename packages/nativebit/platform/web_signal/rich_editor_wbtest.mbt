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
    height=() => 100.0,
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
fn rich_submit(
  entry : SignalWebEntry[@runtime_abi.RuntimeHost],
  input : () -> Unit raise,
) -> Unit raise {
  let d = entry.web.unwrap().driver()
  let mut failure = None
  let out = d.frame_ext(@engine.DeterministicMetricsShaper::new(), submit=_ => {
    input() catch {
      e => failure = Some(e)
    }
    Retry
  })
  if failure is Some(e) {
    raise e
  }
  assert_true(out is Staged(Retry))
}

///|
test "packed PNG paste validates byte counts and waits for the pending frame" {
  let entry = mounted_entry()
  let web = entry.web.unwrap()
  let d = web.driver()
  let root = d.root().unwrap()
  let sc = root.scope()
  let field = d
    .mount_text_field(sc, root, 7UL, @signal.TextBuffer::new(sc))
    .unwrap()
  let got : Array[@signal.ClipData] = []
  assert_true(d.focus_id(field.id()))
  rich_frame(entry, Accepted)
  web.last_ime = d.ime_model()
  assert_false(entry.takes_png())
  d.on_paste_data(field, data => got.push(data))
  assert_true(entry.takes_png())
  let packed = "\u{5089}\u{474e}\u{a0d}\u{a1a}\u{ff}"
  entry.push_png(packed, 11)
  entry.push_png(packed, -1)
  d.scene().mark_dirty(@engine.dirty_paint)
  rich_submit(entry, () => {
    entry.push_png(packed, 9)
    assert_eq(got.length(), 0)
  })
  assert_eq(got.length(), 1)
  rich_frame(entry, Accepted)
  assert_eq(got, [Png(b"\x89PNG\r\n\x1a\n\xff")])
  entry.push_files("bad")
  entry.push_files("[[\"résumé\",\"text/plain\",5000000000,\"paste:1\"]]")
  guard got is [Png(_), WebFiles([f])] else { fail("missing file") }
  assert_eq(
    (f.name, f.mime, f.size, f.key),
    ("résumé", "text/plain", 5000000000L, "paste:1"),
  )
}

///|
test "an editor chord during submit is claimed at once and runs once" {
  let (entry, editor) = rich_page("abc")
  let web = entry.web.unwrap()
  let key = (vk : Int32, mods : UInt32, text : String) => {
    web.push_key(vk, mods.reinterpret_as_int(), 0, 0, text, "", 0, 0)
  }
  let unknown = 0x7FFF
  assert_true(editor.run(SelectAll))
  rich_submit(entry, () => {
    assert_true(web.driver().is_in_frame())
    assert_eq(key(unknown, @engine.mod_ctrl, "b"), 9)
    // Nothing of the editor: the browser may take it, and has to for a paste.
    assert_eq(key(unknown, @engine.mod_ctrl, "r"), 8)
    assert_eq(key(unknown, @engine.mod_ctrl, "v"), 8)
    assert_eq(key(unknown, @engine.mod_ctrl | @engine.mod_shift, "v"), 8)
    assert_eq(key(unknown, 0U, "b"), 8)
    assert_false(editor.style().bold)
  })
  assert_true(editor.style().bold)
  rich_frame(entry, Accepted)
  // A second run would take the style away again.
  assert_true(editor.style().bold)
  assert_true(editor.undo())
  assert_false(editor.can_undo())
  assert_eq(key(unknown, @engine.mod_ctrl, "b"), 5)
}

///|
test "a paste during submit keeps its place before the next key" {
  let (entry, editor) = rich_page("abc")
  let web = entry.web.unwrap()
  assert_true(entry.takes_html())
  assert_true(editor.run(SelectAll))
  web.last_ime = web.driver().ime_model()
  let html = () => @richdoc.write_html(editor.document().to_slice())
  let paste = fn(undo_twice : Bool) raise {
    web.driver().scene().mark_dirty(@engine.dirty_paint)
    rich_submit(entry, () => {
      assert_true(web.driver().is_in_frame())
      web.push_paste("Y", html="<b>Y</b>")
      if undo_twice {
        let undo = @engine.mod_ctrl.reinterpret_as_int()
        web.push_key(0x7FFF, undo, 0, 0, "z", "", 0, 0) |> ignore
        web.push_key(0x7FFF, undo, 0, 0, "z", "", 0, 0) |> ignore
      }
    })
  }
  paste(false)
  rich_frame(entry, Accepted)
  assert_eq(html(), "<strong>Y</strong>")
  assert_true(editor.run(SelectAll))
  paste(true)
  rich_frame(entry, Accepted)
  assert_eq(html(), "abc")
  // One for a field that has lost the focus meanwhile goes nowhere.
  let root = web.driver().root().unwrap()
  let scope = root.scope()
  let buffer = @signal.TextBuffer::new(scope)
  @widgets.Ui::new(web.driver(), scope).text_input(scope, root, 8UL, buffer)
  |> ignore
  rich_frame(entry, Accepted)
  web.driver().scene().mark_dirty(@engine.dirty_paint)
  rich_submit(entry, () => {
    let tab = @engine.vk_tab.reinterpret_as_int()
    assert_eq(web.push_key(tab, 0, 0, 0, "", "", 0, 0), 8)
    web.push_paste("Y", html="<b>Y</b>")
  })
  rich_frame(entry, Accepted)
  assert_false(entry.takes_html())
  assert_eq((html(), buffer.text()), ("abc", ""))
}
