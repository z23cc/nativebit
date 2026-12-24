///|
test "binding a measured leaf invalidates one layout only when its signal changes" {
  let (driver, root, _) = canvas_window()
  root.bind_layout(() => canvas_box(300, 200))
  let leaf = @signal.NodeHandle::box(root.scope().child(), root.scene(), 45UL)
  assert_true(root.append(leaf))
  let size = root.scope().signal(12.0F)
  let calls = Ref(0)
  leaf.bind_layout(() => {
    let n = size.get()
    @engine.LayoutStyle::default().with_measure((_, _, _, _) => {
      calls.val += 1
      (20, n)
    })
  })
  canvas_frame(driver) |> ignore
  let passes = root.scene().layout_count()
  assert_eq(calls.val, 1)
  canvas_frame(driver) |> ignore
  assert_eq(calls.val, 1)
  assert_eq(root.scene().layout_count(), passes)
  size.set(16.0F)
  canvas_frame(driver) |> ignore
  assert_eq(calls.val, 2)
  assert_eq(root.scene().layout_count(), passes + 1)
  assert_eq(root.scene().layout_rect(leaf.id()).unwrap().h, 16)
}
