///|
test "a matching node id from another window cannot bind a surface or icon" {
  let (a, _, own) = ext_fixture()
  let (b, _, foreign) = ext_fixture()
  assert_eq(own.id(), foreign.id())
  let ext = @signal.WorkbenchExt::new(a)
  let source = b.root_scope().signal(0)
  let calls = Ref(0)
  let read = () => {
    calls.val += 1
    source.get() |> ignore
  }
  ext.bind_surface(foreign, () => {
    read()
    None
  })
  ext.bind_icon(foreign, () => {
    read()
    None
  })
  assert_eq(calls.val, 0)
  assert_eq(source.subscriber_count(), 0)
  a.root_scope().dispose()
  b.root_scope().dispose()
}

///|
test "a matching list id from another window cannot take over its cursor" {
  let make = () => {
    let d = @signal.SceneDriver::new(@signal.Graph::new())
    let root = d.mount_root(1UL).unwrap()
    let list = @signal.mount_virtual_list(
      root.scope(),
      root,
      2UL,
      row_h=20.0,
      viewport_h=60.0,
      () => 4,
      (_, _, _) => (),
    )
    (d, list)
  }
  let (a, own) = make()
  let (b, foreign) = make()
  assert_eq(own.id(), foreign.id())
  let cursor = b.root_scope().signal(2)
  a.track_virtual_list(own, cursor=a.root_scope().signal(1))
  a.track_virtual_list(foreign, cursor~)
  assert_eq(a.tracked_virtual_lists(), 1)
  assert_eq(a.list_cursor(own), 1)
  assert_eq(a.list_cursor(foreign), -1)
  assert_eq(cursor.subscriber_count(), 0)
  a.root_scope().dispose()
  b.root_scope().dispose()
}
