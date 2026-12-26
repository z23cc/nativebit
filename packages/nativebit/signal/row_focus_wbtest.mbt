///|
test "inactive lists do not run row callbacks on frames or Tab" {
  let driver = SceneDriver::new(Graph::new())
  let root = driver.mount_root(1UL).unwrap()
  let mut visits = 0
  for key in 2..<=11 {
    let list = NodeHandle::box(root.scope(), driver.scene(), key.to_uint64())
    root.append(list) |> ignore
    driver.follow_row(
      list,
      () => {
        visits += 1
        -1
      },
      _ => None,
      () => 1,
      _ => (),
      () => {
        visits += 1
        false
      },
    )
  }
  let outside = driver
    .mount_text_field(root.scope(), root, 12UL, TextBuffer::new(root.scope()))
    .unwrap()
  let frame = () => {
    driver.frame(@engine.DeterministicMetricsShaper::new()) |> ignore
  }
  frame()
  assert_true(driver.focus_id(outside.id()))
  frame()
  assert_false((driver.row_route().tab)(false))
  frame()
  assert_eq(visits, 0)
}

///|
test "a row that shows another record leaves the focus that left its list alone" {
  for frames in 0..<=2 {
    let driver = SceneDriver::new(Graph::new())
    let root = driver.mount_root(1UL).unwrap()
    let scope = root.scope()
    let list = NodeHandle::box(scope, driver.scene(), 2UL)
    assert_true(root.append(list))
    driver.scene().set_control_flags(list.id(), @engine.ctrl_focusable)
    |> ignore
    let row = NodeHandle::box(scope, driver.scene(), 3UL)
    assert_true(list.append(row))
    let record = scope.signal(100UL)
    assert_true(driver.bind_record_key(row, () => Some(record.get())))
    let layout = @engine.LayoutStyle::default()
      .with_w(Pt(80.0))
      .with_h(Pt(20.0))
    let inside = driver
      .mount_text_field(scope, row, 4UL, TextBuffer::new(scope), layout~)
      .unwrap()
    let outside = driver
      .mount_text_field(scope, root, 5UL, TextBuffer::new(scope), layout~)
      .unwrap()
    let mut shown = true
    driver.follow_row(
      list,
      () => {
        if driver.scene().focused_child(list.id()) is Some(_) {
          0
        } else {
          -1
        }
      },
      i => if i == 0 && shown { Some(row.id()) } else { None },
      () => 1,
      _ => (),
      () => false,
    )
    let frame = () => {
      driver.frame(@engine.DeterministicMetricsShaper::new()) |> ignore
    }
    frame()
    assert_true(driver.focus_id(inside.id()))
    frame()
    assert_true(driver.focus_id(outside.id()))
    shown = false
    for _ in 0..<frames {
      frame()
    }
    shown = true
    record.set(200UL)
    frame()
    frame()
    assert_eq(driver.scene().focused_id(), outside.id())
  }
}

///|
test "a row that shows another record sends the focus to the list, unless the user moved on" {
  for owned in [false, true] {
    for moves in [false, true] {
      let driver = SceneDriver::new(Graph::new())
      let root = if owned {
        driver.mount_root_in(driver.root_scope().child(), 1UL).unwrap()
      } else {
        driver.mount_root(1UL).unwrap()
      }
      let scope = root.scope()
      let scene = driver.scene()
      let list = NodeHandle::box(scope, scene, 2UL)
      assert_true(root.append(list))
      scene.set_control_flags(list.id(), @engine.ctrl_focusable) |> ignore
      let row = NodeHandle::box(scope, scene, 3UL)
      assert_true(list.append(row))
      let record = scope.signal(100UL)
      assert_true(driver.bind_record_key(row, () => Some(record.get())))
      let layout = @engine.LayoutStyle::default()
        .with_w(Pt(80.0))
        .with_h(Pt(20.0))
      let fields = [4UL, 5UL].map(key => {
        driver
        .mount_text_field(scope, row, key, TextBuffer::new(scope), layout~)
        .unwrap()
      })
      driver.follow_row(
        list,
        () => if scene.focused_child(list.id()) is Some(_) { 0 } else { -1 },
        _ => Some(row.id()),
        () => 1,
        _ => (),
        () => false,
      )
      let frame = () => {
        driver.frame(@engine.DeterministicMetricsShaper::new()) |> ignore
      }
      frame()
      assert_true(driver.focus_id(fields[0].id()))
      frame()
      assert_eq(scene.focused_id(), fields[0].id())
      record.set(200UL)
      if moves {
        assert_true(driver.focus_id(fields[1].id()))
      }
      frame()
      frame()
      assert_eq(
        scene.focused_id(),
        if moves {
          fields[1].id()
        } else {
          list.id()
        },
      )
      if moves {
        // From here it is that field's record that counts.
        record.set(300UL)
        frame()
        assert_eq(scene.focused_id(), list.id())
      }
    }
  }
}
