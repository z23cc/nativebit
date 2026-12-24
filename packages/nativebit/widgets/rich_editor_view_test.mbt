///|
test "an editor that is read only is selected and copied, and only peers change it" {
  let (f, _) = picture_fx()
  let driver = f.driver
  let locked = f.scope.signal(false)
  let doc = @richdoc.read_markdown("- [ ] ab\n- [ ] cd").document
  let editor = @widgets.RichEditor::new(driver, f.scope, doc)
  // A toolbar that is there before the editor.
  let can = f.scope.memo(() => editor.can(Toggle(Bold)))
  let field = f.ui.rich_editor(
    f.scope,
    f.root,
    12UL,
    editor,
    height=() => 300.0,
    read_only=() => locked.get(),
  )
  let text = () => {
    editor.document().blocks.map(block => {
      block.body.inlines().map_or("", text => text.plain_text())
    })
  }
  // The places of texts are asked from the shaper that laid them out.
  let shaper = @engine.DeterministicMetricsShaper::new()
  let frame = () => {
    for _ in 0..<4 {
      driver.frame_ext(shaper, viewport_w=480.0, viewport_h=640.0) |> ignore
    }
    assert_true(!driver.ext_needs_frame())
  }
  let flags = () => {
    frame()
    let id = field.id()
    let packed = (id.gen.to_uint64() << 32) | id.idx.to_uint64()
    ax_view(driver.encode_ax_packet_v7(1U).unwrap())
    .iter()
    .find_first(record => record.packed == packed)
    .unwrap().flags
  }
  let boxes = () => {
    ax_view(driver.encode_ax_packet_v7(1U).unwrap())
    .iter()
    .filter(record => record.role == 11U && has(record.flags, ax_press))
    .count()
  }
  assert_true(has(flags(), ax_enabled | ax_settable))
  assert_eq(boxes(), 2)
  assert_true(driver.focus_id(field.id()))
  let session = driver.ime_model().unwrap().session
  assert_true(driver.push_ime_marked("x", session~))
  assert_true(can.get())
  assert_true(editor.is_composing())
  // What was composed stays, and the window drops its marked text.
  locked.set(true)
  assert_true(!can.get())
  frame()
  assert_true(!editor.is_composing())
  assert_true(driver.take_actions().iter().any(it => it is DiscardIme(_)))
  assert_true(has(flags(), ax_enabled) && !has_any(flags(), ax_settable))
  assert_eq(boxes(), 0)
  let model = driver.ime_model().unwrap()
  assert_true(!model.active)
  assert_eq(text(), ["xab", "cd"])

  // A window without an input method says no selector.
  let key = (code : UInt32, mods : UInt32, chars : String) => {
    driver.push_host_key(Window, code, mods, chars~)
  }
  key(@engine.vk_right, @engine.mod_shift, "\u{F703}")
  key(@engine.vk_down, @engine.mod_shift, "\u{F701}")
  let blocks = editor.document().blocks
  assert_eq(
    editor.selection(),
    Range({ text: blocks[0].id, offset: 1, }, { text: blocks[1].id, offset: 2, }),
  )
  key(@engine.vk_return, 0U, "\r")
  key(0U, 0U, "a")
  driver.push_key(@signal.KeyInput::selector(@engine.sel_delete_backward))
  |> ignore
  driver.push_key(@signal.KeyInput::chord(driver.primary_mod(), 'x')) |> ignore
  assert_eq(driver.take_clipboard_writes().map(clip => clip.text), [
    "ab\n[ ] cd",
  ])
  driver.push_paste("p") |> ignore
  driver.push_ime_commit("y", session=model.session) |> ignore
  assert_true(!editor.run(Toggle(Bold)) && !editor.undo() && !editor.can_undo())
  // Tab goes on to what comes next.
  driver.push_key(@signal.KeyInput::selector(@engine.sel_insert_tab)) |> ignore
  assert_eq(text(), ["xab", "cd"])
  assert_true(editor.can(SelectAll) && editor.run(SelectAll))

  let peer = @richdoc.Editor::new(editor.document(), site=1U)
  let start : @richdoc.Pos = { text: blocks[1].id, offset: 0, }
  let update = peer.insert("z", range=(start, start), at_ms=0UL).unwrap()
  assert_true(editor.apply_remote(update.edits))
  assert_eq(text(), ["xab", "zcd"])
  locked.set(false)
  assert_true(can.get() && has(flags(), ax_settable))
}
