///|
test "drop crosses a neighbour only past its midpoint in either direction" {
  let spans : Array[(Float, Float)] = [
    (0.0, 80.0),
    (82.0, 40.0),
    (124.0, 100.0),
  ]
  assert_eq(@widgets.tab_drop_index(spans, 1, 40.0), 1)
  assert_eq(@widgets.tab_drop_index(spans, 1, 39.0), 0)
  assert_eq(@widgets.tab_drop_index(spans, 1, 174.0), 1)
  assert_eq(@widgets.tab_drop_index(spans, 1, 175.0), 2)
  assert_eq(@widgets.tab_drop_index(spans, 0, 300.0), 2)
  assert_eq(@widgets.tab_drop_index(spans, 2, -20.0), 0)
  assert_eq(@widgets.tab_drop_index([(0.0, 50.0)], 0, 500.0), 0)
}

///|
fn strip_button(k : UInt64) -> UInt64 {
  @widgets.part_key(
    @widgets.part_key(@widgets.part_key(60UL, 0x54534345UL), k),
    0x54414220UL,
  )
}

///|
fn strip_fixture(
  f : Fx,
  count : Int32,
  disabled~ : UInt64 = 0UL,
) -> (@signal.Signal[Array[UInt64]], @signal.Signal[UInt64]) raise {
  let keys = f.scope.signal(Array::makei(count, i => i.to_uint64() + 1UL))
  let selected = f.scope.signal(1UL)
  let _ = f.ui.tab_strip(
    f.scope,
    f.root,
    60UL,
    "Open files",
    () => {
      keys
      .get()
      .map(k => {
        @widgets.StripTab::new(k, "file\{k}.mbt", disabled=k == disabled)
      })
    },
    () => selected.get(),
    k => selected.set(k),
    on_close=k => {
      let left = keys.peek().filter(id => id != k)
      keys.set(left)
      if selected.peek() == k {
        selected.set(left.last().unwrap_or(0UL))
      }
    },
    on_move=(k, to) => {
      let order = keys.peek().filter(id => id != k)
      order.insert(to, k)
      keys.set(order)
    },
  )
  f.settle_layout()
  (keys, selected)
}

///|
test "tab strip skips disabled tabs, reorders by key and focuses the caller's pick after close" {
  let f = layered_fx()
  let (keys, selected) = strip_fixture(f, 4, disabled=2UL)
  f.step_key(@engine.vk_tab)
  assert_true(f.on(strip_button(1UL)))
  f.step_key(@engine.vk_right)
  f.settle_layout()
  assert_eq(selected.peek(), 3UL)
  assert_true(f.on(strip_button(3UL)))
  f.press(@engine.vk_left, mods=@engine.mod_alt | @engine.mod_shift) |> ignore
  f.settle_layout()
  assert_eq(keys.peek(), [1UL, 3UL, 2UL, 4UL])
  assert_eq(selected.peek(), 3UL)
  f.step_key(@engine.vk_forward_delete)
  f.settle_layout()
  assert_eq(keys.peek(), [1UL, 2UL, 4UL])
  assert_true(f.on(strip_button(4UL)))
}

///|
test "a drag reorders tabs and Escape restores the original order" {
  for cancel in [false, true] {
    let f = layered_fx()
    let (keys, _) = strip_fixture(f, 3)
    let first = f.key_rect(strip_button(1UL))
    let second = f.key_rect(strip_button(2UL))
    let x = second.x + second.w * 0.75
    let y = first.y + first.h / 2.0
    f.driver.push_pointer(first.x + 5.0, y, Down)
    f.driver.push_pointer(x, y, Move)
    f.frame()
    assert_eq(keys.peek(), [2UL, 1UL, 3UL])
    if cancel {
      f.step_key(@engine.vk_escape)
    }
    f.driver.push_pointer(x, y, Up)
    f.settle_layout()
    assert_eq(
      keys.peek(),
      if cancel {
        [1UL, 2UL, 3UL]
      } else {
        [2UL, 1UL, 3UL]
      },
    )
  }
}

///|
test "focus on the overflow button goes to the selected tab when every tab fits" {
  let f = layered_fx(w=300.0)
  let (keys, _) = strip_fixture(f, 8)
  let more = @widgets.part_key(60UL, 0x54534D42UL)
  f.step_key(@engine.vk_tab)
  f.step_key(@engine.vk_tab)
  assert_true(f.on(more))
  keys.set([1UL, 2UL])
  f.settle_layout()
  assert_true(f.on(strip_button(1UL)))
}

///|
test "the selected tab scrolls into view and the overflow menu reaches hidden tabs" {
  let f = layered_fx(w=300.0)
  let (keys, selected) = strip_fixture(f, 8)
  let view = f.key_rect(@widgets.part_key(60UL, 0x54535657UL))
  let visible = (k : UInt64) => {
    let r = f.key_rect(strip_button(k))
    r.x >= view.x - 0.5 && r.x + r.w <= view.x + view.w + 0.5
  }
  assert_true(visible(1UL) && !visible(8UL))
  f.step_key(@engine.vk_tab)
  f.step_key(@engine.vk_end)
  f.settle_layout()
  assert_eq(selected.peek(), 8UL)
  assert_true(visible(8UL) && !visible(1UL))
  let away = keys.peek().filter(k => !visible(k))
  f.click_key(@widgets.part_key(60UL, 0x54534D42UL))
  f.settle_layout()
  assert_eq(f.menu_rows().map(r => r.label), away.map(k => "file\{k}.mbt"))
  f.step_key(@engine.vk_return)
  f.settle_layout()
  assert_eq(selected.peek(), 1UL)
  assert_true(visible(1UL) && f.on(strip_button(1UL)))
  f.click_key(@widgets.part_key(strip_button(1UL), 0x434C4F53UL))
  f.settle_layout()
  assert_eq(keys.peek(), [2UL, 3UL, 4UL, 5UL, 6UL, 7UL, 8UL])
}
