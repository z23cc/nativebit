///|
/// A text field above a log fed by append stream 10 and replace stream 1.
priv struct P25Signal {
  host : @runtime_abi.RuntimeHost
  work : @signal_work.FrameWork
  log : @signal.Signal[String]
  mut buffer : @signal.TextBuffer?
  mut field : @signal.NodeHandle?
}

///|
impl @runtime_abi.BundlePort for P25Signal with fn load(_, _) {
  0
}

///|
impl @runtime_abi.BundlePort for P25Signal with fn mount(self, _, _) {
  let d = self.host.driver()
  guard d.root() is Some(root) else { return -1 }
  root.write_layout({
    ..@engine.LayoutStyle::default().with_w(Pt(400.0)).with_h(Pt(240.0)),
    direction: Column,
    pad_t: 8.0,
    pad_r: 8.0,
    pad_b: 8.0,
    pad_l: 8.0,
    gap: 6.0,
  })
  |> ignore
  let scope = root.scope()
  let buffer = @signal.TextBuffer::new(scope)
  guard d.mount_text_field(
      scope,
      root,
      0x25_0001UL,
      buffer,
      style={ ..@engine.TextStyle::default(), font_size_pt: 14.0, },
      layout={
        ..@engine.LayoutStyle::default().with_w(Pt(300.0)).with_h(Pt(36.0)),
        pad_t: 4.0,
        pad_r: 4.0,
        pad_b: 4.0,
        pad_l: 4.0,
      },
    )
    is Some(field) else {
    return -1
  }
  let log = @signal.NodeHandle::text(
    scope,
    d.scene(),
    0x25_0002UL,
    "",
    style={ ..@engine.TextStyle::default(), font_size_pt: 12.0, },
    layout=@engine.LayoutStyle::default().with_w(Pt(300.0)).with_h(Pt(24.0)),
  )
  guard root.append(log) else { return -1 }
  log.bind_text(() => self.log.get())
  self.buffer = Some(buffer)
  self.field = Some(field)
  0
}

///|
impl @runtime_abi.BundlePort for P25Signal with fn dispatch(_, _, _, _) {
  0
}

///|
impl @runtime_abi.BundlePort for P25Signal with fn flush(_) {
  0
}

///|
impl @runtime_abi.BundlePort for P25Signal with fn drain(_, _) {
  0
}

///|
impl @runtime_abi.BundlePort for P25Signal with fn dispose(_, _) {
  0
}

///|
impl @runtime_abi.BundlePort for P25Signal with fn close(_) {
  0
}

///|
fn P25Signal::text(self : P25Signal) -> String {
  match self.buffer {
    Some(b) => b.text()
    None => ""
  }
}

///|
fn make_p25_signal(
  shaper : @engine.DeterministicMetricsShaper,
) -> (@signal_replay.SignalReplay, P25Signal) {
  let host = @runtime_abi.RuntimeHost::new(
    @signal.SceneDriver::new(@signal.Graph::new()),
    @runtime_abi.HostConfig::new(contract_version="p25@1"),
  )
  let d = host.driver()
  let work = @signal_work.FrameWork::install(d).unwrap()
  let owner = d.root_scope()
  let app : P25Signal = {
    host,
    work,
    log: owner.signal("init"),
    buffer: None,
    field: None,
  }
  let rc = host.load(
    app, "{\"version\":1,\"contract_version\":\"p25@1\",\"templates\":[]}",
  )
  guard rc == 0 else { abort("p25 load failed with \{rc}") }
  let replay = @signal_replay.SignalReplay::new(
    host,
    shaper,
    width_pt=400.0,
    height_pt=240.0,
    scale=2.0,
    work~,
  )
  work
  .bind_append(owner, 10U, batch => {
    if batch.reset {
      app.log.set(batch.text)
    } else {
      app.log.set(app.log.peek() + batch.text)
    }
  })
  .unwrap()
  |> ignore
  work.bind_replace(owner, 1U, text => app.log.set(text)).unwrap() |> ignore
  (replay, app)
}

///|
let p25_script : Array[String] = [
  "# P2.5 multi-frame agent session", "frame 1000000 accepted", "stream_append 10 1 0 \"+s1\"",
  "frame 2000000 accepted", "paste \"World\"", "ptr down x=40 y=24 seq=1", "ptr up x=40 y=24 seq=1",
  "frame 3000000 accepted", "key down code=0 unmod=\"h\" session=1 seq=1 ;; insert text=\"Hello \"",
  "key down code=9 mod=meta unmod=\"v\" session=1 seq=0",
]

