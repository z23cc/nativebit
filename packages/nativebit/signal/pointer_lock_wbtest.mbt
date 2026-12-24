///|
test "lock generations skip zero and a stale grant stays out of the new lock" {
  let d = SceneDriver::new(Graph::new())
  let n = d.mount_root(1UL).unwrap()
  assert_true(d.frame(@engine.DeterministicMetricsShaper::new()) is Staged(_))
  d.lock_gen = 0xffffffffU
  d.set_pointer_lock_port((_, _) => true)
  let results = []
  assert_true(d.lock_pointer(n, (_, _) => (), r => results.push(r)))
  assert_eq(d.lock_gen, 1U)
  d.push_pointer(0, 0, Down, mods=0x8000U, seq_id=0xffffffffU)
  assert_true(results.is_empty())
  d.push_pointer(0, 0, Down, mods=0x8000U, seq_id=1U)
  d.unlock_pointer()
  assert_true(results == [Acquired, Released])
}
