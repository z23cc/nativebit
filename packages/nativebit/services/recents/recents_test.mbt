///|
test "recent document validation, scoped clear and menu encoding" {
  let calls = []
  let app = @recents.Recents::new(
    record=path => {
      calls.push(path)
      true
    },
    menu=bytes => {
      let rows = @menu.decode_menu_snapshot(bytes) catch { _ => return false }
      rows.items.length() == 1 && rows.items[0].title == "New"
    },
  )
  for path in ["", ".", "C:relative", "/bad\u0000tail"] {
    assert_true(app.add(path) is Err(Invalid))
  }
  for path in ["/tmp/笔记", "C:\\notes.txt"] {
    assert_true(app.add(path) is Ok(_))
  }
  assert_true(app.clear() is Ok(_))
  assert_eq(calls, ["/tmp/笔记", "C:\\notes.txt", ""])
  assert_true(app.tasks([@menu.MenuRow::action(0U, 0U, "Bad")]) is Err(Invalid))
  assert_true(app.tasks([@menu.MenuRow::action(42U, 0U, "New")]) is Ok(_))
  assert_true(app.tasks([]) is Err(Blocked))
}
