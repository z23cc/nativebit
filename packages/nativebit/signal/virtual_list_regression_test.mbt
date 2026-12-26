///|
fn virtual_list_fixture(
  overscan~ : Int32 = 8,
  stride~ : Int32 = 4,
) -> (@signal.SceneDriver, @signal.VirtualListHandle, @signal.Signal[Int32]) {
  let (_, driver) = sig_driver()
  let scene = driver.scene()
  let root = driver.mount_root(1UL, layout=sig_root_layout()).unwrap()
  let owner = driver.root_scope()
  let total = owner.signal(100000)
  let list = @signal.mount_virtual_list(
    owner,
    root,
    0xAB01UL,
    row_h=20.0,
    viewport_h=400.0,
    () => total.get(),
    (sc, row_node, row) => {
      let cell = @signal.NodeHandle::text(
        sc,
        scene,
        @signal.virtual_list_row_key(0xAB01UL, row) ^ 1UL,
        "row \{row}",
      )
      row_node.append(cell) |> ignore
    },
    stride~,
    overscan~,
  )
  driver.track_virtual_list(list)
  (driver, list, total)
}

///|
fn assert_virtual_list_window(
  scene : @engine.Scene,
  list : @signal.VirtualListHandle,
  total : Int32,
) -> Unit raise {
  let (first, end) = list.window()
  let (_, vl_total_rows, vl_first_row, _, rendered_bucket, mounted) = scene
    .virtual_list_state(list.id())
    .unwrap()
  assert_true(0 <= first && first <= end && end <= total)
  assert_eq(vl_total_rows, total)
  assert_eq(vl_first_row, first)
  assert_eq(rendered_bucket, list.rendered_bucket())
  assert_eq(mounted, end - first)
  assert_eq(list.mounted_rows(), mounted)
  assert_eq(list.validate(), [])
  assert_eq(list.last_defect(), None)
}

///|
test "VirtualList stays valid and bounded across 240 scroll frames" {
  let (driver, list, _) = virtual_list_fixture()
  let scene = driver.scene()
  let shaper = @engine.DeterministicMetricsShaper::new()
  assert_true(driver.frame(shaper) is Staged(Accepted))
  assert_virtual_list_window(scene, list, 100000)
  let graph = driver.root_scope().graph()
  let fixed_scopes = graph.live_scopes() - list.mounted_rows()
  let fixed_nodes = scene.live_node_count() - 2 * list.mounted_rows()
  let subscriptions = graph.live_subscriptions()
  let mut peak = list.mounted_rows()
  for frame in 1..<241 {
    let offset = (frame * 400).to_double()
    assert_true(scene.apply_scroll_request(list.id(), 0.0, offset))
    assert_eq(driver.frame(shaper), Staged(Accepted))
    assert_eq(driver.staged_frames(), frame + 1)
    assert_virtual_list_window(scene, list, 100000)
    assert_eq(scene.scroll_offset_d(list.id()), Some((0.0, offset)))
    assert_eq(graph.live_scopes(), fixed_scopes + list.mounted_rows())
    assert_eq(graph.live_subscriptions(), subscriptions)
    assert_eq(scene.live_node_count(), fixed_nodes + 2 * list.mounted_rows())
    peak = peak.max(list.mounted_rows())
  }
  assert_true(peak <= 80)
  driver.root_scope().dispose()
  assert_eq(graph.live_scopes(), 0)
  assert_eq(graph.live_subscriptions(), 0)
  assert_eq(scene.live_node_count(), 0)
}

///|
fn assert_row_geometry_and_hits(
  scene : @engine.Scene,
  list : @signal.VirtualListHandle,
  total : Int32,
) -> Unit raise {
  let (first, end) = list.window()
  let list_rect = scene.abs_rect(list.id()).unwrap()
  let (_, scroll_y) = scene.scroll_offset_d(list.id()).unwrap()
  for row in first..<end {
    let id = list.row_id(row).unwrap()
    let rect = scene.abs_rect(id).unwrap()
    let index = ((scroll_y + (rect.y - list_rect.y).to_double()) / 20.0)
      .floor()
      .to_int()
    assert_eq(index, row)
    assert_eq(rect.h, 20.0)
  }

  let x = list_rect.x + list_rect.w / 2.0
  let visible_h = list_rect.h
    .to_double()
    .min(total.to_double() * 20.0 - scroll_y)
  for offset = 1.0; offset <= visible_h - 1.0; offset = offset + 10.0 {
    let y = list_rect.y + Float::from_double(offset)
    let row = ((scroll_y + (y - list_rect.y).to_double()) / 20.0)
      .floor()
      .to_int()
    let id = list.row_id(row).unwrap()
    let hit = scene.hit_test_accepted(x, y)
    assert_true(hit == id || scene.children_ids(id).contains(hit))
  }
}

///|
test "VirtualList reveals distant rows in both directions and publishes matching geometry" {
  let (driver, list, _) = virtual_list_fixture()
  let scene = driver.scene()
  let shaper = @engine.DeterministicMetricsShaper::new()
  assert_true(driver.frame(shaper) is Staged(Accepted))
  for target in [50000, 42, 99999, 4, 71000, 0] {
    assert_true(list.reveal_row(target))
    assert_true(driver.frame(shaper) is Staged(_))
    assert_virtual_list_window(scene, list, 100000)
    let (first, end) = list.window()
    assert_true(first <= target && target < end)
    let rect = scene.abs_rect(list.row_id(target).unwrap()).unwrap()
    let viewport = scene.abs_rect(list.id()).unwrap()
    assert_true(
      viewport.y <= rect.y && rect.y + rect.h <= viewport.y + viewport.h,
    )
    assert_row_geometry_and_hits(scene, list, 100000)
  }
}

///|
test "VirtualList reveal publishes a hit for every mounted row at the end with no overscan" {
  let (driver, list, _) = virtual_list_fixture(overscan=0, stride=1)
  let scene = driver.scene()
  let shaper = @engine.DeterministicMetricsShaper::new()
  assert_true(driver.frame(shaper) is Staged(Accepted))
  assert_true(list.reveal_row(99999))
  assert_true(driver.frame(shaper) is Staged(Accepted))
  assert_virtual_list_window(scene, list, 100000)
  assert_eq(list.window(), (99980, 100000))
  assert_row_geometry_and_hits(scene, list, 100000)
}

///|
test "VirtualList clamps the scroll and window when its row count shrinks" {
  let (driver, list, total) = virtual_list_fixture()
  let scene = driver.scene()
  let shaper = @engine.DeterministicMetricsShaper::new()
  assert_true(driver.frame(shaper) is Staged(Accepted))
  assert_true(list.reveal_row(99999))
  assert_true(driver.frame(shaper) is Staged(Accepted))
  let last_row = list.row_id(99999).unwrap()

  total.set(37)
  assert_true(driver.frame(shaper) is Staged(Accepted))
  assert_virtual_list_window(scene, list, 37)
  assert_eq(scene.scroll_offset_d(list.id()), Some((0.0, 340.0)))
  assert_eq(list.window(), (8, 37))
  assert_false(scene.is_valid(last_row))
  assert_true(list.row_id(36) is Some(_))
  assert_eq(list.row_id(37), None)
  assert_row_geometry_and_hits(scene, list, 37)

  total.set(7)
  assert_true(driver.frame(shaper) is Staged(Accepted))
  assert_virtual_list_window(scene, list, 7)
  assert_eq(scene.scroll_offset_d(list.id()), Some((0.0, 0.0)))
  assert_eq(list.window(), (0, 7))
  assert_row_geometry_and_hits(scene, list, 7)
}
