///|
priv enum P60DragTarget {
  Enabled
  Shifted
  Disabled
  Unbound
  Removed
  Mapped
}

///|
priv enum P60DragMsg {
  Report(@element.DragEvent)
  SetTarget(P60DragTarget)
}

///|
priv struct P60DragState {
  target : P60DragTarget
  events : Array[@element.DragEvent]
}

///|
let p60_drag_key : UInt64 = @element.hash_key_str("p60-drag-target")

///|
fn[Msg] p60_drag_node() -> @element.Element[Msg] {
  @element.div().key(p60_drag_key).w_pt(40.0).h_pt(30.0)
}

///|
priv struct P60DragHarness {
  rt : @element.Runtime[P60DragState, P60DragMsg]
  shaper : @engine.DeterministicMetricsShaper
  host : @element.RecordingHostOutbound
  clip : @element.MemoryClipboard
  mut time : UInt64
}

///|
fn P60DragHarness::new(target : P60DragTarget) -> P60DragHarness raise {
  let app : @element.App[P60DragState, P60DragMsg] = {
    update: fn(state, msg) {
      match msg {
        Report(event) => { ..state, events: state.events + [event], }
        SetTarget(target) => { ..state, target, }
      }
    },
    view: fn(state) {
      let padding : Float = if state.target is Shifted { 24.0 } else { 12.0 }
      let root = @element.div().col().padding(padding)
      if state.target is Removed {
        return root
      }
      let node = p60_drag_node()
      let node = match state.target {
        Enabled | Shifted => node.on_drag(event => Report(event))
        Disabled => node.on_drag(event => Report(event)).disabled()
        Unbound | Removed => node
        Mapped => {
          let source : @element.Element[@element.DragEvent] = p60_drag_node().on_drag(event =>
              event,
          )
          source.map(event => Report(event))
        }
      }
      root.child(node)
    },
    on_host: fn(_) { None },
  }
  let h = {
    rt: @element.Runtime::new(app, { target, events: [], }, 240.0, 160.0, 1.0),
    shaper: @engine.DeterministicMetricsShaper::new(),
    host: @element.RecordingHostOutbound::new(),
    clip: @element.MemoryClipboard::new(),
    time: 1000UL,
  }
  h.frame([])
  h
}

///|
fn P60DragHarness::frame(
  self : P60DragHarness,
  events : Array[@engine.HostEvent],
) -> Unit raise {
  let accepted = self.rt.frame_with_host(
    events,
    self.time,
    self.shaper,
    self.host,
    self.clip,
    fn(_) { Accepted },
  )
  assert_true(accepted is None || accepted is Some(Accepted))
  self.time += 1000UL
}

///|
fn P60DragHarness::pointer(
  self : P60DragHarness,
  phase : @engine.PointerPhase,
  x : Float,
  y : Float,
  seq~ : UInt32 = 1U,
  button~ : @engine.PointerButton = Primary,
) -> Unit raise {
  self.frame([Pointer(1U, self.time, seq, phase, button, 0U, x, y)])
}

///|
fn P60DragHarness::start(self : P60DragHarness) -> Unit raise {
  self.pointer(Down, 20.0, 18.0)
}

///|
fn p60_drag_report(
  phase : @engine.PointerPhase,
  x_pt : Float,
  y_pt : Float,
  start_x_pt~ : Float = 20.0,
  start_y_pt~ : Float = 18.0,
) -> @element.DragEvent {
  {
    phase,
    x_pt,
    y_pt,
    start_x_pt,
    start_y_pt,
    rect: { x: 12.0, y: 12.0, w: 40.0, h: 30.0, },
  }
}

///|
test "p60 drag-only target captures and reports outside Move and Up with the Down rectangle" {
  let h = P60DragHarness::new(Enabled)
  let scene = h.rt.scene()
  let id = scene.find_unique_by_key(p60_drag_key)
  assert_true(id.is_present())
  assert_eq(scene.control_flags_of(id) & @engine.ctrl_scroll_only, 0U)
  h.start()
  assert_eq(scene.captured_pointer(), id)
  h.rt.dispatch_msg(SetTarget(Shifted))
  h.frame([])
  assert_eq(scene.abs_rect(id).unwrap().x, 24.0)
  h.pointer(Move, 127.0, 70.0)
  h.pointer(Up, 185.0, 94.0)
  h.pointer(Cancel, 0.0, 0.0)
  assert_eq(h.rt.state().events, [
    p60_drag_report(Down, 20.0, 18.0),
    p60_drag_report(Move, 127.0, 70.0),
    p60_drag_report(Up, 185.0, 94.0),
  ])
}

