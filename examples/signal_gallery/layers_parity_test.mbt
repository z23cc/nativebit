///|
/// gallery_wbtest: Gallery replays layout, theme, controls and accessibility together.
test "D1b3 Gallery Sort skips Most used and preserves the chosen color in both orders" {
  let r = rig()
  let sort = r.node(role_button, "Sort")
  assert_true(sort.y + sort.h <= r.node(role_list, "Accent colors").y)
  assert_true(r.driver().push_ax_action_packed(2, sort.packed))
  r.press(@engine.vk_return) |> ignore
  assert_true(r.g.menu().is_open())
  let off = r.node(role_menu_item, "Most used")
  assert_false(flag(off, f_enabled) || flag(off, f_press))
  assert_false(r.driver().push_ax_action_packed(1, off.packed))
  r.click(off)
  assert_true(r.g.menu().is_open())
  assert_eq(r.g.sort(), (false, false))
  r.press(@engine.vk_down) |> ignore
  assert_eq(r.g.menu().levels[0].active, 2)
  r.press(@engine.vk_return) |> ignore
  assert_false(r.g.menu().is_open())
  assert_eq(r.g.sort(), (true, false))
  assert_eq(r.node(role_row, "Slate").row_index, 0)
  assert_true(r.has_node(role_static, "Current: Iris"))
  r.click(r.node(role_button, "Sort"))
  r.click(r.node(role_menu_item, "Palette order"))
  assert_false(r.g.menu().is_open())
  assert_eq(r.g.sort(), (false, false))
  let ocean = r.node(role_row, "Ocean")
  assert_eq((ocean.row_index, ocean.row_count), (1, 24))
  assert_true(flag(ocean, f_enabled | f_press))
  r.press(@engine.vk_tab) |> ignore
  assert_true(r.focus_is(role_list, "Accent colors"))
}

///|
/// gallery_wbtest: Gallery replays layout, theme, controls and accessibility together.
test "D1b3 Gallery Disable list excludes rows from input until Enable list" {
  let r = rig()
  r.click(r.node(role_button, "Dark theme"))
  r.click(r.node(role_row, "Ocean"))
  r.click(r.node(role_button, "Sort"))
  r.click(r.node(role_menu_item, "Disable list"))
  assert_eq(r.g.sort(), (false, true))
  assert_false(flag(r.node(role_list, "Accent colors"), f_enabled))
  for row in r.ax() {
    if row.role == role_row {
      assert_false(flag(row, f_enabled) || flag(row, f_press))
    }
  }
  assert_true(r.focus_is(role_button, "Sort"))
  r.press(@engine.vk_tab) |> ignore
  assert_true(r.focus_is(role_button, "Light theme"))
  let iris = r.node(role_row, "Iris")
  assert_false(r.driver().push_ax_action_packed(1, iris.packed))
  r.click(iris)
  assert_eq(r.g.list_rows().1, 1)
  assert_true(r.has_node(role_static, "Current: Ocean"))
  r.click(r.node(role_button, "Sort"))
  r.click(r.node(role_menu_item, "Enable list"))
  assert_true(flag(r.node(role_list, "Accent colors"), f_enabled))
  r.press(@engine.vk_tab) |> ignore
  assert_true(r.focus_is(role_list, "Accent colors"))
  let enabled = r.node(role_row, "Iris")
  assert_true(flag(enabled, f_enabled | f_press))
  r.click(enabled)
  assert_eq(r.g.list_rows().1, 0)
  assert_true(r.has_node(role_static, "Current: Iris"))
  assert_true(r.g.dark())
  assert_eq(r.g.sort(), (false, false))
}

///|
/// gallery_wbtest: check_layer_roles. Zero means no overlay.
fn Rig::check_overlay(self : Rig, expected : UInt32) -> Unit raise {
  let nodes = self.ax()
  for role in [role_modal, role_status, role_tooltip] {
    let matches = nodes.filter(n => n.role == role)
    assert_eq(matches.length(), if role == expected { 1 } else { 0 })
    for n in matches {
      assert_eq(n.flags & (f_focused | f_press | f_settable), 0U)
      assert_false(self.driver().push_ax_action_packed(1, n.packed))
      assert_false(self.driver().push_ax_action_packed(2, n.packed))
    }
  }
}

///|
test "D1b3 Gallery tooltip describes its opener and Escape suppresses both activation paths" {
  let r = rig()
  r.click(r.node(role_tab, "Layers"))
  r.check_overlay(0U)
  let review = r.node(role_button, "Review changes")
  let hover = () => {
    r
    .driver()
    .push_pointer(review.x + review.w / 2.0, review.y + review.h / 2.0, Move)
  }
  let leave = () => r.driver().push_pointer(1.0, 1.0, Move)
  r.press(@engine.vk_tab) |> ignore
  r.check_overlay(role_tooltip)
  let tip = r.node(role_tooltip, "Preview before saving")
  let nodes = r.ax()
  assert_true(tip.row_index >= 0 && tip.row_index < nodes.length())
  assert_eq(nodes[tip.row_index].packed, review.packed)
  hover()
  r.frame()
  r.press(@engine.vk_escape) |> ignore
  r.check_overlay(0U)
  assert_true(r.focus_is(role_button, "Review changes"))
  leave()
  r.frame()
  hover()
  r.check_overlay(0U)
  r.press(@engine.vk_tab) |> ignore
  assert_true(r.focus_is(role_button, "Show toast"))
  r.check_overlay(0U)
  leave()
  r.frame()
  hover()
  r.check_overlay(role_tooltip)
  assert_true(r.focus_is(role_button, "Show toast"))
  leave()
  r.check_overlay(0U)
}

