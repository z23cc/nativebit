///|
test "a scroll reader leaves nothing behind when its node goes away" {
  let driver = SceneDriver::new(Graph::new())
  let root = driver.mount_root(1UL).unwrap()
  let kept = driver.watch_scroll(root)
  let show = root.scope().signal(true)
  show_in(root.scope(), root, () => show.get(), sc => {
    let node = NodeHandle::box(sc, driver.scene(), 2UL)
    driver.watch_scroll(node) |> ignore
    node
  })
  driver.frame(@engine.DeterministicMetricsShaper::new()) |> ignore
  let ctl = driver.watch_ctl()
  assert_eq(driver.scroll_hook.unwrap().readers.length(), 2)
  assert_eq(ctl.behind.length(), 2)
  show.set(false)
  driver.frame(@engine.DeterministicMetricsShaper::new()) |> ignore
  assert_eq(driver.scroll_hook.unwrap().readers.length(), 1)
  assert_eq(ctl.behind.length(), 1)
  assert_true(kept.at_rest())
}

///|
test "a reader checks glide timers only for its node" {
  let d = SceneDriver::new(Graph::new())
  let root = d.mount_root(1UL).unwrap()
  let readers = Array::makei(500, i => {
    let n = NodeHandle::box(root.scope(), d.scene(), i.to_uint64() + 2UL)
    d.watch_scroll(n)
  })
  let groups = d.scroll_hook.unwrap().groups
  let mut scanned = 0
  for s in readers {
    let id = s.node.id()
    scanned += groups[(id.idx, id.gen)].length()
    assert_false(s.moving())
  }
  assert_eq(scanned, 500)
}
