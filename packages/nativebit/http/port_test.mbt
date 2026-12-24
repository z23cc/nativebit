///|
let url = "https://example.test/"

///|
fn get() -> @http.Call {
  @http.Call::new(@http.Method::get(), url)
}

///|
test "HTTP byte credit, deferred end and stale callbacks" {
  let offers : Map[Int32, @http.Offer] = Map([])
  let acks = []
  let port = @http.fake((id, _, offer) => offers[id] = offer, ack=id => {
    acks.push(id)
  })
  assert_true(port.start(1, get()) is Ok(_))
  let send = offers[1]
  let head : @http.Update = Data(1UL, Head(404, [("X-A", "1"), ("X-A", "2")]))
  let chunk : @http.Update = Data(2UL, Chunk(b"\x00\xff"))
  assert_true(send(head) is Accepted)
  port.ack(1)
  assert_true(send(chunk) is Backpressured)
  assert_eq(port.poll(), Some((1, head)))
  assert_true(send(chunk) is Backpressured)
  port.ack(1)
  assert_true(send(chunk) is Accepted)
  assert_true(send(End(Ok(()))) is Accepted)
  assert_true(send(End(Err(Network))) is Dropped)
  assert_eq(port.poll(), Some((1, chunk)))
  assert_true(port.poll() is None)
  port.ack(1)
  assert_eq(acks, [1])
  assert_true(port.poll() is Some((1, End(Ok(_)))))
  assert_true(port.poll() is None)
  assert_true(send(head) is Dropped)
}

///|
test "HTTP six active and 256 FIFO with waiting and active cancellation" {
  let ids = []
  let stopped = []
  let offers : Map[Int32, @http.Offer] = Map([])
  let port = @http.fake(
    (id, _, offer) => {
      ids.push(id)
      offers[id] = offer
    },
    cancel=id => stopped.push(id),
  )
  for i in 1..<=262 {
    assert_true(port.start(i, get()) is Ok(_))
  }
  assert_eq(ids, [1, 2, 3, 4, 5, 6])
  assert_true(port.start(263, get()) is Err(Busy))
  port.cancel(7)
  assert_true(port.start(263, get()) is Ok(_))
  port.cancel(2)
  port.cancel(2)
  assert_eq(stopped, [2])
  assert_true(offers[2](End(Err(Network))) is Dropped)
  assert_true(offers[4](End(Err(Timeout(Idle)))) is Accepted)
  assert_true(port.poll() is Some((4, End(Err(Timeout(Idle))))))
  assert_eq(ids, [1, 2, 3, 4, 5, 6, 8, 9])
  port.close()
  port.close()
  assert_eq(stopped.length(), 8)
  assert_true(port.start(264, get()) is Err(Closed))
  assert_true(offers[9](End(Err(Network))) is Dropped)
}

///|
test "HTTP invalid input before admission and queued byte snapshot" {
  let calls = []
  let port = @http.fake((_, q, _) => calls.push(q), capacity=1)
  let post = @http.Method::post()
  for
    q in [
      @http.Call::new(post, "https://a:b@example.test"),
      @http.Call::new(post, url, redirects=6),
      @http.Call::new(post, url, total_ms=0),
      @http.Call::new(post, url, idle_ms=0),
      @http.Call::new(@http.Method::get(), url, body=b"x"),
    ] {
    assert_true(port.start(1, q) is Err(Invalid))
  }
  for
    h in [
      ("a b", "c"),
      ("x", "a\r\ny: b"),
      ("x", "\u0000"),
      ("cookie", "v"),
      ("HOST", "x"),
      ("Accept-Encoding", "gzip"),
      ("accept-encoding", "identity, br"),
      ("proxy-Authorization", "x"),
      ("Transfer-Encoding", "chunked"),
    ] {
    assert_true(
      port.start(1, @http.Call::new(post, url, headers=[h])) is Err(Invalid),
    )
  }
  assert_true(
    port.start(1, @http.Call::new(post, url, max_upload=1, body=b"12"))
    is Err(Limit),
  )
  assert_true(
    port.start(
      1,
      @http.Call::new(post, url, max_headers=5, headers=[("x", "v")]),
    )
    is Err(Limit),
  )
  assert_true(calls.is_empty())
  assert_true(port.start(1, get()) is Ok(_))
  let headers = [("X", "ok")]
  assert_true(
    port.start(2, @http.Call::new(post, url, headers~, body=b"\xff\x00"))
    is Ok(_),
  )
  headers[0] = ("Host", "bad")
  port.cancel(1)
  assert_eq(calls[1].headers, [("X", "ok")])
  assert_eq(calls[1].body, b"\xff\x00")
  assert_eq(calls[1].idle_ms, 60000)
  assert_true(calls[1].total_ms is None)
  assert_eq(calls[1].redirects, 5)
  port.close()
}

