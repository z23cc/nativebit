///|
let session_focus_script : String =
  #|frame 1000 accepted
  #|frame 2000 accepted
  #|ptr down x=240 y=98 seq=1 btn=primary
  #|ptr up x=240 y=98 seq=1 btn=primary

///|
test "repeating a future script session cannot insert or consume session 1's sequence" {
  let keys =
    #|frame 3000 accepted
    #|key down code=0 session=2 seq=1 ;; insert text="X"
    #|frame 4000 accepted
    #|key down code=0 session=2 seq=1 ;; insert text="X"
    #|frame 5000 accepted
    #|key down code=0 session=1 seq=1 ;; insert text="Y"
  let frames = replay_min(session_focus_script + "\n" + keys)
  assert_eq(frames[1].focus, "field")
  assert_eq((frames[2].text, frames[3].text, frames[4].text), ("", "", "Y"))
}

///|
test "script session 0 marks and commits on the focused field" {
  let keys =
    #|frame 3000 accepted
    #|key down code=45 session=0 seq=1 unmod="n" ;; set_marked repl=-1,0 sel=0,2 text="ni"
    #|frame 4000 accepted
    #|key down code=4294967295 composing synthetic session=0 seq=2 ;; insert repl=-1,0 text="你"
  let frames = replay_min(session_focus_script + "\n" + keys)
  assert_eq((frames[2].text, frames[2].marked), ("", "ni"))
  assert_eq((frames[3].text, frames[3].marked), ("你", ""))
}

///|
test "script session 0 synthetic insert follows a click in the same frame" {
  let key =
    #|key down code=4294967295 synthetic session=0 seq=1 ;; insert text="好"
  let frames = replay_min(session_focus_script + "\n" + key)
  assert_eq((frames[1].focus, frames[1].text), ("field", "好"))
}

///|
test "script session 0 without interpretations is not stale after a same-frame click" {
  let key =
    #|key down code=4294967295 synthetic session=0 seq=1
  let (replay, app) = make_min_signal(@engine.DeterministicMetricsShaper::new())
  let driver = app.host().driver()
  let stale = driver.dispatch_log().stale_ime()
  ignore(
    @signal_replay.replay_script(replay, session_focus_script + "\n" + key),
  )
  assert_eq(focus_name(driver.scene()), "field")
  assert_eq(driver.dispatch_log().stale_ime(), stale)
}
