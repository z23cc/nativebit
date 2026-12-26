///|
test "padding on a fixed clipped stack leaves main at its full layout placement" {
  let f = stack_fixture()
  let style = {
    ..LayoutStyle::default().with_w(Pt(200.0)).with_h(Pt(100.0)),
    overflow: Clip,
  }
  assert_true(f.scene.set_layout(f.root, style))
  f.settle(200.0, 100.0)
  let initial = f.rect(f.main)
  assert_eq(
    (initial.x, initial.y, initial.w, initial.h),
    (0.0, 0.0, 200.0, 100.0),
  )
  assert_true(f.scene.set_layout(f.root, { ..style, pad_l: 20.0, }))
  assert_true(f.scene.needs_layout())
  f.settle(200.0, 100.0)
  let incremental = f.rect(f.main)
  let passes = f.scene.layout_count()
  f.scene.mark_dirty(dirty_layout)
  f.settle(200.0, 100.0)
  assert_eq(f.scene.layout_count(), passes + 1)
  let full = f.rect(f.main)
  assert_eq(full, initial)
  assert_eq(incremental, full)
}

///|
fn check_staged_action(ext~ : Bool, dirty~ : Bool) -> Unit raise {
  let f = stack_fixture()
  let scene = f.scene
  f.accept(ext)
  assert_eq(scene.hit_test_accepted(150.0, 70.0), f.main)
  if dirty {
    assert_true(scene.set_action(f.main, 0, 5))
  }
  assert_eq((scene.dirty_flags() & dirty_hit) != 0U, dirty)
  let frame = f.stage(ext)
  assert_true(scene.set_action(f.main, 0, 67))
  scene.accept_frame(frame)
  assert_eq(
    scene.accepted_hit(f.main).unwrap().1.action_slot,
    if dirty {
      5
    } else {
      -1
    },
  )
  f.accept(ext)
  let slot = scene.accepted_hit(f.main).unwrap().1.action_slot
  let pointer = phase => {
    if ext {
      scene.apply_pointer_ext(1U, phase, 150.0, 70.0)
    } else {
      scene.apply_pointer(1U, phase, 150.0, 70.0)
    }
  }
  pointer(Down) |> ignore
  assert_eq((slot, pointer(Up)), (67, ClickCompleted(f.main, 0, 67)))
}

///|
test "a late action reaches the next layer frame after hit reuse" {
  check_staged_action(ext=false, dirty=false)
}

///|
test "a late action reaches the next layer frame after a hit rebuild" {
  check_staged_action(ext=false, dirty=true)
}

///|
test "a late action reaches the next presented frame after hit reuse" {
  check_staged_action(ext=true, dirty=false)
}

///|
test "a late action reaches the next presented frame after a hit rebuild" {
  check_staged_action(ext=true, dirty=true)
}
