///|
let png = b"\x89PNG\x0d\x0a\x1a\x0a\x00\x00\x00\x0dIHDR\x00\x00\x00\x08\x00\x00\x00\x04\x08\x06\x00\x00\x00\x00\x00\x00\x00"

///|
let address = "https://example.test/logo.png"

///|
priv struct Fixture {
  driver : @signal.SceneDriver
  root : @signal.NodeHandle
  pictures : @picture.Pictures
  calls : Array[@http.Call]
  replies : Map[Int32, @http.Offer]
  stops : Array[Int32]
  mut now : UInt64
  mut sent : UInt64
}

///|
fn fixture(
  disk? : @picture.Disk,
  loopback~ : Bool = false,
  capacity~ : Int32 = 1,
) -> Fixture {
  let driver = @signal.SceneDriver::new(
    @signal.Graph::new(),
    viewport_w=300.0,
    viewport_h=200.0,
  )
  let root = driver.mount_root(1UL).unwrap()
  driver.set_surface_host(
    Some(
      @signal.SurfaceHost::new(
        @engine.MockPixelPort::new(),
        images=@engine.MockImagePort::new(),
      ),
    ),
  )
  let work = @signal_work.FrameWork::install(driver).unwrap()
  let calls = []
  let replies : Map[Int32, @http.Offer] = Map([])
  let stops = []
  let port = @http.fake(
    (i, c, o) => {
      calls.push(c)
      replies[i] = o
    },
    cancel=i => stops.push(i),
  )
  let pictures = @picture.Pictures::new(
    driver,
    root.scope(),
    port.bind(work, root.scope()).unwrap(),
    disk?,
    capacity~,
    loopback~,
    limit=64,
  )
  { driver, root, pictures, calls, replies, stops, now: 0UL, sent: 0UL, }
}

///|
fn Fixture::view(
  self : Fixture,
  key : UInt64,
  url : String,
  ahead~ : Bool = false,
) -> (@signal.Scope, () -> @signal.ImageStatus) {
  let scope = self.root.scope().child()
  let node = @signal.NodeHandle::box(
    scope,
    self.driver.scene(),
    key,
    layout=@engine.LayoutStyle::default().with_w(Pt(40.0)).with_h(Pt(20.0)),
  )
  self.root.append(node) |> ignore
  (scope, self.driver.bind_image(node, () => self.pictures.source(url), ahead~))
}

///|
fn Fixture::tick(self : Fixture, count~ : Int32 = 1) -> Unit {
  for _ in 0..<count {
    self.now += 20UL
    self.driver.set_frame_time(self.now)
    if self.driver.begin_frame_ext(
        300.0,
        200.0,
        1.0,
        @nb.Color::rgb(0, 0, 0),
        @engine.DeterministicMetricsShaper::new(),
      )
      is Staged(_) {
      self.driver.on_submit_result_ext(Accepted)
    }
  }
}

///|
fn Fixture::respond(
  self : Fixture,
  code : Int32,
  bytes~ : Bytes = b"",
  headers~ : @http.Headers = [],
) -> Unit {
  let offer = self.replies[self.calls.length()]
  offer(Data(1UL, Head(code, headers))) |> ignore
  self.tick()
  if !bytes.is_empty() {
    offer(Data(2UL, Chunk(bytes))) |> ignore
  }
  offer(End(Ok(()))) |> ignore
  self.tick(count=4)
}

///|
test "same address shares one ticket until its last node leaves; cancel skips scrolled rows" {
  let f = fixture()
  let (a, _) = f.view(2UL, address)
  let (b, _) = f.view(3UL, address)
  f.tick(count=3)
  assert_eq(f.calls.length(), 1)
  assert_eq(f.calls[0].redirects, 5)
  assert_eq(f.calls[0].max_download, 64)
  assert_true(f.calls[0].browser_cache)
  a.dispose()
  assert_eq(f.stops, [])
  let page = f.root.scope().child()
  let row = page.signal(0)
  let view = @signal.NodeHandle::box(page, f.driver.scene(), 7UL)
  assert_true(f.root.append(view))
  f.driver.bind_image(
    view,
    () => f.pictures.source(address + row.get().to_string()),
    ahead=true,
  )
  |> ignore
  for i in 0..<5000 {
    row.set(i)
    if i % 100 == 0 {
      f.tick()
    }
  }
  page.dispose()
  let (c, _) = f.view(4UL, address + "gone")
  f.tick(count=2)
  c.dispose()
  b.dispose()
  f.tick(count=2)
  assert_eq(f.stops, [1])
  assert_eq(f.calls.length(), 1)
}

