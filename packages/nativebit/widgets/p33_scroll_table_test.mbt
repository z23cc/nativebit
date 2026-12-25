///|
fn p33_slot(f : Fx, key : UInt64) -> @signal.NodeHandle {
  f.ui.surface(f.scope, f.root, key~, layout={
    ..@engine.LayoutStyle::default().with_w(Pt(160.0)).with_h(Pt(40.0)),
    flex_shrink: 0.0,
  })
}

///|
/// Publish any focus or geometry changes before dispatching the next pointer event.
fn Fx::p33_pointer(
  self : Fx,
  x : Float,
  y : Float,
  phase : @engine.PointerPhase,
  seq_id~ : UInt32 = 0U,
) -> Unit raise {
  self.driver.push_pointer(x, y, phase, seq_id~)
  self.frame()
}

///|
fn Fx::p33_click(self : Fx, x : Float, y : Float) -> Unit raise {
  self.p33_pointer(x, y, Down)
  self.p33_pointer(x, y, Up)
}

///|
fn Fx::p33_click_key(self : Fx, key : UInt64) -> Unit raise {
  let r = self.key_rect(key)
  self.p33_click(r.x + r.w / 2.0, r.y + r.h / 2.0)
}

///|
fn p33_drag_to(f : Fx, from : UInt64, to : UInt64) -> Unit raise {
  let start = f.key_rect(from)
  let target = f.key_rect(to)
  f.p33_pointer(start.x + start.w / 2.0, start.y + start.h / 2.0, Down)
  f.p33_pointer(target.x + target.w / 2.0, target.y + target.h / 2.0, Move)
}

///|
fn p33_release(f : Fx, to : UInt64) -> Unit raise {
  let r = f.key_rect(to)
  f.p33_pointer(r.x + r.w / 2.0, r.y + r.h / 2.0, Up)
}

///|
test "P33 keyboard scroll and thumb drag agree on position, edges and AX value" {
  let f = fx(w=240.0)
  let enabled = f.scope.signal(true)
  let area = f.ui.scroll_area(
    f.scope,
    f.root,
    20UL,
    height=100.0,
    auto_hide=() => false,
    enabled=() => enabled.get(),
  )
  f.ui.surface(f.scope, area.viewport, layout={
    ..@engine.LayoutStyle::default().with_h(Pt(400.0)),
    flex_shrink: 0.0,
  })
  |> ignore
  f.frame()
  let s = area.scroll
  assert_eq(s.content().1, 400.0)
  assert_eq(s.viewport().1, 100.0)
  f.step_key(@engine.vk_tab)
  assert_eq(f.focused(), area.viewport.id())
  f.step_key(@engine.vk_down)
  assert_eq(s.offset().1, 36.0)
  f.step_key(@engine.vk_page_down)
  assert_eq(s.offset().1, 136.0)
  f.press(@engine.vk_space, mods=@engine.mod_shift) |> ignore
  f.frame()
  assert_eq(s.offset().1, 36.0)
  f.step_key(@engine.vk_end)
  assert_eq(s.offset().1, 300.0)
  assert_true(s.at_edge().3)
  f.step_key(@engine.vk_tab)
  let track = f.focused()
  assert_true(track.is_present() && track != area.viewport.id())
  assert_true(
    f.ax().any(r => r.label == "Vertical scroll" && r.value == "100%"),
  )
  f.step_key(@engine.vk_home)
  assert_true(s.at_edge().1)
  let rect = f.scene().abs_rect(track).unwrap()
  let thumb = f.scene().children_ids(track)[0]
  let start = f.scene().abs_rect(thumb).unwrap()
  assert_eq(start.h, 25.0)
  let x = rect.x + rect.w / 2.0
  let y = start.y + start.h / 2.0
  let half = (rect.h - start.h) / 2.0
  f.p33_pointer(x, y, Down)
  f.p33_pointer(x, y + half, Move)
  f.p33_pointer(x, y + half, Up)
  assert_eq(s.offset().1, 150.0)
  assert_eq(f.scene().abs_rect(thumb).unwrap().y, start.y + half)
  let bar = f.ax().filter(r => r.label == "Vertical scroll")[0]
  assert_eq((bar.role, bar.row_index, bar.value), (28U, 5000, "50%"))
  assert_true(f.driver.push_ax_action_packed(6, bar.packed))
  f.frame()
  assert_eq(s.offset().1, 186.0)
  assert_true(f.driver.push_ax_action_packed(8, bar.packed, position=0.25))
  f.frame()
  assert_eq(s.offset().1, 75.0)
  enabled.set(false)
  f.frame()
  assert_false(f.driver.push_ax_action_packed(6, bar.packed))
  assert_false(f.driver.push_ax_action_packed(8, bar.packed, position=0.0))
}

///|
test "P33 sortable Escape cancels and Space drops once at the keyboard destination" {
  let f = fx()
  let moves = []
  let group = @widgets.SortGroup::new(f.scope, (a, b) => {
    moves.push((a.index, b.index))
  })
  for i in 0..<4 {
    f.ui.sortable(
      p33_slot(f, 10UL + i.to_uint64()),
      group,
      () => { list: 1UL, index: i, },
      () => i.to_string(),
      columns=2,
    )
  }
  f.frame()
  f.step_key(@engine.vk_tab)
  assert_true(f.on(10UL))
  f.step_key(@engine.vk_space)
  f.step_key(@engine.vk_down)
  f.step_key(@engine.vk_escape)
  assert_eq(moves.length(), 0)
  f.step_key(@engine.vk_space)
  f.step_key(@engine.vk_down)
  f.step_key(@engine.vk_right)
  f.step_key(@engine.vk_space)
  assert_eq(moves, [(0, 3)])
}

