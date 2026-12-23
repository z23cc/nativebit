///|
/// A stack keyed 80 whose first page is filled by `first`; any other page has one button.
fn covered_stack(
  f : Fx,
  first : (@signal.Scope, @signal.NodeHandle) -> Unit,
  motion? : @signal.WorkbenchExt,
) -> @signal.Signal[Array[UInt64]] {
  let pages = f.scope.signal([1UL])
  f.ui.nav_stack(
    f.scope,
    f.root,
    80UL,
    () => pages.get(),
    p => pages.set(p),
    id => "Page \{id}",
    (s, body, id) => {
      if id == 1UL {
        first(s, body)
      } else {
        f.ui.button(s, body, 900UL, () => "Second", () => ()) |> ignore
      }
    },
    motion?,
  )
  |> ignore
  pages
}

///|
fn two_rows(_ : UInt64) -> Array[@widgets.MenuItem] {
  [@widgets.menu_action(1UL, "One", 1U), @widgets.menu_action(2UL, "Two", 2U)]
}

///|
test "a menu of a covered page is gone and runs nothing until the page is back" {
  let f = layered_fx()
  let model = f.scope.signal(@widgets.MenuModel::closed())
  let picked : Array[UInt32] = []
  let pages = covered_stack(f, (s, body) => {
    f.ui.menu_button(s, body, 101UL, () => "Menu", 50UL, model, two_rows, c => {
      picked.push(c)
    })
    |> ignore
  })
  f.settle_layout()
  assert_true(f.driver.focus_id(f.scene().find_unique_by_key(101UL)))
  f.step_key(@engine.vk_return)
  f.settle_layout()
  assert_eq(f.menu_rows().length(), 2)
  pages.set([1UL, 2UL])
  f.settle_layout()
  assert_eq(f.menu_rows().length(), 0)
  assert_true(f.focus_is_visible())
  assert_true(f.on(900UL))
  f.step_key(@engine.vk_down)
  f.step_key(@engine.vk_return)
  assert_true(picked.is_empty())
  assert_eq(model.peek().levels.length(), 1)
  pages.set([1UL])
  f.settle_layout()
  assert_eq(f.menu_rows().length(), 2)
  f.step_key(@engine.vk_end)
  f.step_key(@engine.vk_return)
  assert_eq(picked, [2U])
}

///|
test "a page opened from a menu of the page below takes the focus the menu had" {
  let f = layered_fx()
  let model = f.scope.signal(@widgets.MenuModel::closed())
  let go : Ref[() -> Unit] = Ref(() => ())
  let pages = covered_stack(f, (s, body) => {
    f.ui.menu_button(s, body, 101UL, () => "Menu", 50UL, model, two_rows, _ => {
      (go.val)()
    })
    |> ignore
  })
  go.val = () => pages.set([1UL, 2UL])
  f.settle_layout()
  assert_true(f.driver.focus_id(f.scene().find_unique_by_key(101UL)))
  f.step_key(@engine.vk_return)
  f.settle_layout()
  f.step_key(@engine.vk_return)
  f.settle_layout()
  assert_eq(pages.peek(), [1UL, 2UL])
  assert_true(f.on(900UL))
}

