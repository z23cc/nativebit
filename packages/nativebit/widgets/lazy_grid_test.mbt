///|
test "grid virtualizes rows, keeps item indices when resized and types beyond the window" {
  let f = fx(w=300)
  let active = f.scope.signal(-1)
  let selected = f.scope.signal(-1)
  let size = f.scope.signal(100001)
  let on = f.scope.signal(true)
  let cells : Map[Int32, @signal.NodeHandle] = Map([])
  let list = f.ui.lazy_grid(
    f.scope,
    f.root,
    246UL,
    () => size.get(),
    item_pt=20,
    viewport_h=60,
    min_cell_width=96,
    item_label=i => if i == 99999 { "Zinc" } else { "Item " + i.to_string() },
    active~,
    selected~,
    enabled=() => on.get(),
    (s, cell, i, _) => {
      cells[i] = cell
      s.on_cleanup(() => {
        if cells.get(i) is Some(current) && current.id() == cell.id() {
          cells.remove(i)
        }
      })
    },
  )
  f.frame()
  assert_eq(list.window(), (0, 3))
  assert_eq(cells.length(), 9)
  assert_eq(f.scene().duplicate_key_count(), 0)
  let r = f.scene().abs_rect(cells[2].id()).unwrap()
  assert_eq((r.x, r.w, r.h), (200.0, 100.0, 20.0))
  let ax = f.ax().filter(n => n.role == 7U)
  assert_eq(ax.length(), 9)
  assert_eq(
    (ax[5].label, ax[5].row_index, ax[5].row_count),
    ("Item 5", 6, 100001),
  )
  f.click(cells[1])
  assert_eq(selected.get(), 1)
  f.driver.focus_id(list.scroll.node.id()) |> ignore
  f.press(@engine.vk_down) |> ignore
  f.press(@engine.vk_right) |> ignore
  f.press(@engine.vk_right) |> ignore
  assert_eq(active.get(), 5)
  f.press(@engine.vk_space) |> ignore
  assert_eq(selected.get(), 5)
  f.driver.push_key(@signal.KeyInput::key(1U, chars="z")) |> ignore
  f.frame()
  assert_eq(active.get(), 99999)
  assert_true(cells.contains(99999))
  f.press(@engine.vk_return) |> ignore
  assert_eq(selected.get(), 99999)
  f.root.write_layout(
    @engine.LayoutStyle::default().with_w(Pt(220)).with_h(Pt(640)),
  )
  |> ignore
  f.frame()
  assert_true(cells.contains(99999))
  assert_eq(f.scene().abs_rect(cells[99999].id()).unwrap().x, 110.0)
  f.press(@engine.vk_down) |> ignore
  assert_eq(active.get(), 100000)
  f.press(@engine.vk_up) |> ignore
  assert_eq(active.get(), 99998)
  on.set(false)
  f.frame()
  f.press(@engine.vk_home) |> ignore
  f.driver.push_key(@signal.KeyInput::key(1U, chars="z")) |> ignore
  assert_eq(active.get(), 99998)
  size.set(0)
  f.frame()
  assert_eq(list.mounted_rows(), 0)
  assert_eq(cells.length(), 0)
}

///|
test "grid follows RTL for horizontal keys and clicks" {
  let f = fx(w=300)
  f.driver.bind_direction(f.scope, () => Rtl)
  let active = f.scope.signal(0)
  let selected = f.scope.signal(-1)
  let list = f.ui.lazy_grid(
    f.scope,
    f.root,
    428UL,
    () => 5,
    item_pt=25,
    viewport_h=50,
    min_cell_width=100,
    item_label=i => i.to_string(),
    active~,
    selected~,
    (_, _, _, _) => (),
  )
  f.frame()
  f.driver.focus_id(list.scroll.node.id()) |> ignore
  f.press(@engine.vk_left) |> ignore
  assert_eq(active.get(), 1)
  f.press(@engine.vk_right) |> ignore
  assert_eq(active.get(), 0)
  f.driver.push_pointer(130, 33, Down)
  f.driver.push_pointer(130, 33, Up)
  assert_eq(selected.get(), 4)
}

///|
test "single column reveals initial selection with invalid minimum width" {
  let f = fx(w=120)
  let list = f.ui.lazy_grid(
    f.scope,
    f.root,
    456UL,
    () => 50,
    item_pt=24,
    viewport_h=48,
    min_cell_width=0.0F / 0.0F,
    item_label=i => i.to_string(),
    active=f.scope.signal(48),
    selected=f.scope.signal(-1),
    (_, _, _, _) => (),
  )
  f.frame()
  assert_true(list.row(48) is Some(_))
}