///|
test "p60 host Cancel uses the last reported position and ends the drag once" {
  let h = P60DragHarness::new(Enabled)
  h.start()
  h.pointer(Move, 100.0, 45.0)
  h.pointer(Cancel, 0.0, 0.0)
  h.pointer(Up, 110.0, 50.0)
  assert_eq(h.rt.state().events, [
    p60_drag_report(Down, 20.0, 18.0),
    p60_drag_report(Move, 100.0, 45.0),
    p60_drag_report(Cancel, 100.0, 45.0),
  ])
}

///|
test "p60 explicit capture cancellation ends the drag once" {
  let h = P60DragHarness::new(Enabled)
  h.start()
  assert_eq(h.rt.cancel_pointer_capture(), 1U)
  let _ = h.rt.cancel_pointer_capture()
  h.pointer(Up, 110.0, 50.0)
  assert_eq(h.rt.state().events, [
    p60_drag_report(Down, 20.0, 18.0),
    p60_drag_report(Cancel, 20.0, 18.0),
  ])
}

///|
test "p60 a new primary Down cancels the previous drag before starting the next one" {
  let h = P60DragHarness::new(Enabled)
  h.start()
  h.pointer(Move, 85.0, 42.0)
  h.pointer(Down, 26.0, 24.0, seq=2U)
  h.pointer(Up, 85.0, 42.0)
  h.pointer(Up, 100.0, 80.0, seq=2U)
  assert_eq(h.rt.state().events, [
    p60_drag_report(Down, 20.0, 18.0),
    p60_drag_report(Move, 85.0, 42.0),
    p60_drag_report(Cancel, 85.0, 42.0),
    p60_drag_report(Down, 26.0, 24.0, start_x_pt=26.0, start_y_pt=24.0),
    p60_drag_report(Up, 100.0, 80.0, start_x_pt=26.0, start_y_pt=24.0),
  ])
}

///|
test "p60 reconcile cancels a disabled, removed, or unbound drag target" {
  for target in [Disabled, Removed, Unbound] {
    let h = P60DragHarness::new(Enabled)
    h.start()
    h.pointer(Move, 90.0, 54.0)
    h.rt.dispatch_msg(SetTarget(target))
    h.frame([])
    assert_eq(h.rt.state().events, [
      p60_drag_report(Down, 20.0, 18.0),
      p60_drag_report(Move, 90.0, 54.0),
      p60_drag_report(Cancel, 90.0, 54.0),
    ])
    h.pointer(Up, 90.0, 54.0)
    assert_eq(h.rt.state().events.length(), 3)
  }
}

///|
test "p60 a disabled drag target never starts a session" {
  let h = P60DragHarness::new(Disabled)
  h.start()
  h.pointer(Move, 21.0, 19.0)
  h.pointer(Up, 22.0, 20.0)
  assert_eq(h.rt.state().events, [])
  assert_false(h.rt.scene().captured_pointer().is_present())
}

///|
test "p60 unrelated pointer sequences cannot advance or end a drag" {
  let h = P60DragHarness::new(Enabled)
  h.start()
  h.pointer(Move, 125.0, 88.0, seq=2U)
  h.pointer(Up, 125.0, 88.0, seq=2U)
  h.pointer(Move, 103.0, 29.0)
  h.pointer(Up, 114.0, 31.0)
  assert_eq(h.rt.state().events, [
    p60_drag_report(Down, 20.0, 18.0),
    p60_drag_report(Move, 103.0, 29.0),
    p60_drag_report(Up, 114.0, 31.0),
  ])
}

///|
test "p60 Element map forwards drag reports to the mapped message type" {
  let h = P60DragHarness::new(Mapped)
  h.start()
  h.pointer(Up, 90.0, 54.0)
  assert_eq(h.rt.state().events, [
    p60_drag_report(Down, 20.0, 18.0),
    p60_drag_report(Up, 90.0, 54.0),
  ])
}

///|
test "p60 secondary and auxiliary buttons neither start nor interrupt a drag" {
  let h = P60DragHarness::new(Enabled)
  for button in [@engine.PointerButton::Secondary, Aux] {
    h.pointer(Down, 20.0, 18.0, seq=2U, button~)
    h.pointer(Up, 20.0, 18.0, seq=2U, button~)
  }
  assert_eq(h.rt.state().events, [])
  h.start()
  for button in [@engine.PointerButton::Secondary, Aux] {
    h.pointer(Down, 20.0, 18.0, seq=2U, button~)
    h.pointer(Up, 20.0, 18.0, seq=2U, button~)
  }
  h.pointer(Up, 90.0, 54.0)
  assert_eq(h.rt.state().events, [
    p60_drag_report(Down, 20.0, 18.0),
    p60_drag_report(Up, 90.0, 54.0),
  ])
}

///|
test "p60 disposing the runtime drops the drag silently" {
  let h = P60DragHarness::new(Enabled)
  h.start()
  h.rt.dispose(h.shaper, @engine.DeterministicIconPort::new())
  assert_eq(h.rt.state().events, [p60_drag_report(Down, 20.0, 18.0)])
}