///|
test "HTTP reply budget across chunks and invalid stream order" {
  let offers : Map[Int32, @http.Offer] = Map([])
  let port = @http.fake((id, _, offer) => offers[id] = offer)
  for i in 1..<=5 {
    assert_true(
      port.start(
        i,
        @http.Call::new(@http.Method::get(), url, max_download=2, max_headers=6),
      )
      is Ok(_),
    )
  }
  let send = offers[1]
  assert_true(send(Data(1UL, Head(200, []))) is Accepted)
  port.poll() |> ignore
  port.ack(1)
  assert_true(send(Data(2UL, Chunk(b"12"))) is Accepted)
  port.poll() |> ignore
  port.ack(1)
  assert_true(send(Data(3UL, Chunk(b"3"))) is Dropped)
  assert_true(port.poll() is Some((1, End(Err(Limit)))))
  assert_true(offers[2](Data(1UL, Head(200, [("x", "ab")]))) is Dropped)
  assert_true(port.poll() is Some((2, End(Err(Limit)))))
  assert_true(offers[3](Data(1UL, Chunk(b"x"))) is Dropped)
  assert_true(port.poll() is Some((3, End(Err(Protocol)))))
  assert_true(offers[4](Data(2UL, Head(200, []))) is Gap(1UL))
  assert_true(port.poll() is Some((4, End(Err(Protocol)))))
  assert_true(offers[5](End(Ok(()))) is Accepted)
  assert_true(port.poll() is Some((5, End(Err(Protocol)))))
}

///|
test "HTTP Signal binding assigns tickets, acknowledges and drops disposed work" {
  let driver = @signal.SceneDriver::new(@signal.Graph::new())
  driver.mount_root(1UL).unwrap() |> ignore
  let root = driver.root_scope()
  let work = @signal_work.FrameWork::install(driver).unwrap()
  let shaper = @engine.DeterministicMetricsShaper::new()
  let offers : Map[Int32, @http.Offer] = Map([])
  let acks = []
  let port = @http.fake((id, _, offer) => offers[id] = offer, ack=id => {
    acks.push(id)
  })
  let send = port.bind(work, root).unwrap()
  let baseline = root.cleanup_count()
  let got = []
  send(root, get(), u => got.push(u)).unwrap() |> ignore
  let child = root.child()
  send(child, get(), u => got.push(u)).unwrap() |> ignore
  child.dispose()
  assert_true(offers[2](End(Err(Network))) is Dropped)
  assert_true(offers[1](Data(1UL, Head(200, []))) is Accepted)
  driver.frame(shaper) |> ignore
  assert_eq(acks, [1])
  assert_true(offers[1](End(Ok(()))) is Accepted)
  driver.frame(shaper) |> ignore
  assert_eq(got, [Data(1UL, Head(200, [])), End(Ok(()))])
  assert_eq(root.cleanup_count(), baseline)
  root.dispose()
  assert_true(port.start(3, get()) is Err(Closed))
}

///|
test "manual exposes the original redirect without launching a second request" {
  let requests = []
  let offers : Array[@http.Offer] = []
  let port = @http.fake((_, call, send) => {
    requests.push(call)
    offers.push(send)
  })
  for code in [301, 302, 303, 307, 308] {
    let call = get()
    let id = requests.length() + 1
    port.start(id, call.manual()).unwrap()
    assert_false(call.manual_redirects)
    assert_true(requests[id - 1].manual_redirects)
    let h = @http.Head(code, [("LoCaTion", "../next")])
    assert_eq(h.location(), Some("../next"))
    let send = offers[id - 1]
    send(Data(1UL, h)) |> ignore
    send(End(Ok(()))) |> ignore
    assert_eq(port.poll(), Some((id, Data(1UL, h))))
    port.ack(id)
    assert_eq(port.poll(), Some((id, End(Ok(())))))
    assert_eq(requests.length(), id)
  }
  assert_eq(@http.Head(304, [("Location", "x")]).location(), None)
  assert_eq(@http.Head(302, []).location(), None)
  assert_eq(
    @http.Head(302, [("Location", " "), ("location", "b")]).location(),
    None,
  )
  assert_eq(
    @http.Head(302, [("Location", "a"), ("location", "b")]).location(),
    None,
  )
  port.close()
}

///|
test "an opaque redirect occupies one credit and exposes no body" {
  let offered : Array[@http.Offer] = []
  let port = @http.fake((_, _, send) => offered.push(send))
  port.start(1, get().manual()).unwrap()
  let send = offered[0]
  assert_true(send(Data(1UL, OpaqueRedirect)) is Accepted)
  assert_true(port.poll() is Some((1, Data(1UL, OpaqueRedirect))))
  assert_true(send(Data(2UL, Chunk(b"body"))) is Backpressured)
  port.ack(1)
  assert_true(send(Data(2UL, Chunk(b"body"))) is Dropped)
  assert_true(port.poll() is Some((1, End(Err(Protocol)))))
  port.start(2, get()).unwrap()
  assert_true(offered[1](Data(1UL, OpaqueRedirect)) is Dropped)
  assert_true(port.poll() is Some((2, End(Err(Protocol)))))
  port.close()
}