///|
fn assert_one_line(s : String) -> Unit raise {
  for i in 0..<s.length() {
    let cu = s.code_unit_at(i).to_int()
    assert_true(cu != 10 && cu != 13)
  }
}

///|
test "p25 agent lines match batch replay and preserve the accepted SVG on Retry" {
  let (batch, batch_app) = make_p25_signal(
    @engine.DeterministicMetricsShaper::new(),
  )
  let results = @signal_replay.replay_script(batch, p25_script.join("\n"))
  assert_eq(results, [Some(Accepted), Some(Accepted), Some(Accepted)])
  let (replay, app) = make_p25_signal(@engine.DeterministicMetricsShaper::new())
  let cursor = @signal_replay.AgentCursor::new()
  let send = (line : String) => {
    let reply = @signal_replay.eval_agent_line(replay, cursor, line)
    assert_one_line(reply)
    reply
  }
  assert_eq(send("query dump"), "err no_accepted_frame")
  assert_eq(send("query svg"), "err no_accepted_frame")
  assert_eq(send("query audit"), no_packet)
  assert_eq(send("frame 1 accepted\r"), "err embedded_cr_or_lf")
  assert_eq(
    send("paste \"x\""),
    "err parse_error: missing_frame_header(line=1)",
  )
  assert_eq(send("query bogus"), "err unknown_query: bogus")
  assert_eq(send("commit extra"), "err unexpected_trailing_token")
  assert_eq(send("query"), "err query_requires_one_target")
  assert_eq(send("query dump svg"), "err query_requires_one_target")
  assert_eq(send("   # only a comment"), "ok")
  let replies = p25_script.map(line => send(line))
  assert_eq(replies, [
    "ok", "ok", "ok", "ok frame=0 result=accepted", "ok", "ok", "ok", "ok frame=1 result=accepted",
    "ok", "ok",
  ])
  let dump = send("query dump")
  assert_true(dump.has_prefix("ok "))
  assert_eq(app.text(), "Hello World")
  assert_eq(app.log.peek(), "init+s1")
  assert_eq(batch_app.log.peek(), "init+s1")
  assert_eq(batch_app.text(), "Hello World")
  assert_eq(
    replay.signal_host().host().driver().scene().dump_tree(),
    batch.signal_host().host().driver().scene().dump_tree(),
  )
  assert_eq(send("query audit"), accepted_audit(3))
  let svg = send("query svg")
  assert_true(svg.has_prefix("ok <svg "))
  assert_true(svg.has_suffix("</svg>"))

  // `paste` after an in-ring event is refused without disturbing the frame.
  assert_eq(send("frame 4000000 retry"), "ok")
  assert_eq(send("stream_replace 1 1 1 \"mutated_retry\""), "ok")
  assert_eq(send("ptr move x=10 y=10"), "ok")
  assert_true(
    send("paste \"late\"").has_prefix("err parse_error: oob_after_in_ring"),
  )
  assert_eq(send("commit"), "ok frame=3 result=retry")
  assert_eq(send("query audit"), stale_audit(3))
  assert_eq(send("query dump"), "err stale_scene")
  assert_eq(send("query svg"), svg)

  // The next Accepted frame clears staleness.
  assert_eq(send("frame 5000000 accepted"), "ok")
  // Frame 4 was refused. Its replacement has its own packet ID.
  assert_eq(send("query audit"), accepted_audit(5))
  assert_eq(app.host.driver().accepted_frames(), 4)
  assert_true(send("query dump").contains("mutated_retry"))
  assert_eq(app.log.peek(), "mutated_retry")
}

///|
test "p25 Signal audits overlay penetration with only the main layer" {
  let (replay, _) = make_p25_signal(@engine.DeterministicMetricsShaper::new())
  assert_eq(@signal_replay.replay_script(replay, "frame 1000 accepted"), [
    Some(Accepted),
  ])
  let rep = replay.audit_last_accepted()
  assert_eq(rep.stale, false)
  assert_eq(rep.hard_count(), 0)
  assert_eq(rep.warn_count(), 0)
  assert_true(replay.signal_host().host().driver().scene().has_layer_stack())
  assert_true(rep.overlay_status is Pass)
}