///|
test "visible wins over speculative load, policy rejects non-loopback HTTP and file" {
  let f = fixture(loopback=true)
  let (_, file) = f.view(2UL, "file:///tmp/logo")
  let (_, http) = f.view(3UL, "http://127.0.0.1.example.test/")
  f.view(4UL, address, ahead=true) |> ignore
  let server_url = "http://127.0.0.1:1234/icon"
  let (_, state) = f.view(5UL, server_url)
  f.tick(count=3)
  assert_true(file() is Failed(_) && http() is Failed(_))
  assert_eq(f.calls.map(c => c.url), [server_url])
  f.respond(200, bytes=b"<html>", headers=[("Content-Type", "text/html")])
  assert_true(state() is Failed(_))
  assert_eq(f.calls.length(), 2)
}

///|
test "network and 503 wait before retry, 404 stops, manual retry decodes" {
  let f = fixture()
  let (_, state) = f.view(2UL, address)
  f.tick(count=3)
  f.replies[1](End(Err(Network))) |> ignore
  f.tick(count=4)
  assert_eq(f.calls.length(), 1)
  f.tick(count=12)
  assert_eq(f.calls.length(), 2)
  f.respond(503)
  f.tick(count=30)
  assert_eq(f.calls.length(), 3)
  f.respond(404)
  f.tick(count=30)
  assert_true(state() is Failed(_))
  assert_eq(f.calls.length(), 3)
  f.pictures.retry(address)
  f.tick(count=4)
  f.respond(200, bytes=png)
  assert_true(state() is Shown(_))
}

///|
test "disk fresh, stale validators, 304 reuse, no-store removes old bytes" {
  let old : @picture.Entry = {
    data: png,
    control: "max-age=60",
    tag: "\"one\"",
    modified: "Thu, 01 Jan 1970 00:00:00 GMT",
  }
  let mut age = 59
  let mut saved = Some(old)
  let f = fixture(disk={
    read: (_, _, done) => done(saved, age),
    write: (_, v) => saved = v,
  })
  let (_, state) = f.view(2UL, address)
  f.tick(count=5)
  assert_true(state() is Shown(_))
  assert_eq(f.calls.length(), 0)
  age = 61
  f.pictures.retry(address)
  f.tick(count=3)
  assert_eq(f.calls[0].headers, [
    ("If-None-Match", old.tag),
    ("If-Modified-Since", old.modified),
  ])
  f.respond(304, headers=[("cache-control", "no-store")])
  assert_true(state() is Shown(_))
  assert_true(saved is None)
  age = 0
  let h = [("Vary", "Accept-Encoding"), ("Cache-Control", "max-age=60")]
  f.pictures.retry(address)
  f.tick(count=3)
  f.respond(200, bytes=png, headers=h)
  f.pictures.retry(address)
  f.tick(count=5)
  assert_eq(f.calls.length(), 2)
  assert_true(state() is Shown(_))
}

///|
test "reject local HTTP by default, bogus media, oversized bytes and pixel bombs" {
  let f = fixture()
  let (_, blocked) = f.view(2UL, "http://127.0.0.1/avatar")
  let (_, state) = f.view(3UL, address)
  f.tick(count=3)
  assert_true(blocked() is Failed(_))
  assert_eq(f.calls.length(), 1)
  let huge = Bytes::makei(png.length(), i => {
    if i == 18 || i == 22 {
      b'\xff'
    } else {
      png[i]
    }
  })
  for bytes in [b"<html>hello", Bytes::make(65, b'x'), huge] {
    f.respond(200, bytes~)
    assert_true(state() is Failed(_))
    f.pictures.retry(address)
    f.tick(count=3)
  }
  f.respond(302, headers=[("Location", "http://127.0.0.1/private")])
  assert_true(state() is Failed(_))
  assert_eq(f.calls.length(), 4)
}

///|
test "retries stop after two waits, disposal prevents a pending retry" {
  let f = fixture()
  let (view, state) = f.view(2UL, address)
  f.tick(count=3)
  for _ in 0..<3 {
    f.respond(500)
    f.tick(count=30)
  }
  assert_true(state() is Failed(_))
  assert_eq(f.calls.length(), 3)
  f.pictures.retry(address)
  f.tick(count=3)
  f.respond(503)
  view.dispose()
  f.tick(count=30)
  assert_eq(f.calls.length(), 4)
}

