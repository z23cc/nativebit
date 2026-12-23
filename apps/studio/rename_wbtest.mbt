///|
fn rename_test_edit(span : Json) -> Json {
  { "range": span, "newText": "longer" }
}

///|
test "rename sorts local paths and ranges before changing UTF-16 text" {
  let first = nav_test_range(0, 7, 0, 10)
  let second = nav_test_range(0, 13, 0, 16)
  let third = nav_test_range(1, 0, 1, 3)
  let answer : Json = {
    "changes": {
      "file:///project/src/%E7%8C%AB.mbt": [
        rename_test_edit(third),
        rename_test_edit(second),
        rename_test_edit(first),
      ],
      "file:///project/a.mbt": [rename_test_edit(first)],
    },
  }
  guard rename_edits("/project", answer, "longer") is Some([a, cat]) else {
    fail("expected both local files")
  }
  assert_eq(a.path, "a.mbt")
  assert_eq(a.ranges, [first])
  assert_eq(cat.path, "src/猫.mbt")
  assert_eq(cat.ranges, [first, second, third])
  assert_eq(
    renamed_text("\"😀\" + foo + foo\r\nfoo + foo\r\n", cat, "foo", "longer"),
    Some("\"😀\" + longer + longer\r\nlonger + foo\r\n"),
  )
}

///|
test "rename requires nonempty changes and rejects mixed documentChanges" {
  let edit = rename_test_edit(nav_test_range(0, 0, 0, 3))
  let changes : Json = { "file:///project/a.mbt": [edit] }
  let invalid : Array[Json] = [
    Json::null(),
    {},
    { "changes": {} },
    { "changes": [] },
    { "documentChanges": [] },
    { "changes": changes, "documentChanges": [] },
    { "changes": { "file:///project/a.mbt": [] } },
    { "changes": { "file:///project/a.mbt": edit } },
  ]
  for answer in invalid {
    assert_true(
      rename_edits("/project", answer, "longer") is None,
      msg=answer.stringify(),
    )
  }
}

///|
test "rename rejects the entire edit for nonlocal, non-MoonBit or duplicate paths" {
  let edit = rename_test_edit(nav_test_range(0, 0, 0, 3))
  for
    uri in [
      "file:///project2/b.mbt", "file://remote/project/b.mbt", "file:///project/%2e%2e/b.mbt",
      "file:///project/b.mbti", "file:///project/%61.mbt",
    ] {
    let changes : Map[String, Json] = { "file:///project/a.mbt": [edit] }
    changes[uri] = [rename_test_edit(nav_test_range(1, 0, 1, 3))]
    let answer : Json = { "changes": Json::object(changes) }
    assert_true(rename_edits("/project", answer, "longer") is None, msg=uri)
  }
}

///|
test "rename rejects malformed, mismatched, duplicate or overlapping edits" {
  let span = nav_test_range(0, 2, 0, 5)
  let good = rename_test_edit(span)
  let invalid : Array[Json] = [
    Json::null(),
    { "range": span },
    { "newText": "longer" },
    { "range": span, "newText": "other" },
    rename_test_edit({ "start": {}, "end": {} }),
    rename_test_edit(nav_test_range(-1, 0, -1, 3)),
    rename_test_edit(nav_test_range(1, 0, 1, 1.5)),
    rename_test_edit(nav_test_range(1, 0, 2, 3)),
    rename_test_edit(nav_test_range(1, 1, 1, 1)),
    rename_test_edit(nav_test_range(1, 3, 1, 0)),
    good,
    rename_test_edit(nav_test_range(0, 0, 0, 3)),
    rename_test_edit(nav_test_range(0, 4, 0, 7)),
  ]
  for bad in invalid {
    let answer : Json = { "changes": { "file:///project/a.mbt": [good, bad] } }
    assert_true(
      rename_edits("/project", answer, "longer") is None,
      msg=bad.stringify(),
    )
  }
}

///|
test "rename accepts 16 files and 512 total edits without truncating overflow" {
  fn batch(files : Int32, per_file : Int32, extra : Int32) -> Json {
    let changes : Map[String, Json] = Map([])
    for i in 0..<files {
      let count = if i == 0 { per_file + extra } else { per_file }
      changes["file:///project/\{i}.mbt"] = Json::array(
        Array::makei(count, j => {
          let line = j.to_double()
          rename_test_edit(nav_test_range(line, 0, line, 3))
        }),
      )
    }
    { "changes": Json::object(changes) }
  }

  guard rename_edits("/project", batch(16, 32, 0), "longer") is Some(files) else {
    fail("expected the inclusive file and edit limits to be accepted")
  }
  assert_eq(files.length(), 16)
  for file in files {
    assert_eq(file.ranges.length(), 32)
  }
  assert_true(rename_edits("/project", batch(17, 1, 0), "longer") is None)
  assert_true(rename_edits("/project", batch(16, 32, 1), "longer") is None)
}

///|
test "renamed text requires the exact old name at whole identifier boundaries" {
  let file : RenameFile = {
    path: "a.mbt",
    ranges: [nav_test_range(0, 0, 0, 3), nav_test_range(0, 5, 0, 8)],
  }
  assert_eq(renamed_text("foo (foo)", file, "foo", "x"), Some("x (x)"))
  for
    source in [
      "foo (bar)", "foo afoo", "foo _foo", "foo (food)", "foo (foo2)", "foo (foo_)",
      "foo (fo)",
    ] {
    assert_eq(renamed_text(source, file, "foo", "x"), None, msg=source)
  }
}

///|
test "renamed text rejects split surrogates and positions outside the source" {
  for
    span in [
      nav_test_range(0, 1, 0, 4),
      nav_test_range(0, 3, 0, 7),
      nav_test_range(1, 0, 1, 3),
      nav_test_range(2, 0, 2, 3),
    ] {
    let file : RenameFile = { path: "a.mbt", ranges: [span], }
    assert_eq(
      renamed_text("😀 foo\r\nfo", file, "foo", "x"),
      None,
      msg=span.stringify(),
    )
  }
}

///|
test "rename accepts identifiers and rejects reserved words and invalid names" {
  for
    name in [
      "import", "and", "letrec", "throw", "declare", "var", "readonly", "fn", "_",
      "foo-bar", "2foo",
    ] {
    assert_false(rename_identifier(name), msg=name)
  }
  for name in ["typealias", "traitalias", "foo", "_value", "Bar2"] {
    assert_true(rename_identifier(name), msg=name)
  }
}
