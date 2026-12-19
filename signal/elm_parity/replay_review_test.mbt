///|
/// Runs `lines` through both p25 agents and checks every reply matches.
fn p25_lockstep(
  name : String,
  lines : Array[String],
  expected_log? : String,
) -> Unit raise {
  let rt = make_p25_elm()
  let elm_cursor = @element.AgentCursor::new()
  let elm_shaper = @engine.DeterministicMetricsShaper::new()
  let host = @element.RecordingHostOutbound::new()
  let clip = @element.MemoryClipboard::new()
  let (replay, app) = make_p25_signal(@engine.DeterministicMetricsShaper::new())
  let cursor = @signal_replay.AgentCursor::new()
  for line in lines {
    let e = @element.eval_agent_line(
      rt,
      elm_cursor,
      line,
      elm_shaper,
      host,
      clip,
      replace_mapper=(_, p) => Some(SetLabel(p)),
    )
    let s = @signal_replay.eval_agent_line(replay, cursor, line)
    assert_eq(s, e, msg="\{name}: \{line}")
    if expected_log is Some(_) {
      assert_true(s.has_prefix("ok"), msg="\{line}: \{s}")
    }
  }
  assert_eq(
    app.log.peek(),
    rt.state().log,
    msg="\{name}: Signal=\{app.log.peek()} Elm=\{rt.state().log}",
  )
  if expected_log is Some(log) {
    assert_eq(rt.state().log, log)
  }
}

///|
test "an occluded window takes no packet and redraws once exposed, as Elm" {
  let init = ["frame 1 accepted", "commit"]
  let replace = "stream_replace 1 1 0 \"R\""
  p25_lockstep(
    "occluded",
    init +
    [
      "frame 2 accepted", replace, "signal occluded", "commit", "query audit", "frame 3 accepted",
      "signal exposed", "commit", "query audit",
    ],
  )
  p25_lockstep(
    "occluded retry",
    init + ["frame 2 retry", replace, "signal occluded", "commit"],
  )
  p25_lockstep("exposed", init + ["frame 2 retry", "signal exposed", "commit"])
  p25_lockstep("occluded first", [
    "frame 1 accepted", "signal occluded", "commit", "query audit", "query dump",
    "frame 2 accepted", "signal exposed", "commit", "query audit",
  ])
}

///|
test "UnsupportedFeature halts submission until new input or a state update, as Elm" {
  let replace = "stream_replace 1 1 0 \"R\""
  p25_lockstep("unsupported", [
    "frame 1 unsupported_feature", "commit", "frame 2 accepted", "commit", "frame 3 accepted",
    replace, "commit", "query audit",
  ])
  p25_lockstep("unsupported retry", [
    "frame 1 unsupported_feature", "commit", "query audit", "frame 2 retry", "commit",
    "query audit",
  ])
  // Input ends the halt but sends nothing by itself: a move over no control
  // stays idle, and a click that focuses the field is drawn.
  p25_lockstep("unsupported in a later frame", [
    "frame 1 accepted", "commit", "frame 2 unsupported_feature", replace, "commit",
    "frame 3 accepted", "commit", "query audit", "frame 4 accepted", "ptr move x=390 y=230",
    "commit", "query audit", "frame 5 accepted", "ptr down x=10 y=10 seq=1", "ptr up x=10 y=10 seq=1",
    "commit", "query audit",
  ])
}

///|
/// The workbench IME lines, numbered by Elm's sessions: 0 before any field
/// is focused, 1 once one is.
let ime_script : String =
  #|frame 1000 accepted
  #|frame 2000 accepted
  #|ptr down x=240 y=98 seq=1 btn=primary
  #|ptr up x=240 y=98 seq=1 btn=primary
  #|frame 3000 accepted
  #|key down code=45 session=1 seq=1 unmod="n" ;; set_marked repl=-1,0 sel=0,5 text="nihao" clause=0,2,selected clause=2,3,unselected
  #|frame 6000 accepted
  #|paste "🚀"
  #|key down code=4294967295 composing synthetic session=1 seq=2 ;; insert repl=-1,0 text="你好"
  #|frame 7000 accepted
  #|key down code=9 mod=meta session=1 seq=0 unmod="v"
  #|frame 8000 accepted
  #|ptr down x=80 y=44 seq=2
  #|ptr up x=80 y=44 seq=2
  #|frame 9000 accepted
  #|ptr down x=240 y=98 seq=3
  #|ptr up x=240 y=98 seq=3
  #|frame 10000 accepted
  #|key down code=45 session=1 seq=3 unmod="x" ;; set_marked repl=-1,0 sel=0,1 text="x" clause=0,1,selected
  #|frame 11000 accepted
  #|key down code=45 session=3 seq=4 unmod="y" ;; set_marked repl=-1,0 sel=0,1 text="y" clause=0,1,selected
  #|frame 12000 accepted
  #|key down code=4294967295 composing synthetic session=3 seq=5 ;; insert repl=-1,0 text="好"

