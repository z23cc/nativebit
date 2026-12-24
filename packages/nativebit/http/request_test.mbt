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
