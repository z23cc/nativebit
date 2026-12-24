///|
/// Lists side by side in one window, each with a reader.
priv struct ListsFx {
  driver : @signal.SceneDriver
  scrolls : Array[@signal.Scroll]
  mut ms : UInt64
}

///|
fn lists_fx(n : Int32) -> ListsFx raise {
  let (driver, first, _) = virtual_list_fixture()
  let sc = driver.root_scope()
  let scrolls = [driver.watch_scroll(first.node())]
  for i in 1..<n {
    let list = @signal.mount_virtual_list(
      sc,
      driver.root().unwrap(),
      0xAB02UL + i.to_uint64(),
      row_h=20.0,
      viewport_h=160.0,
      () => 2000,
      (_, _, _) => (),
    )
    driver.track_virtual_list(list)
    scrolls.push(driver.watch_scroll(list.node()))
  }
  let fx = { driver, scrolls, ms: 1000UL, }
  fx.step()
  fx.step()
  fx
}

///|
fn ListsFx::step(self : ListsFx) -> Unit raise {
  self.ms += 16UL
  self.driver.set_frame_time_ns(self.ms * 1_000_000UL)
  match self.driver.frame(@engine.DeterministicMetricsShaper::new()) {
    Staged(_) => self.driver.on_submit_result(Accepted)
    r => assert_true(r is Unchanged)
  }
}

///|
/// The frames until the window sleeps.
fn ListsFx::busy(self : ListsFx) -> Int32 raise {
  for n in 0..<200 {
    if !self.driver.needs_frame() {
      return n
    }
    self.step()
  }
  fail("the window never went idle")
}

///|
fn ListsFx::follow(self : ListsFx, from : Int32, to : Int32) -> Unit {
  self.driver
  .root_scope()
  .effect(() => self.scrolls[to].set_offset(0.0, self.scrolls[from].offset().1))
}

///|
/// Every reader says where the engine has its content.
fn ListsFx::check_read(self : ListsFx) -> Unit raise {
  for s in self.scrolls {
    assert_eq(
      Some(s.offset()),
      self.driver.scene().scroll_offset_d(s.node.id()),
    )
  }
}

///|
test "two lists that follow each other let the window sleep" {
  let fx = lists_fx(2)
  fx.follow(0, 1)
  fx.follow(1, 0)
  fx.busy() |> ignore
  // Moved apart at once, each hands the other its own place for ever.
  fx.scrolls[0].set_offset(0.0, 20.0)
  fx.scrolls[1].set_offset(0.0, 40.0)
  assert_true(fx.busy() < 40)
  fx.check_read()
  // And they follow again.
  fx.scrolls[0].set_offset(0.0, 300.0)
  assert_true(fx.busy() < 40)
  fx.check_read()
  assert_eq(fx.scrolls[1].offset().1, 300.0)
}

///|
test "an effect that never settles on a place lets the window sleep" {
  let fx = lists_fx(1)
  let s = fx.scrolls[0]
  fx.driver
  .root_scope()
  .effect(() => {
    s.set_offset(0.0, if s.offset().1 == 20.0 { 40.0 } else { 20.0 })
  })
  assert_true(fx.busy() < 40)
  fx.check_read()
}

///|
test "a chain of lists gets to its end" {
  let n = 24
  let fx = lists_fx(n)
  for i in 0..<(n - 1) {
    // In the order in which each needs a frame of its own.
    fx.follow(i, i + 1)
  }
  fx.busy() |> ignore
  fx.scrolls[0].set_offset(0.0, 500.0)
  fx.busy() |> ignore
  fx.check_read()
  assert_eq(fx.scrolls[n - 1].offset().1, 500.0)
}

///|
test "a list moved back to where it was last read is read again" {
  let fx = lists_fx(2)
  fx.follow(0, 1)
  fx.scrolls[0].set_offset(0.0, 300.0)
  fx.busy() |> ignore
  fx.follow(1, 0)
  fx.busy() |> ignore
  // The second follows in this frame, and is moved back before that is read.
  fx.scrolls[0].set_offset(0.0, 0.0)
  fx.step()
  assert_eq(fx.scrolls[1].offset().1, 300.0)
  fx.scrolls[1].set_offset(0.0, 300.0)
  fx.busy() |> ignore
  fx.check_read()
  assert_eq(fx.scrolls.map(s => s.offset().1), [300.0, 300.0])
}

///|
test "a list that follows one a person keeps scrolling is never stopped" {
  let fx = lists_fx(2)
  fx.follow(0, 1)
  let mut y = 0.0
  for _ in 0..<60 {
    fx.driver.push_scroll(10.0, 10.0, 0.0, 7.0) |> ignore
    fx.step()
    assert_true(fx.scrolls[0].offset().1 > y)
    // One frame behind.
    assert_eq(
      fx.driver.scene().scroll_offset_d(fx.scrolls[1].node.id()).unwrap().1,
      fx.scrolls[0].offset().1,
    )
    y = fx.scrolls[0].offset().1
  }
}

///|
test "a wheel ends a smooth move only of what it scrolls" {
  let fx = lists_fx(2)
  let (a, b) = (fx.scrolls[0], fx.scrolls[1])
  b.set_offset(0.0, 320.0, smooth=true)
  for _ in 0..<4 {
    fx.step()
  }
  fx.driver.push_scroll(10.0, 10.0, 0.0, 30.0) |> ignore
  for _ in 0..<30 {
    fx.step()
  }
  assert_eq(a.offset().1, 30.0)
  assert_eq(b.offset().1, 320.0)
  assert_eq((a.user_scrolls(), b.user_scrolls()), (1, 0))
  a.set_offset(0.0, 320.0, smooth=true)
  for _ in 0..<4 {
    fx.step()
  }
  fx.driver.push_scroll(10.0, 10.0, 0.0, 30.0) |> ignore
  let y = fx.driver.scene().scroll_offset_d(a.node.id()).unwrap().1
  for _ in 0..<30 {
    fx.step()
  }
  assert_eq(a.offset().1, y)
  assert_true(a.at_rest())
}

///|
test "a jump ends the smooth move another reader of the node began" {
  let fx = lists_fx(1)
  let second = fx.driver.watch_scroll(fx.scrolls[0].node)
  fx.scrolls[0].set_offset(0.0, 320.0, smooth=true)
  for _ in 0..<4 {
    fx.step()
  }
  second.set_offset(0.0, 20.0)
  for _ in 0..<30 {
    fx.step()
  }
  assert_eq(second.offset().1, 20.0)
  assert_true(second.at_rest())
}

///|
test "losing the window's focus ends a scroll that no event ends" {
  let fx = rest_fx()
  fx.wheel(30.0, phase=Began)
  fx.step(16UL)
  assert_false(fx.scroll.at_rest())
  fx.driver.push_window_focus(false)
  fx.step(16UL)
  assert_true(fx.scroll.at_rest())
  assert_eq(fx.scroll.offset().1, 30.0)
  assert_false(fx.driver.needs_frame())
}
