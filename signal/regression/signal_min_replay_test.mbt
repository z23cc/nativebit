///|
fn make_min_signal(
  shaper : @engine.DeterministicMetricsShaper,
) -> (@signal_replay.SignalReplay, @signal_min.MinApp) {
  let app = @signal_min.MinApp::load(platform="replay") catch {
    err => abort("signal_min load: \{err}")
  }
  let replay = @signal_replay.SignalReplay::new(
    app.host(),
    shaper,
    width_pt=Float::from_int(@signal_min.check_width_pt),
    height_pt=Float::from_int(@signal_min.check_height_pt),
  )
  (replay, app)
}

///|
fn overlap_rect(a : @nb.Rect, b : @nb.Rect) -> @nb.Rect? {
  let x0 = if a.x > b.x { a.x } else { b.x }
  let y0 = if a.y > b.y { a.y } else { b.y }
  let x1 = if a.x + a.w < b.x + b.w { a.x + a.w } else { b.x + b.w }
  let y1 = if a.y + a.h < b.y + b.h { a.y + a.h } else { b.y + b.h }
  if x1 - x0 > 0.5 && y1 - y0 > 0.5 {
    Some({ x: x0, y: y0, w: x1 - x0, h: y1 - y0, })
  } else {
    None
  }
}

///|
fn collect_visible(
  scene : @engine.Scene,
  id : @engine.StableId,
  clip : @nb.Rect?,
  out : Array[String],
) -> Unit {
  let shown = match (clip, scene.abs_rect(id)) {
    (Some(c), Some(r)) => overlap_rect(c, r)
    _ => None
  }
  if scene.text_of(id) is Some((text, _)) && shown is Some(_) && text != "" {
    out.push(text)
  }
  let inner = match scene.overflow_of(id) {
    Some(Clip) => shown
    _ => clip
  }
  for child in scene.children_ids(id) {
    collect_visible(scene, child, inner, out)
  }
}

///|
/// The texts drawn inside the viewport, in tree order.
fn visible_texts(scene : @engine.Scene, w : Float, h : Float) -> Array[String] {
  let out = []
  collect_visible(scene, scene.root_id(), Some({ x: 0.0, y: 0.0, w, h, }), out)
  out
}

///|
fn focus_name(scene : @engine.Scene) -> String {
  let focused = scene.focused_id()
  guard focused.is_present() else { return "none" }
  for
    entry in [
      ("button", @signal_min.key_button),
      ("field", @signal_min.key_field),
      ("list", @signal_min.key_list),
    ] {
    if scene.find_by_key(entry.1) == focused {
      return entry.0
    }
  }
  "other"
}

///|
priv struct MinSnapshot {
  result : @engine.SubmitResult?
  clicks : Int32
  picked : String
  text : String
  marked : String
  focus : String
  visible : Array[String]
}

///|
fn signal_snapshot(
  app : @signal_min.MinApp,
  result : @engine.SubmitResult?,
) -> MinSnapshot {
  let d = app.host().driver()
  let (w, h) = d.viewport()
  {
    result,
    clicks: app.clicks(),
    picked: app.picked(),
    text: app.text(),
    marked: app.marked(),
    focus: focus_name(d.scene()),
    visible: visible_texts(d.scene(), w, h),
  }
}

///|
/// Splits a script into one source per frame, comments dropped.
fn frame_chunks(script : String) -> Array[String] {
  let chunks : Array[String] = []
  let current : Array[String] = []
  for line in script.split("\n") {
    let line = line.to_owned()
    if line.has_prefix("frame ") && !current.is_empty() {
      chunks.push(current.join("\n"))
      current.clear()
    }
    if line != "" && !line.has_prefix("#") {
      current.push(line)
    }
  }
  if !current.is_empty() {
    chunks.push(current.join("\n"))
  }
  chunks
}

///|
fn replay_min(script : String) -> Array[MinSnapshot] raise {
  let (replay, app) = make_min_signal(@engine.DeterministicMetricsShaper::new())
  let frames = []
  for chunk in frame_chunks(script) {
    let results = @signal_replay.replay_script(replay, chunk)
    assert_eq(results.length(), 1, msg=chunk)
    frames.push(signal_snapshot(app, results[0]))
  }
  frames
}

///|
/// Click, focus, type, paste, wheel-scroll, pick, `scroll_to`, a held
/// `Retry` and a `need_full` resize at the same size.
let min_script : String =
  #|frame 1000000 accepted
  #|frame 2000000 accepted
  #|ptr down x=80 y=44 seq=1
  #|ptr up x=80 y=44 seq=1
  #|frame 3000000 accepted
  #|ptr down x=240 y=98 seq=2
  #|ptr up x=240 y=98 seq=2
  #|frame 4000000 accepted
  #|key down code=0 unmod="h" session=1 seq=1 ;; insert text="h"
  #|key down code=0 unmod="i" session=1 seq=2 ;; insert text="i"
  #|frame 5000000 accepted
  #|paste " there"
  #|key down code=9 mod=meta unmod="v" session=1 seq=0
  #|frame 6000000 accepted
  #|scroll changed x=8 y=140 dx=0 dy=240 precise=1 momentum=none
  #|frame 7000000 accepted
  #|frame 8000000 accepted
  #|ptr down x=8 y=140 seq=3
  #|ptr up x=8 y=140 seq=3
  #|frame 9000000 accepted
  #|scroll_to 5308421 0 480
  #|frame 10000000 retry
  #|ptr down x=80 y=44 seq=4
  #|ptr up x=80 y=44 seq=4
  #|frame 11000000 accepted
  #|frame 12000000 need_full 480 400 1
  #|ptr down x=80 y=44 seq=5
  #|ptr up x=80 y=44 seq=5
  #|frame 13000000 accepted

