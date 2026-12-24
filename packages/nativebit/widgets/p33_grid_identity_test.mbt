///|
fn P33Grid::click_cell(self : P33Grid, i : Int32, j : Int32) -> Unit raise {
  let row = self.grid.body.row_id(i).unwrap()
  let r = self.f.scene().abs_rect(row).unwrap()
  self.f.p33_click(r.x + Float::from_int(j) * 100.0 + 50.0, r.y + r.h / 2.0)
}

///|
fn P33Grid::draft(self : P33Grid, text : String) -> Unit raise {
  self.f.step_key(@engine.vk_f2)
  assert_true(self.f.driver.push_paste(text))
  self.f.frame()
}

///|
fn P33Grid::drafts(self : P33Grid) -> Array[String] raise {
  self.f.ax().filter(r => r.label.has_prefix("Edit ")).map(r => r.value)
}

///|
test "P33 grid Tab follows a synchronously re-sorted record even beyond overscan" {
  for (value, row) in [("001a", 1), ("090a", 90)] {
    let g = p33_grid(sorted=true, sync=true)
    g.draft(value)
    g.f.step_key(@engine.vk_tab)
    g.f.frame()
    assert_eq(g.saves, [(1000UL, 10UL, value)])
    assert_eq(g.f.driver.list_cursor(g.grid.body), row)
    assert_eq(g.editor(20UL).value, "0:20")
    assert_true(g.f.driver.push_paste("for 1000"))
    g.f.step_key(@engine.vk_return)
    assert_eq(g.saves[1], (1000UL, 20UL, "for 1000"))
  }
}

///|
test "P33 grid editor caret clicks keep focus and subsequent typing in the field" {
  let g = p33_grid()
  g.draft("draft")
  let editor = g.f.focused()
  g.click_cell(0, 0)
  assert_eq(g.f.focused(), editor)
  assert_true(g.saves.is_empty())
  assert_eq(g.f.driver.push_key(@signal.KeyInput::key(0x41U, chars="Z")), L1)
  g.f.step_key(@engine.vk_return)
  assert_eq(g.saves.length(), 1)
  assert_true(g.saves[0].2.contains("Z"))
  assert_eq(g.saves[0].2.length(), 6)
}

///|
test "P33 grid leaving an edited cell requests a save and rejection keeps the original draft" {
  let g = p33_grid()
  g.draft("draft")
  g.click_cell(2, 1)
  assert_eq(g.saves, [(1000UL, 10UL, "draft")])
  g.replies[0](Some("Invalid"))
  g.f.frame()
  assert_eq(g.drafts(), ["draft"])
  assert_true(has(g.editor(10UL).flags, ax_invalid))
  assert_true(g.dropped.is_empty())
}

///|
test "P33 grid scrolling an editor out and back restores its draft without stealing focus" {
  let g = p33_grid()
  let f = g.f
  g.draft("draft")
  let list = g.grid.body
  let area = f.scene().abs_rect(list.id()).unwrap()
  assert_true(f.driver.push_scroll(area.x + 30.0, area.y + 40.0, 0.0, 2000.0))
  f.frame()
  assert_true(list.row_id(0) is Some(_))
  let header = f
    .scene()
    .find_unique_by_key(@widgets.data_grid_header_key(dg_key, 20UL))
  assert_true(f.driver.focus_id(header))
  f.frame()
  assert_true(list.row_id(0) is None)
  assert_true(f.scene().apply_scroll_request(list.id(), 0.0, 0.0))
  f.frame()
  f.frame()
  assert_eq(f.focused(), header)
  assert_eq(g.drafts(), ["draft"])
  assert_true(g.saves.is_empty() && g.dropped.is_empty())
}

///|
test "P33 grid draft follows its row key across an insertion and a re-sort" {
  let g = p33_grid(sorted=true)
  g.draft("draft")
  g.rows.set([(2000UL, "-1")] + g.rows.peek())
  g.f.frame()
  assert_eq(g.drafts(), ["draft"])
  g.rows.set(
    g.rows.peek().map(r => if r.0 == 1000UL { (r.0, "001a") } else { r }),
  )
  g.f.frame()
  assert_eq(g.drafts(), ["draft"])
  assert_true(g.saves.is_empty() && g.dropped.is_empty())
}

///|
test "P33 grid row deletion or column hiding reports the lost edit once and restores grid keys" {
  for hide in [false, true] {
    let g = p33_grid()
    let f = g.f
    g.draft("draft")
    if hide {
      g.features.hide(10UL, true)
    } else {
      g.rows.set(g.rows.peek()[1:].to_owned())
    }
    f.frame()
    assert_true(f.driver.focus_id(g.grid.body.id()))
    f.frame()
    assert_eq(g.dropped, [(1000UL, 10UL, "draft")])
    assert_true(g.drafts().is_empty())
    let before = g.features.range.get()
    f.step_key(@engine.vk_right)
    assert_true(g.features.range.get() != before)
    f.press(@engine.vk_down, mods=@engine.mod_shift) |> ignore
    f.frame()
    let text = g.features.tsv(g.rows.get().length())
    assert_true(text.contains("\n"))
    let writes = []
    f.driver.set_clipboard_writer(
      Some((s, done) => {
        writes.push(s)
        done(Done)
      }),
    )
    f.driver.push_key(@signal.KeyInput::chord(f.driver.primary_mod(), 'c'))
    |> ignore
    assert_eq(writes, [text])
    f.step_key(@engine.vk_f2)
    assert_eq(g.drafts().length(), 1)
    assert_eq(g.dropped.length(), 1)
  }
}

