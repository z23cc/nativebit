///|
priv struct Scenario {
  client : @updates.Client
  calls : Array[@http.Call]
  events : Array[(@http.Update) -> Unit]
  bytes : Array[Bytes]
  stopped : Array[Int32]
  removed : Array[Int32]
  done : Array[(Result[@updates.Package, @updates.Failure]) -> Unit]
  scope : @signal.Scope
}

///|
fn scenario(
  prepare? : (@updates.Offer, Bool) -> (Bool) -> Unit,
  floor? : String,
  now~ : () -> Int64 = () => 100L,
  manifest~ : String = valid_manifest,
) -> Scenario {
  let driver = @signal.SceneDriver::new(@signal.Graph::new())
  driver.mount_root(1UL).unwrap() |> ignore
  let scope = driver.root_scope()
  let calls = []
  let events = []
  let bytes = []
  let stopped = []
  let removed = []
  let done = []
  let client = @updates.connect(
    scope,
    {
      pkg: packaged(),
      now,
      rollback: None,
      verify: (_, data, _) => {
        if data == @utf8.encode(manifest) {
          Ok(())
        } else {
          Err(BadSignature)
        }
      },
      send: (_, req, cb) => {
        let n = calls.length()
        calls.push(req)
        events.push(cb)
        Ok(() => stopped.push(n))
      },
      stage: (_, _) => {
        Ok({
          write: data => {
            bytes.push(data)
            true
          },
          finish: f => done.push(f),
          discard: () => removed.push(1),
        })
      },
    },
    prepare?,
    floor?,
  )
  { client, calls, events, bytes, stopped, removed, done, scope, }
}

///|
fn Scenario::offer(
  self : Scenario,
  manifest~ : String = valid_manifest,
) -> Unit {
  self.client.check()
  let push = self.events.last().unwrap()
  push(Data(1UL, Head(200, [])))
  push(Data(2UL, Chunk(Bytes::make(128, 48))))
  push(Data(3UL, Chunk(b"\n" + @utf8.encode(manifest))))
  push(End(Ok(())))
}

///|
test "one feed, bounded chunks, staged identity and scope cleanup" {
  let f = scenario()
  assert_true(f.calls.is_empty() && f.client.state() is Nothing)
  f.offer()
  assert_true(f.client.state() is Available(_))
  f.client.download()
  assert_eq(f.calls.length(), 2)
  for call in f.calls {
    assert_eq(call.headers, [("Accept-Encoding", "identity")])
    assert_eq(call.redirects, 0)
  }
  assert_eq(f.calls[0].max_download, 16384)
  assert_eq(f.calls[1].url, "https://app.test/App_2.10.0.zip")
  assert_eq(f.calls[1].max_download, 10)
  let receive = f.events[1]
  receive(Data(1UL, Head(200, [])))
  receive(Data(2UL, Chunk(b"1234")))
  assert_true(f.client.state() is Downloading(4, 10))
  receive(Data(3UL, Chunk(b"567890")))
  receive(End(Ok(())))
  assert_eq(f.bytes, [b"1234", b"567890"])
  assert_true(f.client.state() is Downloading(10, 10))
  f.done[0](Ok(next_package()))
  assert_true(f.client.state() is Ready(_))
  assert_true(f.removed.is_empty())
  f.scope.dispose()
  assert_eq(f.removed, [1])
}

///|
test "cancel and replacement invalidate even late verification" {
  let f = scenario()
  defer f.scope.dispose()
  f.offer()
  f.client.download()
  f.client.cancel()
  f.events[1](Data(1UL, Head(200, [])))
  f.events[1](Data(2UL, Chunk(b"ignored")))
  assert_true(f.bytes.is_empty() && f.client.state() is Nothing)
  assert_eq(f.stopped, [0, 1])
  f.offer()
  f.client.download()
  let emit = f.events[3]
  emit(Data(1UL, Head(200, [])))
  emit(Data(2UL, Chunk(b"1234567890")))
  emit(End(Ok(())))
  f.client.check()
  f.done[0](Err(Integrity))
  assert_true(f.client.state() is Checking)
  assert_eq(f.removed, [1, 1])
  f.events[4](Data(1UL, Head(200, [("Content-Encoding", "gzip")])))
  assert_true(f.client.state() is Failed(Response))
}

///|
test "short, overlong and foreign package fail closed" {
  for n in [9, 10, 11] {
    let f = scenario()
    defer f.scope.dispose()
    f.offer()
    f.client.download()
    let emit = f.events[1]
    emit(Data(1UL, Head(200, [])))
    emit(Data(2UL, Chunk(Bytes::make(n, 0))))
    emit(End(Ok(())))
    if n == 10 {
      f.done[0](Ok(packaged()))
      assert_true(f.client.state() is Failed(WrongApp))
    } else {
      assert_true(f.client.state() is Failed(Integrity))
    }
    assert_eq(f.removed, [1])
  }
}

///|
test "scheduled installs honor expiry, disposal at teardown, cancellation and abnormal exit" {
  for mode in ["quit", "restart", "cancel", "abort", "expired"] {
    let actions = []
    let mut now = 100L
    let manifest = valid_manifest.replace(old="}", new=",\"expires\":101}")
    let f = scenario(
      prepare=(_, restart) => accepted => actions.push((restart, accepted)),
      now=() => now,
      manifest~,
    )
    f.offer(manifest~)
    f.client.download()
    let push = f.events[1]
    push(Data(1UL, Head(200, [])))
    push(Data(2UL, Chunk(b"1234567890")))
    push(End(Ok(())))
    f.done[0](Ok(next_package()))
    assert_true(f.client.state() is Ready(_))
    @signal_desktop.drive(
      m => {
        if mode == "restart" {
          assert_true(f.client.install_and_restart(m))
        } else {
          assert_true(f.client.install_on_quit(m))
        }
        assert_false(f.client.install_on_quit(m))
        if mode == "cancel" {
          f.client.cancel()
        }
        if mode == "expired" {
          now = 101L
        }
        f.scope.dispose()
        if mode == "abort" {
          fail("forced abort")
        }
      },
      create=_ => abort("unexpected window"),
      poll=(_, _) => abort("unexpected poll"),
      ack=_ => (),
      cancel_quit=_ => abort("unexpected token"),
    ) catch {
      e => if mode != "abort" { raise e }
    }
    assert_eq(actions, [
      (
        mode == "restart",
        mode == "quit" || mode == "restart" || mode == "expired",
      ),
    ])
  }
}

///|
test "persisted rollback suppresses an otherwise valid offer" {
  let f = scenario(floor="2.11.0")
  defer f.scope.dispose()
  f.offer()
  assert_true(f.client.state() is Nothing)
}

///|
fn next_package() -> @updates.Package {
  @updates.Package::read(
    b"{\"identifier\":\"dev.app\",\"version\":\"2.10.0\",\"feed\":\"https://app.test/v2\",\"target\":\"macos-arm64\",\"publicKey\":\"0400000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000\"}",
  ).unwrap()
}