///|
test "script IME sessions are Elm-numbered and stale ones are still dropped" {
  let (elm, signal) = replay_both(ime_script)
  assert_eq(elm.length(), 10)
  for i in 0..<elm.length() {
    assert_eq(signal[i], elm[i], msg="frame \{i}")
  }
  assert_eq(signal[2].marked, "nihao")
  assert_eq(signal[4].text, "你好🚀")
  // Session 1 ended when focus left the field; its composition is dropped.
  assert_eq((signal[7].text, signal[7].marked), ("你好🚀", ""))
  assert_eq(signal[8].marked, "y")
  assert_eq(signal[9].text, "你好🚀好")
}

///|
test "replace 1 precedes append 10 in either script order, as Elm" {
  let replace = "stream_replace 1 1 0 \"R\""
  let append = "stream_append 10 1 0 \"A\""
  for ops in [[replace, append], [append, replace]] {
    p25_lockstep(
      ops.join(", "),
      ["frame 1 accepted", "commit", "frame 2 accepted"] + ops + ["commit"],
      expected_log="RA",
    )
  }
}

///|
test "an occluded frame delivers replace before exposure, as Elm" {
  p25_lockstep(
    "occluded delivery",
    [
      "frame 1 accepted", "commit", "frame 2 accepted", "stream_replace 1 1 0 \"hidden\"",
      "signal occluded", "commit",
    ],
    expected_log="hidden",
  )
}

///|
test "a replace callback posting to itself delivers only once per frame, as Elm" {
  let elm_seen = []
  let slot : Ref[@element.Runtime[String, String]?] = Ref(None)
  let app : @element.App[String, String] = {
    update: (_, msg) => {
      elm_seen.push(msg)
      if msg == "first" {
        slot.val.unwrap().post_stream_replace(2U, 1UL, 1UL, "second") |> ignore
      }
      msg
    },
    view: text => @element.text(text),
    on_host: _ => None,
  }
  let elm = @element.Runtime::new(app, "", 400.0, 240.0, 2.0)
  elm.open_replace_stream(2U)
  slot.val = Some(elm)
  let shaper = @engine.DeterministicMetricsShaper::new()
  let host = @element.RecordingHostOutbound::new()
  let clip = @element.MemoryClipboard::new()
  let (replay, signal) = make_p25_signal(
    @engine.DeterministicMetricsShaper::new(),
  )
  let signal_seen = []
  let owner = signal.host.driver().root_scope()
  signal.work
  .bind_replace(owner, 2U, text => {
    signal_seen.push(text)
    if text == "first" && signal.work.stream(2U) is Some(Replace(stream)) {
      stream.post(1UL, 2UL, "second") |> ignore
    }
  })
  .unwrap()
  |> ignore
  for
    (script, expected) in [
      ("frame 1 accepted", []),
      ("frame 2 accepted\nstream_replace 2 1 0 \"first\"", ["first"]),
      ("frame 3 accepted", ["first", "second"]),
    ] {
    @element.replay_script(elm, script, shaper, host, clip, replace_mapper=(
      _,
      s,
    ) => Some(s))
    |> ignore
    @signal_replay.replay_script(replay, script) |> ignore
    assert_eq(elm_seen, expected, msg=script)
    assert_eq(signal_seen, elm_seen)
  }
}

///|
test "script session 0 stays unstamped instead of taking the session offset" {
  let (replay, app) = make_p25_signal(@engine.DeterministicMetricsShaper::new())
  let d = app.host.driver()
  ignore(
    @signal_replay.replay_script(
      replay,
      (
        #|frame 1000 accepted
        #|frame 2000 accepted
        #|ptr down x=20 y=20 seq=1 btn=primary
        #|ptr up x=20 y=20 seq=1 btn=primary
        #|frame 3000 accepted
      ),
    ),
  )
  assert_true(d.ime_session() > 1U)
  let stale = d.dispatch_log().stale_ime()
  ignore(
    @signal_replay.replay_script(
      replay,
      (
        #|frame 4000 accepted
        #|key down code=4294967295 synthetic session=0 seq=1
      ),
    ),
  )
  // Mapped to 0 + offset it would quote an ended session and count as stale.
  assert_eq(d.dispatch_log().stale_ime(), stale)
}
