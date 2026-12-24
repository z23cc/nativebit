///|
/// A bundle that mounts nothing, failing its mount or flush on request.
priv struct StubBundle {
  mount_rc : Int32
  flush_rc : Int32
}

///|
impl @runtime_abi.BundlePort for StubBundle with fn load(_, _) {
  0
}

///|
impl @runtime_abi.BundlePort for StubBundle with fn mount(self, _, _) {
  self.mount_rc
}

///|
impl @runtime_abi.BundlePort for StubBundle with fn dispatch(_, _, _, _) {
  0
}

///|
impl @runtime_abi.BundlePort for StubBundle with fn flush(self) {
  self.flush_rc
}

///|
impl @runtime_abi.BundlePort for StubBundle with fn drain(_, _) {
  0
}

///|
impl @runtime_abi.BundlePort for StubBundle with fn dispose(_, _) {
  0
}

///|
impl @runtime_abi.BundlePort for StubBundle with fn close(_) {
  0
}

///|
fn stub_replay(
  mount_rc~ : Int32 = 0,
  flush_rc~ : Int32 = 0,
) -> (@signal_replay.SignalReplay, @signal_work.FrameWork) {
  let host = @runtime_abi.RuntimeHost::new(
    @signal.SceneDriver::new(@signal.Graph::new()),
    @runtime_abi.HostConfig::new(contract_version="stub@1"),
  )
  let work = @signal_work.FrameWork::install(host.driver()).unwrap()
  let rc = host.load(
    { mount_rc, flush_rc, },
    "{\"version\":1,\"contract_version\":\"stub@1\",\"templates\":[]}",
  )
  guard rc == 0 else { abort("stub load failed with \{rc}") }
  let replay = @signal_replay.SignalReplay::new(
    host,
    @engine.DeterministicMetricsShaper::new(),
    work~,
  )
  (replay, work)
}

///|
/// A clickable app: every click changes the status line, so the frame renders.
fn min_replay(
  shaper : @engine.DeterministicMetricsShaper,
) -> (@signal_replay.SignalReplay, @signal_min.MinApp) {
  let app = @signal_min.MinApp::load(platform="replay") catch {
    err => abort("signal_min load: \{err}")
  }
  let replay = @signal_replay.SignalReplay::new(
    app.host(),
    shaper,
    width_pt=480.0,
    height_pt=400.0,
  )
  (replay, app)
}

///|
let click_button : String =
  #|ptr down x=80 y=44 seq=1
  #|ptr up x=80 y=44 seq=1

///|
fn replay_error(
  replay : @signal_replay.SignalReplay,
  source : String,
) -> @signal_replay.ScriptReplayError raise {
  let frames = @signal_replay.replay_script(replay, source) catch {
    err => return err
  }
  fail("replay of \{frames.length()} frames raised nothing")
}

///|
test "ParseFailed carries the parse error before any frame runs" {
  let (replay, _) = stub_replay()
  assert_true(
    replay_error(replay, "paste \"x\"") is ParseFailed(MissingFrameHeader(1)),
  )
  assert_eq(replay.last_accepted_packet(), None)
}

///|
test "DecodeFailed names the frame whose event ring does not decode" {
  let (replay, _) = stub_replay()
  ignore(@signal_replay.replay_script(replay, "frame 1000 accepted"))
  let bad : @engine.ScriptFrame = {
    now_ns: 2000UL,
    submit: Accepted,
    ops: [],
    ring_bytes: FixedArray::make(3, b'\x01'),
  }
  let err = Ok(replay.run_frame(bad, 7)) catch { e => Err(e) }
  assert_true(err is Err(DecodeFailed(7, _)))
}

///|
test "PacketFailed carries the step's error for a failed mount or a refused flush" {
  let (mount_fails, _) = stub_replay(mount_rc=-9)
  assert_true(
    replay_error(mount_fails, "frame 1000 accepted") is PacketFailed(0, _),
  )
  let (flush_fails, _) = stub_replay(flush_rc=-9)
  assert_true(
    replay_error(flush_fails, "frame 1000 accepted") is PacketFailed(0, _),
  )
  let (fine, _) = stub_replay()
  assert_eq(@signal_replay.replay_script(fine, "frame 1000 accepted"), [
    Some(Accepted),
  ])
}

///|
test "UnconsumedSubmitSpec rejects a non-Accepted spec on a frame that drew nothing" {
  let (replay, _) = stub_replay()
  assert_true(
    replay_error(replay, "frame 1000 accepted\nframe 2000 retry")
    is UnconsumedSubmitSpec(1, Retry),
  )
  // An idle frame declared `accepted` is fine and reports no result.
  assert_eq(@signal_replay.replay_script(replay, "frame 3000 accepted"), [None])
}

