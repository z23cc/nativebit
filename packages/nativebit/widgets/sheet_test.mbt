///|
test "sheet traps Tab, respects outside dismissal and restores the opener" {
  for dismiss_on_outside in [true, false] {
    let f = layered_fx()
    let open = f.scope.signal(false)
    let reasons : Array[@signal.DismissReason] = []
    let _ = f.ui.button(f.scope, f.root, 10UL, () => "Open", () => {
      open.set(true)
    })
    assert_true(
      f.ui.sheet(
        f.scope,
        20UL,
        () => open.get(),
        "Filters",
        (s, body) => {
          let _ = f.ui.button(s, body, 21UL, () => "Reset", () => ())
          let _ = f.ui.button(s, body, 22UL, () => "Apply", () => ())
        },
        reason => {
          reasons.push(reason)
          open.set(false)
        },
        dismiss_on_outside~,
      ),
    )
    f.frame()
    f.step_key(@engine.vk_tab)
    f.step_key(@engine.vk_return)
    f.settle_layout()
    assert_true(f.on(21UL))
    assert_true(
      f.ax().any(r => r.role == 34U && r.label == "Filters" && r.row_index == 1),
    )
    f.step_key(@engine.vk_tab)
    assert_true(f.on(22UL))
    f.step_key(@engine.vk_tab)
    assert_true(f.on(21UL))
    f.driver.push_pointer(30.0, 120.0, Down)
    f.driver.push_pointer(30.0, 120.0, Up)
    f.settle_layout()
    if dismiss_on_outside {
      assert_true(reasons is [OutsideClick])
    } else {
      assert_true(reasons.is_empty())
      assert_true(open.peek())
      f.step_key(@engine.vk_escape)
      f.settle_layout()
      assert_true(reasons is [Cancel])
    }
    assert_true(f.on(10UL))
  }
}

///|
test "sheet grips dismiss outward past one third on every edge and finish once" {
  for side in ([Left, Right, Top, Bottom] : Array[@widgets.SheetSide]) {
    let f = layered_fx()
    let motion = @signal.WorkbenchExt::new(f.driver)
    assert_true(motion.install())
    let open = f.scope.signal(true)
    let reasons : Array[@signal.DismissReason] = []
    let done = Ref(0)
    assert_true(
      f.ui.sheet(
        f.scope,
        20UL,
        () => open.get(),
        "Filters",
        (_, _) => (),
        reason => {
          reasons.push(reason)
          open.set(false)
        },
        side~,
        drag_handle=true,
        size=() => Fixed(300.0),
        motion~,
        on_exit_done=() => done.val += 1,
      ),
    )
    f.at_ms(1000UL)
    f.at_ms(6000UL)
    f.at_ms(6010UL)
    let panel = @widgets.part_key(20UL, 0x5348504CUL)
    let p = f.key_rect(panel)
    let (dx, dy) : (Float, Float) = match side {
      Left => {
        assert_eq(p.x, 0.0)
        (-1.0, 0.0)
      }
      Right => {
        assert_eq(p.x + p.w, 480.0)
        (1.0, 0.0)
      }
      Top => {
        assert_eq(p.y, 0.0)
        (0.0, -1.0)
      }
      Bottom => {
        assert_eq(p.y + p.h, 640.0)
        (0.0, 1.0)
      }
    }
    let grip = f.key_rect(@widgets.part_key(20UL, 0x53484752UL))
    let x = grip.x + grip.w / 2.0
    let y = grip.y + grip.h / 2.0
    let drag = (distance : Float) => {
      f.driver.push_pointer(x, y, Down)
      f.driver.push_pointer(x + dx * distance, y + dy * distance, Move)
    }
    drag(90.0)
    f.at_ms(6020UL)
    f.driver.push_pointer(x + dx * 90.0, y + dy * 90.0, Up)
    f.at_ms(6030UL)
    f.at_ms(11030UL)
    f.at_ms(11040UL)
    assert_true(reasons.is_empty())
    assert_eq(done.val, 0)
    drag(110.0)
    f.at_ms(11050UL)
    f.driver.push_pointer(x + dx * 110.0, y + dy * 110.0, Up)
    f.at_ms(11060UL)
    assert_true(reasons is [Cancel])
    assert_eq(done.val, 0)
    f.at_ms(16060UL)
    f.at_ms(16070UL)
    f.at_ms(16080UL)
    assert_false(f.scene().find_unique_by_key(panel).is_present())
    assert_eq(done.val, 1)
  }
}

///|
test "reduced motion sheet closes on Escape without waiting for a spring" {
  let f = layered_fx()
  let motion = @signal.WorkbenchExt::new(f.driver)
  assert_true(motion.install())
  motion.set_reduced_motion(true)
  let open = f.scope.signal(true)
  let done = Ref(0)
  assert_true(
    f.ui.sheet(
      f.scope,
      20UL,
      () => open.get(),
      "Filters",
      (_, _) => (),
      _ => open.set(false),
      motion~,
      on_exit_done=() => done.val += 1,
    ),
  )
  f.at_ms(1000UL)
  assert_false(f.scene().has_active_springs())
  f.press(@engine.vk_escape) |> ignore
  f.at_ms(1001UL)
  f.at_ms(1002UL)
  f.at_ms(1003UL)
  assert_false(open.peek())
  assert_false(f.scene().has_active_springs())
  assert_eq(done.val, 1)
}
