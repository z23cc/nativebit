///|
fn edit_both_for_close_test(studio : Studio) -> Studio {
  let studio = edit_save_draft(studio, "local draft\n")
  let studio = update(studio, NextBuffer)
  update(
    studio,
    Edit(
      save_test_other,
      Edit(@engine.TextEditState::new(text="other draft\n")),
    ),
  )
}

///|
async test "Studio closes a clean buffer after switching and assigns a fresh key on reopen" {
  with_save_fixture(studio => {
    let draft_path = "\{studio.root}/\{save_test_path}"
    let other_path = "\{studio.root}/\{save_test_other}"
    let studio = edit_save_draft(studio, "local draft\n")
    let clean_key = studio.documents[save_test_other].key
    let studio = update(studio, NextBuffer)
    assert_eq(studio.path, save_test_other)
    assert_eq(@fs.read_text(draft_path), "original\n")

    let studio = update(studio, CloseBuffer(save_test_other))
    assert_true(studio.pending_close is None)
    assert_false(studio.exit_ready)
    assert_true(studio.documents.get(save_test_other) is None)
    assert_eq(studio.path, save_test_path)
    assert_true(studio.documents[save_test_path].dirty())
    assert_eq(studio.documents[save_test_path].buffer.text(), "local draft\n")

    studio.activate(save_test_other)
    assert_eq(studio.path, save_test_other)
    assert_true(studio.documents[save_test_other].key != clean_key)
    assert_eq(studio.documents[save_test_other].buffer.text(), "unrelated\n")
    assert_eq(@fs.read_text(other_path), "unrelated\n")
    assert_eq(@fs.read_text(draft_path), "original\n")
  })
}

///|
async test "Studio requires a new close confirmation after an edit" {
  with_save_fixture(studio => {
    let path = "\{studio.root}/\{save_test_path}"
    let studio = edit_save_draft(studio, "first draft\n")
    let studio = update(studio, CloseBuffer(save_test_path))
    assert_eq(studio.pending_close, Some(save_test_path))
    assert_eq(studio.documents[save_test_path].buffer.text(), "first draft\n")
    assert_eq(@fs.read_text(path), "original\n")

    let studio = edit_save_draft(studio, "newer draft\n")
    assert_true(studio.pending_close is None)
    let studio = update(studio, SaveAndClose(save_test_path))
    let studio = update(studio, DiscardAndClose(save_test_path))
    assert_eq(studio.documents[save_test_path].buffer.text(), "newer draft\n")
    assert_true(studio.documents[save_test_path].dirty())
    assert_eq(@fs.read_text(path), "original\n")

    let studio = update(studio, CloseBuffer(save_test_path))
    assert_eq(studio.pending_close, Some(save_test_path))
    let studio = update(studio, DiscardAndClose(save_test_path))
    assert_true(studio.documents.get(save_test_path) is None)
    assert_true(studio.pending_close is None)
    assert_false(studio.exit_ready)
    assert_eq(studio.path, save_test_other)
    assert_eq(@fs.read_text(path), "original\n")
  })
}

///|
async test "Studio saves and discards separate drafts before approving window close" {
  with_save_fixture(studio => {
    let studio = edit_both_for_close_test(studio)
    let studio = update(studio, CloseWindow)
    guard studio.pending_close is Some(first) else {
      fail("expected the first dirty buffer to be reviewed")
    }
    assert_true(first == save_test_path || first == save_test_other)
    let second = if first == save_test_path {
      save_test_other
    } else {
      save_test_path
    }
    let first_file = "\{studio.root}/\{first}"
    let second_file = "\{studio.root}/\{second}"
    let first_draft = studio.documents[first].buffer.text()
    let second_draft = studio.documents[second].buffer.text()
    let second_disk = @fs.read_text(second_file)

    let studio = update(studio, DiscardAndClose(second))
    assert_eq(studio.pending_close, Some(first))
    assert_false(studio.exit_ready)
    assert_true(studio.documents[second].dirty())
    assert_eq(studio.documents[second].buffer.text(), second_draft)

    let studio = update(studio, SaveAndClose(first))
    assert_true(studio.documents.get(first) is None)
    assert_eq(@fs.read_text(first_file), first_draft)
    assert_eq(studio.pending_close, Some(second))
    assert_false(studio.exit_ready)
    assert_true(studio.documents[second].dirty())
    assert_eq(studio.documents[second].buffer.text(), second_draft)
    assert_eq(@fs.read_text(second_file), second_disk)

    let studio = update(studio, DiscardAndClose(second))
    assert_eq(studio.pending_close, Some(second))
    assert_false(studio.exit_ready)
    assert_true(studio.documents[second].dirty())
    assert_eq(studio.documents[second].buffer.text(), second_draft)
    assert_eq(@fs.read_text(second_file), second_disk)

    let studio = update(studio, ReviewNext(second))
    let studio = update(studio, DiscardAndClose(second))
    assert_true(studio.documents.get(second) is None)
    assert_true(studio.pending_close is None)
    assert_true(studio.exit_ready)
    assert_eq(@fs.read_text(first_file), first_draft)
    assert_eq(@fs.read_text(second_file), second_disk)
  })
}

