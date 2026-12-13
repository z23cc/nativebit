///|
test "p60 reconcile in the Down batch never starts a stale drag" {
  for target in [Disabled, Unbound, Removed] {
    let h = P60DragHarness::new(Enabled)
    h.rt.dispatch_msg(SetTarget(target))
    h.start()
    assert_eq(h.rt.state().events.map(ev => ev.phase), [])
  }
}

///|
test "p60 a Down that opens a modal cancels the drag it started" {
  let app : @element.App[Array[@engine.PointerPhase], @engine.PointerPhase] = {
    update: fn(state, msg) { state + [msg] },
    view: fn(st) {
      let main = @element.div()
        .col()
        .padding(12.0)
        .child(p60_drag_node().on_drag(ev => ev.phase))
      let layers = if st.is_empty() {
        []
      } else {
        [
          @element.overlay_entry(
            2UL,
            @element.div().w_pt(70.0).h_pt(30.0),
            modal=true,
          ),
        ]
      }
      @element.layer_stack(main, layers)
    },
    on_host: fn(_) { None },
  }
  let rt = @element.Runtime::new(app, [], 240.0, 160.0, 1.0)
  let shaper = @engine.DeterministicMetricsShaper::new()
  let _ = rt.frame([], 1UL, shaper, fn(_) { Accepted })
  let _ = rt.frame(
    [Pointer(1U, 2UL, 1U, Down, Primary, 0U, 20.0, 18.0)],
    2UL,
    shaper,
    fn(_) { Accepted },
  )
  assert_false(rt.scene().captured_pointer().is_present())
  assert_false(
    rt
    .scene()
    .is_node_interactive_in_stack(rt.scene().find_unique_by_key(p60_drag_key)),
  )
  let _ = rt.frame(
    [
      Pointer(1U, 3UL, 1U, Move, Primary, 0U, 100.0, 18.0),
      Pointer(1U, 4UL, 1U, Up, Primary, 0U, 110.0, 18.0),
    ],
    4UL,
    shaper,
    fn(_) { Accepted },
  )
  assert_eq(rt.state(), [Down, Cancel])
}

///|
test "p60 drag rect comes from the accepted frame after Retry" {
  let h = P60DragHarness::new(Enabled)
  h.rt.dispatch_msg(SetTarget(Shifted))
  let ret = h.rt.frame([], h.time, h.shaper, fn(_) { Retry })
  assert_true(ret is Some(Retry))
  h.start()
  assert_eq(h.rt.state().events[0].rect.x, 12.0)
}

///|
test "p60 on_click and on_drag on one node report down, up, click" {
  let app : @element.App[Array[String], String] = {
    update: fn(state, msg) { state + [msg] },
    view: fn(_) {
      @element.div()
      .col()
      .padding(12.0)
      .child(
        p60_drag_node()
        .on_click("click")
        .on_drag(ev => if ev.phase is Down { "down" } else { "up" }),
      )
    },
    on_host: fn(_) { None },
  }
  let rt = @element.Runtime::new(app, [], 240.0, 160.0, 1.0)
  let shaper = @engine.DeterministicMetricsShaper::new()
  let _ = rt.frame([], 1UL, shaper, fn(_) { Accepted })
  let _ = rt.frame(
    [
      Pointer(1U, 2UL, 1U, Down, Primary, 0U, 20.0, 18.0),
      Pointer(1U, 3UL, 1U, Up, Primary, 0U, 20.0, 18.0),
    ],
    4UL,
    shaper,
    fn(_) { Accepted },
  )
  assert_eq(rt.state(), ["down", "up", "click"])
}
