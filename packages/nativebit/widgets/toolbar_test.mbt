///|
test "overflow reserves More only when some buttons do not fit" {
  let widths : Array[Float] = [40.0, 50.0, 10.0]
  assert_eq(@widgets.overflow_count([], 0.0, 20.0), 0)
  assert_eq(@widgets.overflow_count(widths, 100.0, 20.0), 3)
  assert_eq(@widgets.overflow_count(widths, 99.0, 20.0), 1)
  assert_eq(@widgets.overflow_count(widths, 60.0, 20.0), 1)
  assert_eq(@widgets.overflow_count(widths, 59.0, 20.0), 0)
}

///|
test "toolbar is one Tab stop and remembers the last enabled item" {
  let f = layered_fx()
  let checked = f.scope.signal(false)
  let picked = Ref("")
  let _ = f.ui.toolbar(f.scope, f.root, 10UL, "Edit", [
    [
      @widgets.ToolbarItem::new(11UL, "Cut", () => checked.update(v => !v), checked=() => {
        checked.get()
      }),
      @widgets.ToolbarItem::new(12UL, "Copy", () => picked.val = "Copy", enabled=() => {
        false
      }),
    ],
    [@widgets.ToolbarItem::new(13UL, "Paste", () => picked.val = "Paste")],
  ])
  let _ = f.ui.button(f.scope, f.root, 20UL, () => "After", () => ())
  f.settle_layout()
  f.step_key(@engine.vk_tab)
  assert_true(f.on(11UL))
  assert_eq(f.ax_by_key(10UL).role, 31U)
  assert_true(f.ax().any(r => r.role == 30U))
  assert_eq(f.ax_by_key(11UL).role, 26U)
  assert_true(f.driver.push_ax_action(1, 11UL))
  assert_true(has(f.ax_by_key(11UL).flags, ax_checked))
  assert_false(f.driver.push_ax_action(1, 12UL))
  f.step_key(@engine.vk_right)
  assert_true(f.on(13UL))
  f.step_key(@engine.vk_return)
  assert_eq(picked.val, "Paste")
  f.step_key(@engine.vk_tab)
  assert_true(f.on(20UL))
  f.press(@engine.vk_tab, mods=@engine.mod_shift) |> ignore
  f.frame()
  assert_true(f.on(13UL))
}

///|
test "toolbar folds the tail into More and moves focus there in a row or column" {
  for in_row in [true, false] {
    let f = layered_fx(w=900.0)
    let (host, width) = f.resize_host(in_row)
    let picked = Ref(-1)
    let items = Array::makei(6, i => {
      @widgets.ToolbarItem::new(
        101UL + i.to_uint64(),
        "Button \{i}",
        () => picked.val = i,
        enabled=() => i != 4,
      )
    })
    let _ = f.ui.toolbar(f.scope, host, 100UL, "Edit", [items])
    let hidden = () => {
      items.filter(item => {
        f.key_rect(@widgets.part_key(item.key, 0x54424C53UL)).w == 0.0
      })
    }
    f.settle_layout()
    assert_true(hidden().is_empty())
    f.step_key(@engine.vk_tab)
    f.step_key(@engine.vk_end)
    assert_true(f.on(106UL))
    width.set(260.0)
    f.settle_layout()
    let folded = hidden()
    assert_true(folded.length() >= 2 && folded.length() < 6)
    assert_eq(folded[0].key, 107UL - folded.length().to_uint64())
    assert_true(f.on(@widgets.part_key(100UL, 0x54424D42UL)))
    f.step_key(@engine.vk_down)
    let rows = f.menu_rows()
    assert_eq(rows.map(r => r.label), folded.map(item => item.label))
    assert_false(has(rows[rows.length() - 2].flags, ax_enabled))
    f.step_key(@engine.vk_end)
    f.step_key(@engine.vk_return)
    assert_eq(picked.val, 5)
    width.set(800.0)
    f.settle_layout()
    assert_true(hidden().is_empty())
    assert_true(f.menu_rows().is_empty())
    assert_true(f.on(106UL))
  }
}
