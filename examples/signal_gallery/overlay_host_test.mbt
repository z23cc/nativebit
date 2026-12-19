///|
let role_menu : UInt32 = 8U

///|
let role_menu_item : UInt32 = 9U

///|
let role_tooltip : UInt32 = 21U

///|
let role_status : UInt32 = 22U

///|
let role_modal : UInt32 = 23U

///|
fn Rig::has_role(self : Rig, role : UInt32) -> Bool {
  self.ax().iter().any(r => r.role == role)
}

///|
test "on a RuntimeHost the Layers page opens its dialog, toast and tooltip in turn" {
  let r = rig()
  r.click(r.node(role_tab, "Layers"))
  r.click(r.node(role_button, "Review changes"))
  assert_true(r.g.layers().0)
  let _ = r.node(role_modal, "Save changes?")
  assert_true(r.focus_is(role_button, "Cancel"))
  assert_false(r.has_role(role_tooltip))
  r.press(@engine.vk_escape) |> ignore
  assert_false(r.g.layers().0)
  assert_false(r.has_role(role_modal))
  assert_true(r.focus_is(role_button, "Review changes"))
  let _ = r.node(role_tooltip, "Preview before saving")
  r.click(r.node(role_button, "Show toast"))
  let _ = r.node(role_status, "Preview ready")
  assert_false(r.has_role(role_tooltip))
  assert_true(r.focus_is(role_button, "Show toast"))
  r.click(r.node(role_button, "Dismiss toast"))
  assert_false(r.has_role(role_status))
  r.click(r.node(role_button, "Review changes"))
  r.click(r.node(role_button, "Save"))
  assert_false(r.g.layers().0)
  assert_eq(r.g.layers().1, Some("Changes saved"))
  let _ = r.node(role_status, "Changes saved")
}

///|
test "on a RuntimeHost the Sort menu opens from its button, picks and closes on Escape" {
  let r = rig()
  r.click(r.node(role_button, "Sort"))
  assert_true(r.g.menu().is_open())
  assert_true(r.has_role(role_menu))
  let _ = r.node(role_menu_item, "Palette order")
  r.click(r.node(role_menu_item, "Reverse order"))
  assert_false(r.g.menu().is_open())
  assert_false(r.has_role(role_menu))
  assert_eq(r.g.sort(), (true, false))
  assert_true(r.focus_is(role_button, "Sort"))
  r.press(@engine.vk_return) |> ignore
  assert_true(r.g.menu().is_open())
  r.press(@engine.vk_escape) |> ignore
  assert_false(r.g.menu().is_open())
  assert_true(r.focus_is(role_button, "Sort"))
  assert_eq(r.g.sort(), (true, false))
}

///|
test "the Gallery remounts 100 times with its dialog and menu open and leaves nothing behind" {
  let g = @gallery.Gallery::load(platform="test")
  let r : Rig = {
    g,
    shaper: @engine.DeterministicMetricsShaper::new(),
    w: 960.0,
    h: 720.0,
  }
  let driver = r.driver()
  let graph = driver.graph()
  let scopes0 = graph.live_scopes()
  let subs0 = graph.live_subscriptions()
  let nodes0 = driver.scene().live_node_count()
  for _ in 0..<100 {
    assert_eq(g.host().mount(), 0)
    r.frame()
    r.click(r.node(role_button, "Sort"))
    assert_true(r.has_role(role_menu))
    r.press(@engine.vk_escape) |> ignore
    r.click(r.node(role_tab, "Layers"))
    r.click(r.node(role_button, "Review changes"))
    assert_true(r.has_role(role_modal))
    assert_eq(g.host().dispose(g.host().root_scope()), 0)
    assert_true(driver.root() is None)
    assert_eq(graph.live_scopes(), scopes0)
    assert_eq(graph.live_subscriptions(), subs0)
    assert_eq(driver.scene().live_node_count(), nodes0)
  }
}

///|
/// Elm `gallery_wbtest`: "Gallery restores Review focus after opening by AX Press from Show toast".
test "a dialog opened by AX Press while focus is elsewhere closes back onto its opener" {
  let r = rig()
  r.click(r.node(role_tab, "Layers"))
  r.click(r.node(role_button, "Show toast"))
  assert_true(r.focus_is(role_button, "Show toast"))
  assert_true(r.has_role(role_status))
  assert_true(
    r
    .driver()
    .push_ax_action_packed(1, r.node(role_button, "Review changes").packed),
  )
  r.frame()
  let _ = r.node(role_modal, "Save changes?")
  assert_true(r.focus_is(role_button, "Cancel"))
  r.press(@engine.vk_escape) |> ignore
  assert_true(r.focus_is(role_button, "Review changes"))
  let _ = r.node(role_tooltip, "Preview before saving")
}

///|
/// D1b3 review R7, as Elm's Gallery: PageDown in the Sort menu reaches its last row and Return
/// runs it.
test "the Sort menu pages to its last row and Return disables the list" {
  let r = rig()
  r.click(r.node(role_button, "Sort"))
  r.press(@engine.vk_page_down) |> ignore
  assert_eq(r.g.menu().levels[0].active, 3)
  r.press(@engine.vk_return) |> ignore
  assert_false(r.g.menu().is_open())
  assert_eq(r.g.sort(), (false, true))
}
