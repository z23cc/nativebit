///|
test "grouped Signal toolbar places navigation first and rechecks enabled items on activation" {
  let clicks = []
  let mut editing = false
  fn item(label : String, enabled : () -> Bool) -> SignalToolbarItem {
    { label, symbol: "circle", enabled, on_click: () => clicks.push(label), }
  }
  let back = item("Back", () => !editing)
  let add = item("Add", () => true)
  let save = item("Save", () => editing)
  let remove = item("Remove", () => !editing)
  let bar = SignalToolbar::grouped([[], [add, save], [], [remove]], navigation=[
    back,
  ])
  assert_eq(bar.items.map(it => it.label), ["Back", "Add", "Save", "Remove"])
  assert_eq(bar.placement, [1, 0, 0, 2])
  assert_eq(bar.enabled_mask(), 11U)
  bar.activate(0U)
  bar.activate(3U)
  editing = true
  // These presses were queued while both items were still enabled.
  bar.activate(0U)
  bar.activate(3U)
  bar.activate(4U)
  bar.activate(0xFFFF_FFFFU)
  assert_eq(clicks, ["Back", "Remove"])
  assert_eq(bar.enabled_mask(), 6U)
  bar.activate(2U)
  assert_eq(clicks, ["Back", "Remove", "Save"])
}
