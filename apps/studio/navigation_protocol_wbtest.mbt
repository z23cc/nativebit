///|
fn nav_test_range(sl : Double, sc : Double, el : Double, ec : Double) -> Json {
  {
    "start": { "line": Json::number(sl), "character": Json::number(sc) },
    "end": { "line": Json::number(el), "character": Json::number(ec) },
  }
}

///|
test "definition accepts a local Location and decodes UTF-8 once" {
  let span = nav_test_range(0, 1, 0, 4)
  let loc : Json = {
    "uri": "file:///my%20app/src/%E7%8C%AB+%2520.mbt",
    "range": span,
  }
  let expected = Some(("src/猫+%20.mbt", span))
  assert_eq(definition_location("/my app", loc), expected)
  assert_eq(definition_location("/my app", [loc]), expected)
}

///|
test "definition uses the linked selection, not the full declaration" {
  let selection = nav_test_range(1, 3, 1, 6)
  let link : Json = {
    "targetUri": "file:///project/lib.mbt",
    "targetRange": nav_test_range(1, 0, 5, 1),
    "targetSelectionRange": selection,
  }
  assert_eq(
    definition_location("/project", [link]),
    Some(("lib.mbt", selection)),
  )
}

///|
test "definition rejects nonlocal, malformed and escaping paths" {
  let span = nav_test_range(0, 0, 0, 1)
  for
    uri in [
      "file:///project2/a.mbt", "file:///other/a.mbt", "file://remote/project/a.mbt",
      "https:///project/a.mbt", "file:project/a.mbt", "file:///project/../a.mbt",
      "file:///project/x/%2E%2e/a.mbt", "file:///project/./a.mbt", "file:///project/x//a.mbt",
      "file:///project/a%00.mbt", "file:///project/a%ZZ.mbt", "file:///project/%FF.mbt",
      "file:///project/a.txt",
    ] {
    let loc : Json = { "uri": Json::string(uri), "range": span }
    assert_eq(definition_location("/project", loc), None, msg=uri)
  }
}

///|
test "definition requires one unambiguous location" {
  let span = nav_test_range(0, 0, 0, 1)
  let a : Json = { "uri": "file:///project/a.mbt", "range": span }
  let b : Json = { "uri": "file:///project/b.mbt", "range": span }
  assert_eq(definition_location("/project", [a, b]), None)
  assert_eq(definition_location("/project", []), None)
  assert_eq(definition_location("/project", Json::null()), None)
  assert_eq(
    definition_location("/project", { "uri": "file:///project/a.mbt" }),
    None,
  )
  assert_eq(definition_location("/project", { "uri": 42, "range": span }), None)
}

///|
test "definition offsets count UTF-16 code units and both CRLF bytes" {
  let source = "a😀b\r\n猫x\ny"
  assert_eq(definition_range(source, nav_test_range(0, 1, 0, 3)), Some((1, 3)))
  assert_eq(definition_range(source, nav_test_range(0, 4, 1, 0)), Some((4, 6)))
  assert_eq(definition_range(source, nav_test_range(1, 1, 2, 1)), Some((7, 10)))
  assert_eq(definition_range("x\n", nav_test_range(0, 0, 1, 0)), Some((0, 2)))
}

///|
test "definition rejects split surrogates, invalid positions and empty ranges" {
  let source = "a😀b\r\nx"
  for
    span in [
      nav_test_range(0, 2, 0, 3),
      nav_test_range(0, 1, 0, 2),
      nav_test_range(0, 3, 0, 3),
      nav_test_range(1, 0, 0, 4),
      nav_test_range(0, 0, 0, 5),
      nav_test_range(0, 5, 1, 1),
      nav_test_range(0, 0, 1, 2),
      nav_test_range(0, 0, 2, 0),
      nav_test_range(-1, 0, 0, 1),
      nav_test_range(0, -1, 0, 1),
      nav_test_range(0, 0, 0, 1.5),
    ] {
    assert_eq(definition_range(source, span), None, msg=span.stringify())
  }
  assert_eq(definition_range(source, Json::null()), None)
  assert_eq(definition_range(source, { "start": {}, "end": {} }), None)
  assert_eq(
    definition_range(source, {
      "start": { "line": 0, "character": "0" },
      "end": { "line": 0, "character": 1 },
    }),
    None,
  )
}

///|
test "hover returns the first meaningful signature from markup or marked strings" {
  let sig = "fn size() -> Int"
  let markdown : Json = {
    "kind": "markdown",
    "value": "\n```moonbit\r\n  fn size() -> Int  \r\n```\nDocs",
  }
  let plain : Json = {
    "kind": "plaintext",
    "value": " \nfn size() -> Int\nDocs",
  }
  let marked : Json = { "language": "moonbit", "value": Json::string(sig) }
  assert_eq(symbol_info({ "contents": markdown }), Some(sig))
  assert_eq(symbol_info({ "contents": plain }), Some(sig))
  assert_eq(symbol_info({ "contents": marked }), Some(sig))
  assert_eq(symbol_info({ "contents": [marked, "Docs"] }), Some(sig))
  assert_eq(symbol_info({ "contents": "fn size() -> Int\nDocs" }), Some(sig))
}

///|
test "hover ignores empty and malformed contents" {
  assert_eq(symbol_info(Json::null()), None)
  assert_eq(symbol_info({ "other": "missing contents" }), None)
  assert_eq(symbol_info({ "contents": [] }), None)
  assert_eq(symbol_info({ "contents": 1 }), None)
  assert_eq(
    symbol_info({ "contents": { "kind": "markdown", "value": 1 } }),
    None,
  )
  assert_eq(symbol_info({ "contents": " \n```moonbit\n\n```\n" }), None)
}

///|
test "hover status is bounded in UTF-16 units" {
  let line = "😀".repeat(120)
  let result = symbol_info({ "contents": Json::string(line) })
  assert_true(result is Some(_))
  if result is Some(status) {
    assert_true(status.length() > 0 && status.length() <= 160)
  }
}

///|
test "a cached definition must cover the entire referenced word on both sides" {
  for offset in [0, 3, 6] {
    assert_true(matches_reference("answer()", offset, "fn answer()", (3, 9)))
  }
  assert_false(matches_reference("answer()", 3, "fn answer_v2()", (3, 9)))
  assert_false(matches_reference("my_answer()", 5, "fn answer()", (3, 9)))
  assert_false(matches_reference("answer()", 3, "fn result()", (3, 9)))
}
