///|
test "P7.16 macOS peers isolate sends and close and reopen independently" {
  guard @env.get_env_var("NATIVEBIT_TEST_PEERS") is Some("1") else { return }
  let peers = @pair.Peers::new(platform="macos")
  let closed_a : Array[Int32] = []
  let closed_b : Array[Int32] = []
  let closed_c : Array[Int32] = []
  let mut opened = None
  let mut replacement = None
  let mut outside_callback = None
  let mut retained : @signal_desktop.SignalWindowManager? = None
  @host.run_signal_windows(
    fn(manager) raise {
      retained = Some(manager)
      let mut b = 0U
      let a = peers.open(manager, true, on_close_done=() => {
        closed_a.push(peers.app(b).map(p => p.received()).unwrap_or(-1))
        // A teardown runs outside any turn: it may neither close nor open a window.
        let opened_outside = try
          manager.open(() => {
            @pair.PeerApp::new(left=true, platform="macos").host()
          })
        catch {
          _ => false
        } noraise {
          _ => true
        }
        outside_callback = Some((manager.close(b), opened_outside))
      })
      b = peers.open(manager, false, on_close_done=() => closed_b.push(1))
      opened = Some((a, b))
      assert_true(a != b)
      assert_true(peers.send(manager, a))
      peers.route(manager)
      assert_eq(peers.app(b).map(p => p.received()), Some(1))
      assert_eq(peers.app(a).map(p => p.received()), Some(0))
    },
    on_turn=fn(manager) raise {
      let (a, b) = opened.unwrap()
      match replacement {
        Some(c) => {
          assert_eq(outside_callback, Some((false, false)))
          assert_eq(closed_a, [1])
          assert_eq(peers.app(c).map(p => p.received()), Some(0))
          assert_true(manager.close(b))
          assert_true(manager.close(c))
          assert_eq(manager.ids(), [])
        }
        None => {
          assert_eq(outside_callback, None)
          let ids = manager.ids()
          assert_eq(ids, [a, b])
          assert_true(peers.send(manager, b))
          peers.route(manager)
          assert_eq(peers.app(a).map(p => p.received()), Some(1))
          assert_true(manager.close(a))
          assert_eq(manager.ids(), [b])
          assert_eq(closed_a, [])
          let c = peers.open(manager, true, on_close_done=() => closed_c.push(1))
          assert_true(c != a && c != b)
          assert_false(peers.send(manager, a))
          assert_false(manager.close(a))
          replacement = Some(c)
        }
      }
    },
  )
  assert_eq(closed_a, [1])
  assert_eq(closed_b, [1])
  assert_eq(closed_c, [1])
  let manager = retained.unwrap()
  let (_, b) = opened.unwrap()
  assert_eq(manager.ids(), [])
  assert_false(manager.close(b))
}

///|
suberror P716SetupError {
  P716SetupFailed
}

///|
test "P7.16 macOS peers close exactly once when setup raises" {
  guard @env.get_env_var("NATIVEBIT_TEST_PEERS") is Some("1") else { return }
  let peers = @pair.Peers::new(platform="macos")
  let closed_a : Array[Int32] = []
  let closed_b : Array[Int32] = []
  let setup_failed = try {
    @host.run_signal_windows(fn(manager) raise {
      let a = peers.open(manager, true, on_close_done=() => closed_a.push(1))
      peers.open(manager, false, on_close_done=() => closed_b.push(1)) |> ignore
      assert_true(peers.send(manager, a))
      raise P716SetupFailed
    })
    false
  } catch {
    P716SetupFailed => true
    err => raise err
  }
  assert_true(setup_failed)
  assert_eq(closed_a, [1])
  assert_eq(closed_b, [1])
}
