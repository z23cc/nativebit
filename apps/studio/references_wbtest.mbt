///|
test "references keep unique local starts sorted by path, line and column" {
  let uri : Json = "file:///project/src/%E7%8C%AB.mbt"
  let first = nav_test_range(1, 3, 1, 5)
  let (refs, limited) = project_references("/project", [
    { "uri": uri, "range": nav_test_range(2, 0, 2, 1) },
    { "uri": uri, "range": nav_test_range(1, 7, 1, 9) },
    { "uri": uri, "range": first },
    { "uri": uri, "range": nav_test_range(1, 3, 1, 6) },
    { "uri": "file:///project/a.mbt", "range": first },
    { "uri": "file:///other/a.mbt", "range": first },
    { "uri": uri, "range": nav_test_range(0, 0, 1, 1) },
    { "uri": uri, "range": nav_test_range(0, 2, 0, 1) },
    { "uri": uri },
  ])
  assert_false(limited)
  assert_eq(refs.map(r => (r.path, r.line, r.column)), [
    ("a.mbt", 1, 3),
    ("src/猫.mbt", 1, 3),
    ("src/猫.mbt", 1, 7),
    ("src/猫.mbt", 2, 0),
  ])
  assert_eq(refs[1].range, first)
}

///|
test "references report truncation only on the 513th unique location" {
  fn location(line : Double) -> Json {
    {
      "uri": "file:///project/a.mbt",
      "range": nav_test_range(line, 0, line, 1),
    }
  }

  let rows = Array::makei(512, i => location((i + 1).to_double()))
  rows.push(rows[0])
  let (full, limited) = project_references("/project", Json::array(rows))
  assert_eq(full.length(), 512)
  assert_false(limited)
  rows.push(location(0))
  let (refs, truncated) = project_references("/project", Json::array(rows))
  assert_true(truncated)
  assert_eq(refs.length(), 512)
  assert_eq(refs[0].line, 1)
  assert_eq(refs[511].line, 512)
}

///|
test "null references return an empty result" {
  let (refs, limited) = project_references("/project", Json::null())
  assert_true(refs.is_empty())
  assert_false(limited)
}
