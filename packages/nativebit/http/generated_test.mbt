///|
test "stream checks its declared upload budget before starting" {
  let src = @http.Source::new((_, _, _) => Ok(Some(b"")), length=10)
  let call = @http.Call::new(
    @http.Method::post(),
    "http://127.0.0.1/",
    upload=Stream(src),
    max_upload=9,
  )
  let p = @http.fake((_, _, _) => abort("started over limit"))
  assert_true(p.start(1, call) is Err(Limit))
}

///|
test "a browser port rejects streamed bodies without touching the producer" {
  let p = @http.Port::new({
    capabilities: { upload_progress: false, controlled_redirects: false, },
    start: (_, _, _) => abort("started"),
    ack: _ => (),
    cancel: _ => (),
    close: () => (),
  })
  let call = length => {
    @http.Call::new(
      @http.Method::post(),
      "http://127.0.0.1/",
      upload=Stream(@http.Source::new((_, _, _) => abort("read"), length~)),
    )
  }
  assert_true(p.start(1, call(-1)) is Err(Invalid))
  assert_true(p.start(2, call(1)) is Err(Unsupported))
}
