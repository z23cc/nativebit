///|
test "uploads validate source, method and form metadata before transport" {
  let url = "http://127.0.0.1/"
  let p = @http.fake((_, _, _) => abort("unexpected upload"))
  let post = @http.Method::post()
  for
    call in [
      @http.Call::new(@http.Method::get(), url, upload=File("a")),
      @http.Call::new(post, url, body=b"ambiguous", upload=File("a")),
      @http.Call::new(post, url, upload=Range("x", -1L, 1)),
      @http.Call::new(post, url, upload=Range("x", 1L, -1)),
      @http.Call::new(post, url, upload=Form([File("n", "f", "")])),
      @http.Call::new(post, url, upload=Form([Field("a", "\u0000")])),
      @http.Call::new(
        post,
        url,
        headers=[("Content-Type", "x")],
        upload=Form([]),
      ),
    ] {
    assert_true(p.start(1, call) is Err(Invalid))
  }
}

///|
test "queued upload keeps a snapshot of multipart fields" {
  let parts : Array[@http.FormPart] = [Field("x", "a")]
  let url = "http://127.0.0.1/"
  let got = []
  let p = @http.fake((_, call, _) => got.push(call.payload()), capacity=1)
  p.start(1, @http.Call::new(@http.Method::get(), url)).unwrap()
  let call = @http.Call::new(@http.Method::post(), url, upload=Form(parts))
  p.start(2, call).unwrap()
  let before = call.payload()
  parts.push(File("secret", "name", "key"))
  p.cancel(1)
  assert_eq(got[1], before)
  p.close()
}
