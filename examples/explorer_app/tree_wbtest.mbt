///|
// Elm: same-name files have separate rows and preserve LF, CRLF and blank lines
test "same-name files have separate rows and preserve LF, CRLF and blank lines" {
  let state = with_files(initial_state(), [
    ("same.log", "first\r\n\r\nthird\n"),
    ("same.log", "second\nlast"),
  ])
  assert_eq(state.docs[0].lines, ["first", "", "third", ""])
  assert_eq(state.docs[1].lines, ["second", "last"])
  let files = items(state)
  assert_eq(files[1].label, files[2].label)
  assert_true(files[1].key != files[2].key)
  let first_row = state.grid.selected_key
  let second = update(state, TreeSelect(files[2].key))
  assert_eq(second.current, 1)
  assert_eq(source(second, second.rows[0]), "second")
  assert_true(second.grid.selected_key != first_row)
}
