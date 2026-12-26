///|
fn check_session(
  steps : Array[(String, String)],
  expected_log : String,
) -> Unit raise {
  let (replay, app) = make_p25_signal(@engine.DeterministicMetricsShaper::new())
  let cursor = @signal_replay.AgentCursor::new()
  for (line, expected) in steps {
    assert_eq(
      @signal_replay.eval_agent_line(replay, cursor, line),
      expected,
      msg=line,
    )
  }
  assert_eq(app.log.peek(), expected_log)
}

///|
let first_frame : Array[(String, String)] = [
  ("frame 1 accepted", "ok"),
  ("commit", "ok frame=0 result=accepted"),
]

///|
let no_packet = "ok audit frame=0 stale=true hard=0 warn=0 clip=na interactive=na text=na focus=na overlay=na packet=na"

///|
fn stale_audit(frame : Int32) -> String {
  "ok audit frame=\{frame} stale=true hard=0 warn=0 clip=pass interactive=na text=na focus=na overlay=na packet=pass"
}

///|
fn accepted_audit(frame : Int32) -> String {
  "ok audit frame=\{frame} stale=false hard=0 warn=0 clip=pass interactive=pass text=pass focus=pass overlay=pass packet=pass"
}

///|
test "an occluded window takes no packet and redraws once exposed" {
  let replace = ("stream_replace 1 1 0 \"R\"", "ok")
  check_session(
    first_frame +
    [
      ("frame 2 accepted", "ok"),
      replace,
      ("signal occluded", "ok"),
      ("commit", "ok frame=1 result=idle"),
      ("query audit", stale_audit(1)),
      ("frame 3 accepted", "ok"),
      ("signal exposed", "ok"),
      ("commit", "ok frame=2 result=accepted"),
      ("query audit", accepted_audit(2)),
    ],
    "R",
  )
  check_session(
    first_frame +
    [
      ("frame 2 retry", "ok"),
      replace,
      ("signal occluded", "ok"),
      ("commit", "err replay_error: unconsumed_submit_spec(frame=1)"),
    ],
    "R",
  )
  check_session(
    first_frame +
    [
      ("frame 2 retry", "ok"),
      ("signal exposed", "ok"),
      ("commit", "ok frame=1 result=retry"),
    ],
    "init",
  )
  check_session(
    [
      ("frame 1 accepted", "ok"),
      ("signal occluded", "ok"),
      ("commit", "ok frame=0 result=idle"),
      ("query audit", no_packet),
      ("query dump", "err no_accepted_frame"),
      ("frame 2 accepted", "ok"),
      ("signal exposed", "ok"),
      ("commit", "ok frame=1 result=accepted"),
      ("query audit", accepted_audit(1)),
    ],
    "init",
  )
}

///|
test "UnsupportedFeature halts submission until new input or a state update" {
  let replace = ("stream_replace 1 1 0 \"R\"", "ok")
  let halted = [
    ("frame 1 unsupported_feature", "ok"),
    ("commit", "ok frame=0 result=unsupported_feature"),
  ]
  check_session(
    halted +
    [
      ("frame 2 accepted", "ok"),
      ("commit", "ok frame=1 result=idle"),
      ("frame 3 accepted", "ok"),
      replace,
      ("commit", "ok frame=2 result=accepted"),
      ("query audit", accepted_audit(2)),
    ],
    "R",
  )
  check_session(
    halted +
    [
      ("query audit", no_packet),
      ("frame 2 retry", "ok"),
      ("commit", "err replay_error: unconsumed_submit_spec(frame=1)"),
      ("query audit", no_packet),
    ],
    "init",
  )
  // A move over no control stays idle. Focusing the field requires a redraw.
  check_session(
    first_frame +
    [
      ("frame 2 unsupported_feature", "ok"),
      replace,
      ("commit", "ok frame=1 result=unsupported_feature"),
      ("frame 3 accepted", "ok"),
      ("commit", "ok frame=2 result=idle"),
      ("query audit", stale_audit(1)),
      ("frame 4 accepted", "ok"),
      ("ptr move x=390 y=230", "ok"),
      ("commit", "ok frame=3 result=idle"),
      ("query audit", stale_audit(1)),
      ("frame 5 accepted", "ok"),
      ("ptr down x=10 y=10 seq=1", "ok"),
      ("ptr up x=10 y=10 seq=1", "ok"),
      ("commit", "ok frame=4 result=accepted"),
      ("query audit", accepted_audit(3)),
    ],
    "R",
  )
}

///|
/// Script sessions start at 0 and advance to 1 when the field gains focus.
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
test "script IME drops stale sessions after focus changes" {
  let frames = replay_min(ime_script)
  assert_eq(frames.map(f => (f.result, f.focus, f.text, f.marked)), [
    (Some(Accepted), "none", "", ""),
    (Some(Accepted), "field", "", ""),
    (Some(Accepted), "field", "", "nihao"),
    (Some(Accepted), "field", "你好", ""),
    (Some(Accepted), "field", "你好🚀", ""),
    (Some(Accepted), "button", "你好🚀", ""),
    (Some(Accepted), "field", "你好🚀", ""),
    // Session 1 ended when focus left the field.
    (None, "field", "你好🚀", ""),
    (Some(Accepted), "field", "你好🚀", "y"),
    (Some(Accepted), "field", "你好🚀好", ""),
  ])
  assert_eq(frames[2].visible[3], "nihao")
  assert_eq(frames[8].visible[3], "你好🚀y")
  assert_eq(frames[9].visible[3], "你好🚀好")
}

///|
test "replace 1 precedes append 10 in either script order" {
  let replace = ("stream_replace 1 1 0 \"R\"", "ok")
  let append = ("stream_append 10 1 0 \"A\"", "ok")
  for ops in [[replace, append], [append, replace]] {
    check_session(
      first_frame +
      [("frame 2 accepted", "ok")] +
      ops +
      [("commit", "ok frame=1 result=accepted")],
      "RA",
    )
  }
}

///|
test "an occluded frame delivers replace before exposure" {
  check_session(
    first_frame +
    [
      ("frame 2 accepted", "ok"),
      ("stream_replace 1 1 0 \"hidden\"", "ok"),
      ("signal occluded", "ok"),
      ("commit", "ok frame=1 result=idle"),
    ],
    "hidden",
  )
}

///|
test "a replace callback posting to itself delivers only once per frame" {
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
    @signal_replay.replay_script(replay, script) |> ignore
    assert_eq(signal_seen, expected, msg=script)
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
