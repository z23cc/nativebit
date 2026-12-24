///|
test "WebSocket callbacks retire once on cancel, close, dispose and reentrant send" {
  for trigger in 0..<2 {
    for action in 0..<4 {
      let scene = @signal.SceneDriver::new(@signal.Graph::new())
      scene.mount_root(1UL).unwrap() |> ignore
      let life = scene.root_scope().child()
      let work = @signal_work.FrameWork::install(scene).unwrap()
      let mut next = 0
      let feed = [(3, b"chat"), (1, b"x"), (1000, b"ok"), (1, b"late")]
      let log = []
      let fake : @http.SocketPort = (_, _, _, _) => {
        Ok({
          take: () => {
            next += 1
            Some(feed[next - 1])
          },
          control: (k, _) => {
            log.push(k)
            0
          },
        })
      }
      let mut live : @http.Socket? = None
      let mut events = 0
      let mut ends = 0
      let s = @http.connect(
        fake,
        work,
        life,
        "ws://127.0.0.1/",
        e => {
          if ends != 0 {
            abort("late callback")
          }
          let s = live.unwrap()
          if e is End(_) {
            ends += 1
            s.cancel()
            return
          }
          events += 1
          if events == trigger + 1 {
            match action {
              0 => s.cancel()
              1 => s.close().unwrap()
              2 => life.dispose()
              _ => s.send(Text("ok")).unwrap()
            }
          }
        },
        protocols=["chat"],
      ).unwrap()
      live = Some(s)
      for i in 1..<8 {
        scene.set_frame_time(i.to_uint64())
        scene.frame(@engine.DeterministicMetricsShaper::new()) |> ignore
      }
      s.cancel()
      assert_eq(ends, 1)
      assert_eq(log.filter(k => k == -1).length(), 1)
      assert_true(s.send(Binary(b"")) is Err(Closed))
      if action == 3 {
        assert_true(log.contains(1))
      }
      if action == 1 {
        assert_true(log.contains(1000))
      }
    }
  }
}

///|
test "WebSocket validates requests before opening" {
  let scene = @signal.SceneDriver::new(@signal.Graph::new())
  scene.mount_root(1UL).unwrap() |> ignore
  let work = @signal_work.FrameWork::install(scene).unwrap()
  let port : @http.SocketPort = (_, _, _, _) => abort("unexpected open")
  let scope = scene.root_scope()
  for url in ["http://x", "ws:///", "wss://u:p@host/", "ws://x#fragment"] {
    assert_true(@http.connect(port, work, scope, url, _ => ()) is Err(Invalid))
  }
  for protocols in [["p", "p"], ["a,b"], [""]] {
    assert_true(
      @http.connect(port, work, scope, "ws://x", _ => (), protocols~)
      is Err(Invalid),
    )
  }
  assert_true(
    @http.connect(port, work, scope, "ws://x", _ => (), headers=[
      ("Cookie", "x"),
    ])
    is Err(Invalid),
  )
}

///|
test "WebSocket reports invalid text and never publishes a prefix" {
  let scene = @signal.SceneDriver::new(@signal.Graph::new())
  scene.mount_root(1UL).unwrap() |> ignore
  let work = @signal_work.FrameWork::install(scene).unwrap()
  let mut n = 0
  let port : @http.SocketPort = (_, limit, pending, timeout) => {
    if limit != 8388608 || pending != 8388608 || timeout != 30000 {
      abort("unexpected defaults")
    }
    Ok({
      take: () => {
        n += 1
        Some(if n == 1 { (3, b"") } else { (1, b"prefix\xff") })
      },
      control: (_, _) => 0,
    })
  }
  let mut failed = false
  @http.connect(port, work, scene.root_scope(), "ws://127.0.0.1/", e => {
    match e {
      Open(None) => ()
      End(Err(Protocol)) => failed = true
      _ => abort("invalid text delivered")
    }
  }).unwrap()
  |> ignore
  scene.set_frame_time(1UL)
  scene.frame(@engine.DeterministicMetricsShaper::new()) |> ignore
  assert_true(failed)
}
