///|
fn Fixture::seen(self : Fixture, url~ : String = address) -> (Int32, Int32?)? {
  self.pictures
  .progress(url)
  .map(p => (p.bytes.to_int(), p.total.map(n => n.to_int())))
}

///|
fn Fixture::send(self : Fixture, call : Int32, part : @http.Part) -> Unit {
  self.sent = if part is Head(_) { 1UL } else { self.sent + 1UL }
  self.replies[call](Data(self.sent, part)) |> ignore
  self.tick()
}

///|
test "progress counts one request for two nodes, tells readers every 100 ms, and ends with it" {
  let f = fixture()
  let mut runs = 0
  f.root
  .scope()
  .effect(() => {
    f.pictures.progress(address) |> ignore
    runs += 1
  })
  f.view(2UL, address) |> ignore
  f.view(3UL, address) |> ignore
  assert_eq(f.seen(), None)
  f.tick(count=3)
  assert_eq((f.calls.length(), f.seen(), runs), (1, None, 1))
  f.send(1, Head(200, [("Content-Length", "33")]))
  assert_eq((f.seen(), runs), (Some((0, Some(33))), 2))
  for i in 0..<8 {
    f.send(1, Chunk(png[i * 4:i * 4 + 4].to_owned()))
  }
  // 180 ms after the head: one more look, and the next is held back.
  assert_eq((f.seen(), runs), (Some((20, Some(33))), 3))
  f.tick(count=6)
  assert_eq((f.seen(), runs), (Some((32, Some(33))), 4))
  f.send(1, Chunk(png[32:].to_owned()))
  f.replies[1](End(Ok(()))) |> ignore
  f.tick()
  assert_eq(f.seen(), None)
  let after = runs
  f.tick(count=20)
  assert_eq(runs, after)
}

///|
test "progress has no total for unknown, unpacked, false and absurd lengths" {
  let f = fixture()
  f.view(2UL, address) |> ignore
  f.tick(count=3)
  let mut call = 1
  for
    headers in [
      [],
      [("Content-Length", "20"), ("Content-Encoding", "gzip")],
      [("Content-Length", "3")],
      [("Content-Length", "-7")],
      [("Content-Length", "99999999999999999999")],
    ] {
    f.send(call, Head(200, headers))
    f.send(call, Chunk(b"abcd"))
    f.tick(count=6)
    assert_eq(f.seen(), Some((4, None)))
    f.replies[call](End(Ok(()))) |> ignore
    f.tick()
    f.pictures.retry(address)
    f.tick(count=4)
    call += 1
  }
}

///|
test "progress starts again after an error and leaves out the wait, redirects and error pages" {
  let f = fixture()
  f.view(2UL, address) |> ignore
  f.tick(count=3)
  f.send(1, Head(200, [("Content-Length", "33")]))
  f.send(1, Chunk(png[:20].to_owned()))
  f.tick(count=6)
  assert_eq(f.seen(), Some((20, Some(33))))
  f.replies[1](End(Err(Network))) |> ignore
  f.tick()
  assert_eq(f.seen(), None)
  f.tick(count=15)
  assert_eq(f.calls.length(), 2)
  f.send(2, Head(200, [("Content-Length", "33")]))
  assert_eq(f.seen(), Some((0, Some(33))))
  f.replies[2](End(Err(Network))) |> ignore
  f.tick(count=30)
  f.send(3, Head(302, [("Content-Length", "9")]))
  f.send(3, Chunk(b"elsewhere"))
  assert_eq(f.seen(), None)
}

///|
test "progress stays silent for the disk and goes with the last node" {
  let f = fixture(disk={
    read: (url, _, finish) => {
      finish(
        if url == address {
          Some({ data: png, tag: "", modified: "", control: "max-age=9", })
        } else {
          None
        },
        0,
      )
    },
    write: (_, _) => (),
  })
  let mut runs = 0
  f.root
  .scope()
  .effect(() => {
    f.pictures.progress(address) |> ignore
    runs += 1
  })
  f.view(2UL, address) |> ignore
  f.tick(count=5)
  assert_eq(runs, 1)
  let (view, _) = f.view(3UL, address + "2")
  f.tick(count=3)
  f.send(1, Head(200, []))
  assert_eq(f.seen(url=address + "2"), Some((0, None)))
  view.dispose()
  assert_eq(f.seen(url=address + "2"), None)
}

///|
test "a prefetch answers once: ready, failed with the reason, or given up" {
  let f = fixture()
  let said = []
  let ask = (name, url) => {
    f.pictures.prefetch_then(url, end => said.push((name, end)))
  }
  let stop = ask("first", address)
  f.view(2UL, address) |> ignore
  let joined = ask("joined", address)
  f.tick(count=3)
  let quit = ask("quit", address)
  quit()
  quit()
  assert_eq(said, [])
  f.tick(count=2)
  assert_eq(said, [("quit", @picture.GivenUp)])
  said.clear()
  assert_eq(f.stops, [])
  f.respond(200, bytes=png)
  assert_eq(said, [("first", @picture.Ready), ("joined", Ready)])
  stop()
  joined()
  said.clear()
  ask("again", address) |> ignore
  f.tick(count=2)
  assert_eq(said, [("again", @picture.Ready)])
  assert_eq(f.calls.length(), 1)
  said.clear()
  ask("missing", address + "2") |> ignore
  f.tick(count=3)
  f.respond(404)
  ask("refused", "file:///etc/hosts") |> ignore
  f.tick(count=2)
  assert_eq(said, [
    ("missing", @picture.Failed("HTTP 404")),
    ("refused", Failed("Picture URL unavailable")),
  ])
}

