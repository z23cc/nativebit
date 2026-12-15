///|
test "validated JSON is transmitted unchanged with one content type" {
  let body = "{\"n\":1.00e+2,\"text\":\"你好🙂\"}"
  let address = "https://example.test/items"
  let req = @http.Request::new(
    @http.Method::post(),
    address,
    headers="X-Test: a:b\r\nAccept: application/json",
    body~,
  ).unwrap()
  assert_eq(req.body, body)
  assert_eq(
    req.headers,
    "X-Test: a:b\nAccept: application/json\nContent-Type: application/json",
  )
  assert_true(@http.format_json(body).unwrap().contains("1.00e+2"))
  let custom = @http.Request::new(
    @http.Method::post(),
    address,
    headers="content-TYPE: application/vnd.api+json",
    body~,
  ).unwrap()
  assert_eq(custom.headers, "content-TYPE: application/vnd.api+json")
  assert_true(@http.Request::new(@http.Method::get(), address, body~) is Err(_))
}

///|
test "invalid headers and invalid payloads never reach transports" {
  let url = "http://localhost/"
  for
    headers in [
      "X", "Bad Name: a", "Test: a\rOops: b", "X: \u0000", "x: 1\nX: 2", "Content-Length: 1",
      "Host: local", "X: 你好",
    ] {
    assert_true(
      @http.Request::new(@http.Method::get(), url, headers~) is Err(_),
    )
  }
  for body in ["{", "{\"x\":1,\"x\":2}", "\"" + "汉".repeat(90000) + "\""] {
    assert_true(@http.Request::new(@http.Method::post(), url, body~) is Err(_))
  }
  assert_true(
    @http.Request::new(@http.Method::get(), url)
    is Ok({ headers: "", body: "", .. }),
  )
}
