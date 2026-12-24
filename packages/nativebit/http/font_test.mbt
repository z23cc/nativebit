///|
test "font source joins successful chunks only and stops on request failure" {
  let sc = @signal.Scope::root(@signal.Graph::new())
  for code in [200, 404, 0] {
    let send : @http.Send = (_, call, receive) => {
      guard code != 0 && call.max_download == 33554432 else { return Err(Busy) }
      receive(Data(1UL, Head(code, [])))
      receive(Data(2UL, Chunk(b"wOF")))
      receive(Data(3UL, Chunk(b"2")))
      receive(End(Ok(())))
      Ok(() => ())
    }
    let seen = []
    let start = @http.font_source(send, sc, "https://example.test/font.woff2")
    start(r => seen.push(r))
    assert_eq(seen, [if code == 200 { Some(b"wOF2") } else { None }])
  }
}
