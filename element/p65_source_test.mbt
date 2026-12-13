///|
fn p65_source_runtime() -> @element.Runtime[Array[Int32], Int32] {
  let app : @element.App[Array[Int32], Int32] = {
    update: (state, msg) => state + [msg],
    view: state => @element.text("Messages: \{state.length()}"),
    on_host: _ => None,
  }
  @element.Runtime::new(app, [], 120.0, 40.0, 1.0)
}

///|
test "p65 WindowSource polls the latest state and leaves an idle scene clean" {
  let rt = p65_source_runtime()
  let shaper = @engine.DeterministicMetricsShaper::new()
  let snapshots : Array[Array[Int32]] = []
  let source = @element.WindowSource::new(fn(state : Array[Int32]) {
    snapshots.push(state.copy())
    match snapshots.length() {
      1 | 4 => Waiting
      2 => Message(7)
      3 => Message(state.length() + 11)
      _ => Finished
    }
  })
  assert_eq(rt.frame([], 1UL, shaper, _ => Accepted), Some(Accepted))
  for (wait, capped) in [(-1, 16), (0, 0), (8, 8), (16, 16), (17, 16)] {
    assert_eq(source.cap_wait_ms(wait), capped)
  }
  assert_false(source.pump(rt))
  assert_eq(rt.state(), [])
  assert_false(rt.needs_tick())
  assert_eq(rt.frame([], 2UL, shaper, _ => Accepted), None)

  assert_true(source.pump(rt))
  assert_eq(rt.state(), [7])
  assert_true(rt.needs_tick())
  assert_true(source.pump(rt))
  assert_eq(rt.state(), [7, 12])
  assert_eq(rt.frame([], 3UL, shaper, _ => Accepted), Some(Accepted))
  assert_false(source.pump(rt))
  assert_eq(rt.state(), [7, 12])
  assert_false(rt.needs_tick())
  assert_eq(rt.frame([], 4UL, shaper, _ => Accepted), None)

  assert_false(source.pump(rt))
  assert_false(source.pump(rt))
  assert_eq(snapshots, [[], [], [7], [7, 12], [7, 12]])
  assert_eq(rt.state(), [7, 12])
  assert_false(rt.needs_tick())
  assert_eq(source.cap_wait_ms(-1), -1)
  assert_eq(source.cap_wait_ms(30), 30)
}

///|
test "p65 WindowSource stops without polling an already disposed runtime" {
  let rt = p65_source_runtime()
  let shaper = @engine.DeterministicMetricsShaper::new()
  let icons = @engine.DeterministicIconPort::new()
  let mut polls = 0
  let source = @element.WindowSource::new(fn(_ : Array[Int32]) {
    polls += 1
    Message(7)
  })
  rt.dispose(shaper, icons)
  assert_false(source.pump(rt))
  assert_false(source.pump(rt))
  assert_eq(polls, 0)
  assert_eq(rt.state(), [])
  assert_eq(source.cap_wait_ms(-1), -1)
  assert_eq(source.cap_wait_ms(30), 30)
}

///|
test "p65 WindowSource drops a message when its poll disposes the runtime" {
  let rt = p65_source_runtime()
  let shaper = @engine.DeterministicMetricsShaper::new()
  let icons = @engine.DeterministicIconPort::new()
  let mut polls = 0
  let source = @element.WindowSource::new(fn(_ : Array[Int32]) {
    polls += 1
    rt.dispose(shaper, icons)
    Message(7)
  })
  assert_false(source.pump(rt))
  assert_true(rt.is_disposed())
  assert_eq(rt.state(), [])
  assert_false(source.pump(rt))
  assert_eq(polls, 1)
  assert_eq(source.cap_wait_ms(-1), -1)
  assert_eq(source.cap_wait_ms(30), 30)
}