///|
async test "Studio cancels the remaining window close review and ignores its old confirmation" {
  with_save_fixture(studio => {
    let studio = edit_both_for_close_test(studio)
    let studio = update(studio, CloseWindow)
    guard studio.pending_close is Some(first) else {
      fail("expected a dirty buffer review")
    }
    let studio = update(studio, CancelClose(first))
    assert_true(studio.pending_close is None)
    assert_false(studio.exit_ready)

    let studio = update(studio, DiscardAndClose(first))
    assert_true(studio.pending_close is None)
    assert_false(studio.exit_ready)
    assert_true(studio.documents[save_test_path].dirty())
    assert_true(studio.documents[save_test_other].dirty())
    assert_eq(studio.documents[save_test_path].buffer.text(), "local draft\n")
    assert_eq(studio.documents[save_test_other].buffer.text(), "other draft\n")
    assert_eq(@fs.read_text("\{studio.root}/\{save_test_path}"), "original\n")
    assert_eq(@fs.read_text("\{studio.root}/\{save_test_other}"), "unrelated\n")
  })
}

///|
async test "Studio keeps the window close review and both drafts after a save conflict" {
  with_save_fixture(studio => {
    let studio = edit_both_for_close_test(studio)
    let studio = update(studio, CloseWindow)
    guard studio.pending_close is Some(first) else {
      fail("expected a dirty buffer review")
    }
    let path = "\{studio.root}/\{first}"
    @fs.write_text(path, "external change\n")
    let studio = update(studio, SaveAndClose(first))

    assert_eq(studio.pending_close, Some(first))
    assert_false(studio.exit_ready)
    assert_true(studio.documents[first].conflict)
    assert_true(studio.documents[save_test_path].dirty())
    assert_true(studio.documents[save_test_other].dirty())
    assert_eq(studio.documents[save_test_path].buffer.text(), "local draft\n")
    assert_eq(studio.documents[save_test_other].buffer.text(), "other draft\n")
    assert_eq(@fs.read_text(path), "external change\n")
  })
}

///|
priv struct LifecycleReplay {
  runtime : @element.Runtime[Studio, Msg]
  shaper : @engine.DeterministicMetricsShaper
  mut now : UInt64
}

///|
fn LifecycleReplay::new(studio : Studio) -> LifecycleReplay raise {
  let app : @element.App[Studio, Msg] = { update, view, on_host: _ => None, }
  let runtime = @element.Runtime::new(
    app,
    studio,
    Float::from_int(studio.width),
    Float::from_int(studio.height),
    1.0,
  )
  runtime.set_primary_mod(@engine.mod_meta)
  runtime.set_ax_capture(true)
  let replay = {
    runtime,
    shaper: @engine.DeterministicMetricsShaper::new(),
    now: 0UL,
  }
  replay.frame([])
  replay
}

///|
fn LifecycleReplay::frame(
  self : LifecycleReplay,
  events : Array[@engine.HostEvent],
) -> Unit raise {
  self.now += 16_000_000UL
  ignore(self.runtime.frame(events, self.now, self.shaper, _ => Accepted))
}

///|
fn LifecycleReplay::key(
  self : LifecycleReplay,
  code : UInt32,
  modifiers~ : UInt32 = 0U,
  chars~ : String = "",
  interps~ : Array[@engine.KeyInterp] = [],
) -> Unit raise {
  self.frame([
    Key(
      1U,
      self.now + 1UL,
      code,
      modifiers,
      Down,
      false,
      false,
      self.runtime.ime_session_id(),
      self.now + 1UL,
      chars,
      interps,
    ),
  ])
}

///|
fn LifecycleReplay::node(
  self : LifecycleReplay,
  label : String,
) -> @element.AxSnapshotNode raise {
  let snapshot = self.runtime.capture_ax_snapshot().unwrap()
  guard snapshot.nodes.search_by(node => node.label == label) is Some(index) else {
    fail("missing accessibility node \{label}")
  }
  snapshot.nodes[index]
}