///|
test "two prefetches hold one request and cancelling both leaves a visible user" {
  let f = fixture()
  let a = f.pictures.prefetch(address).unwrap()
  let b = f.pictures.prefetch(address).unwrap()
  f.tick(count=3)
  assert_eq(f.calls.length(), 1)
  a()
  a()
  assert_eq(f.stops, [])
  let (_, status) = f.view(3UL, address)
  f.tick(count=3)
  b()
  assert_eq(f.stops, [])
  f.respond(200, bytes=png)
  assert_true(status() is Shown(_))
  assert_eq(f.calls.length(), 1)
}

///|
test "a prefetched file survives as evictable bytes and never downloads again for its first view" {
  let f = fixture()
  let cancel = f.pictures.prefetch(address).unwrap()
  f.tick(count=3)
  f.respond(200, bytes=png)
  assert_eq(f.driver.image_cache().used_bytes(), png.length().to_int64())
  cancel()
  let (_, status) = f.view(3UL, address)
  f.tick(count=4)
  assert_true(status() is Shown(_))
  assert_eq(f.calls.length(), 1)
}

///|
test "visible work takes the next slot and queued prefetches are bounded" {
  let f = fixture()
  assert_true(f.pictures.prefetch("file:///tmp/demo") is None)
  let stops = Array::makei(32, i => {
    f.pictures.prefetch(address + i.to_string()).unwrap()
  })
  assert_true(f.pictures.prefetch(address + "full") is None)
  let cancel = f.pictures.prefetch(address + "0").unwrap()
  cancel()
  let (_, status) = f.view(2UL, address)
  f.tick(count=3)
  assert_eq(f.calls.length(), 1)
  assert_eq(f.calls[0].url, address)
  for stop in stops {
    stop()
  }
  f.respond(200, bytes=png)
  assert_true(status() is Shown(_))
  assert_eq(f.calls.length(), 1)
}

///|
test "last cancel releases the transport and a new request ignores the old cancellation" {
  let f = fixture()
  let cancel = f.pictures.prefetch(address).unwrap()
  f.tick(count=3)
  cancel()
  f.tick(count=2)
  assert_eq(f.stops, [1])
  let next = f.pictures.prefetch(address).unwrap()
  cancel()
  f.tick(count=3)
  assert_eq(f.calls.length(), 2)
  f.respond(404)
  next()
  assert_true(f.pictures.prefetch(address) is Some(_))
}

///|
test "an existing viewer may disappear while a prefetch is still interested" {
  let f = fixture()
  let (v, _) = f.view(2UL, address)
  f.tick(count=3)
  let release = f.pictures.prefetch(address).unwrap()
  v.dispose()
  assert_eq(f.stops, [])
  f.respond(200, bytes=png)
  release()
  let (_, status) = f.view(3UL, address)
  f.tick(count=4)
  assert_true(status() is Shown(_))
  assert_eq(f.calls.length(), 1)
}

///|
test "prefetch reads through the disk cache before the first view" {
  let reads = Ref(0)
  let f = fixture(disk={
    read: (url, _, finish) => {
      if url == address {
        reads.val += 1
      }
      finish(
        Some({ data: png, tag: "a", modified: "", control: "max-age=120", }),
        12,
      )
    },
    write: (_, _) => (),
  })
  let cancel = f.pictures.prefetch(address).unwrap()
  f.tick(count=3)
  cancel()
  let (_, status) = f.view(3UL, address)
  f.tick(count=4)
  assert_true(status() is Shown(_))
  assert_eq(reads.val, 1)
  assert_eq(f.calls.length(), 0)
}

///|
test "disposing the owner drops queued and active prefetches" {
  let f = fixture()
  assert_true(f.pictures.prefetch("http://example.org/") is None)
  let cancel = f.pictures.prefetch(address).unwrap()
  f.tick(count=3)
  f.pictures.prefetch(address + "?second") |> ignore
  f.root.scope().dispose()
  assert_true(f.pictures.prefetch(address) is None)
  cancel()
  assert_eq(f.stops, [1])
  assert_eq(f.calls.length(), 1)
}
