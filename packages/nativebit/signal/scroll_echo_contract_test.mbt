///|
test "a finite chain of offset corrections on one list reaches its target" {
  let fx = rest_fx()
  fx.driver
  .root_scope()
  .effect(() => {
    let y = fx.scroll.offset().1
    if y > 0.0 && y < 300.0 {
      fx.scroll.set_offset(0.0, y + 20.0)
    }
  })
  fx.run_down()
  fx.scroll.set_offset(0.0, 20.0)
  fx.run_down()
  assert_eq(fx.scroll.offset().1, 300.0)
  assert_eq(fx.scroll.user_scrolls(), 0)
}

///|
test "two mutually writing lists and an independent oscillating list stop together" {
  let fx = lists_fx(3)
  fx.follow(0, 1)
  fx.follow(1, 0)
  let c = fx.scrolls[2]
  fx.driver
  .root_scope()
  .effect(() => {
    let y = c.offset().1
    if y > 0.0 {
      c.set_offset(0.0, if y == 60.0 { 80.0 } else { 60.0 })
    }
  })
  fx.busy() |> ignore
  for i, s in fx.scrolls {
    s.set_offset(0.0, 20.0 * (i + 1).to_double())
  }
  fx.busy() |> ignore
  fx.check_read()
  assert_eq(fx.driver.work_wait_ms(fx.ms, -1), -1)
  for s in fx.scrolls {
    assert_true(s.at_rest())
    assert_eq(s.user_scrolls(), 0)
  }
  fx.scrolls[0].set_offset(0.0, 500.0)
  fx.busy() |> ignore
  assert_eq(fx.scrolls[1].offset().1, 500.0)
}

///|
test "followers of a wheel move without gaining user scrolls or stopping a third glide" {
  let fx = lists_fx(3)
  let a = fx.scrolls[0]
  let peer = fx.driver.watch_scroll(a.node)
  let b = fx.scrolls[1]
  let c = fx.scrolls[2]
  fx.follow(0, 1)
  fx.busy() |> ignore
  c.set_offset(0.0, 320.0, smooth=true)
  for _ in 0..<5 {
    fx.step()
    assert_true(fx.driver.push_scroll(10.0, 10.0, 0.0, 10.0, precise=true))
  }
  for _ in 0..<25 {
    fx.step()
  }
  fx.check_read()
  assert_eq((a.offset().1, b.offset().1, c.offset().1), (50.0, 50.0, 320.0))
  assert_eq(
    (a.user_scrolls(), peer.user_scrolls(), b.user_scrolls(), c.user_scrolls()),
    (5, 5, 0, 0),
  )
  assert_false(fx.driver.needs_frame())
}

///|
test "blur during trackpad momentum ends both readers without counting a synthetic event" {
  let fx = rest_fx()
  let peer = fx.driver.watch_scroll(fx.scroll.node)
  fx.wheel(35.0, phase=Began)
  fx.step(16UL)
  fx.wheel(0.0, phase=Ended)
  fx.step(8UL)
  fx.wheel(15.0, momentum=Began)
  fx.step(8UL)
  assert_false(peer.at_rest())
  fx.driver.push_window_focus(false)
  fx.run_down()
  assert_true(peer.at_rest() && fx.scroll.at_rest())
  assert_eq((fx.scroll.user_scrolls(), peer.user_scrolls()), (2, 2))
  assert_eq(peer.offset().1, 50.0)
}

///|
test "a wheel against the edge and programmatic motions are not user moves" {
  let fx = rest_fx()
  fx.wheel(-20.0)
  fx.run_down()
  assert_eq(fx.scroll.offset().1, 0.0)
  assert_eq(fx.scroll.user_scrolls(), 0)
  fx.scroll.set_offset(0.0, 80.0, smooth=true)
  fx.run_down()
  fx.scroll.scroll_by(0.0, 120.0)
  fx.run_down()
  assert_eq(fx.scroll.user_scrolls(), 0)
  fx.wheel(30.0, precise=false)
  fx.run_down()
  assert_eq(fx.scroll.user_scrolls(), 1)
}
