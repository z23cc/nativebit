///|
test "replacing a job releases it first and ignores stale delivery" {
  let log : Array[String] = []
  let slot = @element.TaskSlot::new((h : String) => log.push("release " + h))
  assert_eq(slot.ticket(), 0)
  slot.start(1, () => Some("A"))
  slot.start(2, () => {
    log.push("start B")
    Some("B")
  })
  slot.clear(ticket=1)
  for id in [1, 2] {
    slot.start(id, () => {
      log.push("unexpected restart")
      Some("C")
    })
  }
  assert_eq(slot.get(1), None)
  assert_eq(slot.get(2), Some("B"))
  slot.clear(ticket=2)
  slot.clear()
  assert_eq(slot.get(2), None)
  assert_eq(log, ["release A", "start B", "release B"])
}

///|
test "failed starts and cancellations cannot restart on the next poll" {
  let released : Array[Int32] = []
  let slot = @element.TaskSlot::new((h : Int32) => released.push(h))
  slot.start(1, () => Some(10))
  slot.start(2, () => None)
  assert_eq(slot.ticket(), 2)
  slot.start(2, () => Some(20))
  assert_eq(slot.get(2), None)
  slot.start(4, () => Some(40))
  slot.clear()
  slot.start(4, () => Some(41))
  assert_eq(slot.get(4), None)
  assert_eq(released, [10, 40])
}
