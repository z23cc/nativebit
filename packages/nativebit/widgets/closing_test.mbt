///|
test "check propagation includes folded children and retains disabled values" {
  let data = [
    @widgets.TreeItem::new(1UL, "root", branch=Collapsed),
    @widgets.TreeItem::new(2UL, "a", depth=1),
    @widgets.TreeItem::new(3UL, "b", depth=1, disabled=true),
  ]
  let a = @widgets.tree_toggle_checks(data, _ => Off, 1UL)
  assert_eq(a[1UL], Mixed)
  assert_eq(a[2UL], On)
  assert_eq(a[3UL], Off)
  assert_eq(@widgets.tree_toggle_checks(data, k => a[k], 2UL)[1UL], Off)
  assert_eq(@widgets.tree_toggle_checks(data, _ => On, 3UL)[1UL], On)
  assert_true(@widgets.tree_toggle_checks([], _ => Off, 0UL).is_empty())
}

///|
test "space checks independently of selection on both tree mounts" {
  for windowed in [true, false] {
    let f = fx()
    let data = f.scope.signal([@widgets.TreeItem::new(1UL, "One")])
    let keys : Array[UInt64] = []
    let called : Array[UInt64] = []
    let opt = @widgets.TreeOptions::new(
      checks=(_ => Mixed, k => called.push(k)),
      content=(sc, _, key, _, _, _) => sc.effect(() => keys.push(key())),
    )
    if windowed {
      f.ui.tree_view(
        f.scope,
        f.root,
        40UL,
        "T",
        () => data.get(),
        () => 0UL,
        initial_active=1UL,
        options=opt,
        viewport_h=90.0,
      )
      |> ignore
    } else {
      f.ui.tree(
        f.scope,
        f.root,
        40UL,
        "T",
        () => data.get(),
        () => 0UL,
        initial_active=1UL,
        options=opt,
      )
      |> ignore
    }
    f.frame()
    f.step_key(@engine.vk_tab)
    f.step_key(@engine.vk_space)
    assert_eq(called, [1UL])
    assert_true(f.ax().any(r => r.role == 11U && (r.flags & 0x20000U) != 0U))
    let check = f.ax().filter(r => r.role == 36U)[0]
    f.click_key(
      @widgets.part_key(check.packed & 0xffffffffUL, 0x54524545424f58UL),
    )
    f.frame()
    assert_eq(called, [1UL, 1UL])
    data.set([@widgets.TreeItem::new(2UL, "Two", disabled=true)])
    f.frame()
    f.step_key(@engine.vk_space)
    assert_eq(called, [1UL, 1UL])
    assert_true(keys.contains(2UL))
  }
}

///|
test "nonadjacent sort captures sources in list order and ignores a selected target" {
  let f = fx()
  let moves = []
  let group = @widgets.SortGroup::multi(f.scope, p => p.index != 1, (a, b) => {
    moves.push((a.map(p => p.index), b.list, b.index))
  })
  for i in 0..<3 {
    f.ui.sortable(
      p33_slot(f, 10UL + i.to_uint64()),
      group,
      () => { list: 1UL, index: i, },
      () => "step",
    )
  }
  f.ui.sortable_empty(p33_slot(f, 20UL), group, 2UL)
  f.frame()
  p33_drag_to(f, 12UL, 10UL)
  p33_release(f, 10UL)
  assert_true(moves.is_empty())
  p33_drag_to(f, 12UL, 20UL)
  p33_release(f, 20UL)
  assert_eq(moves, [([0, 2], 2UL, 0)])
  f.click_key(10UL)
  f.frame()
  f.step_key(@engine.vk_space)
  f.step_key(@engine.vk_down)
  f.step_key(@engine.vk_space)
  assert_eq(moves.last(), Some(([0, 2], 1UL, 1)))
}

///|
test "losing a secondary source cancels the whole drag" {
  let f = fx()
  let group = @widgets.SortGroup::multi(f.scope, _ => true, (_, _) => {
    abort("unexpected drop")
  })
  let child = f.scope.child()
  let other = f.ui.surface(
    child,
    f.root,
    key=30UL,
    layout=@engine.LayoutStyle::default().with_h(Pt(30.0)),
  )
  f.ui.sortable(other, group, () => { list: 1UL, index: 1, }, () => "other")
  f.ui.sortable(p33_slot(f, 10UL), group, () => { list: 1UL, index: 0, }, () => {
    "source"
  })
  f.ui.sortable_empty(p33_slot(f, 20UL), group, 2UL)
  f.frame()
  p33_drag_to(f, 10UL, 20UL)
  child.dispose()
  f.frame()
  p33_release(f, 20UL)
}

