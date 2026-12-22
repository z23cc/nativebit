///|
test "HTTP methods expose their wire names and body policies" {
  for
    (verb, name, allows_body) in [
      (@http.Method::get(), "GET", false),
      (@http.Method::post(), "POST", true),
      (@http.Method::put(), "PUT", true),
      (@http.Method::patch(), "PATCH", true),
      (@http.Method::delete(), "DELETE", false),
    ] {
    assert_eq(verb.as_str(), name)
    assert_eq(verb.allows_body(), allows_body)
  }
}

///|
test "POST PUT and PATCH keep JSON and accept explicitly empty bodies" {
  let url = "https://example.test/items"
  let json = "{\"name\":\"你好🙂\"}"
  let content_type = "content-TYPE: application/vnd.api+json"
  for verb in [@http.Method::post(), @http.Method::put(), @http.Method::patch()] {
    for body in [json, ""] {
      let request = @http.Request::new(verb, url, body~).unwrap()
      assert_eq(request.verb, verb)
      assert_eq(request.body, body)
      assert_eq(request.headers, "Content-Type: application/json")

      let prepared = @http.Request::prepare(
        verb,
        url,
        headers=content_type,
        body~,
      ).unwrap()
      assert_eq(prepared.verb, verb)
      assert_eq(prepared.body, body)
      assert_eq(prepared.headers, content_type)
    }
    assert_true(
      @http.Request::prepare(verb, url, body="{") is Err(InvalidBody(_)),
    )
  }
}

///|
test "GET and DELETE reject nonempty bodies and only keep explicit content types" {
  let url = "https://example.test/items"
  let content_type = "Content-Type: application/vnd.api+json"
  for verb in [@http.Method::get(), @http.Method::delete()] {
    let request = @http.Request::new(verb, url, body="").unwrap()
    assert_eq(request.verb, verb)
    assert_eq(request.body, "")
    assert_eq(request.headers, "")
    let prepared = @http.Request::prepare(verb, url, headers=content_type).unwrap()
    assert_eq(prepared.headers, content_type)

    let reason = "\{verb.as_str()} cannot have a body."
    assert_eq(@http.Request::new(verb, url, body="{}"), Err(reason))
    guard @http.Request::prepare(verb, url, body="{}")
      is Err(InvalidInput(actual)) else {
      fail("Expected a body validation error for \{verb.as_str()}")
    }
    assert_eq(actual, reason)
  }
}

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
