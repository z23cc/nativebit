///|
/// A held packet can put Signal one frame behind Elm. Compare the field
/// after both have drained, and check that the intended frame really retried.
fn assert_replayed_field(
  script : String,
  expected : String,
  retry_at? : Int32,
) -> Unit raise {
  let (elm, signal) = replay_both(
    script + "\nframe 6000 accepted\nframe 7000 accepted",
  )
  if retry_at is Some(i) {
    assert_eq(elm[i].result, Some(Retry))
    assert_eq(signal[i].result, Some(Retry))
  }
  let e = elm.last().unwrap()
  let s = signal.last().unwrap()
  assert_eq((e.focus, e.text, e.marked), ("field", expected, ""))
  assert_eq((s.focus, s.text, s.marked), (e.focus, e.text, e.marked))
}

///|
test "H: script keys use the session after queued blur and refocus" {
  for submit in ["accepted", "retry"] {
    let cycle =
      #|key down code=0 session=1 seq=1 ;; insert text="A"
      #|frame 4000 accepted
      #|signal focus 0
      #|signal focus 1
      #|key down code=0 session=1 seq=2 ;; insert text="old"
    let prefix = session_focus_script +
      "\nframe 3000 \{submit}\n" +
      cycle +
      "\n"
    let retry_at = if submit == "retry" { Some(2) } else { None }
    assert_replayed_field(
      prefix + "key down code=0 session=3 seq=1 ;; insert text=\"B\"",
      "AB",
      retry_at?,
    )
    assert_replayed_field(
      prefix +
      "key down code=4294967295 synthetic session=0 seq=1 ;; insert text=\"好\"",
      "A好",
      retry_at?,
    )
  }
}

///|
test "H: a click behind Retry establishes the field for both kinds of script commit" {
  let click =
    #|frame 1000 accepted
    #|frame 2000 retry
    #|ptr down x=80 y=44 seq=1
    #|ptr up x=80 y=44 seq=1
    #|frame 3000 accepted
    #|ptr down x=240 y=98 seq=2 btn=primary
    #|ptr up x=240 y=98 seq=2 btn=primary
  assert_replayed_field(
    click +
    "\nkey down code=4294967295 synthetic session=0 seq=1 ;; insert text=\"好\"",
    "好",
    retry_at=1,
  )
  assert_replayed_field(
    click + "\nkey down code=0 session=1 seq=1 ;; insert text=\"B\"",
    "B",
    retry_at=1,
  )
}

///|
test "H: clicking away and back behind Retry invalidates the old script session" {
  let keys =
    #|frame 3000 retry
    #|key down code=0 session=1 seq=1 ;; insert text="A"
    #|frame 4000 accepted
    #|ptr down x=80 y=44 seq=2
    #|ptr up x=80 y=44 seq=2
    #|ptr down x=240 y=98 seq=3
    #|ptr up x=240 y=98 seq=3
    #|key down code=0 session=1 seq=2 ;; insert text="STALE"
  assert_replayed_field(session_focus_script + "\n" + keys, "A", retry_at=2)
}

///|
test "H: a session zero composition leaves the same sequence free for a stamped commit" {
  let keys =
    #|frame 3000 accepted
    #|key down code=45 session=0 seq=1 ;; set_marked repl=-1,0 sel=0,2 text="ni"
    #|frame 4000 accepted
    #|key down code=4294967295 composing synthetic session=1 seq=1 ;; insert text="你"
  let (elm, signal) = replay_both(session_focus_script + "\n" + keys)
  for frames in [elm, signal] {
    assert_eq((frames[2].text, frames[2].marked), ("", "ni"))
    assert_eq((frames[3].text, frames[3].marked), ("你", ""))
  }
}

///|
test "H: a session zero insert never consumes the next script key's sequence" {
  for session in [0, 1] {
    let keys =
      #|frame 3000 accepted
      #|key down code=0 session=0 seq=1 ;; insert text="A"
    assert_replayed_field(
      session_focus_script +
      "\n" +
      keys +
      "\nkey down code=0 session=\{session} seq=1 ;; insert text=\"B\"",
      "AB",
    )
  }
}

