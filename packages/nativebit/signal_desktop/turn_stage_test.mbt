///|
#cfg(target="native")
test "a headless desktop frame traces input, app, layout, paint and submit" {
  let seen : Array[@signal.TurnStage] = []
  let mut stage : @signal.TurnStage = Idle
  @signal.set_turn_monitor(
    Some(next => {
      let old = stage
      stage = next
      seen.push(next)
      old
    }),
  )
  defer @signal.set_turn_monitor(None)
  let backend = @signal_desktop.HeadlessWindows::new()
  let group = @signal_desktop.SignalWindowGroup::new(
    create=req => backend.create(req),
    cancel_quit=_ => (),
  )
  defer group.finish()
  let mut id = 0U
  group.turn(m => id = m.open(one_text, primary=true))
  group.dispatch(
    batch([Events(id, [Signal(id, 0UL, ViewportChanged(500, 400, 1.0))])]),
    _ => (),
  )
  group.step_all()
  for phase in [@signal.Input, App, Layout, Paint, Submit] {
    assert_true(seen.contains(phase))
  }
  assert_eq(stage, Idle)
}