///|
test "p25 Signal last_accepted_packet is a copy and the agent escapes Unicode line breaks" {
  let (replay, app) = make_p25_signal(@engine.DeterministicMetricsShaper::new())
  ignore(@signal_replay.replay_script(replay, "frame 1000 accepted"))
  // The buffer the window was handed, mutated after the accept.
  match replay.signal_host().host().driver().staged_packet() {
    Some(p) => {
      p[0] = b'X'
      p[1] = b'Z'
    }
    None => fail("no staged packet")
  }
  match replay.last_accepted_packet() {
    Some(copy1) => {
      assert_eq(copy1[0], b'N')
      assert_eq(copy1[1], b'B')
      copy1[0] = b'Y'
    }
    None => fail("missing last_accepted_packet")
  }
  match replay.last_accepted_packet() {
    Some(copy2) => assert_eq(copy2[0], b'N')
    None => fail("missing second copy")
  }
  let rep = replay.audit_last_accepted()
  assert_true(rep.packet_status is Pass)
  assert_eq(rep.hard_count(), 0)
  assert_true(replay.last_accepted_svg() is Some(_))

  app.log.set("a\u{2028}b\u{2029}c\u{85}d\u{0b}e")
  ignore(@signal_replay.replay_script(replay, "frame 2000 accepted"))
  let cursor = @signal_replay.AgentCursor::new()
  let dump = @signal_replay.eval_agent_line(replay, cursor, "query dump")
  assert_true(dump.contains("\\u{2028}"))
  assert_true(dump.contains("\\u{2029}"))
  assert_true(dump.contains("\\u{85}"))
  assert_true(dump.contains("\\u{b}"))
  for ch in dump {
    let cp = ch.to_int()
    assert_true(
      cp > 0x1F && cp != 0x7F && cp != 0x85 && cp != 0x2028 && cp != 0x2029,
    )
  }

  // An oversized key does not wedge the cursor.
  assert_eq(
    @signal_replay.eval_agent_line(replay, cursor, "frame 3000 accepted"),
    "ok",
  )
  let big = StringBuilder()
  for _ in 0..<33000 {
    big.write_char('x')
  }
  let err_big = @signal_replay.eval_agent_line(
    replay,
    cursor,
    "key down code=0 unmod=\"" + big.to_string() + "\"",
  )
  assert_true(err_big.has_prefix("err parse_error: ring_encode_failed"))
  let err_bad_interp = @signal_replay.eval_agent_line(
    replay, cursor, "key down code=0 at=9000 ;; bogus",
  )
  assert_true(err_bad_interp.has_prefix("err parse_error:"))
  assert_eq(
    @signal_replay.eval_agent_line(
      replay, cursor, "key down code=0 at=4000 unmod=\"q\"",
    ),
    "ok",
  )
  assert_true(
    @signal_replay.eval_agent_line(replay, cursor, "commit").has_prefix(
      "ok frame=",
    ),
  )
}

///|
test "p25 backpressure and missing streams leave the cursor ready to resume" {
  let (replay, app) = make_p25_signal(@engine.DeterministicMetricsShaper::new())
  app.work.set_max_append_pending_bytes(18)
  let cursor = @signal_replay.AgentCursor::new()
  let replies = []
  for
    line in [
      "frame 500 accepted", "commit", "frame 1000 accepted", "stream_append 10 1 0 \"A\"",
      "stream_append 10 1 1 \"B\"", "commit", "frame 2000 accepted", "stream_replace 7 1 0 \"x\"",
      "frame 3000 accepted", "commit", "frame 4000 retry", "commit", "query audit",
      "frame 5000 accepted", "commit", "commit",
    ] {
    replies.push(@signal_replay.eval_agent_line(replay, cursor, line))
  }
  // The chunk admitted before the backpressure lands on the next frame.
  assert_eq(replies, [
    "ok",
    "ok frame=0 result=accepted",
    "ok",
    "ok",
    "ok",
    "err replay_error: stream_backpressured(frame=1,sid=10)",
    "ok",
    "ok",
    "err replay_error: missing_replace_mapper(frame=1,sid=7)",
    "ok frame=1 result=accepted",
    "ok",
    "err replay_error: unconsumed_submit_spec(frame=2)",
    accepted_audit(2),
    "ok",
    "ok frame=2 result=idle",
    "ok idle",
  ])
  assert_eq(app.log.peek(), "initA")
}
