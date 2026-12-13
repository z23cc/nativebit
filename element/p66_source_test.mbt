///|
test "p66 WindowSource activity only caps waits and Finished detaches it" {
  let rt = p65_source_runtime()
  let shaper = @engine.DeterministicMetricsShaper::new()
  let mut active = false
  let snapshots : Array[Array[Int32]] = []
  let source = @element.WindowSource::new(
    fn(state : Array[Int32]) {
      snapshots.push(state.copy())
      match snapshots.length() {
        1 => {
          active = true
          Waiting
        }
        2 => {
          active = false
          Message(7)
        }
        _ => Finished
      }
    },
    active=() => active,
  )
  assert_eq(rt.frame([], 1UL, shaper, _ => Accepted), Some(Accepted))
  assert_eq(source.cap_wait_ms(-1), -1)
  assert_eq(source.cap_wait_ms(30), 30)
  assert_true(snapshots.is_empty())

  assert_false(source.pump(rt))
  assert_eq(snapshots, [[]])
  assert_false(rt.needs_tick())
  for (wait, capped) in [(-1, 16), (0, 0), (8, 8), (16, 16), (30, 16)] {
    assert_eq(source.cap_wait_ms(wait), capped)
  }

  assert_true(source.pump(rt))
  assert_eq(rt.state(), [7])
  assert_true(rt.needs_tick())
  assert_eq(source.cap_wait_ms(-1), -1)
  assert_eq(source.cap_wait_ms(30), 30)
  assert_eq(rt.frame([], 2UL, shaper, _ => Accepted), Some(Accepted))

  assert_false(source.pump(rt))
  assert_eq(snapshots, [[], [], [7]])
  assert_false(rt.needs_tick())
  active = true
  assert_eq(source.cap_wait_ms(-1), -1)
  assert_eq(source.cap_wait_ms(30), 30)
  assert_false(source.pump(rt))
  assert_eq(snapshots, [[], [], [7]])
}
