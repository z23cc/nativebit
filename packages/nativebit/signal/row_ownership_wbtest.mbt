///|
test "a pointer focus belongs to the record clicked before the row is reused" {
  for
    mode in [
      "layout", "immediate", "held", "before", "ime", "tab", "disabled", "nested",
    ] {
    let driver = SceneDriver::new(Graph::new())
    let root = driver.mount_root(1UL).unwrap()
    let scope = root.scope()
    let scene = driver.scene()
    let list = NodeHandle::box(scope, scene, 2UL)
    let outer = NodeHandle::box(scope, scene, 6UL)
    let outer_row = NodeHandle::box(scope, scene, 7UL)
    assert_true(root.append(outer))
    assert_true(outer.append(outer_row))
    assert_true(outer_row.append(list))
    let parent_key = scope.signal(10UL)
    if mode == "nested" {
      scene.set_control_flags(outer.id(), @engine.ctrl_focusable) |> ignore
      assert_true(
        driver.bind_record_key(outer_row, () => Some(parent_key.get())),
      )
      driver.follow_row(
        outer,
        () => 0,
        _ => Some(outer_row.id()),
        () => 1,
        _ => (),
        () => false,
      )
    }
    if mode != "disabled" {
      scene.set_control_flags(list.id(), @engine.ctrl_focusable) |> ignore
    }
    let row = NodeHandle::box(scope, scene, 3UL)
    assert_true(list.append(row))
    let record = scope.signal(100UL)
    assert_true(driver.bind_record_key(row, () => Some(record.get())))
    let layout = @engine.LayoutStyle::default()
      .with_w(Pt(80.0))
      .with_h(Pt(20.0))
    let buf = TextBuffer::new(scope)
    let fields = [4UL, 5UL].map(key => {
      driver
      .mount_text_field(
        scope,
        row,
        key,
        if key == 4UL {
          buf
        } else {
          TextBuffer::new(scope)
        },
        layout~,
      )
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
    if mode == "before" {
      record.set(200UL)
    }
    driver.push_pointer(5.0, 5.0, Down)
    assert_eq(scene.focused_id(), fields[0].id())
    if mode == "held" {
      record.set(200UL)
    }
    driver.push_pointer(5.0, 5.0, Up)
    if mode == "ime" {
      assert_true(driver.push_ime_marked("旧", session=driver.ime_session()))
      assert_true(buf.is_composing())
    }
    record.set(200UL)
    if mode == "nested" {
      parent_key.set(20UL)
    }
    if mode == "layout" {
      frame()
      frame()
    }
    if mode == "tab" {
      driver.push_key(KeyInput::key(@engine.vk_tab)) |> ignore
      frame()
      assert_eq(scene.focused_id(), fields[1].id())
    } else {
      driver.push_key(KeyInput::text("x")) |> ignore
      let target = match mode {
        "disabled" => @engine.StableId::invalid()
        "nested" => outer.id()
        _ => list.id()
      }
      assert_eq((buf.display(), scene.focused_id()), ("", target), msg=mode)
      assert_false(buf.is_composing())
    }
  }
}
