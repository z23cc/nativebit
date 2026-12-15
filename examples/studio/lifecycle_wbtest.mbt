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