///|
test "StreamBackpressured fires when the append budget is full; stale chunks are dropped" {
  let (replay, work) = stub_replay()
  let log = StringBuilder()
  let owner = replay.signal_host().host().driver().root_scope()
  work.bind_append(owner, 5U, b => log.write_string(b.text)).unwrap() |> ignore
  // One 1-character chunk costs 2 + 16 bytes.
  work.set_max_append_pending_bytes(18)
  assert_true(
    replay_error(
      replay, "frame 1000 accepted\nstream_append 5 1 0 \"A\"\nstream_append 5 1 1 \"B\"",
    )
    is StreamBackpressured(0, 5U),
  )
  // The queued chunk is delivered by the next frame; a canceled epoch on a
  // full buffer is Dropped, not Backpressured.
  let (replay, work) = stub_replay()
  let log = StringBuilder()
  let owner = replay.signal_host().host().driver().root_scope()
  work.bind_append(owner, 5U, b => log.write_string(b.text)).unwrap() |> ignore
  work.set_max_append_pending_bytes(18)
  ignore(
    @signal_replay.replay_script(
      replay, "frame 1000 accepted\nstream_cancel 5 1\nstream_append 5 2 0 \"A\"\nstream_append 5 1 1 \"STALE\"",
    ),
  )
  assert_eq(log.to_string(), "A")
  // Streams nobody bound are ignored, as Elm drops posts to a closed stream.
  ignore(
    @signal_replay.replay_script(
      replay, "frame 2000 accepted\nstream_append 9 1 0 \"x\"",
    ),
  )
}

///|
test "MissingReplaceMapper fires for a replace stream with no binding" {
  let (replay, work) = stub_replay()
  assert_true(
    replay_error(replay, "frame 2000 accepted\nstream_replace 10 1 1 \"x\"")
    is MissingReplaceMapper(0, 10U),
  )
  // An append binding does not take replace payloads either.
  let owner = replay.signal_host().host().driver().root_scope()
  work.bind_append(owner, 10U, _ => ()).unwrap() |> ignore
  assert_true(
    replay_error(replay, "frame 3000 accepted\nstream_replace 10 1 1 \"x\"")
    is MissingReplaceMapper(0, 10U),
  )
}

///|
test "replace streams deliver the newest admitted payload once per frame" {
  let (replay, work) = stub_replay()
  let seen : Array[String] = []
  let owner = replay.signal_host().host().driver().root_scope()
  let stream = work.bind_replace(owner, 1U, text => seen.push(text)).unwrap()
  ignore(
    @signal_replay.replay_script(
      replay, "frame 1000 accepted\nstream_replace 1 1 0 \"a\"\nstream_replace 1 1 2 \"c\"\nstream_replace 1 1 1 \"b\"",
    ),
  )
  assert_eq(seen, ["c"])
  // Older than what was delivered, then a canceled epoch: nothing arrives.
  ignore(
    @signal_replay.replay_script(
      replay, "frame 2000 accepted\nstream_replace 1 1 1 \"old\"",
    ),
  )
  ignore(
    @signal_replay.replay_script(
      replay, "frame 3000 accepted\nstream_replace 1 2 0 \"gone\"\nstream_cancel 1 2",
    ),
  )
  assert_eq(seen, ["c"])
  ignore(
    @signal_replay.replay_script(
      replay, "frame 4000 accepted\nstream_replace 1 3 0 \"next\"",
    ),
  )
  assert_eq(seen, ["c", "next"])
  // Direct posts report the same verdicts.
  assert_eq(stream.post(3UL, 1UL, "stale"), Dropped)
  assert_eq(stream.post(3UL, 0UL, "zero"), Dropped)
  assert_eq(stream.post(3UL, 2UL, "ok"), Done)
  stream.close()
  assert_eq(stream.post(3UL, 3UL, "closed"), Dropped)
}

