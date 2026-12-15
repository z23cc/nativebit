///|
test "grouped toolbar uses flat logical indices for masks and actions" {
  let back : ToolbarItem[Bool, String] = {
    label: "Back",
    symbol: "chevron.left",
    action: state => if state { Some("back") } else { None },
  }
  let add : ToolbarItem[Bool, String] = {
    label: "Add",
    symbol: "plus",
    action: state => if state { None } else { Some("add") },
  }
  let remove : ToolbarItem[Bool, String] = {
    label: "Remove",
    symbol: "minus",
    action: state => if state { Some("remove") } else { None },
  }
  let toolbar = Toolbar::grouped([[add], [remove]], navigation=[back])
  assert_eq(toolbar.enabled(true), 5U)
  assert_eq(toolbar.enabled(false), 2U)
  assert_eq(toolbar.activate(true, 0U), Some("back"))
  assert_eq(toolbar.activate(true, 1U), None)
  assert_eq(toolbar.activate(true, 2U), Some("remove"))
  assert_eq(toolbar.activate(true, 3U), None)
  assert_eq(toolbar.activate(false, 1U), Some("add"))
  assert_eq(toolbar.activate(false, 2U), None)
}
