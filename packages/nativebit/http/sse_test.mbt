///|
priv struct Feed {
  driver : @signal.SceneDriver
  calls : Array[@http.Call]
  offers : Array[@http.Offer]
  events : Array[@http.SseEvent]
  ends : Array[Result[Unit, @http.Failure]]
  stop : () -> Unit
}

///|
fn feed(last_event_id~ : String = "") -> Feed {
  let driver = @signal.SceneDriver::new(@signal.Graph::new())
  driver.mount_root(1UL).unwrap() |> ignore
  let scope = driver.root_scope()
  let work = @signal_work.FrameWork::install(driver).unwrap()
  let offers = []
  let calls = []
  let events = []
  let ends = []
  let port = @http.fake((_, call, offer) => {
    calls.push(call)
    offers.push(offer)
  })
  let stop = @http.subscribe(
    port.bind(work, scope).unwrap(),
    driver,
    scope,
    "https://example.test/feed",
    e => events.push(e),
    r => ends.push(r),
    last_event_id~,
  )
  { driver, calls, offers, events, ends, stop, }
}

///|
fn Feed::frame(self : Feed, now~ : UInt64 = 1UL) -> Unit {
  self.driver.set_frame_time(now)
  self.driver.frame(@engine.DeterministicMetricsShaper::new()) |> ignore
}

///|
fn Feed::push(self : Feed, u : @http.Update) -> Unit raise {
  assert_true(self.offers.last().unwrap()(u) is Accepted)
  self.frame()
}

///|
fn Feed::open(self : Feed) -> Unit raise {
  self.push(
    Data(1UL, Head(200, [("Content-Type", "Text/Event-Stream; charset=utf-8")])),
  )
}

///|
test "SSE split UTF-8, CRLF, multiline data and committed reconnect cursor" {
  let f = feed(last_event_id="initial")
  defer (f.stop)()
  assert_true(f.calls[0].event_stream)
  assert_true(f.calls[0].headers.contains(("Last-Event-ID", "initial")))
  f.open()
  let bytes = @utf8.encode(
    "\uFEFF: ping\r\nretry: 1\rretry: -2\nid: one\r\nevent: sample\ndata:  👋\rdata:b\r\n\r\nid: two\n\nid: x\u0000y\ndata\n\nid: partial\ndata: ignored",
  )
  for i, b in bytes {
    f.push(Data(i.to_uint64() + 2UL, Chunk(Bytes::from_array([b]))))
  }
  assert_eq(f.events.length(), 2)
  assert_eq(f.events[0].event, "sample")
  assert_eq(f.events[0].data, " 👋\nb")
  assert_eq(f.events[0].id, "one")
  assert_eq(f.events[1].event, "message")
  assert_eq(f.events[1].id, "two")
  assert_eq(f.events[1].data, "")
  f.push(End(Ok(())))
  f.frame()
  f.frame(now=250UL)
  assert_eq(f.calls.length(), 1)
  f.frame(now=251UL)
  assert_eq(f.calls.length(), 2)
  assert_true(f.calls[1].headers.contains(("Last-Event-ID", "two")))
  f.open()
  f.push(Data(2UL, Chunk(b"id:\n\n")))
  f.push(End(Err(Network)))
  f.frame()
  f.frame(now=300UL)
  assert_eq(f.calls[2].headers, [("Accept", "text/event-stream")])
  f.push(Data(1UL, Head(204, [])))
  assert_eq(f.ends, [Ok(())])
  f.frame(now=40000UL)
  assert_eq(f.calls.length(), 3)
}

///|
test "SSE retry is clamped, cancellation drops timers and late events" {
  let f = feed()
  f.open()
  f.push(Data(2UL, Chunk(b"retry: 9999999999999999999999\n\n")))
  f.push(End(Err(Timeout(Idle))))
  f.frame()
  f.frame(now=30000UL)
  assert_eq(f.calls.length(), 1)
  f.frame(now=30001UL)
  assert_eq(f.calls.length(), 2)
  f.push(End(Err(Network)))
  (f.stop)()
  f.frame(now=90000UL)
  assert_eq(f.calls.length(), 2)
  assert_true(f.offers[1](End(Err(Network))) is Dropped)
  assert_true(f.ends.is_empty())
}

///|
test "SSE rejects wrong status, MIME, invalid UTF-8 and oversized fields" {
  for
    header in [
      @http.Head(403, []),
      @http.Head(200, [("content-type", "text/plain")]),
    ] {
    let f = feed()
    f.push(Data(1UL, header))
    assert_eq(f.ends, [Err(Protocol)])
  }
  let f = feed()
  f.open()
  f.push(Data(2UL, Chunk(b"\xff")))
  assert_eq(f.ends, [Err(Protocol)])
  let g = feed()
  g.open()
  g.push(Data(2UL, Chunk(@utf8.encode("汉".repeat(21846)))))
  assert_eq(g.ends, [Err(Limit)])
  let h = feed(last_event_id="bad\r\nx: 1")
  assert_true(h.calls.is_empty())
  assert_eq(h.ends, [Err(Invalid)])
}

///|
test "SSE event budget spans lines" {
  let f = feed()
  f.open()
  let chunk = @utf8.encode("data:" + "x".repeat(65531) + "\n")
  for i in 2..<=17 {
    f.push(Data(i.to_uint64(), Chunk(chunk)))
  }
  assert_true(f.ends.is_empty())
  f.push(Data(18UL, Chunk(b"data:y\n")))
  assert_eq(f.ends, [Err(Limit)])
  assert_true(f.events.is_empty())
}

///|
test "SSE exposes Unicode ids unchanged on delivery and to a native transport" {
  let f = feed()
  defer (f.stop)()
  f.open()
  f.push(Data(2UL, Chunk(@utf8.encode("id:值🙂\ndata:one\n\ndata:two\n\n"))))
  assert_eq(f.events.map(e => e.id), ["值🙂", "值🙂"])
  f.push(End(Ok(())))
  f.frame()
  f.frame(now=3001UL)
  assert_true(f.calls[1].headers.contains(("Last-Event-ID", "值🙂")))
}

///|
test "SSE cancel from a callback suppresses later events in the same block" {
  let driver = @signal.SceneDriver::new(@signal.Graph::new())
  driver.mount_root(1UL).unwrap() |> ignore
  let scope = driver.root_scope().child()
  let work = @signal_work.FrameWork::install(driver).unwrap()
  let offers = []
  let port = @http.fake((_, _, offer) => offers.push(offer))
  let send = port.bind(work, driver.root_scope()).unwrap()
  let seen = []
  @http.subscribe(
    send,
    driver,
    scope,
    "https://example.test/",
    e => {
      seen.push(e.data)
      scope.dispose()
    },
    _ => seen.push("end"),
  )
  |> ignore
  let emit = offers[0]
  let shaper = @engine.DeterministicMetricsShaper::new()
  assert_true(
    emit(Data(1UL, Head(200, [("content-type", "text/event-stream")])))
    is Accepted,
  )
  driver.frame(shaper) |> ignore
  assert_true(emit(Data(2UL, Chunk(b"data:1\n\ndata:2\n\n"))) is Accepted)
  driver.frame(shaper) |> ignore
  assert_eq(seen, ["1"])
  assert_true(emit(End(Ok(()))) is Dropped)
  driver.root_scope().dispose()
}