///|
test "tab headers fold and move the block, tab crossings carry the new owner" {
  let f = layered_fx(w=770.0)
  let folded = f.scope.signal(false)
  let selected = f.scope.signal(1UL)
  let moves = []
  let groups = @widgets.TabGroups::new(
    k => if k == 2UL || k == 3UL { Some(80UL) } else { None },
    _ => ("Tools", folded.get()),
    _ => folded.update(v => !v),
    (keys, at, g) => moves.push((keys, at, g)),
  )
  f.ui.tab_strip(
    f.scope,
    f.root,
    60UL,
    "Files",
    () => live_tabs(4),
    () => selected.get(),
    k => selected.set(k),
    groups~,
  )
  |> ignore
  f.settle_layout()
  let line = (k : UInt64) => {
    f.key_rect(@widgets.part_key(strip_button(k), 0x475250UL))
  }
  let h = line(80UL)
  assert_eq(h.h, 2.0)
  assert_eq(h.x + h.w, line(2UL).x)
  assert_eq(line(2UL).x + line(2UL).w, line(3UL).x)
  assert_true(line(3UL).x + line(3UL).w < line(4UL).x)
  assert_true(f.ax().any(r => r.label.contains("Tools · file2")))
  f.step_key(@engine.vk_tab)
  let shift = (code : UInt32) => {
    f.press(code, mods=@engine.mod_alt | @engine.mod_shift) |> ignore
  }
  shift(@engine.vk_right)
  assert_eq(moves.last(), Some(([1UL], 0, Some(80UL))))
  f.step_key(@engine.vk_right)
  f.settle_layout()
  assert_true(f.on(strip_button(80UL)))
  shift(@engine.vk_right)
  assert_eq(moves.last(), Some(([2UL, 3UL], 2, Some(80UL))))
  f.step_key(@engine.vk_space)
  f.settle_layout()
  assert_true(folded.peek())
  assert_eq(line(80UL).w, h.w)
  assert_false(f.ax().any(r => r.label.contains("file2")))
  f.click_key(strip_button(80UL))
  f.settle_layout()
  assert_false(folded.peek())
  f.step_key(@engine.vk_right)
  f.settle_layout()
  assert_eq(selected.peek(), 2UL)
  shift(@engine.vk_left)
  assert_eq(moves.last(), Some(([2UL], 1, None)))
  let start = f.key_rect(strip_button(80UL))
  let end = f.key_rect(strip_button(1UL))
  f.p33_pointer(start.x + 5.0, start.y + 8.0, Down)
  f.p33_pointer(end.x + 5.0, end.y + 8.0, Move)
  f.p33_pointer(end.x + 5.0, end.y + 8.0, Up)
  assert_eq(moves.last(), Some(([2UL, 3UL], 0, Some(80UL))))
}

///|
test "overflow exposes group names and a folding action" {
  let f = layered_fx(w=290.0)
  let folded = f.scope.signal(false)
  let groups = @widgets.TabGroups::new(
    k => if k >= 6UL { Some(80UL) } else { None },
    _ => ("Tools", folded.get()),
    _ => folded.set(true),
    (_, _, _) => (),
  )
  f.ui.tab_strip(
    f.scope,
    f.root,
    60UL,
    "Files",
    () => live_tabs(8),
    () => 1UL,
    _ => (),
    groups~,
  )
  |> ignore
  f.settle_layout()
  f.click_key(@widgets.part_key(60UL, 0x54534D42UL))
  f.settle_layout()
  assert_true(f.menu_rows().any(r => r.label == "▾ Tools"))
  assert_true(f.menu_rows().any(r => r.label == "Tools · file8.mbt"))
}

///|
test "parent toggle follows enabled leaves even under a mixed child" {
  for fixed in [@widgets.TreeCheck::Off, On] {
    for deep in [false, true] {
      let items = [@widgets.TreeItem::new(1UL, "root", branch=Expanded)]
      if deep {
        items.push(
          @widgets.TreeItem::new(4UL, "middle", branch=Collapsed, depth=1),
        )
      }
      let depth = if deep { 2 } else { 1 }
      items.push(@widgets.TreeItem::new(2UL, "a", depth~))
      items.push(@widgets.TreeItem::new(3UL, "b", depth~, disabled=true))
      let first = @widgets.tree_toggle_checks(
        items,
        k => if k == 3UL { fixed } else { Off },
        1UL,
      )
      assert_eq(first[2UL], On)
      assert_eq(first[1UL], if fixed == On { On } else { Mixed })
      let second = @widgets.tree_toggle_checks(items, k => first[k], 1UL)
      assert_eq(second[2UL], Off)
      assert_eq(second[3UL], fixed)
      assert_eq(second[1UL], if fixed == On { Mixed } else { Off })
      assert_eq(
        @widgets.tree_toggle_checks(items, k => second[k], 2UL)[2UL],
        On,
      )
      items.remove(items.length() - 2) |> ignore
      assert_eq(
        @widgets.tree_toggle_checks(items, k => second[k], 1UL)[1UL],
        second[1UL],
      )
    }
  }
}

///|
test "custom tree content contrasts with the selected fill" {
  for p in [@widgets.Palette::light(), @widgets.Palette::dark()] {
    assert_contrast(p.text_selected(), p.bg_selected, "London")
  }
}
