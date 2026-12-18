///|
/// Regression tests for the shared layer core's focus handoff (D1a R4): a layer that opens
/// while the focused layer leaves inherits the leaving layer's restore target, and the node
/// that loses focus to a leaving layer drops its focus-visible state.
priv struct RcState {
  a : @element.OverlayPhase?
  b : Bool
}

///|
priv enum RcMsg {
  SetA(@element.OverlayPhase?)
  SetB(Bool)
  Swap(@element.OverlayPhase?)
  Noop
}

///|
fn rc_button(key : String) -> @element.Element[RcMsg] {
  @element.div()
  .key_str(key)
  .w_pt(80.0)
  .h_pt(30.0)
  .focusable()
  .on_click(Noop)
  .child(@element.text(key))
}

///|
fn rc_app() -> @element.App[RcState, RcMsg] {
  let a_id = @element.hash_key_str("rc_layer_a")
  let b_id = @element.hash_key_str("rc_layer_b")
  {
    update: fn(s, msg) {
      match msg {
        SetA(p) => { ..s, a: p, }
        SetB(v) => { ..s, b: v, }
        Swap(p) => { a: p, b: true, }
        Noop => s
      }
    },
    view: fn(s) {
      let main = @element.div()
        .key_str("rc_main")
        .col()
        .child(rc_button("rc_m"))
      let layers : Array[@element.OverlayEntry[RcMsg]] = []
      match s.a {
        Some(phase) =>
          layers.push(
            @element.overlay_entry(
              a_id,
              @element.div().key_str("rc_a_body").child(rc_button("rc_a1")),
              phase~,
              modal=true,
              autofocus=true,
              restore_focus=true,
            ),
          )
        None => ()
      }
      if s.b {
        layers.push(
          @element.overlay_entry(
            b_id,
            @element.div().key_str("rc_b_body").child(rc_button("rc_b1")),
            modal=true,
            autofocus=true,
            restore_focus=true,
          ),
        )
      }
      @element.layer_stack(main, layers)
    },
    on_host: fn(_) { None },
  }
}

///|
priv struct RcHarness {
  rt : @element.Runtime[RcState, RcMsg]
  shaper : @engine.DeterministicMetricsShaper
  host : @element.RecordingHostOutbound
  clip : @element.MemoryClipboard
  mut now : UInt64
}

///|
fn RcHarness::new() -> RcHarness {
  {
    rt: @element.Runtime::new(
      rc_app(),
      { a: None, b: false, },
      400.0,
      300.0,
      1.0,
    ),
    shaper: @engine.DeterministicMetricsShaper::new(),
    host: @element.RecordingHostOutbound::new(),
    clip: @element.MemoryClipboard::new(),
    now: 1000UL,
  }
}

///|
fn RcHarness::frame(
  self : RcHarness,
  events : Array[@engine.HostEvent],
) -> Unit raise {
  self.now = self.now + 1000UL
  let _ = self.rt.frame_with_host(
    events,
    self.now,
    self.shaper,
    self.host,
    self.clip,
    fn(_) { Accepted },
  )
}

///|
fn RcHarness::send(self : RcHarness, msg : RcMsg) -> Unit raise {
  self.rt.dispatch_msg(msg)
  self.frame([])
}

///|
fn RcHarness::id(self : RcHarness, key : String) -> @engine.StableId {
  self.rt.scene().find_unique_by_key(@element.hash_key_str(key))
}

///|
/// Tab from no focus lands on the main button, keyboard-style (focus-visible on).
fn RcHarness::focus_main(self : RcHarness) -> Unit raise {
  self.frame([])
  self.frame([Key(1U, self.now, 48U, 0U, Down, false, false, 0U, 0UL, "", [])])
  assert_eq(self.rt.scene().focused_id(), self.id("rc_m"))
}

///|
test "E1: a layer opened while the focused layer exits restores to the exiting layer's target" {
  for close_both in [false, true] {
    let h = RcHarness::new()
    h.focus_main()
    h.send(SetA(Some(Open)))
    assert_eq(h.rt.scene().focused_id(), h.id("rc_a1"))
    // One update: A starts exiting and B opens. B takes focus by autofocus.
    h.send(Swap(Some(Exiting)))
    assert_eq(h.rt.scene().focused_id(), h.id("rc_b1"))
    if close_both {
      h.rt.dispatch_msg(SetA(None))
    }
    h.send(SetB(false))
    assert_eq(h.rt.scene().focused_id(), h.id("rc_m"))
  }
}

///|
test "E1: a layer opened while the focused layer is removed restores to the removed layer's target" {
  let h = RcHarness::new()
  h.focus_main()
  h.send(SetA(Some(Open)))
  assert_eq(h.rt.scene().focused_id(), h.id("rc_a1"))
  h.send(Swap(None))
  assert_eq(h.rt.scene().focused_id(), h.id("rc_b1"))
  h.send(SetB(false))
  assert_eq(h.rt.scene().focused_id(), h.id("rc_m"))
}

///|
test "E1: a truly nested layer still restores into the layer it was opened from" {
  let h = RcHarness::new()
  h.focus_main()
  h.send(SetA(Some(Open)))
  h.send(SetB(true))
  assert_eq(h.rt.scene().focused_id(), h.id("rc_b1"))
  h.send(SetB(false))
  assert_eq(h.rt.scene().focused_id(), h.id("rc_a1"))
}

///|
test "E2: the node focused inside an exiting layer drops its focus-visible state" {
  let h = RcHarness::new()
  h.focus_main()
  h.send(SetA(Some(Open)))
  let a1 = h.id("rc_a1")
  assert_eq(h.rt.scene().focused_id(), a1)
  assert_true(h.rt.scene().is_focus_visible())
  let StateMask(before) = h.rt.scene().node_state_mask(a1)
  assert_true((before & @engine.state_focus_visible) != 0U)
  h.send(SetA(Some(Exiting)))
  assert_eq(h.rt.scene().focused_id(), h.id("rc_m"))
  let StateMask(after) = h.rt.scene().node_state_mask(a1)
  assert_eq(after & @engine.state_focus_visible, 0U)
}
