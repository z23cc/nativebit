///|
test "a second watcher of the same node sees the smooth move in progress" {
  let fx = rest_fx()
  let observer = fx.driver.watch_scroll(fx.scroll.node)
  fx.scroll.set_offset(0.0, 420.0, smooth=true)
  // One frame arms the timer and the next starts the clock of the move.
  for _ in 0..<3 {
    fx.step(32UL)
  }
  assert_true(observer.offset().1 > 0.0 && observer.offset().1 < 420.0)
  assert_eq(observer.offset(), fx.scroll.offset())
  assert_false(observer.at_rest())
  fx.run_down()
  assert_true(observer.at_rest())
  assert_eq(observer.offset().1, 420.0)
}

///|
test "a chain of effects scrolling after readback reaches the final offset before sleep" {
  let fx = rest_fx()
  let seen : Array[Double] = []
  fx.driver
  .root_scope()
  .effect(() => {
    let y = fx.scroll.offset().1
    seen.push(y)
    if y == 60.0 || y == 120.0 {
      fx.scroll.set_offset(0.0, y + 60.0)
    }
  })
  fx.run_down()
  fx.scroll.set_offset(0.0, 60.0)
  fx.run_down()
  assert_eq(seen, [0.0, 60.0, 120.0, 180.0])
  assert_eq(
    fx.scroll.offset(),
    fx.driver.scene().scroll_offset_d(fx.scroll.node.id()).unwrap(),
  )
  assert_eq(fx.seen, [true])
}

///|
test "an effect can start another glide on arrival without any host input" {
  let fx = rest_fx()
  fx.driver
  .root_scope()
  .effect(() => {
    if fx.scroll.at_rest() && fx.scroll.offset().1 == 220.0 {
      fx.scroll.set_offset(0.0, 80.0, smooth=true)
    }
  })
  fx.run_down()
  fx.scroll.set_offset(0.0, 220.0, smooth=true)
  fx.run_down()
  assert_eq(fx.scroll.offset().1, 80.0)
  assert_eq(fx.seen, [true, false, true, false, true])
}

///|
test "a new finger during the lift grace interval cancels the earlier settle" {
  let fx = rest_fx()
  fx.wheel(50.0, phase=Began)
  fx.step(16UL)
  fx.wheel(0.0, phase=Ended)
  fx.step(8UL)
  fx.wheel(5.0, phase=Began)
  fx.step(50UL)
  assert_false(fx.scroll.at_rest())
  fx.wheel(0.0, phase=Ended)
  fx.run_down()
  assert_eq(fx.seen, [true, false, true])
}
