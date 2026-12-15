///|
let save_test_path = "draft.mbt"

///|
let save_test_other = "other.mbt"

///|
async fn with_save_fixture(run : async (Studio) -> Unit) -> Unit {
  let root = @fs.tmpdir(prefix="nativebit-studio-save")
  defer @fs.remove(root, recursive=true)
  @fs.write_text("\{root}/\{save_test_path}", "original\n")
  @fs.write_text("\{root}/\{save_test_other}", "unrelated\n")
  let tree = @filetree.Tree::new()
  complete_listing(tree, "", [
    { name: save_test_path, kind: File, },
    { name: save_test_other, kind: File, },
  ])
  let shell = Shell::new()
  defer shell.stream.dispose()
  let studio = { ..studio_for_test(tree, shell), root, }
  studio.activate(save_test_other)
  studio.activate(save_test_path)
  assert_eq(studio.path, save_test_path)
  assert_eq(studio.documents[save_test_path].buffer.text(), "original\n")
  run(studio)
}

///|
fn edit_save_draft(studio : Studio, text : String) -> Studio {
  update(studio, Edit(save_test_path, Edit(@engine.TextEditState::new(text~))))
}

///|
async test "Studio saves a dirty active buffer and updates its baseline" {
  with_save_fixture(studio => {
    let path = "\{studio.root}/\{save_test_path}"
    let studio = edit_save_draft(studio, "first draft\n")
    assert_true(studio.documents[save_test_path].dirty())
    assert_eq(@fs.read_text(path), "original\n")

    let studio = update(studio, Save(save_test_path))
    assert_eq(@fs.read_text(path), "first draft\n")
    assert_false(studio.documents[save_test_path].dirty())

    let studio = edit_save_draft(studio, "second draft\n")
    let studio = update(studio, Save(save_test_path))
    assert_eq(@fs.read_text(path), "second draft\n")
    assert_false(studio.documents[save_test_path].dirty())
    assert_eq(@fs.read_text("\{studio.root}/\{save_test_other}"), "unrelated\n")
  })
}

///|
async test "Studio preserves both versions on conflict until a reload is confirmed" {
  with_save_fixture(studio => {
    let path = "\{studio.root}/\{save_test_path}"
    let studio = edit_save_draft(studio, "local draft\n")
    @fs.write_text(path, "external\n")

    let studio = update(studio, Save(save_test_path))
    assert_true(studio.documents[save_test_path].conflict)
    assert_true(studio.documents[save_test_path].dirty())
    assert_eq(studio.documents[save_test_path].buffer.text(), "local draft\n")
    assert_eq(@fs.read_text(path), "external\n")

    let studio = update(studio, Reload(save_test_path))
    assert_true(studio.documents[save_test_path].confirm_reload)
    assert_eq(studio.documents[save_test_path].buffer.text(), "local draft\n")
    let studio = update(studio, CancelReload(save_test_path))
    assert_false(studio.documents[save_test_path].confirm_reload)
    let studio = update(studio, ConfirmReload(save_test_path))
    assert_eq(studio.documents[save_test_path].buffer.text(), "local draft\n")

    let studio = update(studio, Reload(save_test_path))
    let studio = update(studio, ConfirmReload(save_test_path))
    assert_eq(studio.documents[save_test_path].buffer.text(), "external\n")
    assert_false(studio.documents[save_test_path].dirty())
    assert_false(studio.documents[save_test_path].conflict)
    assert_false(studio.documents[save_test_path].confirm_reload)
    assert_eq(@fs.read_text(path), "external\n")
  })
}

///|
async test "Studio ignores a stale reload confirmation after switching buffers" {
  with_save_fixture(studio => {
    let studio = edit_save_draft(studio, "local draft\n")
    let studio = update(studio, Reload(save_test_path))
    assert_true(studio.documents[save_test_path].confirm_reload)

    let studio = update(studio, NextBuffer)
    assert_eq(studio.path, save_test_other)
    studio.activate(save_test_path)
    let studio = update(studio, ConfirmReload(save_test_path))
    assert_true(studio.documents[save_test_path].dirty())
    assert_eq(studio.documents[save_test_path].buffer.text(), "local draft\n")
  })
}

