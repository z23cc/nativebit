///|
fn strip_close(tab : UInt64) -> UInt64 {
  @widgets.part_key(strip_button(tab), 0x434C4F53UL)
}

///|
/// A strip keyed 60 whose tabs the test changes at will.
fn live_strip(
  f : Fx,
  tabs : Array[@widgets.StripTab],
  picked : Array[UInt64],
  moves~ : Array[(UInt64, Int32)] = [],
) -> @signal.Signal[Array[@widgets.StripTab]] raise {
  let list = f.scope.signal(tabs)
  f.ui.tab_strip(
    f.scope,
    f.root,
    60UL,
    "Open files",
    () => list.get(),
    () => 1UL,
    k => picked.push(k),
    on_close=k => list.update(all => all.filter(tab => tab.key != k)),
    // Refuses every move, and records it.
    on_move=(k, to) => moves.push((k, to)),
  )
  |> ignore
  f.settle_layout()
  list
}

///|
fn live_tabs(count : Int32) -> Array[@widgets.StripTab] {
  Array::makei(count, i => {
    @widgets.StripTab::new(i.to_uint64() + 1UL, "file\{i + 1}.mbt")
  })
}

///|
test "the open More menu follows the tabs and does not select one disabled since" {
  let f = layered_fx(w=300.0)
  let picked : Array[UInt64] = []
  let list = live_strip(f, live_tabs(8), picked)
  f.click_key(@widgets.part_key(60UL, 0x54534D42UL))
  f.settle_layout()
  let before = f.menu_rows()
  assert_eq(before.last().unwrap().label, "file8.mbt")
  list.update(all => {
    all.map(tab => {
      match tab.key {
        7UL => @widgets.StripTab::new(7UL, "renamed.mbt", dirty=true)
        8UL => @widgets.StripTab::new(8UL, "file8.mbt", disabled=true)
        _ => tab
      }
    })
  })
  f.settle_layout()
  let rows = f.menu_rows()
  assert_eq(rows.length(), before.length())
  assert_eq(rows[rows.length() - 2].label, "renamed.mbt, unsaved")
  assert_false(rows.last().unwrap().flags.has_bit(ax_enabled))
  f.step_key(@engine.vk_end)
  f.step_key(@engine.vk_return)
  f.settle_layout()
  assert_false(picked.contains(8UL))
}

///|
test "Escape during a drag leaves the caller's own changes and refused moves alone" {
  // Nothing moved, but the app put a tab in front since the press.
  let f = layered_fx()
  let (keys, _) = strip_fixture(f, 3)
  let start = f.key_rect(strip_button(2UL))
  f.driver.push_pointer(start.x + 5.0, start.y + 5.0, Down)
  keys.set([9UL, 1UL, 2UL, 3UL])
  f.frame()
  f.step_key(@engine.vk_escape)
  f.driver.push_pointer(start.x + 5.0, start.y + 5.0, Up)
  f.settle_layout()
  assert_eq(keys.peek(), [9UL, 1UL, 2UL, 3UL])
  // The app refuses the move: there is nothing to take back.
  let f = layered_fx()
  let moves : Array[(UInt64, Int32)] = []
  let _ = live_strip(f, live_tabs(3), [], moves~)
  let start = f.key_rect(strip_button(1UL))
  let second = f.key_rect(strip_button(2UL))
  f.driver.push_pointer(start.x + 5.0, start.y + 5.0, Down)
  f.driver.push_pointer(second.x + second.w * 0.8, start.y + 5.0, Move)
  f.frame()
  assert_eq(moves, [(1UL, 1)])
  f.step_key(@engine.vk_escape)
  assert_eq(moves, [(1UL, 1)])
}

///|
test "the close button of a disabled tab does nothing and no drag starts on one" {
  let f = layered_fx()
  let (keys, _) = strip_fixture(f, 3, disabled=2UL)
  f.click_key(strip_close(2UL))
  f.settle_layout()
  assert_eq(keys.peek(), [1UL, 2UL, 3UL])
  let mark = f.key_rect(strip_close(1UL))
  let second = f.key_rect(strip_button(2UL))
  let y = mark.y + mark.h / 2.0
  f.driver.push_pointer(mark.x + mark.w / 2.0, y, Down)
  f.driver.push_pointer(second.x + second.w * 0.9, y, Move)
  f.frame()
  f.driver.push_pointer(second.x + second.w * 0.9, y, Up)
  f.settle_layout()
  assert_eq(keys.peek(), [1UL, 2UL, 3UL])
  f.click_key(strip_close(1UL))
  f.settle_layout()
  assert_eq(keys.peek(), [2UL, 3UL])
}

///|
test "a tab wider than the strip keeps its close button in reach" {
  for w in ([90.0, 155.0, 200.0] : Array[Float]) {
    let f = layered_fx(w~)
    let list = live_strip(
      f,
      [
        @widgets.StripTab::new(
          1UL, "a-very-long-file-name-that-goes-on-and-on-2026.mbt",
        ),
      ],
      [],
    )
    let strip = f.key_rect(60UL)
    let mark = f.key_rect(strip_close(1UL))
    assert_true(mark.w > 0.0 && mark.x + mark.w <= strip.x + strip.w)
    f.click_key(strip_close(1UL))
    f.settle_layout()
    assert_true(list.peek().is_empty())
  }
}