///|
fn Rig::inside_viewport(self : Rig, n : Rec) -> Unit raise {
  assert_true(n.w > 0.0 && n.h > 0.0 && n.x >= 0.0 && n.y >= 0.0)
  assert_true(n.x + n.w <= self.w && n.y + n.h <= self.h)
}

///|
test "D1b3 Gallery modal traps focus and toasts can be dismissed and sent again" {
  for (w, h) in [(320.0F, 480.0F), (960.0F, 720.0F)] {
    let r = rig(w~, h~)
    r.click(r.node(role_tab, "Layers"))
    let review = r.node(role_button, "Review changes")
    let dismiss = r.node(role_button, "Dismiss toast")
    assert_false(flag(dismiss, f_enabled) || flag(dismiss, f_press))
    assert_false(r.driver().push_ax_action_packed(1, dismiss.packed))
    r.press(@engine.vk_tab) |> ignore
    r.press(@engine.vk_space) |> ignore
    r.check_overlay(role_modal)
    r.inside_viewport(r.node(role_modal, "Save changes?"))
    r.inside_viewport(r.node(role_button, "Cancel"))
    r.inside_viewport(r.node(role_button, "Save"))
    assert_false(r.ax().any(n => n.packed == review.packed))
    assert_false(r.driver().push_ax_action_packed(1, review.packed))
    assert_true(r.focus_is(role_button, "Cancel"))
    r.press(@engine.vk_tab, mods=@engine.mod_shift) |> ignore
    assert_true(r.focus_is(role_button, "Save"))
    r.press(@engine.vk_tab) |> ignore
    assert_true(r.focus_is(role_button, "Cancel"))
    r.press(@engine.vk_escape) |> ignore
    assert_true(r.focus_is(role_button, "Review changes"))
    r.check_overlay(role_tooltip)
    r.press(@engine.vk_return) |> ignore
    assert_true(r.focus_is(role_button, "Cancel"))
    r.press(@engine.vk_return) |> ignore
    assert_true(r.focus_is(role_button, "Review changes"))
    r.check_overlay(role_tooltip)
    r.click(r.node(role_button, "Review changes"))
    r.check_overlay(role_modal)
    r.driver().push_pointer(1.0, 1.0, Down)
    r.driver().push_pointer(1.0, 1.0, Up)
    r.frame()
    assert_true(r.focus_is(role_button, "Review changes"))
    r.check_overlay(role_tooltip)
    r.press(@engine.vk_return) |> ignore
    r.click(r.node(role_button, "Save"))
    assert_true(r.focus_is(role_button, "Review changes"))
    r.check_overlay(role_status)
    assert_true(r.has_node(role_status, "Changes saved"))
    assert_true(flag(r.node(role_button, "Dismiss toast"), f_enabled))
    r.click(r.node(role_button, "Show toast"))
    r.check_overlay(role_status)
    let first = r.node(role_status, "Preview ready")
    r.inside_viewport(first)
    assert_true(r.focus_is(role_button, "Show toast"))
    r.press(@engine.vk_space) |> ignore
    r.check_overlay(role_status)
    assert_true(first.packed != r.node(role_status, "Preview ready").packed)
    assert_true(r.focus_is(role_button, "Show toast"))
    r.click(r.node(role_button, "Dismiss toast"))
    r.check_overlay(0U)
    assert_false(flag(r.node(role_button, "Dismiss toast"), f_enabled))
    r.click(r.node(role_button, "Show toast"))
    r.click(r.node(role_button, "Review changes"))
    r.check_overlay(role_modal)
    r.click(r.node(role_button, "Cancel"))
    r.check_overlay(role_tooltip)
    r.click(r.node(role_button, "Show toast"))
    r.click(r.node(role_tab, "Schedule"))
    r.check_overlay(0U)
    r.click(r.node(role_tab, "Layers"))
    r.check_overlay(0U)
    assert_false(flag(r.node(role_button, "Dismiss toast"), f_enabled))
  }
}

///|
/// Elm "Gallery restores Review focus after opening on release with focus moved".
/// D1b1 规则：Tab 解除按下。Signal cancels the pending click before release.
test "D1b3 Gallery Tab cancels a held Review press and leaves focus on Show toast" {
  let r = rig()
  r.click(r.node(role_tab, "Layers"))
  let review = r.node(role_button, "Review changes")
  let x = review.x + review.w / 2.0
  let y = review.y + review.h / 2.0
  r.driver().push_pointer(x, y, Down)
  r.frame()
  assert_true(r.focus_is(role_button, "Review changes"))
  r.press(@engine.vk_tab) |> ignore
  assert_true(r.focus_is(role_button, "Show toast"))
  r.driver().push_pointer(x, y, Up)
  r.check_overlay(0U)
  assert_false(r.g.layers().0)
  assert_true(r.focus_is(role_button, "Show toast"))
}