///|
async test "Studio ignores a stale reload confirmation after another edit" {
  with_save_fixture(studio => {
    let studio = edit_save_draft(studio, "first draft\n")
    let studio = update(studio, Reload(save_test_path))
    assert_true(studio.documents[save_test_path].confirm_reload)

    let studio = edit_save_draft(studio, "newer draft\n")
    let studio = update(studio, ConfirmReload(save_test_path))
    assert_true(studio.documents[save_test_path].dirty())
    assert_eq(studio.documents[save_test_path].buffer.text(), "newer draft\n")
  })
}

///|
async test "Studio ignores a save addressed to an inactive buffer" {
  with_save_fixture(studio => {
    let studio = edit_save_draft(studio, "local draft\n")
    let studio = update(studio, NextBuffer)
    assert_eq(studio.path, save_test_other)

    let studio = update(studio, Save(save_test_path))
    assert_true(studio.documents[save_test_path].dirty())
    assert_eq(studio.documents[save_test_path].buffer.text(), "local draft\n")
    assert_eq(@fs.read_text("\{studio.root}/\{save_test_path}"), "original\n")
    assert_eq(@fs.read_text("\{studio.root}/\{save_test_other}"), "unrelated\n")
  })
}

///|
async test "Studio retains its dirty draft when the confirmed reload fails" {
  with_save_fixture(studio => {
    let path = "\{studio.root}/\{save_test_path}"
    let studio = edit_save_draft(studio, "local draft\n")
    @fs.remove(path)
    let studio = update(studio, Reload(save_test_path))
    assert_true(studio.documents[save_test_path].confirm_reload)
    let studio = update(studio, ConfirmReload(save_test_path))

    assert_true(studio.documents[save_test_path].dirty())
    assert_eq(studio.documents[save_test_path].buffer.text(), "local draft\n")
    assert_false(studio.documents[save_test_path].confirm_reload)
    assert_true(studio.documents[save_test_path].error != "")
    assert_false(@fs.exists(path))
  })
}

///|
async test "Studio keeps scratch edits in memory when asked to save" {
  with_save_fixture(studio => {
    studio.documents[""] = Document::new(
      9000UL,
      @editor.State::new("scratch"),
      None,
    )
    studio.path = ""
    let studio = update(
      studio,
      Edit("", Edit(@engine.TextEditState::new(text="scratch draft"))),
    )
    let before = @fs.readdir(studio.root, include_hidden=true, sort=true)
    let studio = update(studio, Save(""))

    assert_eq(studio.documents[""].buffer.text(), "scratch draft")
    assert_eq(@fs.readdir(studio.root, include_hidden=true, sort=true), before)
    assert_eq(@fs.read_text("\{studio.root}/\{save_test_path}"), "original\n")
    assert_eq(@fs.read_text("\{studio.root}/\{save_test_other}"), "unrelated\n")
  })
}

///|
async test "Studio blocks saving and reloading a draft during IME composition" {
  with_save_fixture(studio => {
    let path = "\{studio.root}/\{save_test_path}"
    let studio = edit_save_draft(studio, "local draft\n")
    let edit = @engine.TextEditState::new(text="local draft\n").apply_set_marked_text(
      -1,
      0,
      0,
      2,
      "ni",
      [],
      multiline=true,
    )
    let studio = update(studio, Edit(save_test_path, Edit(edit)))
    assert_true(studio.documents[save_test_path].buffer.is_composing())
    assert_true(studio.documents[save_test_path].dirty())

    let studio = update(studio, Save(save_test_path))
    assert_eq(@fs.read_text(path), "original\n")
    let studio = update(studio, Reload(save_test_path))
    assert_false(studio.documents[save_test_path].confirm_reload)
    let studio = update(studio, ConfirmReload(save_test_path))
    assert_eq(studio.documents[save_test_path].buffer.text(), "local draft\n")
    assert_true(studio.documents[save_test_path].buffer.is_composing())
    assert_true(studio.documents[save_test_path].dirty())
  })
}