///|
async test "Studio close dialog traps focus and supports Escape and Cancel" {
  with_save_fixture(studio => {
    let studio = edit_save_draft(studio, "local draft\n")
    let replay = LifecycleReplay::new(studio)
    let runtime = replay.runtime
    let editor = replay.node("Code editor")
    assert_true(runtime.apply_ax_action(Focus(editor.packed_id)))
    replay.key(13U, modifiers=@engine.mod_meta, chars="w")
    assert_eq(runtime.state().pending_close, Some(save_test_path))

    assert_false(runtime.apply_ax_action(Focus(editor.packed_id)))
    let visited = []
    for _ in 0..<4 {
      replay.key(48U, chars="\t", interps=[Selector(@engine.sel_insert_tab)])
      let modal = runtime.capture_ax_snapshot().unwrap()
      guard modal.nodes.get(modal.focused_idx) is Some(focused) else {
        fail("expected focus inside the close dialog")
      }
      assert_true(["Cancel", "Discard", "Save & close"].contains(focused.label))
      if !visited.contains(focused.label) {
        visited.push(focused.label)
      }
    }
    assert_eq(visited.length(), 3)

    replay.key(1U, modifiers=@engine.mod_meta, chars="s")
    replay.key(35U, modifiers=@engine.mod_meta, chars="p")
    replay.key(@engine.key_code_synthetic_ime, interps=[
      InsertText(-1, 0, "stray input"),
    ])
    assert_eq(runtime.state().pending_close, Some(save_test_path))
    assert_false(runtime.state().picker.open)
    assert_eq(
      runtime.state().documents[save_test_path].buffer.text(),
      "local draft\n",
    )
    assert_eq(@fs.read_text("\{studio.root}/\{save_test_path}"), "original\n")

    replay.key(53U, interps=[Selector(@engine.sel_cancel_operation)])
    assert_true(runtime.state().pending_close is None)
    assert_true(replay.node("Code editor").focused)

    replay.key(13U, modifiers=@engine.mod_meta, chars="w")
    assert_eq(runtime.state().pending_close, Some(save_test_path))
    assert_true(runtime.apply_ax_action(Press(replay.node("Cancel").packed_id)))
    replay.frame([])
    assert_true(runtime.state().pending_close is None)
    assert_false(runtime.state().exit_ready)
    assert_true(runtime.state().documents[save_test_path].dirty())
  })
}

///|
async test "Studio picker navigates by keyboard and a reopened buffer rejects old editor events" {
  with_save_fixture(studio => {
    let replay = LifecycleReplay::new(studio)
    let runtime = replay.runtime
    assert_true(
      runtime.apply_ax_action(Focus(replay.node("Code editor").packed_id)),
    )
    replay.key(35U, modifiers=@engine.mod_meta, chars="p")
    assert_true(runtime.state().picker.open)
    assert_eq(runtime.state().picker.active, 0)
    replay.key(125U, interps=[Selector(@engine.sel_move_down)])
    assert_eq(runtime.state().picker.active, 1)
    replay.key(36U, chars="\r", interps=[Selector(@engine.sel_insert_newline)])
    assert_false(runtime.state().picker.open)
    assert_eq(runtime.state().path, save_test_other)

    replay.key(@engine.vk_f6)
    assert_eq(runtime.state().path, save_test_path)
    replay.key(@engine.vk_f6)
    assert_eq(runtime.state().path, save_test_other)

    let retired_key = runtime.state().documents[save_test_other].key
    replay.key(13U, modifiers=@engine.mod_meta, chars="w")
    assert_true(runtime.state().documents.get(save_test_other) is None)
    assert_eq(runtime.state().path, save_test_path)

    guard runtime.state().rows.search_by(row => row.path == save_test_other)
      is Some(index) else {
      fail("expected closed buffer to remain in the file tree")
    }
    runtime.dispatch_msg(Files(Activate(index), Some(save_test_other)))
    replay.frame([])
    assert_eq(runtime.state().path, save_test_other)
    assert_true(runtime.state().documents[save_test_other].key != retired_key)
    runtime.dispatch_msg(
      FromEditor(
        retired_key,
        Edit(
          save_test_other,
          Edit(@engine.TextEditState::new(text="stale edit")),
        ),
      ),
    )
    assert_eq(
      runtime.state().documents[save_test_other].buffer.text(),
      "unrelated\n",
    )
    assert_false(runtime.state().documents[save_test_other].dirty())
    assert_eq(@fs.read_text("\{studio.root}/\{save_test_other}"), "unrelated\n")
  })
}

///|
async test "Studio double-clicking Review next leaves the second draft open" {
  with_save_fixture(studio => {
    let studio = edit_both_for_close_test(studio)
    let replay = LifecycleReplay::new(studio)
    let runtime = replay.runtime
    runtime.dispatch_msg(CloseWindow)
    replay.frame([])
    guard runtime.state().pending_close is Some(first) else {
      fail("expected the first dirty buffer to be reviewed")
    }
    assert_true(
      runtime.apply_ax_action(Press(replay.node("Discard").packed_id)),
    )
    replay.frame([])
    assert_true(runtime.state().documents.get(first) is None)
    guard runtime.state().pending_close is Some(second) else {
      fail("expected the second dirty buffer to be reviewed")
    }
    let draft = runtime.state().documents[second].buffer.text()
    let path = "\{studio.root}/\{second}"
    let disk = @fs.read_text(path)
    let { x, y, w, h, } = replay.node("Review next").rect
    assert_true(w > 0.0 && h > 0.0)
    let (px, py) = (x + w / 2.0, y + h / 2.0)
    for seq in [1U, 2U] {
      replay.frame([
        Pointer(1U, replay.now + 1UL, seq, Down, Primary, 0U, px, py),
        Pointer(1U, replay.now + 2UL, seq, Up, Primary, 0U, px, py),
      ])
      assert_false(runtime.state().review_next)
      assert_false(runtime.state().exit_ready)
      assert_eq(runtime.state().pending_close, Some(second))
      assert_true(runtime.state().documents[second].dirty())
      assert_eq(runtime.state().documents[second].buffer.text(), draft)
      assert_eq(@fs.read_text(path), disk)
    }
  })
}