///|
test "a sheet of a covered page neither blocks the next page nor reports a dismissal" {
  let f = layered_fx()
  let motion = @signal.WorkbenchExt::new(f.driver)
  assert_true(motion.install())
  let presses = Ref(0)
  let calls = Ref(0)
  let pages = covered_stack(
    f,
    (s, _) => {
      f.ui.sheet(
        s,
        60UL,
        () => true,
        "Filters",
        (s, body) => {
          f.ui.button(s, body, 61UL, () => "Reset", () => ()) |> ignore
        },
        _ => calls.val += 1,
        on_exit_done=() => calls.val += 1,
        motion~,
      )
      |> ignore
    },
    motion~,
  )
  let _ = f.ui.button(f.scope, f.root, 11UL, () => "Behind", () => {
    presses.val += 1
  })
  for i in 0..<40 {
    f.at_ms(1000UL + i.to_uint64() * 50UL)
  }
  assert_true(f.on(61UL))
  f.click_key(11UL)
  // Outside a sheet is a dismissal the app hears of; it keeps this one open.
  assert_eq((presses.val, calls.val), (0, 1))
  pages.set([1UL, 2UL])
  f.at_ms(4000UL)
  f.at_ms(4010UL)
  assert_false(f.scene().find_unique_by_key(61UL).is_present())
  f.click_key(11UL)
  assert_eq((presses.val, calls.val), (1, 1))
  pages.set([1UL])
  for i in 0..<40 {
    f.at_ms(5000UL + i.to_uint64() * 50UL)
  }
  assert_true(f.on(61UL))
  assert_eq(calls.val, 1)
}

///|
test "a carousel stands still while its page is covered and goes on after" {
  let f = layered_fx()
  let slide = f.scope.signal(0)
  let pages = covered_stack(f, (s, body) => {
    f.ui.carousel(
      s,
      body,
      90UL,
      "Photos",
      () => 7,
      () => slide.get(),
      i => slide.set(i),
      (_, _, _) => (),
      auto_ms=() => 1000,
    )
    |> ignore
  })
  f.at_ms(1000UL)
  f.at_ms(1010UL)
  f.at_ms(2020UL)
  assert_eq(slide.peek(), 1)
  pages.set([1UL, 2UL])
  f.at_ms(2030UL)
  f.at_ms(9000UL)
  f.at_ms(19000UL)
  assert_eq(slide.peek(), 1)
  pages.set([1UL])
  f.at_ms(19010UL)
  f.at_ms(20100UL)
  assert_eq(slide.peek(), 2)
}

///|
test "a menu opened in a dialog or a sheet takes the keyboard and gives it back" {
  for sheet in [false, true] {
    let f = layered_fx()
    let model = f.scope.signal(@widgets.MenuModel::closed())
    let picked : Array[UInt32] = []
    let open = f.scope.signal(true)
    let body = (s : @signal.Scope, parent : @signal.NodeHandle) => {
      f.ui.button(s, parent, 22UL, () => "Other", () => ()) |> ignore
      f.ui.menu_button(
        s,
        parent,
        21UL,
        () => "Menu",
        50UL,
        model,
        menu => {
          if menu == 50UL {
            [
              @widgets.menu_action(1UL, "One", 1U),
              @widgets.menu_submenu(2UL, "More", 51UL),
            ]
          } else {
            [@widgets.menu_action(3UL, "Three", 3U)]
          }
        },
        c => picked.push(c),
      )
      |> ignore
    }
    if sheet {
      assert_true(
        f.ui.sheet(f.scope, 20UL, () => open.get(), "Filters", body, _ => {
          open.set(false)
        }),
      )
    } else {
      assert_true(
        f.ui.dialog(f.scope, 20UL, () => open.get(), "Filters", body, _ => {
          open.set(false)
        }),
      )
    }
    f.settle_layout()
    assert_true(f.driver.focus_id(f.scene().find_unique_by_key(21UL)))
    f.step_key(@engine.vk_return)
    f.settle_layout()
    f.step_key(@engine.vk_down)
    f.step_key(@engine.vk_right)
    f.settle_layout()
    assert_eq(model.peek().levels.length(), 2)
    // Escape takes one level at a time and leaves the dialog alone.
    f.step_key(@engine.vk_escape)
    f.settle_layout()
    assert_eq(model.peek().levels.length(), 1)
    f.step_key(@engine.vk_right)
    f.settle_layout()
    f.step_key(@engine.vk_return)
    f.settle_layout()
    assert_eq(picked, [3U])
    assert_true(open.peek() && f.on(21UL))
    f.step_key(@engine.vk_tab)
    assert_true(f.on(22UL))
  }
}
