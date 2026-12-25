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