///|
fn assert_min_final(last : MinSnapshot) -> Unit raise {
  assert_eq(last.clicks, 3)
  assert_eq(last.picked, "syn-10")
  assert_eq(last.text, "hi there")
  assert_eq(last.marked, "")
  assert_eq(last.focus, "button")
  assert_eq(last.visible, [
    "NativeBit Signal", "Click me", "Clicks: 3 · Picked syn-10", "hi there", "title 20",
    "title 21", "title 22", "title 23", "title 24", "title 25", "title 26",
  ])
}

///|
test "signal_min replays input, scrolling, Retry and NeedFull frame by frame" {
  let frames = replay_min(min_script)
  assert_eq(frames.map(f => (f.result, f.clicks, f.focus, f.text, f.picked)), [
    (Some(Accepted), 0, "none", "", ""),
    (Some(Accepted), 1, "button", "", ""),
    (Some(Accepted), 1, "field", "", ""),
    (Some(Accepted), 1, "field", "hi", ""),
    (Some(Accepted), 1, "field", "hi there", ""),
    (Some(Accepted), 1, "field", "hi there", ""),
    (None, 1, "field", "hi there", ""),
    (Some(Accepted), 1, "list", "hi there", "syn-10"),
    (Some(Accepted), 1, "list", "hi there", "syn-10"),
    (Some(Retry), 2, "button", "hi there", "syn-10"),
    (Some(Accepted), 2, "button", "hi there", "syn-10"),
    (Some(NeedFull), 3, "button", "hi there", "syn-10"),
    (Some(Accepted), 3, "button", "hi there", "syn-10"),
  ])
  assert_min_final(frames[12])
  assert_eq(frames[2].visible[3], "Name is required")
  assert_eq(frames[3].visible[3], "hi")
  // Wheel scrolling and scroll_to advance the first visible row.
  assert_eq(frames[4].visible[4], "title 0")
  assert_eq(frames[5].visible[4], "title 10")
  assert_eq(frames[8].visible[4], "title 20")
}

///|
test "signal_min agent reports the preceding frame and commits the last one" {
  let (replay, app) = make_min_signal(@engine.DeterministicMetricsShaper::new())
  let cursor = @signal_replay.AgentCursor::new()
  let results = [
    "accepted", "accepted", "accepted", "accepted", "accepted", "accepted", "idle",
    "accepted", "accepted", "retry", "accepted", "need_full",
  ]
  let mut frame = 0
  for line in min_script.split("\n") {
    let line = line.to_owned()
    let reply = @signal_replay.eval_agent_line(replay, cursor, line)
    if line.has_prefix("frame ") && frame > 0 {
      let i = frame - 1
      assert_eq(reply, "ok frame=\{i} result=\{results[i]}", msg=line)
    } else {
      assert_eq(reply, "ok", msg=line)
    }
    if line.has_prefix("frame ") {
      frame += 1
    }
  }
  assert_eq(
    @signal_replay.eval_agent_line(replay, cursor, "commit"),
    "ok frame=12 result=accepted",
  )
  assert_eq(cursor.executed_frames(), 13)
  assert_min_final(signal_snapshot(app, None))
  let audit = @signal_replay.eval_agent_line(replay, cursor, "query audit")
  assert_true(audit.contains("stale=false hard=0 warn=0"), msg=audit)
  assert_true(audit.contains("overlay=na packet=pass"), msg=audit)
}

///|
/// Signal resends the held packet and applies queued input once it settles.
test "input in the frame after a Retry is drawn a frame later on Signal" {
  let script =
    #|frame 1000000 accepted
    #|frame 2000000 retry
    #|ptr down x=80 y=44 seq=1
    #|ptr up x=80 y=44 seq=1
    #|frame 3000000 accepted
    #|ptr down x=80 y=44 seq=2
    #|ptr up x=80 y=44 seq=2
    #|frame 4000000 accepted
    #|frame 5000000 accepted
  let (replay, app) = make_min_signal(@engine.DeterministicMetricsShaper::new())
  let signal = []
  for chunk in frame_chunks(script) {
    let s = @signal_replay.replay_script(replay, chunk)
    let ss = signal_snapshot(app, s[0])
    signal.push(
      (
        ss.result,
        ss.clicks,
        ss.visible[2],
        app.host().driver().scene().is_stale_since_accept(),
      ),
    )
  }
  assert_eq(signal, [
    (Some(Accepted), 0, "Clicks: 0", false),
    (Some(Retry), 1, "Clicks: 1", true),
    (Some(Accepted), 1, "Clicks: 1", false),
    (Some(Accepted), 2, "Clicks: 2", false),
    (None, 2, "Clicks: 2", false),
  ])
}
