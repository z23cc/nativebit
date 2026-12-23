///|
test "a sheet closed by the press that opens the next page still leaves and says so once" {
  let f = layered_fx()
  let motion = @signal.WorkbenchExt::new(f.driver)
  assert_true(motion.install())
  let open = f.scope.signal(true)
  let done = Ref(0)
  let go : Ref[() -> Unit] = Ref(() => ())
  let pages = covered_stack(
    f,
    (s, _) => {
      f.ui.sheet(
        s,
        60UL,
        () => open.get(),
        "Filters",
        (s, body) => {
          f.ui.button(s, body, 61UL, () => "Next", () => (go.val)()) |> ignore
        },
        _ => open.set(false),
        on_exit_done=() => done.val += 1,
        motion~,
      )
      |> ignore
    },
    motion~,
  )
  go.val = () => {
    open.set(false)
    pages.set([1UL, 2UL])
  }
  let run = (from : UInt64) => {
    for i in 0..<40 {
      f.at_ms(from + i.to_uint64() * 50UL)
    }
  }
  run(1000UL)
  assert_true(f.on(61UL))
  f.press(@engine.vk_return) |> ignore
  run(4000UL)
  assert_eq(done.val, 1)
  assert_true(f.on(900UL))
  pages.set([1UL])
  run(7000UL)
  assert_eq(done.val, 1)
  assert_false(f.scene().find_unique_by_key(61UL).is_present())
}

///|
test "a page pushed from a menu outside the stack leaves focus with that menu's button" {
  let f = layered_fx()
  let go : Ref[() -> Unit] = Ref(() => ())
  let _ = f.ui.menu_button(
    f.scope,
    f.root,
    40UL,
    () => "Go",
    50UL,
    f.scope.signal(@widgets.MenuModel::closed()),
    two_rows,
    _ => (go.val)(),
  )
  let pages = covered_stack(f, (s, body) => {
    f.ui.button(s, body, 101UL, () => "First", () => ()) |> ignore
  })
  go.val = () => pages.set([1UL, 2UL])
  f.settle_layout()
  assert_true(f.driver.focus_id(f.scene().find_unique_by_key(101UL)))
  f.settle_layout()
  assert_true(f.driver.focus_id(f.scene().find_unique_by_key(40UL)))
  f.step_key(@engine.vk_return)
  f.settle_layout()
  f.step_key(@engine.vk_return)
  f.settle_layout()
  assert_eq(pages.peek(), [1UL, 2UL])
  assert_true(f.on(40UL))
}
