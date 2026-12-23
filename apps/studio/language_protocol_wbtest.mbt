///|
test "Studio LSP file URIs escape path bytes without treating percent escapes as input" {
  assert_eq(
    lsp_uri("/tmp/a b/%20#?中文.mbt"),
    "file:///tmp/a%20b/%2520%23%3F%E4%B8%AD%E6%96%87.mbt",
  )
}

///|
test "Studio LSP positions count UTF-16 code units and reset after CRLF and LF" {
  let source = "a😀\r\n中😃x\nz"
  assert_eq(lsp_position(source, 3), { "line": 0, "character": 3 })
  assert_eq(lsp_position(source, 5), { "line": 1, "character": 0 })
  assert_eq(lsp_position(source, 8), { "line": 1, "character": 3 })
  assert_eq(lsp_position(source, 11), { "line": 2, "character": 1 })
}

///|
fn protocol_range(
  line : Int32,
  column : Int32,
  end_line : Int32,
  end_column : Int32,
) -> Json {
  {
    "start": {
      "line": Json::number(line.to_double()),
      "character": Json::number(column.to_double()),
    },
    "end": {
      "line": Json::number(end_line.to_double()),
      "character": Json::number(end_column.to_double()),
    },
  }
}

///|
test "Studio LSP diagnostics map UTF-16 ranges and severities across CRLF" {
  let items : Json = [
    { "range": protocol_range(0, 1, 0, 4), "severity": 1, "message": "past CR" },
    { "range": protocol_range(0, 1, 1, 1), "severity": 1, "message": "error" },
    { "range": protocol_range(1, 1, 1, 3), "severity": 2, "message": "warn" },
    { "range": protocol_range(2, 0, 2, 1), "severity": 3, "message": "note" },
  ]
  assert_eq(lsp_diagnostics("a😀\r\n中😃x\nz", items), [
    { start: 1, end: 6, severity: Error, message: "error", },
    { start: 6, end: 8, severity: Warning, message: "warn", },
    { start: 10, end: 11, severity: Info, message: "note", },
  ])
}

///|
test "Studio LSP diagnostics discard malformed and split-surrogate ranges independently" {
  fn issue(range : Json) -> Json {
    { "range": range, "severity": 1, "message": "issue" }
  }

  let items : Json = [
    issue(protocol_range(0, 2, 0, 3)),
    issue(protocol_range(0, 1, 0, 2)),
    issue(protocol_range(0, 3, 0, 1)),
    issue(protocol_range(0, 0, 0, 1)),
    issue(protocol_range(0, -1, 0, 1)),
    issue(protocol_range(0, 0, 0, 4)),
    issue(protocol_range(1, 0, 1, 1)),
    issue({ "start": { "line": 0, "character": 0 } }),
    { "range": protocol_range(0, 1, 0, 3), "message": 42 },
  ]
  assert_eq(lsp_diagnostics("a😀", items), [
    { start: 0, end: 1, severity: Error, message: "issue", },
  ])
}

///|
test "Studio LSP point diagnostics cover a whole character when available" {
  for column in [0, 2] {
    let items : Json = [
      {
        "range": protocol_range(0, column, 0, column),
        "severity": 3,
        "message": "point",
      },
    ]
    assert_eq(lsp_diagnostics("😀", items), [
      { start: 0, end: 2, severity: Info, message: "point", },
    ])
    assert_eq(lsp_diagnostics("", items), [])
  }
}

///|
test "Studio LSP array and CompletionList deduplicate case-sensitive insertion text" {
  let items : Json = [
    { "label": "print(value)", "insertText": "print" },
    { "label": "Print" },
    { "label": "print" },
    { "label": "println" },
    { "label": "private", "insertText": "other" },
  ]
  let expected = ["print", "println"]
  assert_eq(lsp_candidates(items, "pri"), expected)
  assert_eq(
    lsp_candidates({ "isIncomplete": false, "items": items }, "pri"),
    expected,
  )
}

///|
test "Studio LSP excludes snippet and edit completions even with matching labels" {
  let edit : Json = { "range": protocol_range(0, 0, 0, 1), "newText": "print" }
  let items : Json = [
    { "label": "print", "insertTextFormat": 2, "insertText": "print($1)" },
    { "label": "private", "textEdit": edit },
    { "label": "probe", "additionalTextEdits": [edit] },
    { "label": "project", "insertTextFormat": 1 },
  ]
  assert_eq(lsp_candidates(items, "pr"), ["project"])
}
