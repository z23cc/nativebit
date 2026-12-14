///|
fn p716_window_app() -> @element.App[Int32, Int32] {
  {
    update: (state, delta) => state + delta,
    view: state => @element.div().child(@element.text(state.to_string())),
    on_host: _ => None,
  }
}

///|
test "P7.16 macOS peers isolate posts and close and reopen independently" {
  guard @env.get_env_var("NATIVEBIT_TEST_PEERS") is Some("1") else { return }
  let closed_a : Array[Int32] = []
  let closed_b : Array[Int32] = []
  let closed_c : Array[Int32] = []
  let mut opened = None
  let mut replacement = None
  let mut outside_callback = None
  let mut retained = None
  @macos_host.run_windows(
    p716_window_app(),
    fn(manager) raise {
      retained = Some(manager)
      let a = manager.open(10, title="Peer A", width=240, height=160, on_close=state => {
        closed_a.push(state)
      })
      // Keep the loop waking across turns even if neither peer has OS input.
      let source : @element.WindowSource[Int32, Int32] = @element.WindowSource::new(_ => {
          if outside_callback is None {
            outside_callback = Some((manager.post(a, 99), manager.close(a)))
          }
          Waiting
        },
      )
      let b = manager.open(
        100,
        title="Peer B",
        width=240,
        height=160,
        source~,
        on_close=state => closed_b.push(state),
      )
      opened = Some((a, b))
      assert_true(a != b)
      assert_true(manager.post(a, 1))
      assert_eq(manager.state(a), Some(11))
      assert_eq(manager.state(b), Some(100))
    },
    on_turn=fn(manager) raise {
      let (a, b) = opened.unwrap()
      if replacement is Some(c) {
        assert_eq(manager.state(b), Some(120))
        assert_eq(manager.state(c), Some(1000))
        assert_true(manager.close(b))
        assert_true(manager.close(c))
        assert_eq(manager.ids(), [])
      } else {
        assert_eq(outside_callback, Some((false, false)))
        let ids = manager.ids()
        assert_eq(ids.length(), 2)
        assert_true(ids.contains(a))
        assert_true(ids.contains(b))
        assert_true(manager.post(b, 20))
        assert_eq(manager.state(b), Some(120))
        assert_eq(manager.state(a), Some(11))
        assert_true(manager.close(a))
        assert_eq(manager.ids(), [b])
        assert_eq(manager.state(a), None)
        assert_eq(closed_a, [])
        let c = manager.open(1000, title="Peer C", width=240, height=160, on_close=state => {
          closed_c.push(state)
        })
        assert_true(c != a && c != b)
        assert_false(manager.post(a, 99))
        assert_false(manager.close(a))
        replacement = Some(c)
      }
    },
  )
  assert_eq(closed_a, [11])
  assert_eq(closed_b, [120])
  assert_eq(closed_c, [1000])
  let manager = retained.unwrap()
  let (_, b) = opened.unwrap()
  assert_false(manager.post(b, 99))
  assert_false(manager.close(b))
}

///|
suberror P716SetupError {
  P716SetupFailed
}

///|
test "P7.16 macOS peers close exactly once when setup raises" {
  guard @env.get_env_var("NATIVEBIT_TEST_PEERS") is Some("1") else { return }
  let closed_a : Array[Int32] = []
  let closed_b : Array[Int32] = []
  let setup_failed = try {
    @macos_host.run_windows(p716_window_app(), fn(manager) raise {
      let a = manager.open(10, title="Setup A", width=240, height=160, on_close=state => {
        closed_a.push(state)
      })
      let _ = manager.open(100, title="Setup B", width=240, height=160, on_close=state => {
        closed_b.push(state)
      })
      assert_true(manager.post(a, 1))
      raise P716SetupFailed
    })
    false
  } catch {
    P716SetupFailed => true
    err => raise err
  }
  assert_true(setup_failed)
  assert_eq(closed_a, [11])
  assert_eq(closed_b, [100])
}
