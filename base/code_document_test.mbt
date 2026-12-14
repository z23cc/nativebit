///|
test "JSON spans distinguish token kinds at UTF-16 offsets" {
  let document = @base.CodeDocument::json(
    "{\"k\" : \"a\\\"🙂\", \"n\": -1.2e+3, \"v\": [true, false, null]}",
  )
  let theme = @base.Theme::dark()
  let spans = document.spans(theme)
  assert_eq(spans.map(span => (span.start, span.end)), [
    (1, 4),
    (7, 14),
    (16, 19),
    (21, 28),
    (30, 33),
    (36, 40),
    (42, 47),
    (49, 53),
  ])
  let key = spans[0].color
  let number = spans[3].color
  let literal = spans[5].color
  assert_eq(spans[1].color, theme.accent)
  assert_eq(spans[2].color, key)
  assert_eq(spans[4].color, key)
  assert_eq(spans[6].color, literal)
  assert_eq(spans[7].color, literal)
  assert_true(key != theme.accent && key != number && key != literal)
  assert_true(
    number != theme.accent && number != literal && literal != theme.accent,
  )
}

///|
test "code rows preserve soft wraps, emoji, and the trailing empty line" {
  let document = @base.CodeDocument::json("\"a\\\"b🙂z\"\nnext\n")
  let theme = @base.Theme::dark()
  let (rows, count) = document.rows(4)
  assert_eq(count, 0)
  assert_eq(rows.map(row => (row.text, row.number, row.continuation)), [
    ("\"a\\\"", 1, false),
    ("b🙂z", 1, true),
    ("\"", 1, true),
    ("next", 2, false),
    ("", 3, false),
  ])
  assert_eq(rows.map(row => row.spans(theme)), [
    [{ start: 0, end: 4, color: theme.accent, }],
    [{ start: 0, end: 4, color: theme.accent, }],
    [{ start: 0, end: 1, color: theme.accent, }],
    [],
    [],
  ])
}

///|
test "a literal hit crossing a soft wrap is counted once and clipped to both rows" {
  let document = @base.CodeDocument::json("\"a\\\"b🙂z\"\nnext\n")
  let theme = @base.Theme::dark()
  let (rows, count) = document.rows(4, query="\\\"b🙂")
  assert_eq(count, 1)
  assert_eq(rows.map(row => (row.text, row.number, row.continuation)), [
    ("\"a\\\"", 1, false),
    ("b🙂z", 1, true),
  ])
  let spans = rows.map(row => row.spans(theme))
  let hit = spans[0][0].color
  assert_true(hit != theme.accent)
  assert_eq(spans, [
    [{ start: 2, end: 4, color: hit, }],
    [{ start: 0, end: 3, color: hit, }],
  ])
}

///|
test "code position maps UTF-16 caret offsets to one-based scalar columns" {
  let body = "ab\n🙂好z\n"
  assert_eq(@base.code_position(body, -1), (1, 1))
  assert_eq(@base.code_position(body, 2), (1, 3))
  assert_eq(@base.code_position(body, 3), (2, 1))
  assert_eq(@base.code_position(body, 5), (2, 2))
  assert_eq(@base.code_position(body, 6), (2, 3))
  assert_eq(@base.code_position(body, 99), (3, 1))
}
