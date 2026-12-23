///|
priv struct P33Grid {
  f : Fx
  grid : @widgets.DataGrid
  features : @widgets.GridFeatures
  saves : Array[(UInt64, UInt64, String)]
  replies : Array[(String?) -> Unit]
  toggles : Array[Int32]
  rows : @signal.Signal[Array[(UInt64, String)]]
  dropped : Array[(UInt64, UInt64, String)]
  selected : @signal.Signal[UInt64?]
  activated : Array[UInt64]
}

///|
fn p33_grid(
  width~ : Float = 400.0,
  sorted~ : Bool = false,
  sync~ : Bool = false,
  editable~ : Bool = true,
) -> P33Grid raise {
  let f = fx()
  let cols = [10UL, 20UL, 30UL, 40UL].map(id => {
    @widgets.DataGridColumn::new(id, "C\{id}", width_pt=100.0, sortable=true)
  })
  let saves = []
  let replies = []
  let toggles = []
  let rows = f.scope.signal(
    Array::makei(100, i => {
      (
        1000UL + i.to_uint64(),
        if sorted {
          i.to_string().pad_start(3, '0') + "0"
        } else {
          "\{i}:10"
        },
      )
    }),
  )
  let view = f.scope.memo(() => {
    let items = rows.get().copy()
    if sorted {
      items.sort_by((a, b) => a.1.compare(b.1))
    }
    items
  })
  let read = (row : Int32, id : UInt64) => {
    let records = view.get()
    guard row >= 0 && row < records.length() else { return "" }
    let (key, value) = records[row]
    if id == 10UL {
      value
    } else {
      "\{key - 1000UL}:\{id}"
    }
  }
  let activated = []
  let selected = f.scope.signal(None)
  let dropped = []
  let features = if editable {
    @widgets.GridFeatures::new(
      f.scope,
      cols,
      read,
      commit=(row, id, value, reply) => {
        saves.push((row, id, value))
        if sync {
          if id == 10UL {
            rows.set(
              rows.peek().map(r => if r.0 == row { (row, value) } else { r }),
            )
          }
          reply(None)
        } else {
          replies.push(reply)
        }
      },
      on_edit_dropped=(key, id, text) => dropped.push((key, id, text)),
      group=i => if !sorted && i == 3 { Some(("Group", true)) } else { None },
      toggle=i => toggles.push(i),
    )
  } else {
    @widgets.GridFeatures::new(f.scope, cols, read)
  }
  let grid = f.ui.data_grid(
    f.scope,
    f.root,
    dg_key,
    cols,
    () => view.get().length(),
    viewport_h=160.0,
    i => view.get()[i].0,
    k => view.get().search_by(r => r.0 == k),
    (_, _, _, _, _) => (),
    () => None,
    features~,
    selection=selected,
    on_activate=(key, _) => activated.push(key),
    width_pt=width,
  )
  f.frame()
  assert_true(f.driver.focus_id(grid.body.id()))
  f.step_key(@engine.vk_home)
  {
    f,
    grid,
    features,
    saves,
    replies,
    toggles,
    rows,
    dropped,
    selected,
    activated,
  }
}

///|
fn P33Grid::editor(self : P33Grid, id : UInt64) -> AxView raise {
  let focus = self.f.focused()
  let packed = (focus.gen.to_uint64() << 32) | focus.idx.to_uint64()
  for r in self.f.ax() {
    if r.packed == packed && r.label == "Edit C\{id}" {
      return r
    }
  }
  fail("expected focused editor for \{id}")
}

///|
test "P33 grid F2 keeps invalid drafts focused and suppresses duplicate saves" {
  let g = p33_grid()
  let f = g.f
  f.step_key(@engine.vk_f2)
  assert_false(has(g.editor(10UL).flags, ax_invalid))
  let editor = f.focused()
  assert_true(f.driver.push_paste("draft"))
  f.step_key(@engine.vk_return)
  f.step_key(@engine.vk_return)
  assert_eq(g.saves, [(1000UL, 10UL, "draft")])
  g.replies[0](Some("Try again"))
  f.frame()
  assert_eq(f.focused(), editor)
  assert_true(has(g.editor(10UL).flags, ax_invalid))
  assert_true(f.driver.push_paste("2"))
  f.step_key(@engine.vk_return)
  assert_eq(g.saves[1], (1000UL, 10UL, "draft2"))
  g.replies[1](None)
  f.frame()
  assert_eq(f.focused(), g.grid.body.id())
}

///|
test "P33 grid Tab and Shift+Tab advance only after successful validation" {
  let g = p33_grid()
  let f = g.f
  f.step_key(@engine.vk_f2)
  assert_true(f.driver.push_paste("draft"))
  f.step_key(@engine.vk_tab)
  assert_eq(g.saves, [(1000UL, 10UL, "draft")])
  g.editor(10UL) |> ignore
  g.replies[0](Some("Try again"))
  f.frame()
  assert_true(has(g.editor(10UL).flags, ax_invalid))
  f.step_key(@engine.vk_tab)
  assert_eq(g.saves[1], (1000UL, 10UL, "draft"))
  g.replies[1](None)
  f.frame()
  g.editor(20UL) |> ignore
  f.press(@engine.vk_tab, mods=@engine.mod_shift) |> ignore
  f.frame()
  assert_eq(g.saves[2], (1000UL, 20UL, "0:20"))
  g.replies[2](None)
  f.frame()
  g.editor(10UL) |> ignore
  f.step_key(@engine.vk_escape)
  assert_eq(f.focused(), g.grid.body.id())
  assert_eq(g.saves.length(), 3)
}

