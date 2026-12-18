///|
/// The Signal side of `element/p25_agent_test.mbt`: a text input over a log
/// line, the log fed by append stream 10 and replace stream 1.
priv struct P25Signal {
  host : @runtime_abi.RuntimeHost
  work : @signal_work.FrameWork
  log : @signal.Signal[String]
  mut buffer : @signal.TextBuffer?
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
    is Some(_) else {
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
  let app : P25Signal = { host, work, log: owner.signal("init"), buffer: None, }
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
  let append = work
    .bind_append(owner, batch => {
      if batch.reset {
        app.log.set(batch.text)
      } else {
        app.log.set(app.log.peek() + batch.text)
      }
    })
    .unwrap()
  let replace = work.bind_replace(owner, text => app.log.set(text)).unwrap()
  replay.bind_append(10U, append)
  replay.bind_replace(1U, replace)
  (replay, app)
}

///|
priv struct P25ElmState {
  text : @engine.TextEditState
  log : String
}

///|
priv enum P25ElmMsg {
  EditText(@engine.TextEditState)
  AppendLog(@element.AppendBatch)
  SetLabel(String)
}

///|
/// `make_p25_runtime` from `element/p25_agent_test.mbt`.
fn make_p25_elm() -> @element.Runtime[P25ElmState, P25ElmMsg] {
  let app : @element.App[P25ElmState, P25ElmMsg] = {
    update: (st, msg) => {
      match msg {
        EditText(next) => { ..st, text: next, }
        AppendLog(batch) =>
          if batch.reset {
            { ..st, log: batch.text, }
          } else {
            { ..st, log: st.log + batch.text, }
          }
        SetLabel(s) => { ..st, log: s, }
      }
    },
    view: st => {
      @element.div()
      .key_str("p25-root")
      .w_pt(400.0)
      .h_pt(240.0)
      .padding(8.0)
      .gap(6.0)
      .child(
        @element.text_input(st.text, next => EditText(next), size_pt=14.0)
        .key_str("p25-input")
        .w_pt(300.0)
        .h_pt(36.0)
        .padding(4.0),
      )
      .child(
        @element.text(st.log, size_pt=12.0)
        .key_str("p25-log")
        .w_pt(300.0)
        .h_pt(24.0),
      )
    },
    on_host: _ => None,
  }
  let rt = @element.Runtime::new(
    app,
    { text: @engine.TextEditState::new(text=""), log: "init", },
    400.0,
    240.0,
    2.0,
  )
  rt.open_replace_stream(1U)
  rt.open_append_stream(10U, b => AppendLog(b))
  rt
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
/// The Elm p25 session driven line by line on both frontends. Every reply is
/// compared, except where the two scenes differ by construction: `query dump`
/// and `query svg` render different node trees, and after a `Retry` Signal
/// resends the held packet (frame 4) where Elm encodes a new one (frame 5).
test "p25 eval_agent_line on Signal matches replay_script and the Elm replies" {
  let (batch, batch_app) = make_p25_signal(
    @engine.DeterministicMetricsShaper::new(),
  )
  let results = @signal_replay.replay_script(batch, p25_script.join("\n"))
  assert_eq(results, [Some(Accepted), Some(Accepted), Some(Accepted)])
  let (replay, app) = make_p25_signal(@engine.DeterministicMetricsShaper::new())
  let cursor = @signal_replay.AgentCursor::new()
  let rt = make_p25_elm()
  let elm_cursor = @element.AgentCursor::new()
  let elm_shaper = @engine.DeterministicMetricsShaper::new()
  let host = @element.RecordingHostOutbound::new()
  let clip = @element.MemoryClipboard::new()
  let both = (line : String, same : Bool) => {
    let s = @signal_replay.eval_agent_line(replay, cursor, line)
    let e = @element.eval_agent_line(
      rt,
      elm_cursor,
      line,
      elm_shaper,
      host,
      clip,
      replace_mapper=(_, p) => Some(SetLabel(p)),
    )
    assert_one_line(s)
    if same {
      assert_eq(s, e, msg=line)
    }
    s
  }
  assert_eq(both("query dump", true), "err no_accepted_frame")
  assert_eq(both("query svg", true), "err no_accepted_frame")
  assert_true(
    both("query audit", true).has_prefix("ok audit frame=0 stale=true"),
  )
  assert_eq(both("frame 1 accepted\r", true), "err embedded_cr_or_lf")
  assert_true(both("paste \"x\"", true).has_prefix("err parse_error:"))
  assert_true(both("query bogus", true).has_prefix("err unknown_query:"))
  assert_eq(both("commit extra", true), "err unexpected_trailing_token")
  assert_eq(both("query", true), "err query_requires_one_target")
  assert_eq(both("query dump svg", true), "err query_requires_one_target")
  assert_eq(both("   # only a comment", true), "ok")
  for line in p25_script {
    assert_true(both(line, true).has_prefix("ok"))
  }
  let dump = both("query dump", false)
  assert_true(dump.has_prefix("ok "))
  assert_eq(app.text(), "Hello World")
  assert_eq(app.log.peek(), "init+s1")
  assert_eq(rt.state().text.text, app.text())
  assert_eq(rt.state().log, app.log.peek())
  assert_eq(batch_app.text(), "Hello World")
  assert_eq(
    replay.signal_host().host().driver().scene().dump_tree(),
    batch.signal_host().host().driver().scene().dump_tree(),
  )
  let audit = both("query audit", true)
  assert_true(audit.contains("stale=false hard=0 warn=0"))
  assert_true(audit.contains("overlay=na packet=pass"))
  let svg = both("query svg", false)
  assert_true(svg.has_prefix("ok <svg "))
  assert_true(svg.has_suffix("</svg>"))

  // `paste` after an in-ring event is refused without disturbing the frame.
  assert_eq(both("frame 4000000 retry", true), "ok")
  assert_eq(both("stream_replace 1 1 1 \"mutated_retry\"", true), "ok")
  assert_eq(both("ptr move x=10 y=10", true), "ok")
  assert_true(
    both("paste \"late\"", true).has_prefix(
      "err parse_error: oob_after_in_ring",
    ),
  )
  assert_true(both("commit", true).contains("result=retry"))
  let stale_audit = both("query audit", true)
  assert_true(stale_audit.contains("stale=true"))
  assert_true(stale_audit.contains("interactive=na"))
  assert_eq(both("query dump", true), "err stale_scene")
  assert_eq(both("query svg", false), svg)

  // The next Accepted frame clears staleness.
  assert_eq(both("frame 5000000 accepted", true), "ok")
  let fresh_audit = both("query audit", false)
  assert_true(fresh_audit.contains("stale=false hard=0 warn=0"))
  assert_true(both("query dump", false).contains("mutated_retry"))
  assert_eq(app.log.peek(), "mutated_retry")
  assert_eq(rt.state().log, "mutated_retry")
}

///|
test "p25 Signal audit_overlay_not_applicable_before_p28" {
  let (replay, _) = make_p25_signal(@engine.DeterministicMetricsShaper::new())
  assert_eq(@signal_replay.replay_script(replay, "frame 1000 accepted"), [
    Some(Accepted),
  ])
  let rep = replay.audit_last_accepted()
  assert_eq(rep.stale, false)
  assert_eq(rep.hard_count(), 0)
  assert_eq(rep.warn_count(), 0)
  assert_true(rep.overlay_status is NotApplicable(_))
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
test "p25 replay errors read the same through both agents" {
  let (replay, app) = make_p25_signal(@engine.DeterministicMetricsShaper::new())
  app.work.set_max_append_pending_bytes(18)
  let cursor = @signal_replay.AgentCursor::new()
  let rt = make_p25_elm()
  rt.set_max_append_pending_bytes(18)
  let elm_cursor = @element.AgentCursor::new()
  let elm_shaper = @engine.DeterministicMetricsShaper::new()
  let host = @element.RecordingHostOutbound::new()
  let clip = @element.MemoryClipboard::new()
  let replies = []
  for
    line in [
      "frame 500 accepted", "commit", "frame 1000 accepted", "stream_append 10 1 0 \"A\"",
      "stream_append 10 1 1 \"B\"", "commit", "frame 2000 accepted", "stream_replace 7 1 0 \"x\"",
      "frame 3000 accepted", "commit", "frame 4000 retry", "commit", "query audit",
      "frame 5000 accepted", "commit", "commit",
    ] {
    let s = @signal_replay.eval_agent_line(replay, cursor, line)
    let e = @element.eval_agent_line(
      rt, elm_cursor, line, elm_shaper, host, clip,
    )
    assert_eq(s, e, msg=line)
    replies.push(s)
  }
  assert_eq(
    replies[5],
    "err replay_error: stream_backpressured(frame=1,sid=10)",
  )
  assert_eq(
    replies[8],
    "err replay_error: missing_replace_mapper(frame=1,sid=7)",
  )
  // The chunk admitted before the backpressure lands on the next frame.
  assert_eq(replies[9], "ok frame=1 result=accepted")
  assert_eq(replies[11], "err replay_error: unconsumed_submit_spec(frame=2)")
  assert_true(replies[12].contains("stale=false hard=0 warn=0"))
  assert_eq(replies[15], "ok idle")
  assert_eq(app.log.peek(), "initA")
  assert_eq(rt.state().log, "initA")
}
