///|
test "locked motion from ring to app" {
  let (desktop, _, host) = list_host()
  assert_eq(desktop.step(@engine.DeterministicMetricsShaper::new()), 0)
  let d = host.driver()
  let token = Ref(0U)
  let ops = []
  d.set_pointer_lock_port((g, take) => {
    token.val = g
    ops.push(take)
    true
  })
  let x = Ref((0.0 : Float))
  assert_true(
    d.lock_pointer(d.root().unwrap(), (dx, _) => x.val += dx, _ => ()),
  )
  desktop.handle_events([
    Pointer(1U, 0UL, token.val, Down, Primary, 0x8000U, 0, 0),
  ])
  let bytes = @engine.encode_event_ring([
    Pointer(1U, 0UL, token.val, Move, Primary, 0x8000U, 3, 1),
  ])
  desktop.handle_events(@engine.decode_event_ring(bytes))
  assert_eq(x.val, 3)
  assert_eq(desktop.shutdown(), 0)
  assert_eq(ops, [true, false])
}
