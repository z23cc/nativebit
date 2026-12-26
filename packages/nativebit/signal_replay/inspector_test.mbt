///|
priv struct InspectorApp {
  driver : @signal.SceneDriver
}

///|
impl @runtime_abi.BundlePort for InspectorApp with fn load(_, _) {
  0
}

///|
impl @runtime_abi.BundlePort for InspectorApp with fn mount(self, _, _) {
  guard self.driver.root() is Some(root) else { return -1 }
  let label = @signal.NodeHandle::text(
    root.scope(),
    self.driver.scene(),
    4294967297UL,
    "private label",
    layout=@engine.LayoutStyle::default().with_w(Pt(120.0)).with_h(Pt(32.0)),
  )
  guard root.append(label) else { return -1 }
  // Make the presented bounds distinct from layout bounds.
  guard self.driver
    .scene()
    .set_node_transform(
      label.id(),
      {
        ..@engine.TransformStyle::default(),
        translate_x_pt: 24.5,
        translate_y_pt: 8.0,
      },
      [],
    ) else {
    return -1
  }
  0
}

///|
impl @runtime_abi.BundlePort for InspectorApp with fn dispatch(_, _, _, _) {
  0
}

///|
impl @runtime_abi.BundlePort for InspectorApp with fn flush(_) {
  0
}

///|
impl @runtime_abi.BundlePort for InspectorApp with fn drain(_, _) {
  0
}

///|
impl @runtime_abi.BundlePort for InspectorApp with fn dispose(_, _) {
  0
}

///|
impl @runtime_abi.BundlePort for InspectorApp with fn close(_) {
  0
}

///|
fn inspector_replay() -> (
  @signal_replay.SignalReplay,
  @signal_replay.AgentCursor,
) raise {
  let driver = @signal.SceneDriver::new(@signal.Graph::new())
  let host = @runtime_abi.RuntimeHost::new(
    driver,
    @runtime_abi.HostConfig::new(contract_version="inspector@1", root_key=99UL),
  )
  let app : InspectorApp = { driver, }
  assert_eq(host.load_static(app), 0)
  let replay = @signal_replay.SignalReplay::new(
    host,
    @engine.DeterministicMetricsShaper::new(),
    width_pt=320.0,
    height_pt=200.0,
    scale=2.0,
  )
  assert_true(@signal.WorkbenchExt::new(driver).install())
  assert_true(replay.enable_extended_packets(0U))
  (replay, @signal_replay.AgentCursor::new())
}

///|
test "inspector flushes once and both queries reject empty and stale scenes" {
  let (replay, cursor) = inspector_replay()
  let send = line => @signal_replay.eval_agent_line(replay, cursor, line)
  assert_eq(send("query inspector"), "err no_accepted_frame")
  assert_eq(send("query pick 130 10"), "err no_accepted_frame")
  assert_eq(send("frame 1000 accepted"), "ok")
  let scene = replay.signal_host().host().driver().scene()
  let nodes = scene.live_node_count() + 3 // stack, main and label
  let summary = "ok frame=1 nodes=\{nodes} hits=2 layers=1 springs=0 hard=0 warn=0"
  assert_eq(send("query inspector"), summary)
  assert_false(cursor.has_open_frame())
  assert_eq(send("query inspector"), summary)
  assert_eq(cursor.executed_frames(), 1)
  assert_eq(replay.submits(), 1)

  assert_true(scene.set_text(scene.find_unique_by_key(4294967297UL), "changed"))
  assert_eq(send("frame 2000 retry"), "ok")
  assert_eq(send("query pick 130 10"), "err stale_scene")
  assert_eq(send("query inspector"), "err stale_scene")
  assert_eq(cursor.executed_frames(), 2)
  assert_eq(replay.submits(), 2)
}

///|
test "pick flushes once and returns only identity and presented geometry" {
  let (replay, cursor) = inspector_replay()
  let send = line => @signal_replay.eval_agent_line(replay, cursor, line)
  assert_eq(send("frame 1000 accepted"), "ok")
  // This point is outside the label's layout rect, inside its translated rect.
  let first = send("query pick +1.3e2 100E-1")
  let driver = replay.signal_host().host().driver()
  let label = driver.scene().find_unique_by_key(4294967297UL)
  let main = driver.root().unwrap().id()
  let hit = "ok frame=1 pick=\{label.idx}:\{label.gen} key=4294967297 rect=24.5,8,120,32"
  assert_eq(first, hit)
  assert_false(cursor.has_open_frame())
  assert_eq(send("query pick 130 10"), hit)
  assert_eq(
    send("query pick 2 2"),
    "ok frame=1 pick=\{main.idx}:\{main.gen} key=99 rect=0,0,320,200",
  )
  assert_eq(send("query pick -0.5 10"), "ok frame=1 pick=none")
  assert_eq(cursor.executed_frames(), 1)
  assert_eq(replay.submits(), 1)
}

///|
test "inspector and pick reject malformed queries before flushing" {
  let (replay, cursor) = inspector_replay()
  let send = line => @signal_replay.eval_agent_line(replay, cursor, line)
  assert_eq(send("frame 1000 accepted"), "ok")
  assert_eq(send("query inspector extra"), "err query_requires_one_target")
  for line in ["query pick", "query pick 1", "query pick 1 2 3"] {
    assert_eq(send(line), "err pick_requires_two_coordinates")
  }
  for
    bad in [
      "NaN", "Infinity", "-inf", "3.5e38", "1e400", "1e+", "--1", "1.2.3", "12px",
      "0x10", "1_0",
    ] {
    assert_eq(send("query pick \{bad} 10"), "err invalid_pick_coordinate")
    assert_eq(send("query pick 130 \{bad}"), "err invalid_pick_coordinate")
  }
  assert_true(cursor.has_open_frame())
  assert_eq(cursor.executed_frames(), 0)
  assert_eq(replay.submits(), 0)
  assert_eq(send("commit"), "ok frame=0 result=accepted")
}

///|
test "pending signal effects make replay inspection stale until acceptance" {
  let (replay, cursor) = inspector_replay()
  let send = line => @signal_replay.eval_agent_line(replay, cursor, line)
  assert_eq(send("frame 1000 accepted"), "ok")
  assert_eq(send("commit"), "ok frame=0 result=accepted")
  let driver = replay.signal_host().host().driver()
  let root = driver.root().unwrap()
  let size = root.scope().signal((14.0 : Float))
  root.bind_layout(() => {
    @engine.LayoutStyle::default().with_w(Pt(size.get())).with_h(Pt(size.get()))
  })
  assert_eq(send("frame 2000 accepted"), "ok")
  assert_true(send("query inspector").has_prefix("ok frame="))
  size.set(100.0)
  assert_true(driver.graph().pending_effects() > 0)
  assert_eq(send("query inspector"), "err stale_scene")
  assert_eq(send("query pick 90 90"), "err stale_scene")
  assert_eq(send("frame 3000 accepted"), "ok")
  assert_eq(send("commit"), "ok frame=2 result=accepted")
  assert_true(send("query pick 90 90").has_prefix("ok frame="))
  assert_true(send("query inspector").has_prefix("ok frame="))
}