///|
async test "Studio handles Cmd+S only while the editor is focused" {
  with_save_fixture(studio => {
    let studio = edit_save_draft(studio, "shortcut draft\n")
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
    let shaper = @engine.DeterministicMetricsShaper::new()
    let _ = runtime.frame([], 1UL, shaper, _ => Accepted)
    let path = "\{studio.root}/\{save_test_path}"
    for
      index, (label, expected_text, dirty) in [
        ("Local shell command", "original\n", true),
        ("Code editor", "shortcut draft\n", false),
      ] {
      let snapshot = runtime.capture_ax_snapshot().unwrap()
      guard snapshot.nodes.search_by(node => node.label == label)
        is Some(target) else {
        fail("missing focus target \{label}")
      }
      assert_true(
        runtime.apply_ax_action(Focus(snapshot.nodes[target].packed_id)),
      )
      let now = (index.to_uint64() + 1UL) * 16_000_000UL
      let press : @engine.HostEvent = Key(
        1U,
        now,
        1U,
        @engine.mod_meta,
        Down,
        false,
        false,
        runtime.ime_session_id(),
        index.to_uint64() + 1UL,
        "s",
        [],
      )
      let _ = runtime.frame([press], now, shaper, _ => Accepted)
      assert_eq(@fs.read_text(path), expected_text)
      assert_eq(runtime.state().documents[save_test_path].dirty(), dirty)
    }
  })
}

///|
fn edit_save_draft_with_history(studio : Studio) -> Studio {
  let studio = update(studio, Edit(save_test_path, SetQuery("original")))
  let studio = update(
    studio,
    Edit(save_test_path, SetReplacement("local draft")),
  )
  update(studio, Edit(save_test_path, ReplaceAll))
}

///|
async test "Studio double-clicking Reload preserves the draft and undo history" {
  with_save_fixture(studio => {
    let studio = edit_save_draft_with_history(studio)
    let app : @element.App[Studio, Msg] = { update, view, on_host: _ => None, }
    let runtime = @element.Runtime::new(
      app,
      studio,
      Float::from_int(studio.width),
      Float::from_int(studio.height),
      1.0,
    )
    runtime.set_ax_capture(true)
    let shaper = @engine.DeterministicMetricsShaper::new()
    assert_true(runtime.frame([], 1UL, shaper, _ => Accepted) is Some(Accepted))
    let snapshot = runtime.capture_ax_snapshot().unwrap()
    guard snapshot.nodes.search_by(node => {
        node.role == Button && node.label == "Reload"
      })
      is Some(index) else {
      fail("missing Reload button")
    }
    let { x, y, w, h, } = snapshot.nodes[index].rect
    assert_true(w > 0.0 && h > 0.0)
    let (px, py) = (x + w / 2.0, y + h / 2.0)
    let click = fn(now : UInt64, seq : UInt32) -> Unit raise {
      let result = runtime.frame(
        [
          Pointer(1U, now, seq, Down, Primary, 0U, px, py),
          Pointer(1U, now + 1UL, seq, Up, Primary, 0U, px, py),
        ],
        now + 2UL,
        shaper,
        _ => Accepted,
      )
      assert_true(result is Some(Accepted))
    }
    assert_true(studio.documents[save_test_path].buffer.can_undo())
    click(100_000_000UL, 1U)
    assert_true(runtime.state().documents[save_test_path].confirm_reload)
    click(200_000_000UL, 2U)

    let doc = runtime.state().documents[save_test_path]
    assert_eq(doc.buffer.text(), "local draft\n")
    assert_true(doc.dirty())
    assert_true(doc.buffer.can_undo())
    assert_eq(@fs.read_text("\{studio.root}/\{save_test_path}"), "original\n")
  })
}

