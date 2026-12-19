///|
// Elm: Runtime renders a bounded list at the start and end of 100000 rows
test "Runtime renders a bounded list at the start and end of 100000 rows" {
  let replay = rig(initial=initial_state())
  let _ = replay.node(StaticText, "100000 lines")
  let first = replay
    .nodes()
    .filter(node => node.role == Row && node.row_index == 0)
  assert_eq(first.length(), 1)
  assert_true(replay.driver().scene().live_node_count() < 512)
  replay.click(first[0])
  replay.key(@engine.vk_down)
  assert_eq(replay.s().grid.selected_key, Some(2UL))
  let { x, y, w, h, } = first[0].rect
  assert_true(
    replay
    .driver()
    .push_scroll(x + w / 2.0, y + h / 2.0, 0.0, 4_000_000.0, precise=true),
  )
  replay.tick(settle=true)
  let last = replay
    .nodes()
    .filter(node => node.role == Row && node.row_index == 99_999)
  assert_eq(last.length(), 1)
  replay.click(last[0])
  let _ = replay.node(StaticText, "session.log · Line 100000")
  assert_eq(replay.s().grid.selected_key, Some(100_000UL))
  assert_true(replay.driver().scene().live_node_count() < 512)
}

///|
fn Rig::visible_row(
  self : Rig,
  index : Int32,
  at_top~ : Bool = false,
) -> AxNode raise {
  let nodes = self.nodes()
  let rows = nodes.filter(node => node.role == Row && node.row_index == index)
  assert_eq(rows.length(), 1, msg="expected table row \{index + 1}")
  let row = rows[0]
  assert_true(row.parent_idx >= 0)
  let list = nodes[row.parent_idx]
  assert_true(list.role is List)
  let center = row.rect.y + row.rect.h / 2.0
  assert_true(
    row.rect.h > 0.0 &&
    center >= list.rect.y &&
    center < list.rect.y + list.rect.h,
    msg="table row \{index + 1} is outside the viewport",
  )
  if at_top {
    assert_true(
      (row.rect.y - list.rect.y).abs() < 0.5,
      msg="list did not scroll to the top",
    )
  }
  row
}

///|
// Elm: Runtime End and Home select and reveal the last and first table rows
test "Runtime End and Home select and reveal the last and first table rows" {
  let replay = rig(initial=initial_state())
  replay.click(replay.visible_row(0, at_top=true))
  replay.key(@engine.vk_end)
  assert_eq(replay.s().grid.selected_key, Some(100_000UL))
  let _ = replay.visible_row(99_999)
  replay.key(@engine.vk_home)
  assert_eq(replay.s().grid.selected_key, Some(1UL))
  let _ = replay.visible_row(0, at_top=true)
}

///|
// Elm: Runtime reveals the final selection after End and PageUp in one frame
test "Runtime reveals the final selection after End and PageUp in one frame" {
  let replay = rig(initial=initial_state())
  let first = replay.visible_row(0)
  replay.click(first)
  let viewport = replay.nodes()[replay.visible_row(0).parent_idx].rect
  let page = (viewport.h / first.rect.h).floor().to_int()
  assert_true(page > 1)
  replay.driver().push_key(@signal.KeyInput::key(@engine.vk_end)) |> ignore
  replay.key(@engine.vk_page_up)
  let selected = 100_000 - page
  assert_eq(replay.s().grid.selected_key, Some(selected.to_uint64()))
  let _ = replay.visible_row(selected - 1)
}

///|
// Elm: Runtime importing and searching reset a scrolled table to the top
test "Runtime importing and searching reset a scrolled table to the top" {
  let replay = rig(initial=initial_state())
  replay.click(replay.visible_row(0))
  replay.key(@engine.vk_end)
  let _ = replay.visible_row(99_999)

  let content = "needle first\n" + "needle middle\n".repeat(998) + "needle last"
  replay.send(begin_import(1, 1))
  replay.send(import_file(1, "replacement.log", content))
  replay.tick(settle=true)
  let first = replay.visible_row(0, at_top=true)
  assert_eq(first.label, "Selected · replacement.log · 1 · needle first")
  assert_eq(first.row_count, 1_000)

  replay.click(first)
  replay.key(@engine.vk_end)
  let _ = replay.visible_row(999)
  replay.search("needle")
  let _ = replay.node(StaticText, "1000 matches")
  let first = replay.visible_row(0, at_top=true)
  assert_eq(first.label, "Selected · replacement.log · 1 · needle first")
}

///|
// Elm: Runtime keeps the last row selected when End and Enter arrive in one frame
test "Runtime keeps the last row selected when End and Enter arrive in one frame" {
  let replay = rig(initial=initial_state())
  replay.click(replay.visible_row(0))
  replay.driver().push_key(@signal.KeyInput::key(@engine.vk_end)) |> ignore
  replay.key(@engine.vk_return)
  assert_eq(replay.s().grid.selected_key, Some(100_000UL))
  let last = replay.visible_row(99_999)
  assert_true(last.label.has_prefix("Selected · session.log · 100000 · "))
}

///|
fn Rig::assert_last_visible(self : Rig) -> Unit raise {
  let index = 99_999
  assert_eq(self.s().grid.selected_key, Some(100_000UL))
  assert_eq(self.app.cursor(), index)
  let (first, end) = self.app.table().unwrap().window()
  assert_true(first <= index && index < end)
  let row = self.visible_row(index)
  let list = self.nodes()[row.parent_idx].rect
  assert_true(row.rect.y >= list.y)
  assert_true(row.rect.y + row.rect.h <= list.y + list.h)
}

///|
test "End keeps the selected row visible across both compact breakpoints" {
  let wide = rig()
  wide.click(wide.visible_row(0))
  wide.key(@engine.vk_end)
  wide.assert_last_visible()
  let compact = wide.resize(390, 600, 1.0, settle=false)
  compact.assert_last_visible()
  let restored = compact.resize(1100, 740, 1.0, settle=false)
  restored.assert_last_visible()
}

///|
test "End and resize in one frame reveal the selection in the new viewport" {
  let wide = rig()
  wide.click(wide.visible_row(0))
  wide.driver().push_key(@signal.KeyInput::key(@engine.vk_end)) |> ignore
  let compact = wide.resize(390, 600, 1.0, settle=false)
  compact.assert_last_visible()
  compact.click(compact.visible_row(99_999))
  compact.key(@engine.vk_home)
  assert_eq(compact.app.cursor(), 0)
  compact.driver().push_key(@signal.KeyInput::key(@engine.vk_end)) |> ignore
  let restored = compact.resize(1100, 740, 1.0, settle=false)
  restored.assert_last_visible()
}
