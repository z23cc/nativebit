///|
test "a mistake says which node it is about, by name when it has one" {
  let node : @engine.StableId = { idx: 7, gen: 2, }
  let fault = @signal.Fault::new(LayoutNeverEnds, node~)
  let lines = @faults.text(fault, node="sidebar").split("\n").to_array()
  assert_true(lines[0].has_prefix("NB0102 The layout never comes to rest."))
  assert_eq(lines[1:].map(line => line.trim().split(":").to_array()[0]), [
    "Cause", "Fix", "Node", "More",
  ])
  assert_eq(lines[3], "  Node: sidebar")
  assert_eq(lines[4], "  More: docs/faults.md#nb0102")
  assert_true(@faults.text(fault).contains("\n  Node: slot 7, generation 2\n"))
  assert_false(
    @faults.text(@signal.Fault::new(TurnNeverEnds)).contains("Node:"),
  )
}
