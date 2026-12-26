///|
fn dev_state_run(
  dir : String,
  text : Ref[String],
  loaded : Ref[String?],
) -> Unit raise {
  let d = @signal.SceneDriver::new(
    @signal.Graph::new(),
    viewport_w=400.0,
    viewport_h=400.0,
  )
  d.mount_root(1UL).unwrap() |> ignore
  @signal_persist.provide_dev_state(Some(@store.open(dir)))
  @signal_persist.keep_dev_state(d, () => text.val, s => loaded.val = Some(s))
  for i in 0..<40 {
    d.set_frame_time(1000UL + i.to_uint64() * 50UL)
    d.frame(
      @engine.DeterministicMetricsShaper::new(),
      viewport_w=400.0,
      viewport_h=400.0,
      clear_color=@nb.Color::rgb(0, 0, 0),
    )
    |> ignore
  }
  @signal_persist.provide_dev_state(None)
  d.root_scope().dispose()
}

///|
async test "dev state survives a restart on the real file store" {
  let dir = @fs.tmpdir(prefix="nb-test-dev-state")
  defer @fs.remove(dir, recursive=true)
  let loaded : Ref[String?] = Ref(None)
  dev_state_run(dir, Ref("7"), loaded)
  assert_eq(loaded.val, None)
  dev_state_run(dir, Ref("0"), loaded)
  assert_eq(loaded.val, Some("7"))
}