///|
test "P33 sortable pointer drops across lists and cancellation discards the pending move" {
  let f = fx()
  let moves = []
  let group = @widgets.SortGroup::new(f.scope, (a, b) => {
    moves.push((a.list, b.list))
  })
  for key in [11UL, 12UL] {
    f.ui.sortable(p33_slot(f, key), group, () => { list: key, index: 0, }, () => {
      key.to_string()
    })
  }
  f.frame()
  p33_drag_to(f, 11UL, 12UL)
  f.step_key(@engine.vk_escape)
  p33_release(f, 12UL)
  assert_eq(moves.length(), 0)
  p33_drag_to(f, 11UL, 12UL)
  p33_release(f, 12UL)
  assert_eq(moves, [(11UL, 12UL)])
}

///|
test "P33 typed target accepts the captured payload and clears hover on drop or cancel" {
  let f = fx()
  let value = Ref(1)
  let received = []
  let group = @widgets.DragGroup::new()
  assert_true(f.ui.draggable(p33_slot(f, 20UL), group, () => value.val))
  let over = f.ui.drop_target(p33_slot(f, 21UL), group, n => n > 0, n => {
    received.push(n)
  })
  f.frame()
  p33_drag_to(f, 20UL, 21UL)
  assert_true(over())
  value.val = -1
  p33_release(f, 21UL)
  assert_false(over())
  p33_drag_to(f, 20UL, 21UL)
  assert_false(over())
  p33_release(f, 21UL)
  value.val = 2
  p33_drag_to(f, 20UL, 21UL)
  assert_true(over())
  f.step_key(@engine.vk_escape)
  assert_false(over())
  assert_eq(received, [1])
}

///|
test "P33 static table aligns fixed, content and shared columns and invokes the selected row" {
  let f = fx()
  let actions = []
  let enabled = f.scope.signal(true)
  let table = f.ui.table(
    f.scope,
    f.root,
    30UL,
    [
      { title: "ID", width: Fixed(60.0), align: End, },
      { title: "Name", width: Content, align: Start, },
      { title: "Count", width: Share(1.0), align: Center, },
    ],
    2,
    (i, j) => if j == 1 && i == 1 { "Longer name" } else { i.to_string() },
    footer=j => if j == 0 { "Total" } else { "" },
    action=i => actions.push(i),
    label="Orders",
    enabled=() => enabled.get(),
  )
  f.frame()
  assert_eq(f.ax_of(table).label, "Orders")
  let scene = f.scene()
  let cols = scene.children_ids(table.id())
  assert_eq(cols.length(), 4)
  let rects = cols.map(id => scene.abs_rect(id).unwrap())
  assert_eq(rects[0].w, 60.0)
  assert_true(rects[1].w > 60.0)
  assert_true(rects[2].w > 0.0)
  assert_eq(rects[3].x + rects[3].w, f.key_rect(30UL).x + f.key_rect(30UL).w)
  let rows = scene.children_ids(cols[0])
  assert_eq(rows.length(), 6)
  assert_eq(scene.abs_rect(rows[1]).unwrap().h, 1.0)
  assert_eq(scene.abs_rect(rows[4]).unwrap().h, 1.0)
  assert_eq(scene.text_of(scene.children_ids(rows[5])[0]).unwrap().0, "Total")
  for col in cols {
    let cells = scene.children_ids(col)
    assert_eq(cells.length(), rows.length())
    for i, cell in cells {
      assert_eq(
        scene.abs_rect(cell).unwrap().y,
        scene.abs_rect(rows[i]).unwrap().y,
      )
    }
  }
  f.step_key(@engine.vk_tab)
  f.step_key(@engine.vk_tab)
  f.step_key(@engine.vk_space)
  assert_eq(actions, [1])
  enabled.set(false)
  f.frame()
  f.step_key(@engine.vk_tab)
  f.step_key(@engine.vk_space)
  assert_eq(actions, [1])
}

///|
test "a scroll bar that hides stays once the system wants its bars shown" {
  let f = fx(w=240.0)
  let hides = f.scope.signal(true)
  let area = f.ui.scroll_area(f.scope, f.root, 20UL, height=100.0, auto_hide=() => {
    hides.get()
  })
  f.ui.surface(f.scope, area.viewport, layout={
    ..@engine.LayoutStyle::default().with_h(Pt(400.0)),
    flex_shrink: 0.0,
  })
  |> ignore
  f.driver.set_frame_time(1000UL)
  f.frame()
  let track = f.scene().children_ids(area.root.id())[1]
  let thumb = f.scene().children_ids(track)[0]
  let opacity = () => f.scene().resolved_paint(thumb).unwrap().opacity
  let bg = () => f.scene().resolved_paint(thumb).unwrap().bg
  f.frame()
  assert_true(opacity() < 1.0)
  let shown = bg()
  f.driver.set_frame_time(3000UL)
  f.frame()
  f.frame()
  assert_true(bg() != shown)
  hides.set(false)
  f.frame()
  assert_true(bg() == shown)
  f.driver.set_frame_time(6000UL)
  f.frame()
  f.frame()
  assert_true(bg() == shown)
}