///|
test "need_reshape bumps the shaper epoch and need_full applies the new viewport" {
  let shaper = @engine.DeterministicMetricsShaper::new()
  let (replay, app) = min_replay(shaper)
  let before = shaper.current_font_epoch()
  let results = @signal_replay.replay_script(
    replay,
    "frame 1000 accepted\nframe 2000 need_reshape\n" +
    click_button +
    "\nframe 3000 accepted\nframe 4000 need_full 960 600 2\n" +
    click_button.replace_all(old="seq=1", new="seq=2") +
    "\nframe 5000 accepted",
  )
  assert_eq(results, [
    Some(Accepted),
    Some(NeedReshape),
    Some(Accepted),
    Some(NeedFull),
    Some(Accepted),
  ])
  assert_eq(shaper.current_font_epoch(), before + 1U)
  assert_eq(app.clicks(), 2)
  assert_eq(app.host().driver().viewport(), (480.0, 300.0))
}

///|
test "the agent reports each replay error on one line" {
  let (replay, work) = stub_replay()
  let cursor = @signal_replay.AgentCursor::new()
  let owner = replay.signal_host().host().driver().root_scope()
  work.bind_append(owner, 5U, _ => ()).unwrap() |> ignore
  work.set_max_append_pending_bytes(18)
  let eval = line => @signal_replay.eval_agent_line(replay, cursor, line)
  assert_eq(eval("frame 500 accepted"), "ok")
  assert_eq(eval("commit"), "ok frame=0 result=accepted")
  assert_eq(eval("frame 1000 accepted"), "ok")
  assert_eq(eval("stream_append 5 1 0 \"A\""), "ok")
  assert_eq(eval("stream_append 5 1 1 \"B\""), "ok")
  assert_eq(
    eval("commit"),
    "err replay_error: stream_backpressured(frame=1,sid=5)",
  )
  // A failed frame is not counted; the next one reuses its index.
  assert_eq(cursor.executed_frames(), 1)
  assert_eq(eval("frame 2000 accepted"), "ok")
  assert_eq(eval("stream_replace 7 1 0 \"x\""), "ok")
  assert_eq(
    eval("frame 3000 retry"),
    "err replay_error: missing_replace_mapper(frame=1,sid=7)",
  )
  assert_eq(eval("commit"), "err replay_error: unconsumed_submit_spec(frame=1)")
  assert_eq(eval("commit"), "ok idle")
  let (broken, _) = stub_replay(flush_rc=-9)
  let cursor = @signal_replay.AgentCursor::new()
  assert_eq(
    @signal_replay.eval_agent_line(broken, cursor, "frame 1 accepted"),
    "ok",
  )
  assert_eq(
    @signal_replay.eval_agent_line(broken, cursor, "query audit"),
    "err replay_error: packet_failed(frame=0)",
  )
}

///|
test "the replay window records IME model, geometry and discards" {
  let (replay, _) = min_replay(@engine.DeterministicMetricsShaper::new())
  let compose : String =
    #|frame 1000 accepted
    #|frame 2000 accepted
    #|ptr down x=40 y=98 seq=1
    #|ptr up x=40 y=98 seq=1
    #|frame 3000 accepted
    #|key down code=45 session=1 seq=1 unmod="n" ;; set_marked repl=-1,0 sel=0,2 text="ni" clause=0,2,selected
  let _ = @signal_replay.replay_script(replay, compose)
  let session = replay.last_ime_session()
  assert_true(session != 0U)
  assert_eq(replay.discard_ime_count(), 0)
  assert_true(replay.ime_geometry().length() > 0)
  let blur : String =
    #|frame 4000 accepted
    #|ptr down x=80 y=44 seq=2
    #|ptr up x=80 y=44 seq=2
  let _ = @signal_replay.replay_script(replay, blur)
  assert_eq(replay.discard_ime_count(), 1)
  assert_eq(replay.last_ime_session(), 0U)
}

///|
test "app fonts in replay publish together before layout without consulting machine fonts" {
  let shaper = @engine.DeterministicMetricsShaper::new()
  let (replay, app) = min_replay(shaper)
  let driver = app.host().driver()
  let fonts = @signal.FontHost::new(@engine.FontBook::deterministic(shaper))
  driver.set_surface_host(
    Some(@signal.SurfaceHost::new(@engine.MockPixelPort::new(), fonts~)),
  )
  defer driver.set_surface_host(None)
  let before = shaper.current_font_epoch()
  let seen = []
  for name in ["Demo A", "Demo B"] {
    driver.register_font([@engine.FontFace::installed(name)], done=r => {
      if r is Ok(f) {
        seen.push(f.outline_name())
      }
    })
  }
  assert_true(seen.is_empty())
  @signal_replay.replay_script(replay, "frame 1000 accepted") |> ignore
  assert_eq(seen, ["nb-app-1", "nb-app-2"])
  assert_eq(driver.scene().font_epoch(), before + 1U)
}
