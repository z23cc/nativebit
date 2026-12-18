///|
priv struct MinElmState {
  clicks : Int32
  picked : String
  text : @engine.TextEditState
  bucket : Int32
}

///|
priv enum MinElmMsg {
  Click
  Pick(String)
  Edit(@engine.TextEditState)
  Bucket(Int32)
}

///|
/// `examples/signal_min` written against the Elm runtime, for replay parity.
fn make_min_elm() -> @element.Runtime[MinElmState, MinElmMsg] {
  let app : @element.App[MinElmState, MinElmMsg] = {
    update: (st, msg) => {
      match msg {
        Click => { ..st, clicks: st.clicks + 1, }
        Pick(p) => { ..st, picked: p, }
        Edit(next) => { ..st, text: next, }
        Bucket(b) => { ..st, bucket: b, }
      }
    },
    view: st => {
      let status = if st.picked.is_empty() {
        "Clicks: \{st.clicks}"
      } else {
        "Clicks: \{st.clicks} · Picked \{st.picked}"
      }
      let empty = st.text.text.is_empty()
      @element.div()
      .key(0x51_0000UL)
      .col()
      .w(Pct(100.0))
      .h(Pct(100.0))
      .align_items(Stretch)
      .child(
        @element.text("NativeBit Signal", size_pt=16.0, wrap=false)
        .key(0x51_0001UL)
        .h_pt(28.0),
      )
      .child(
        @element.div()
        .key(@signal_min.key_button)
        .w_pt(160.0)
        .h_pt(32.0)
        .align_items(Center)
        .justify_content(Center)
        .bg(@nb.Color::rgb(0x2F, 0x6F, 0xEB))
        .radius(6.0)
        .focusable()
        .on_click(Click)
        .child(@element.text("Click me", wrap=false).key(0x51_0012UL)),
      )
      .child(@element.text(status, wrap=false).key(0x51_0003UL).h_pt(24.0))
      .child(
        @element.text_input(st.text, next => Edit(next))
        .key(@signal_min.key_field)
        .h_pt(28.0)
        .ax_label("Name")
        .ax_invalid(empty),
      )
      .child(
        @element.text(if empty { @signal_min.error_text } else { "" })
        .key(@signal_min.key_error)
        .h_pt(20.0),
      )
      .child(
        @element.virtual_list(
          @signal_min.key_list,
          @signal_min.list_rows,
          24.0,
          168.0,
          st.bucket,
          b => Bucket(b),
          i => {
            @element.text("title \{i}")
            .key(@element.virtual_list_row_key(@signal_min.key_list, i))
            .h_pt(24.0)
            .on_click(Pick("syn-\{i}"))
          },
        ),
      )
    },
    on_host: _ => None,
  }
  @element.Runtime::new(
    app,
    {
      clicks: 0,
      picked: "",
      text: @engine.TextEditState::new(text=""),
      bucket: 0,
    },
    Float::from_int(@signal_min.check_width_pt),
    Float::from_int(@signal_min.check_height_pt),
    1.0,
  )
}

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
/// What one replayed frame left behind, comparable across frontends.
#derive(Eq, Debug)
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
fn elm_snapshot(
  rt : @element.Runtime[MinElmState, MinElmMsg],
  result : @engine.SubmitResult?,
) -> MinSnapshot {
  let st = rt.state()
  let edit = st.text
  // Elm keeps the composition inside the text; Signal keeps it apart.
  let (text, marked) = if edit.marked_len > 0 {
    let end = edit.marked_start + edit.marked_len
    (
      edit.text.unsafe_substring(start=0, end=edit.marked_start) +
      edit.text.unsafe_substring(start=end, end=edit.text.length()),
      edit.text.unsafe_substring(start=edit.marked_start, end~),
    )
  } else {
    (edit.text, "")
  }
  {
    result,
    clicks: st.clicks,
    picked: st.picked,
    text,
    marked,
    focus: focus_name(rt.scene()),
    visible: visible_texts(
      rt.scene(),
      Float::from_int(@signal_min.check_width_pt),
      Float::from_int(@signal_min.check_height_pt),
    ),
  }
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
/// Replays `script` one frame at a time on both frontends through each side's
/// `replay_script` and returns the per-frame snapshots.
fn replay_both(
  script : String,
) -> (Array[MinSnapshot], Array[MinSnapshot]) raise {
  let rt = make_min_elm()
  let elm_shaper = @engine.DeterministicMetricsShaper::new()
  let host = @element.RecordingHostOutbound::new()
  let clip = @element.MemoryClipboard::new()
  let (replay, app) = make_min_signal(@engine.DeterministicMetricsShaper::new())
  let elm : Array[MinSnapshot] = []
  let signal : Array[MinSnapshot] = []
  for chunk in frame_chunks(script) {
    let e = @element.replay_script(rt, chunk, elm_shaper, host, clip)
    elm.push(elm_snapshot(rt, e[0]))
    let s = @signal_replay.replay_script(replay, chunk)
    signal.push(signal_snapshot(app, s[0]))
  }
  (elm, signal)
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
test "signal_min replays the same script to the same frames as its Elm twin" {
  let (elm, signal) = replay_both(min_script)
  assert_eq(elm.length(), 13)
  for i in 0..<elm.length() {
    assert_eq(signal[i], elm[i], msg="frame \{i}")
  }
  let last = signal[12]
  assert_eq(last.clicks, 3)
  assert_eq(last.picked, "syn-10")
  assert_eq(last.text, "hi there")
  assert_eq(last.focus, "button")
  assert_eq(signal[6].result, None)
  assert_eq(signal[9].result, Some(Retry))
  assert_eq(signal[11].result, Some(NeedFull))
  // The wheel and `scroll_to` both moved the list.
  assert_true(signal[5].visible.contains("title 10"))
  assert_true(signal[8].visible.contains("title 20"))
}

///|
test "signal_min agent session answers every script line as the Elm twin does" {
  let rt = make_min_elm()
  let elm_cursor = @element.AgentCursor::new()
  let elm_shaper = @engine.DeterministicMetricsShaper::new()
  let host = @element.RecordingHostOutbound::new()
  let clip = @element.MemoryClipboard::new()
  let (replay, app) = make_min_signal(@engine.DeterministicMetricsShaper::new())
  let cursor = @signal_replay.AgentCursor::new()
  for line in min_script.split("\n") {
    let line = line.to_owned()
    let e = @element.eval_agent_line(
      rt, elm_cursor, line, elm_shaper, host, clip,
    )
    let s = @signal_replay.eval_agent_line(replay, cursor, line)
    assert_eq(s, e, msg=line)
  }
  assert_eq(
    @signal_replay.eval_agent_line(replay, cursor, "commit"),
    @element.eval_agent_line(rt, elm_cursor, "commit", elm_shaper, host, clip),
  )
  assert_eq(cursor.executed_frames(), 13)
  assert_eq(signal_snapshot(app, None), elm_snapshot(rt, None))
  let audit = @signal_replay.eval_agent_line(replay, cursor, "query audit")
  assert_true(audit.contains("stale=false hard=0 warn=0"), msg=audit)
  assert_true(audit.contains("overlay=na packet=pass"), msg=audit)
  let elm_audit = @element.eval_agent_line(
    rt, elm_cursor, "query audit", elm_shaper, host, clip,
  )
  assert_true(elm_audit.contains("stale=false hard=0 warn=0"), msg=elm_audit)
}

///|
/// Known divergence: Signal resends the held packet on the frame after a
/// `Retry` and applies that frame's input only once it settles, so the input
/// is drawn one frame later than on Elm, which re-renders with it at once.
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
  let rt = make_min_elm()
  let elm_shaper = @engine.DeterministicMetricsShaper::new()
  let host = @element.RecordingHostOutbound::new()
  let clip = @element.MemoryClipboard::new()
  let (replay, app) = make_min_signal(@engine.DeterministicMetricsShaper::new())
  let elm = []
  let signal = []
  for chunk in frame_chunks(script) {
    let e = @element.replay_script(rt, chunk, elm_shaper, host, clip)
    let s = @signal_replay.replay_script(replay, chunk)
    let es = elm_snapshot(rt, e[0])
    let ss = signal_snapshot(app, s[0])
    elm.push(
      (es.result, es.clicks, es.visible[2], rt.scene().is_stale_since_accept()),
    )
    signal.push(
      (
        ss.result,
        ss.clicks,
        ss.visible[2],
        app.host().driver().scene().is_stale_since_accept(),
      ),
    )
  }
  assert_eq(elm, [
    (Some(Accepted), 0, "Clicks: 0", false),
    (Some(Retry), 1, "Clicks: 1", true),
    (Some(Accepted), 2, "Clicks: 2", false),
    (None, 2, "Clicks: 2", false),
    (None, 2, "Clicks: 2", false),
  ])
  assert_eq(signal, [
    (Some(Accepted), 0, "Clicks: 0", false),
    (Some(Retry), 1, "Clicks: 1", true),
    (Some(Accepted), 1, "Clicks: 1", false),
    (Some(Accepted), 2, "Clicks: 2", false),
    (None, 2, "Clicks: 2", false),
  ])
}
