///|
/// A bundle whose dispatch, drain and flush return codes can be changed
/// between frames. It mounts a clickable box over the whole viewport and a
/// 100 pt wide clipping row (key 91) holding 500 pt of content (key 92).
priv struct ProbeBundle {
  host : @runtime_abi.RuntimeHost
  mut dispatch_rc : Int32
  mut drain_rc : Int32
  mut flush_rc : Int32
  mut dispatches : Int32
}

///|
impl @runtime_abi.BundlePort for ProbeBundle with fn load(_, _) {
  0
}

///|
impl @runtime_abi.BundlePort for ProbeBundle with fn mount(self, scope, root) {
  guard self.host.nb_rt_register_action(scope, root, "touch") > 0 else {
    return -1
  }
  let d = self.host.driver()
  guard d.root() is Some(owner) else { return -1 }
  let row = @signal.NodeHandle::box(owner.scope(), d.scene(), 91UL, layout={
    ..@engine.LayoutStyle::default().with_w(Pt(100.0)).with_h(Pt(60.0)),
    direction: Column,
    overflow: Clip,
  })
  let content = @signal.NodeHandle::box(
    owner.scope(),
    d.scene(),
    92UL,
    layout=@engine.LayoutStyle::default().with_w(Pt(500.0)).with_h(Pt(20.0)),
  )
  if owner.append(row) && row.append(content) {
    0
  } else {
    -1
  }
}

///|
impl @runtime_abi.BundlePort for ProbeBundle with fn dispatch(self, _, _, _) {
  self.dispatches += 1
  self.dispatch_rc
}

///|
impl @runtime_abi.BundlePort for ProbeBundle with fn drain(self, _) {
  self.drain_rc
}

///|
impl @runtime_abi.BundlePort for ProbeBundle with fn flush(self) {
  self.flush_rc
}

///|
impl @runtime_abi.BundlePort for ProbeBundle with fn dispose(_, _) {
  0
}

///|
impl @runtime_abi.BundlePort for ProbeBundle with fn close(_) {
  0
}

///|
fn probe_replay() -> (
  @signal_replay.SignalReplay,
  ProbeBundle,
  @signal_work.FrameWork,
) {
  let host = @runtime_abi.RuntimeHost::new(
    @signal.SceneDriver::new(@signal.Graph::new()),
    @runtime_abi.HostConfig::new(contract_version="stub@1"),
  )
  let work = @signal_work.FrameWork::install(host.driver()).unwrap()
  let bundle : ProbeBundle = {
    host,
    dispatch_rc: 0,
    drain_rc: 0,
    flush_rc: 0,
    dispatches: 0,
  }
  let rc = host.load(
    bundle, "{\"version\":1,\"contract_version\":\"stub@1\",\"templates\":[]}",
  )
  guard rc == 0 else { abort("probe load failed with \{rc}") }
  let replay = @signal_replay.SignalReplay::new(
    host,
    @engine.DeterministicMetricsShaper::new(),
    work~,
  )
  (replay, bundle, work)
}

///|
fn run_lines(
  replay : @signal_replay.SignalReplay,
  cursor : @signal_replay.AgentCursor,
  lines : Array[String],
) -> String {
  let mut last = ""
  for line in lines {
    last = @signal_replay.eval_agent_line(replay, cursor, line)
  }
  last
}

///|
test "a flush refused with ERR_WRITE_GATE_CLOSED after an accepted frame is a packet failure" {
  let (replay, bundle, _) = probe_replay()
  let cursor = @signal_replay.AgentCursor::new()
  assert_eq(
    run_lines(replay, cursor, ["frame 1 accepted", "commit"]),
    "ok frame=0 result=accepted",
  )
  bundle.flush_rc = @runtime_abi.ERR_WRITE_GATE_CLOSED
  assert_eq(
    run_lines(replay, cursor, ["frame 2 accepted", "commit"]),
    "err replay_error: packet_failed(frame=1)",
  )
  assert_eq(
    run_lines(replay, cursor, ["frame 3 retry", "commit"]),
    "err replay_error: packet_failed(frame=1)",
  )
}

///|
test "a failed dispatch or drain in the frame is a packet failure" {
  let (replay, bundle, _) = probe_replay()
  let cursor = @signal_replay.AgentCursor::new()
  ignore(run_lines(replay, cursor, ["frame 1 accepted", "commit"]))
  bundle.dispatch_rc = @runtime_abi.ERR_INVALID_ARG
  assert_eq(
    run_lines(replay, cursor, [
      "frame 2 accepted", "ptr down x=150 y=150 seq=1", "ptr up x=150 y=150 seq=1",
      "commit",
    ]),
    "err replay_error: packet_failed(frame=1)",
  )
  assert_eq(bundle.dispatches, 1)
  bundle.dispatch_rc = 0
  bundle.drain_rc = @runtime_abi.ERR_INVALID_ARG
  assert_eq(
    run_lines(replay, cursor, ["frame 3 accepted", "commit"]),
    "err replay_error: packet_failed(frame=1)",
  )
  bundle.drain_rc = 0
  assert_eq(
    run_lines(replay, cursor, ["frame 4 accepted", "commit"]),
    "ok frame=1 result=idle",
  )
}

///|
test "a frame task that ends the batch leaves the frame idle, not failed" {
  let (replay, _, work) = probe_replay()
  let owner = replay.signal_host().host().driver().root_scope().child()
  assert_true(work.on_frame(owner, () => true, () => owner.dispose()))
  let cursor = @signal_replay.AgentCursor::new()
  assert_eq(
    run_lines(replay, cursor, ["frame 1 accepted", "commit"]),
    "ok frame=0 result=idle",
  )
}

///|
test "scroll_to applies both coordinates after layout" {
  let (replay, _, _) = probe_replay()
  let cursor = @signal_replay.AgentCursor::new()
  ignore(run_lines(replay, cursor, ["frame 1 accepted", "commit"]))
  assert_eq(
    run_lines(replay, cursor, ["frame 2 retry", "scroll_to 91 100 0", "commit"]),
    "ok frame=1 result=retry",
  )
  let scene = replay.signal_host().host().driver().scene()
  assert_eq(scene.scroll_offset_d(scene.find_by_key(91UL)), Some((100.0, 0.0)))
}