///|
test "H: script unmodified characters alone never type in a field" {
  for stamp in ["", " session=0 seq=1", " session=1 seq=1"] {
    assert_replayed_field(
      session_focus_script +
      "\nframe 3000 accepted\nkey down code=0 unmod=\"x\"\{stamp}",
      "",
    )
  }
}

///|
test "H: unstamped and current script keys both reach the focused button's shortcut" {
  let (replay, app) = make_min_signal(@engine.DeterministicMetricsShaper::new())
  let driver = app.host().driver()
  ignore(@signal_replay.replay_script(replay, session_focus_script))
  let mut hits = 0
  assert_true(
    driver.on_keys(driver.root().unwrap(), () => {
      [(@engine.chord_char(0U, 'g'), () => hits += 1)]
    }),
  )
  let click =
    #|frame 3000 accepted
    #|ptr down x=80 y=44 seq=2
    #|ptr up x=80 y=44 seq=2
  ignore(@signal_replay.replay_script(replay, click))
  assert_eq(focus_name(driver.scene()), "button")
  for i, session in [0, 2] {
    ignore(
      @signal_replay.replay_script(
        replay,
        "frame \{4000 + i} accepted\nkey down code=5 unmod=\"g\" session=\{session}",
      ),
    )
    assert_eq(hits, i + 1)
  }
}

///|
test "H: Escape in the refocused session cancels a drag even behind Retry" {
  for submit in ["accepted", "retry"] {
    let (replay, app) = make_p25_signal(
      @engine.DeterministicMetricsShaper::new(),
    )
    let driver = app.host.driver()
    let focus =
      #|frame 1 accepted
      #|frame 2 accepted
      #|ptr down x=40 y=24 seq=1
      #|ptr up x=40 y=24 seq=1
    ignore(@signal_replay.replay_script(replay, focus))
    let phases = []
    assert_true(
      driver.on_drag(driver.root().unwrap(), ev => phases.push(ev.phase)),
    )
    let script =
      #|stream_replace 1 1 0 "R"
      #|frame 4 accepted
      #|signal appearance 1
      #|signal focus 0
      #|signal focus 1
      #|signal appearance 0
      #|ptr down x=40 y=24 seq=2
      #|key down code=53 session=3
      #|ptr up x=40 y=24 seq=2
      #|frame 5 accepted
      #|frame 6 accepted
    let frames = @signal_replay.replay_script(
      replay,
      "frame 3 \{submit}\n" + script,
    )
    assert_eq(frames[0], Some(if submit == "retry" { Retry } else { Accepted }))
    assert_eq(phases, [Down, Cancel])
  }
}

///|
test "H: a queued script paste reads its own cut before the next external paste" {
  let keys =
    #|frame 3000 retry
    #|key down code=0 session=1 seq=1 ;; insert text="X"
    #|frame 4000 accepted
    #|paste "OLD"
    #|key down code=0 mod=meta session=1 seq=0 unmod="a"
    #|key down code=7 mod=meta session=1 seq=0 unmod="x"
    #|key down code=9 mod=meta session=1 seq=0 unmod="v"
    #|frame 5000 accepted
    #|paste "NEW"
    #|key down code=9 mod=meta session=1 seq=0 unmod="v"
  assert_replayed_field(session_focus_script + "\n" + keys, "XNEW", retry_at=2)
}

///|
test "H: successive script pastes behind Retry keep their individual snapshots" {
  let keys =
    #|frame 3000 retry
    #|key down code=0 session=1 seq=1 ;; insert text="X"
    #|frame 4000 retry
    #|paste "1"
    #|key down code=9 mod=meta session=1 seq=0 unmod="v"
    #|frame 5000 accepted
    #|paste "2"
    #|key down code=9 mod=meta session=1 seq=0 unmod="v"
  assert_replayed_field(session_focus_script + "\n" + keys, "X12", retry_at=3)
}
