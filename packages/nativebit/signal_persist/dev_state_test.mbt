///|
fn dev_state_frame(d : @signal.SceneDriver, ms : UInt64) -> Unit {
  d.set_frame_time(ms)
  let out = d.begin_frame(
    400.0,
    400.0,
    1.0,
    @nb.Color::rgb(0, 0, 0),
    @engine.DeterministicMetricsShaper::new(),
  )
  if out is Staged(_) {
    d.on_submit_result(Accepted)
  }
}

///|
test "dev state loads once, compares at most every 500 ms, and stays off without a store" {
  let d = @signal.SceneDriver::new(
    @signal.Graph::new(),
    viewport_w=400.0,
    viewport_h=400.0,
  )
  d.mount_root(1UL).unwrap() |> ignore
  let calls = Ref(0)
  let loaded = Ref(0)
  let text = Ref("one")
  // Without a store nothing is called, however many frames run.
  @signal_persist.provide_dev_state(None)
  @signal_persist.keep_dev_state(
    d,
    () => {
      calls.val += 1
      text.val
    },
    _ => loaded.val += 1,
  )
  for i in 0..<100 {
    dev_state_frame(d, 1000UL + i.to_uint64() * 16UL)
  }
  assert_eq(calls.val, 0)
  assert_eq(loaded.val, 0)
  // With a store provided before the first frame (as the platform
  // entries do) the saved text loads once; save is compared on the
  // 500 ms ticks only: 100 frames of 16 ms see at most four calls.
  let d2 = @signal.SceneDriver::new(
    @signal.Graph::new(),
    viewport_w=400.0,
    viewport_h=400.0,
  )
  d2.mount_root(1UL).unwrap() |> ignore
  let store = @store.fake()
  store.set("dev-state", "saved") catch {
    _ => ()
  }
  @signal_persist.provide_dev_state(Some(store))
  @signal_persist.keep_dev_state(
    d2,
    () => {
      calls.val += 1
      text.val
    },
    _ => loaded.val += 1,
  )
  for i in 100..<200 {
    dev_state_frame(d2, 1000UL + i.to_uint64() * 16UL)
  }
  assert_eq(loaded.val, 1)
  assert_true(calls.val >= 1 && calls.val <= 4)
  let kept = store.get("dev-state") catch { _ => None }
  assert_eq(kept, Some("one"))
  @signal_persist.provide_dev_state(None)
}

///|
test "without a store the first tick leaves no pending deadline" {
  let d = @signal.SceneDriver::new(
    @signal.Graph::new(),
    viewport_w=400.0,
    viewport_h=400.0,
  )
  d.mount_root(1UL).unwrap() |> ignore
  @signal_persist.provide_dev_state(None)
  @signal_persist.keep_dev_state(d, () => "x", _ => ())
  dev_state_frame(d, 1000UL)
  dev_state_frame(d, 1016UL)
  assert_true(d.work_wait_ms(1016UL, -1) < 0)
  let d2 = @signal.SceneDriver::new(
    @signal.Graph::new(),
    viewport_w=400.0,
    viewport_h=400.0,
  )
  d2.mount_root(1UL).unwrap() |> ignore
  let store = @store.fake()
  @signal_persist.provide_dev_state(Some(store))
  @signal_persist.keep_dev_state(d2, () => "x", _ => ())
  dev_state_frame(d2, 1000UL)
  dev_state_frame(d2, 1016UL)
  let wait = d2.work_wait_ms(1016UL, -1)
  assert_true(wait >= 0 && wait <= 500)
  @signal_persist.provide_dev_state(None)
}
