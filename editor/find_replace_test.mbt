///|
test "find uses literal case-sensitive nonoverlapping matches and wraps" {
  let original = @editor.State::new("😀 aaa aa AA a.a")
  let state = @editor.update(original, SetQuery("aa"))
  assert_eq(state.match_count(), 2)
  assert_eq(state.selection_range(), original.selection_range())

  let next = @editor.update(state, FindNext)
  assert_eq(next.selection_range(), (3, 5))
  let other = @editor.update(next, FindNext)
  assert_eq(other.selection_range(), (7, 9))
  let wrapped = @editor.update(other, FindNext)
  assert_eq(wrapped.selection_range(), (3, 5))
  assert_eq(@editor.update(wrapped, FindPrevious).selection_range(), (7, 9))

  let literal = @editor.update(wrapped, SetQuery("a.a"))
  assert_eq(literal.match_count(), 1)
  assert_eq(@editor.update(literal, FindNext).selection_range(), (13, 16))
  let selected = @editor.update(literal, FindNext)
  let cleared = @editor.update(selected, SetQuery(""))
  assert_eq(cleared.match_count(), 0)
  assert_eq(@editor.update(cleared, FindNext).selection_range(), (13, 16))
  assert_false(cleared.can_undo())
}

///|
test "replace current selects the next match at its updated UTF-16 range" {
  let state = @editor.State::new("😀 aa AA aa")
  let state = @editor.update(state, SetQuery("aa"))
  let state = @editor.update(state, SetReplacement("x"))
  let state = @editor.update(state, FindNext)
  assert_eq(state.selection_range(), (3, 5))
  let replaced = @editor.update(state, ReplaceCurrent)
  assert_eq(replaced.text(), "😀 x AA aa")
  assert_eq(replaced.match_count(), 1)
  assert_eq(replaced.selection_range(), (8, 10))
  assert_true(replaced.can_undo())
}

///|
test "replace all is a single undoable edit even when replacement contains the query" {
  let original = "😀aaaa\nAA aa"
  let updated = "😀aaa😀aaa😀\nAA aaa😀"
  let state = @editor.State::new(original)
  let state = @editor.update(state, SetQuery("aa"))
  let state = @editor.update(state, SetReplacement("aaa😀"))
  assert_eq(state.match_count(), 3)
  let replaced = @editor.update(state, ReplaceAll)
  assert_eq(replaced.text(), updated)
  assert_eq(replaced.match_count(), 3)
  assert_true(replaced.can_undo())
  assert_false(replaced.can_redo())

  let undone = @editor.update(replaced, Undo)
  assert_eq(undone.text(), original)
  assert_eq(undone.match_count(), 3)
  assert_false(undone.can_undo())
  assert_true(undone.can_redo())
  let redone = @editor.update(undone, Redo)
  assert_eq(redone.text(), updated)
  assert_false(redone.can_redo())
}