///|
test "P33 grid Return and Tab commit marked text before saving" {
  for key in [@engine.vk_return, @engine.vk_tab] {
    let g = p33_grid()
    g.draft("ab")
    let d = g.f.driver
    assert_true(d.push_ime_marked("ni", session=d.ime_session()))
    g.f.frame()
    g.f.step_key(key)
    assert_eq(g.saves, [(1000UL, 10UL, "abni")])
    g.replies[0](None)
    g.f.frame()
    if key == @engine.vk_tab {
      g.editor(20UL) |> ignore
    } else {
      assert_eq(g.f.focused(), g.grid.body.id())
    }
  }
}

///|
test "P33 grid long validation errors leave room for typing and keep focus" {
  let g = p33_grid()
  g.draft("draft")
  let editor = g.f.focused()
  g.f.step_key(@engine.vk_return)
  g.replies[0](Some("Name must be unique within this workspace"))
  g.f.frame()
  g.f.frame()
  assert_eq(g.f.focused(), editor)
  assert_true(g.f.scene().abs_rect(editor).unwrap().w > 0.0)
  assert_true(has(g.editor(10UL).flags, ax_invalid))
  assert_true(g.f.driver.push_paste("2"))
  g.f.step_key(@engine.vk_return)
  assert_eq(g.saves[1], (1000UL, 10UL, "draft2"))
}

///|
test "P33 async grid success closes an editor remounted after the row moved" {
  let g = p33_grid(sorted=true)
  g.draft("002a")
  g.f.step_key(@engine.vk_return)
  assert_eq(g.saves, [(1000UL, 10UL, "002a")])
  g.rows.set(
    g.rows.peek().map(r => if r.0 == 1000UL { (r.0, "002a") } else { r }),
  )
  g.f.frame()
  assert_eq(g.drafts(), ["002a"])
  g.replies[0](None)
  g.f.frame()
  assert_true(g.drafts().is_empty())
  assert_true(g.dropped.is_empty())
}

///|
test "P33 grid with features preserves click and Return row activation and selection" {
  for editable in [false, true] {
    let g = p33_grid(editable~)
    g.click_cell(1, 1)
    assert_eq(g.activated, [1001UL])
    assert_eq(g.selected.get(), Some(1001UL))
    g.f.step_key(@engine.vk_down)
    g.f.step_key(@engine.vk_return)
    assert_eq(g.activated, [1001UL, 1002UL])
    assert_eq(g.selected.get(), Some(1002UL))
  }
}

///|
test "P33 grid range follows both keys through reordering and the column through hiding" {
  let g = p33_grid()
  g.f.step_key(@engine.vk_right)
  g.f.press(@engine.vk_down, mods=@engine.mod_shift) |> ignore
  g.f.frame()
  assert_eq(g.features.tsv(100), "0:20\n1:20")
  let r = g.rows.get()
  g.rows.set([r[2], r[0], r[1]] + r[3:].to_owned())
  g.f.frame()
  assert_eq(g.features.tsv(100), "0:20\n1:20")
  g.features.hide(10UL, true)
  g.f.frame()
  assert_eq(g.features.tsv(100), "0:20\n1:20")
  g.f.step_key(@engine.vk_f2)
  assert_eq(g.editor(20UL).value, "1:20")
}

///|
test "P33 grid TSV quotes tabs, embedded newlines and double quotes without dropping data" {
  let g = p33_grid()
  g.rows.set([(1000UL, "\"a\tb\"\nc")] + g.rows.get()[1:].to_owned())
  g.f.frame()
  g.f.step_key(@engine.vk_left)
  g.f.press(@engine.vk_right, mods=@engine.mod_shift) |> ignore
  g.f.frame()
  assert_eq(g.features.tsv(100), "\"\"\"a\tb\"\"\nc\"\t0:20")
}

///|
test "P33 grid header drop hits the right pin over the obscured free column" {
  let g = p33_grid(width=250.0)
  g.features.pin(40UL, Right)
  let f = g.f
  f.frame()
  let a = f.key_rect(@widgets.data_grid_header_key(dg_key, 10UL))
  let b = f.key_rect(@widgets.data_grid_header_key(dg_key, 40UL))
  f.p33_pointer(a.x + 40.0, a.y + 5.0, Down)
  f.p33_pointer(b.x + 20.0, b.y + 5.0, Move)
  f.p33_pointer(b.x + 20.0, b.y + 5.0, Up)
  let columns = g.features.columns.get()
  assert_eq(columns.map(c => c.id), [20UL, 30UL, 40UL, 10UL])
  assert_eq(columns[3].pin, Right)
}
