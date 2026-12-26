///|
test "a rejected file never replays a released Web key to a new receiver" {
  let (d, _, scope) = native_fixture()
  let log = []
  let mut installed = false
  let mut taken = true
  let result = lframe(d, submit=_ => {
    // Ahead of the drop in the queue, so the receiver is there when the drop is delivered.
    d.push_app_input(scope, () => {
      installed = d.on_files_dropped(scope, files => log.push(files))
    })
    |> ignore
    taken = d.push_file_drag(5, 5, "a.png\u{0}image/png", paths=["paste:1"])
    Retry
  })
  assert_true(result is Staged(Retry))
  assert_true(installed)
  assert_false(taken)
  assert_true(lframe(d) is Staged(Accepted))
  assert_true(log.is_empty())
}

///|
test "file visits use the displayed scroll, zoom and clip; removed owners get no drop" {
  let f = zoom_fx(() => (2.0, 10.0, 20.0))
  let d = f.driver
  let list = f.add(11UL, { ..zoom_box(100.0, 50.0), overflow: Clip, })
  let sc = f.scope.child()
  let child_events : Array[@signal.FileDrag] = []
  for i = 0; i < 3; i = i + 1 {
    let row = @signal.NodeHandle::box(
      if i == 1 {
        sc
      } else {
        f.scope
      },
      d.scene(),
      21UL + i.to_uint64(),
      layout=zoom_box(100.0, 50.0),
    )
    assert_true(list.append(row))
    if i == 1 {
      assert_true(
        d.on_file_drag(row, accept=[".PNG"], ev => child_events.push(ev)),
      )
    }
  }
  let parent = []
  assert_true(d.on_file_drag(list, accept=["image/*"], ev => parent.push(ev)))
  f.frame()
  let png = "A.png\u{0}image/png"
  let jpg = "B.jpg\u{0}image/jpeg"
  assert_false(d.can_drop_files(70, 60, "a.txt\u{0}text/plain"))
  assert_true(d.push_file_drag(70, 60, png))
  assert_eq(parent, [Enter, Over(70, 60)])
  d.scene().set_scroll_offset(list.id(), 0, 50)
  f.frame()
  assert_true(d.push_file_drag(70, 60, png))
  assert_eq(parent, [Enter, Over(70, 60), Leave])
  assert_true(d.push_file_drag(70, 60, png + "\u{0}" + jpg))
  assert_false(d.push_file_drag(70, 165, png))
  assert_true(d.push_file_drag(70, 60, png))
  sc.dispose()
  f.frame()
  assert_true(d.push_file_drag(70, 60, png, paths=["A.png"]))
  assert_eq(child_events, [Enter, Over(70, 60), Leave, Enter, Over(70, 60)])
  assert_eq(parent, [
    Enter,
    Over(70, 60),
    Leave,
    Enter,
    Over(70, 60),
    Leave,
    Enter,
    Over(70, 60),
    Drop(70, 60, ["A.png"]),
  ])
  let files = []
  assert_true(d.on_files_dropped(f.scope, paths => files.push(paths[0])))
  assert_true(d.push_file_drag(70, 60, "a.txt\u{0}text/plain", paths=["a.txt"]))
  assert_eq(files, ["a.txt"])
}
