///|
extern "C" fn tick() -> Unit = "nb_stall_tick"

///|
extern "C" fn wait_for_report() -> Int32 = "nb_stall_wait_for_report"

///|
test "desktop reports a stopped callback after it returns, excluding poll and native modal" {
  let events : Array[Stall] = []
  let mut reported : Int32 = 0
  let mut inside = false
  let mut wrong = false
  assert_true(watch(limit_ms=0, _ => ()) is Err(BadLimit))
  let close = watch(limit_ms=50, e => {
    if inside {
      wrong = true
    }
    events.push(e)
  }).unwrap()
  defer close()
  assert_true(watch(limit_ms=100, _ => ()) is Err(Busy))
  let mut release = () => ()
  let mut turns = 0
  @signal_desktop.drive(
    m => release = m.hold(),
    poll=(_, _) => {
      for _ in 0..<9 {
        tick()
      }
      { items: [], max_barrier_serial: 0UL, }
    },
    create=_ => abort("no window"),
    ack=_ => (),
    cancel_quit=_ => (),
    on_turn=_ => {
      turns += 1
      if turns == 1 {
        modal(() => {
          for _ in 0..<9 {
            tick()
          }
        })
        inside = true
        reported = wait_for_report()
        // Keep the callback blocked after the claim to expose duplicate reports.
        for _ in 0..<17 {
          tick()
        }
        inside = false
      } else {
        release()
      }
    },
  )
  assert_eq(reported, 2)
  assert_false(wrong)
  assert_eq(events.length(), 1)
  assert_eq(events[0].stage, App)
  assert_true(
    events[0].duration_ms >= 50 && events[0].resumed_ms >= events[0].duration_ms,
  )
  close()
  close()
  watch(limit_ms=100, _ => ()).unwrap()()
}