///|
async test "Studio Save keeps Undo and Redo relative to the saved text" {
  with_save_fixture(studio => {
    let studio = edit_save_draft_with_history(studio)
    assert_true(studio.documents[save_test_path].dirty())
    let studio = update(studio, Save(save_test_path))
    assert_false(studio.documents[save_test_path].dirty())
    assert_true(studio.documents[save_test_path].buffer.can_undo())

    let studio = update(studio, Edit(save_test_path, Undo))
    assert_eq(studio.documents[save_test_path].buffer.text(), "original\n")
    assert_true(studio.documents[save_test_path].dirty())

    let studio = update(studio, Edit(save_test_path, Redo))
    assert_eq(studio.documents[save_test_path].buffer.text(), "local draft\n")
    assert_false(studio.documents[save_test_path].dirty())
    assert_eq(
      @fs.read_text("\{studio.root}/\{save_test_path}"),
      "local draft\n",
    )
  })
}

///|
async test "Studio Cmd+S ends the current typing undo group" {
  with_save_fixture(studio => {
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
    let shaper = @engine.DeterministicMetricsShaper::new()
    let _ = runtime.frame([], 1UL, shaper, _ => Accepted)
    let snapshot = runtime.capture_ax_snapshot().unwrap()
    guard snapshot.nodes.search_by(node => node.label == "Code editor")
      is Some(target) else {
      fail("missing Code editor")
    }
    assert_true(
      runtime.apply_ax_action(Focus(snapshot.nodes[target].packed_id)),
    )
    let mut now = 1UL
    let key = fn(
      code : UInt32,
      mods : UInt32,
      text : String,
      interps : Array[@engine.KeyInterp],
    ) -> Unit raise {
      now += 16_000_000UL
      let _ = runtime.frame(
        [
          Key(
            1U,
            now,
            code,
            mods,
            Down,
            false,
            false,
            runtime.ime_session_id(),
            now,
            text,
            interps,
          ),
        ],
        now,
        shaper,
        _ => Accepted,
      )
    }
    let insert = fn(text : String) -> Unit raise {
      key(@engine.key_code_synthetic_ime, 0U, text, [InsertText(-1, 0, text)])
    }
    let undo = fn() -> Unit raise { key(6U, @engine.mod_meta, "z", []) }
    let path = "\{studio.root}/\{save_test_path}"

    insert("x")
    let saved = runtime.state().documents[save_test_path].buffer.text()
    assert_eq(saved, "original\nx")
    key(1U, @engine.mod_meta, "s", [])
    assert_eq(@fs.read_text(path), saved)
    assert_false(runtime.state().documents[save_test_path].dirty())

    insert("y")
    assert_eq(
      runtime.state().documents[save_test_path].buffer.text(),
      saved + "y",
    )
    undo()
    assert_eq(runtime.state().documents[save_test_path].buffer.text(), saved)
    assert_false(runtime.state().documents[save_test_path].dirty())

    key(6U, @engine.mod_meta | @engine.mod_shift, "z", [])
    assert_eq(
      runtime.state().documents[save_test_path].buffer.text(),
      saved + "y",
    )
    assert_true(runtime.state().documents[save_test_path].dirty())
    undo()
    assert_eq(runtime.state().documents[save_test_path].buffer.text(), saved)
    assert_false(runtime.state().documents[save_test_path].dirty())

    insert("z")
    assert_eq(
      runtime.state().documents[save_test_path].buffer.text(),
      saved + "z",
    )
    undo()
    assert_eq(runtime.state().documents[save_test_path].buffer.text(), saved)
    assert_false(runtime.state().documents[save_test_path].dirty())
    assert_eq(@fs.read_text(path), saved)
  })
}
