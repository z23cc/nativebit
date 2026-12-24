///|
test "a divider shows how it moves, and nothing while it is disabled" {
  let f = fx()
  let width : @signal.Signal[Float] = f.scope.signal(100.0)
  let on = f.scope.signal(true)
  let pane = f.ui.split_pane(
    f.scope,
    f.root,
    30UL,
    () => width.get(),
    w => width.set(w),
    max_pt=200.0,
    enabled=() => on.get(),
  )
  f.ui.surface(f.scope, pane.start, layout=zoom_box_layout(40.0, 100.0))
  |> ignore
  f.frame()
  let r = f.scene().abs_rect(pane.divider.id()).unwrap()
  let (x, y) = (r.x + 2.0, r.y + 2.0)
  f.driver.push_pointer(x, y, Move)
  assert_eq(f.driver.cursor(), Some(ResizeColumn))
  f.driver.push_pointer(x, y, Down)
  // Beyond its largest size the divider stays behind the pointer.
  f.driver.push_pointer(x + 300.0, y, Move)
  f.frame()
  assert_eq(width.get(), 200.0)
  assert_eq(f.driver.cursor(), Some(ResizeColumn))
  f.driver.push_pointer(x + 300.0, y, Up)
  assert_eq(f.driver.cursor(), None)
  on.set(false)
  f.frame()
  f.driver.push_pointer(x + 100.0, y, Move)
  assert_eq(f.driver.cursor(), None)
}

///|
test "content can be grabbed only while some of it is out of sight" {
  let (f, _) = picture_fx()
  let view = @widgets.ZoomPan::new(f.scope)
  f.ui.zoom_pan(
    f.scope,
    f.root,
    10UL,
    () => "Map",
    view,
    (_, _) => (),
    size=() => (400.0, 400.0),
    layout=zoom_box_layout(200.0, 100.0),
  )
  |> ignore
  f.picture_frames()
  f.driver.push_pointer(40.0, 30.0, Move)
  assert_eq(f.driver.cursor(), None)
  view.zoom_to(1.0)
  f.picture_frames()
  assert_eq(f.driver.cursor(), Some(OpenHand))
  f.driver.push_pointer(40.0, 30.0, Down)
  f.driver.push_pointer(20.0, 20.0, Move)
  assert_eq(f.driver.cursor(), Some(ClosedHand))
  f.driver.push_pointer(20.0, 20.0, Up)
  assert_eq(f.driver.cursor(), Some(OpenHand))
}
