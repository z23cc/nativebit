///|
fn fix_test_action(edit : Json, title~ : String = "Replace") -> Json {
  { "title": Json::string(title), "kind": "quickfix", "edit": edit }
}

///|
fn fix_test_workspace(text_edit : Json) -> Json {
  { "changes": { "file:///project/a.mbt": [text_edit] } }
}

///|
test "quick fixes return UTF-16 offsets across CRLF and allow deletion" {
  let replace = fix_test_workspace({
    "range": nav_test_range(1, 2, 1, 5),
    "newText": "猫",
  })
  let delete = fix_test_workspace({
    "range": nav_test_range(1, 0, 1, 2),
    "newText": "",
  })
  let answer : Json = [
    fix_test_action(replace),
    fix_test_action(delete, title="Delete emoji"),
  ]
  guard quick_fixes("file:///project/a.mbt", "a😀\r\n😀foo", answer)
    is [a, b] else {
    fail("expected replacement and deletion")
  }
  assert_eq(a.title, "Replace")
  assert_eq(a.start, 7)
  assert_eq(a.end, 10)
  assert_eq(a.replacement, "猫")
  assert_eq(b.title, "Delete emoji")
  assert_eq(b.start, 5)
  assert_eq(b.end, 7)
  assert_eq(b.replacement, "")
}

///|
test "quick fixes skip malformed, disabled and command actions in mixed answers" {
  let uri = "file:///project/a.mbt"
  let edit = fix_test_workspace({
    "range": nav_test_range(0, 0, 0, 1),
    "newText": "y",
  })
  let valid = fix_test_action(edit, title="Keep")
  let invalid : Array[Json] = [
    Json::null(),
    {},
    { "title": "Run", "command": "run" },
    { "title": "Run", "kind": "quickfix", "command": "run", "edit": edit },
    {
      "title": "Run",
      "kind": "quickfix",
      "command": { "title": "Run", "command": "run" },
      "edit": edit,
    },
    {
      "title": "Disabled",
      "kind": "quickfix",
      "disabled": { "reason": "Unavailable" },
      "edit": edit,
    },
    { "title": "Missing kind", "edit": edit },
    { "title": "Refactor", "kind": "refactor", "edit": edit },
    { "title": "Subkind", "kind": "quickfix.extra", "edit": edit },
    { "kind": "quickfix", "edit": edit },
    { "kind": "quickfix", "title": 1, "edit": edit },
    { "kind": "quickfix", "title": "Missing edit" },
    fix_test_action(edit, title=""),
    fix_test_action(edit, title=" \t "),
  ]
  for answer in [Json::null(), valid, Json::array([])] {
    assert_eq(quick_fixes(uri, "x", answer).length(), 0)
  }
  for bad in invalid {
    guard quick_fixes(uri, "x", [bad, valid]) is [fix] else {
      fail(bad.stringify())
    }
    assert_eq(fix.title, "Keep", msg=bad.stringify())
  }
}

///|
test "quick fixes require only changes for the exact URI and a single text edit" {
  let text_edit : Json = { "range": nav_test_range(0, 0, 0, 1), "newText": "y" }
  let changes : Json = { "file:///project/a.mbt": [text_edit] }
  let invalid : Array[Json] = [
    Json::null(),
    {},
    { "documentChanges": [] },
    { "changes": changes, "documentChanges": [] },
    { "changes": changes, "changeAnnotations": {} },
    { "changes": [] },
    { "changes": {} },
    { "changes": { "file:///project/%61.mbt": [text_edit] } },
    {
      "changes": {
        "file:///project/a.mbt": [text_edit],
        "file:///project/b.mbt": [text_edit],
      },
    },
    { "changes": { "file:///project/a.mbt": text_edit } },
    { "changes": { "file:///project/a.mbt": [] } },
    { "changes": { "file:///project/a.mbt": [text_edit, text_edit] } },
  ]
  for edit in invalid {
    let fixes = quick_fixes("file:///project/a.mbt", "x", [
      fix_test_action(edit),
    ])
    assert_eq(fixes.length(), 0, msg=edit.stringify())
  }
}

///|
test "quick fixes reject malformed text edits, annotations and invalid single-line spans" {
  let span = nav_test_range(0, 1, 0, 3)
  let invalid : Array[Json] = [
    Json::null(),
    { "range": span },
    { "range": span, "newText": 1 },
    { "newText": "z" },
    { "range": span, "newText": "z", "annotationId": "review" },
    { "range": {}, "newText": "z" },
  ]
  for
    bad in [
      nav_test_range(-1, 0, -1, 1),
      nav_test_range(0, -1, 0, 1),
      nav_test_range(0, 0, 0, 1.5),
      nav_test_range(0, 1, 0, 1),
      nav_test_range(0, 3, 0, 1),
      nav_test_range(0, 2, 0, 3),
      nav_test_range(0, 1, 0, 2),
      nav_test_range(0, 0, 0, 4),
      nav_test_range(0, 0, 1, 1),
      nav_test_range(2, 0, 2, 1),
    ] {
    invalid.push({ "range": bad, "newText": "z" })
  }
  for text_edit in invalid {
    let action = fix_test_action(fix_test_workspace(text_edit))
    let fixes = quick_fixes("file:///project/a.mbt", "a😀\r\nb", [action])
    assert_eq(fixes.length(), 0, msg=text_edit.stringify())
  }
}

///|
test "quick fixes reject unchanged text, controls and replacements over 128 UTF-16 units" {
  let uri = "file:///project/a.mbt"
  let limit = "😀".repeat(64)
  let action = fn(text : String) -> Json {
    fix_test_action(
      fix_test_workspace({
        "range": nav_test_range(1, 1, 1, 3),
        "newText": Json::string(text),
      }),
    )
  }
  let source = "a\r\nb😀c"
  guard quick_fixes(uri, source, [action(limit)]) is [fix] else {
    fail("expected 128 UTF-16 units to be accepted")
  }
  assert_eq(fix.replacement, limit)
  for
    text in [
      "😀",
      "a\nb",
      "a\rb",
      "a\tb",
      "a\u0000b",
      "a\u007fb",
      limit + "x",
    ] {
    assert_eq(quick_fixes(uri, source, [action(text)]).length(), 0, msg=text)
  }
}

///|
test "quick fixes cap accepted actions at 16 after skipping unsupported entries" {
  let edit = fix_test_workspace({
    "range": nav_test_range(0, 0, 0, 1),
    "newText": "y",
  })
  let actions : Array[Json] = [Json::null()]
  for i in 0..<18 {
    actions.push(fix_test_action(edit, title="Fix \{i}"))
  }
  let fixes = quick_fixes("file:///project/a.mbt", "x", Json::array(actions))
  assert_eq(fixes.length(), 16)
  assert_eq(fixes[0].title, "Fix 0")
  assert_eq(fixes[15].title, "Fix 15")
}
