///|
test "document search returns UTF-16 locations across CRLF, CR and LF" {
  let text = "😀a.a a.a\r\nA.a\ra.a\n😀a.a"
  let hits = @editor.search_text(text, "a.a", 10)
  assert_eq(hits.map(hit => (hit.start, hit.line, hit.column, hit.preview)), [
    (2, 1, 3, "😀a.a a.a"),
    (6, 1, 7, "😀a.a a.a"),
    (15, 3, 1, "a.a"),
    (21, 4, 3, "😀a.a"),
  ])
}

///|
test "document search limits literal nonoverlapping hits and rejects multiline queries" {
  let text = "aaaaa\r\nAA aa\ra\n"
  assert_eq(@editor.search_text(text, "aa", 2).map(hit => hit.start), [0, 2])
  assert_eq(@editor.search_text(text, "aa", 99).map(hit => hit.start), [
    0, 2, 10,
  ])
  assert_true(@editor.search_text(text, "aa", 0).is_empty())
  assert_true(@editor.search_text(text, "aa", -1).is_empty())
  for query in ["", "a\r\nA", "a\ra", "a\n"] {
    assert_true(@editor.search_text(text, query, 10).is_empty())
  }
}

///|
test "document search previews respect UTF-16 surrogate boundaries at both edges" {
  let prefix = "Q" + "x".repeat(78)
  let clipped = @editor.search_text(prefix + "😀Z", "Q", 1)[0].preview
  assert_eq(clipped, prefix)

  let prefix = "Q" + "x".repeat(77) + "😀"
  let whole = @editor.search_text(prefix + "Z", "Q", 1)[0].preview
  assert_eq(whole, prefix)
  assert_eq(whole.length(), 80)

  let line = "x😀" + "a".repeat(38) + "Q" + "b".repeat(80)
  let hit = @editor.search_text(line, "Q", 1)[0]
  assert_eq((hit.start, hit.line, hit.column), (41, 1, 42))
  let preview = hit.preview
  assert_true(preview.contains("Q"))
  assert_true(preview.length() <= 80)
  assert_true(line.contains(preview[:]))
  let first = preview[0]
  assert_false(first >= 0xDC00 && first <= 0xDFFF)
}

///|
test "external reveal rejects stale ranges and leaves edit history and Find intact" {
  let original = "😀 one one needle"
  let state = @editor.State::new(original)
  let state = @editor.update(state, SetQuery("one"))
  let state = @editor.update(state, SetReplacement("two"))
  let changed = @editor.update(state, ReplaceCurrent)
  assert_eq(changed.text(), "😀 two one needle")

  for
    (start, query) in [
      (-1, "needle"),
      (7, "two"),
      (1, "😀"),
      (17, "needle"),
      (0, ""),
    ] {
    assert_true(changed.reveal_match(start, query) is None)
  }
  assert_eq(changed.reveal_match(0, "😀").unwrap().selection_range(), (0, 2))
  let revealed = changed.reveal_match(11, "needle").unwrap()
  assert_eq(revealed.selection_range(), (11, 17))
  assert_eq(revealed.text(), changed.text())
  assert_eq(revealed.match_count(), 1)
  assert_true(revealed.can_undo())
  assert_false(revealed.can_redo())

  let undone = @editor.update(revealed, Undo)
  assert_eq(undone.text(), original)
  assert_false(undone.can_undo())
  let revealed_again = undone.reveal_match(11, "needle").unwrap()
  assert_true(revealed_again.can_redo())
  let redone = @editor.update(revealed_again, Redo)
  assert_eq(redone.text(), changed.text())
  assert_eq(
    @editor.update(redone, ReplaceCurrent).text(),
    "😀 two two needle",
  )
}

///|
test "document search preview offset identifies the second match after surrogate clipping" {
  let before = "a".repeat(34) + "Qbcd"
  let after = "c".repeat(39)
  let text = "x😀" + before + "Q" + after + "🚀"
  let hits = @editor.search_text(text, "Q", 2)
  assert_eq(hits.map(hit => hit.start), [37, 41])
  let hit = hits[1]
  assert_eq(hit.preview, before + "Q" + after)
  assert_eq(hit.preview_offset, before.length())
  assert_eq(
    hit.preview[hit.preview_offset - 3:hit.preview_offset + 2].to_owned(),
    "bcdQc",
  )
}
