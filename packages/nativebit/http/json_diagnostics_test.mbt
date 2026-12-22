///|
test "JSON diagnostics expose UTF-16 offsets and safe messages through parse, POST, and format" {
  let cases = [
    (
      "{\n  \"private_key\": \"🙂\", \"private_key\": 2\n}", 25, "Duplicate key at line 2, column 23.",
    ),
    (
      "{\n  \"name\": \"🙂\",", 17, "Unexpected end of JSON at line 2, column 15.",
    ),
    ("[\"🙂\", ?]", 7, "Unexpected character at line 1, column 7."),
  ]
  for (body, offset, message) in cases {
    let issue = @http.parse_json_body(body).unwrap_err()
    assert_eq(issue.offset, Some(offset))
    assert_eq(issue.message, message)
    assert_eq(
      @http.Request::new(
        @http.Method::post(),
        "https://example.test/items",
        body~,
      ).unwrap_err(),
      message,
    )
    assert_eq(@http.format_json(body).unwrap_err(), message)
  }
}
