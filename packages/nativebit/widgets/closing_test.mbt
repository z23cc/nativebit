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