///|
test "P33 grid Return starts and saves the cursor cell, group activation toggles without editing" {
  let g = p33_grid()
  let f = g.f
  f.step_key(@engine.vk_down)
  f.step_key(@engine.vk_right)
  f.step_key(@engine.vk_return)
  g.editor(20UL) |> ignore
  f.step_key(@engine.vk_return)
  assert_eq(g.saves, [(1001UL, 20UL, "1:20")])
  g.replies[0](None)
  f.frame()
  assert_eq(f.focused(), g.grid.body.id())
  f.step_key(@engine.vk_down)
  f.step_key(@engine.vk_down)
  f.step_key(@engine.vk_return)
  assert_eq(g.toggles, [3])
  assert_eq(f.focused(), g.grid.body.id())
  assert_eq(g.saves.length(), 1)
}

///|
test "P33 grid Shift range copies visible columns in order and plain arrows collapse it" {
  let g = p33_grid()
  let f = g.f
  g.features.hide(20UL, true)
  f.frame()
  f.step_key(@engine.vk_right)
  f.press(@engine.vk_left, mods=@engine.mod_shift) |> ignore
  f.frame()
  f.press(@engine.vk_down, mods=@engine.mod_shift) |> ignore
  f.frame()
  assert_eq(
    g.features.range.get(),
    Some({ row: 0, col: 1, end_row: 1, end_col: 0, }),
  )
  let expected = "0:10\t0:30\n1:10\t1:30"
  assert_eq(g.features.tsv(100), expected)
  let writes = []
  f.driver.set_clipboard_writer(
    Some((text, done) => {
      writes.push(text)
      done(Done)
    }),
  )
  f.driver.push_key(@signal.KeyInput::chord(f.driver.primary_mod(), 'c'))
  |> ignore
  assert_eq(writes, [expected])
  f.driver.set_primary_mod(@engine.mod_ctrl)
  f.driver.push_key(@signal.KeyInput::chord(@engine.mod_ctrl, 'c')) |> ignore
  assert_eq(writes, [expected, expected])
  f.step_key(@engine.vk_down)
  assert_eq(g.features.tsv(100), "2:10")
}

///|
test "P33 grid header sort priorities, keyboard reorder and pointer reorder preserve column identity" {
  let g = p33_grid()
  let f = g.f
  let a = @widgets.data_grid_header_key(dg_key, 10UL)
  let b = @widgets.data_grid_header_key(dg_key, 20UL)
  f.p33_click_key(a)
  f.p33_click_key(b)
  assert_eq(g.features.sorts.get(), [
    { column: 10UL, dir: Ascending, },
    { column: 20UL, dir: Ascending, },
  ])
  assert_eq(f.ax_by_key(b).label, "C20 ↑2")
  assert_true(f.driver.focus_id(f.scene().find_unique_by_key(b)))
  f.step_key(@engine.vk_return)
  assert_eq(g.features.sorts.get()[1].dir, Descending)
  let ids = () => g.features.columns.get().map(c => c.id)
  f.press(@engine.vk_left, mods=@engine.mod_alt) |> ignore
  f.frame()
  assert_eq(ids(), [20UL, 10UL, 30UL, 40UL])
  assert_true(f.key_rect(b).x < f.key_rect(a).x)
  p33_drag_to(f, b, a)
  p33_release(f, a)
  assert_eq(ids(), [10UL, 20UL, 30UL, 40UL])
  assert_eq(g.features.sorts.get()[1].dir, Descending)
}

///|
test "P33 pinned headers stay at both viewport edges when navigating horizontally" {
  let g = p33_grid(width=300.0)
  let f = g.f
  g.features.pin(10UL, Left)
  g.features.pin(40UL, Right)
  f.frame()
  let x = (id : UInt64) => {
    f.key_rect(@widgets.data_grid_header_key(dg_key, id)).x
  }
  let left = f.key_rect(dg_key).x
  assert_eq(x(10UL), left)
  assert_eq(x(40UL), left + 200.0)
  f.step_key(@engine.vk_right)
  f.step_key(@engine.vk_right)
  assert_eq(f.scene().scroll_offset_d(g.grid.root.id()).unwrap().0, 100.0)
  assert_eq(x(10UL), left)
  assert_eq(x(30UL), left + 100.0)
  assert_eq(x(40UL), left + 200.0)
  assert_eq(g.features.tsv(100), "0:30")
}

///|
test "P33 horizontal scroll track reserves space below an overflowing grid" {
  let g = p33_grid(width=300.0)
  let f = g.f
  let track = f.ui.scrollbar(
    f.scope,
    f.root,
    f.driver.watch_scroll(g.grid.root),
    horizontal=true,
    reserve_height=true,
  )
  f.frame()
  let grid = f.key_rect(dg_key)
  let rect = f.scene().abs_rect(track.id()).unwrap()
  assert_true(rect.h > 0.0 && rect.y >= grid.y + grid.h)
  g.features.hide(40UL, true)
  f.frame()
  assert_eq(f.scene().abs_rect(track.id()).unwrap().h, 0.0)
}