///|
test "a full queue, an old failure and a reload answer too" {
  let f = fixture()
  let said = []
  let (_, state) = f.view(2UL, address)
  f.tick(count=3)
  f.respond(404)
  assert_true(state() is Failed(_))
  let ask = url => {
    f.pictures.prefetch_then(url, end => said.push(end)) |> ignore
  }
  ask(address)
  f.tick(count=2)
  assert_eq(said, [@picture.Failed("Picture failed before")])
  said.clear()
  for i in 0..<32 {
    f.pictures.prefetch(address + i.to_string()) |> ignore
  }
  ask(address + "full")
  f.tick(count=2)
  assert_eq(said, [@picture.Failed("Picture queue full")])
  said.clear()
  ask(address + "0")
  f.pictures.retry(address + "0")
  f.tick(count=2)
  assert_eq(said, [@picture.GivenUp])
}

///|
test "an owner that goes away gives up its prefetches, and an answer may ask again" {
  let f = fixture()
  let said = []
  f.pictures.prefetch_then(address, end => {
    said.push(end)
    f.pictures.prefetch_then(address, end => said.push(end)) |> ignore
  })
  |> ignore
  f.tick(count=3)
  f.respond(404)
  assert_eq(said, [@picture.Failed("HTTP 404")])
  f.tick(count=3)
  assert_eq(f.calls.length(), 2)
  f.root.scope().dispose()
  assert_eq(said, [@picture.Failed("HTTP 404"), GivenUp])
  f.pictures.prefetch_then(address, end => said.push(end))()
  assert_eq(said[2:].to_owned(), [@picture.GivenUp])
}

///|
test "measure reads the size once from the shared request, without decoding or showing" {
  let f = fixture()
  let said = []
  let ask = url => f.pictures.measure(url, size => said.push(size))
  ask(address) |> ignore
  ask(address) |> ignore
  let stop = ask(address)
  stop()
  f.tick(count=4)
  assert_eq(f.calls.length(), 1)
  assert_eq(said.length(), 0)
  f.respond(200, bytes=png)
  assert_eq(said.length(), 2)
  assert_true(said[0] is Ok({ width_px: 8, height_px: 4, frames: 1, }))
  // Only the file is kept: no surface was made.
  assert_eq(f.driver.image_cache().used_bytes(), png.length().to_int64())
  let (_, state) = f.view(2UL, address)
  f.tick(count=4)
  assert_true(state() is Shown(_))
  ask(address) |> ignore
  f.tick(count=4)
  assert_eq((said.length(), f.calls.length()), (3, 1))
}

///|
test "measure asks the decoder where the header is silent, and says why it failed" {
  let f = fixture()
  let said = []
  let ask = url => f.pictures.measure(url, size => said.push(size)) |> ignore
  // An eXIf chunk may turn the picture.
  let turned = png[:33].to_owned() +
    b"\x00\x00\x00\x00eXIf\x00\x00\x00\x00" +
    b"\x00\x00\x00\x00IEND"
  assert_eq(@engine.read_image_header(turned).orientation, 0)
  ask(address)
  f.tick(count=3)
  f.respond(200, bytes=turned)
  assert_true(said[:] is [Ok({ width_px: 8, height_px: 4, .. })])
  said.clear()
  ask(address + "2")
  f.tick(count=3)
  f.respond(404)
  ask("file:///etc/hosts")
  f.tick(count=4)
  assert_true(
    said[:]
    is [Err(NotLoaded("HTTP 404")), Err(NotLoaded("Picture URL unavailable"))],
  )
  ask(address + "3")
  f.tick(count=3)
  f.root.scope().dispose()
  assert_eq(said.length(), 2)
  assert_eq(f.stops.last(), Some(3))
}

///|
test "the end of one address does not show the bytes of another early" {
  let f = fixture(capacity=2)
  let other = address + "2"
  let seen = []
  f.root
  .scope()
  .effect(() => {
    if f.pictures.progress(address) is Some(p) &&
      seen.last() != Some(p.bytes.to_int()) {
      seen.push(p.bytes.to_int())
    }
  })
  let (_, _) = f.view(2UL, address)
  let (_, _) = f.view(3UL, other)
  f.tick(count=3)
  f.send(1, Head(200, []))
  f.sent = 0UL
  f.send(2, Head(200, []))
  f.sent = 1UL
  f.send(1, Chunk(b"abcd"))
  f.replies[2](End(Ok(()))) |> ignore
  f.tick()
  assert_eq(f.seen(url=other), None)
  assert_eq(seen, [0])
  f.tick(count=6)
  assert_eq(seen, [0, 4])
}

///|
test "a view that goes leaves a new request of its address in the queue" {
  let f = fixture()
  let said = []
  let (old, _) = f.view(2UL, address)
  f.tick(count=3)
  assert_eq(f.calls.length(), 1)
  let ask = name => {
    f.pictures.prefetch_then(address, end => said.push((name, end))) |> ignore
  }
  ask("old")
  f.driver.image_cache().remove("url:" + address)
  ask("new")
  old.dispose()
  f.tick(count=4)
  f.respond(200, bytes=png)
  assert_eq(said, [("old", @picture.GivenUp), ("new", Ready)])
}
