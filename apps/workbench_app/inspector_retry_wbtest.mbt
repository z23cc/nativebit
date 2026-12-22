///|
test "animation-only retry makes replay inspection stale until acceptance" {
  let wb = Workbench::load(
    platform="headless",
    width=1080.0,
    height=700.0,
    host_caps=@engine.host_cap_all,
    icon_port=@engine.DeterministicIconPort::new(),
  )
  let replay = wb_replay(wb, @engine.DeterministicMetricsShaper::new())
  assert_true(replay.enable_extended_packets(@engine.host_cap_all))
  let cursor = @signal_replay.AgentCursor::new()
  let send = line => @signal_replay.eval_agent_line(replay, cursor, line)
  assert_eq(send("frame 1000000 accepted"), "ok")
  assert_eq(send("commit"), "ok frame=0 result=accepted")
  wb.run_command(wb_cmd_toggle_theme)
  assert_eq(send("frame 10000000 accepted"), "ok")
  assert_true(send("query inspector").has_prefix("ok frame="))
  assert_eq(send("frame 26000000 retry"), "ok")
  assert_eq(send("commit"), "ok frame=2 result=retry")
  assert_eq(send("query inspector"), "err stale_scene")
  assert_eq(send("query pick 130 10"), "err stale_scene")
  assert_eq(send("frame 42000000 accepted"), "ok")
  assert_eq(send("commit"), "ok frame=3 result=accepted")
  assert_true(send("query inspector").has_prefix("ok frame="))
  assert_true(send("query pick 130 10").has_prefix("ok frame="))
}
