///|
/// A 480 x 640 layered window: a 36 pt strip marked as drag region, holding one 20 pt button.
fn bar_fx() -> (Fx, @signal.NodeHandle, @signal.NodeHandle) raise {
  let f = layered_fx()
  let strip = @signal.NodeHandle::box(f.scope, f.scene(), 900UL, layout={
    ..@engine.LayoutStyle::default().with_h(Pt(36.0)),
    direction: Row,
    flex_shrink: 0.0,
  })
  f.root.append(strip) |> ignore
  let button = f.ui.button(f.scope, strip, 901UL, () => "Save", () => ())
  assert_true(f.driver.window_drag_region(strip))
  (f, strip, button)
}

///|
fn Fx::win_frame(self : Fx) -> Unit raise {
  let out = self.driver.frame(
    @engine.DeterministicMetricsShaper::new(),
    viewport_w=480.0,
    viewport_h=640.0,
  )
  assert_true(out is (Staged(Accepted) | Unchanged))
}

///|
fn Fx::check_strip(self : Fx) -> Unit raise {
  assert_eq(
    self.driver.window_drag_rects(),
    Some([@nb.Rect::new(4, 34, 472, 2), @nb.Rect::new(59.600002, 4, 416.4, 30)]),
  )
}

///|
test "click a button with a tooltip, then leave the window" {
  let (f, _, button) = bar_fx()
  f.ui.tooltip(f.scope, 950UL, button, () => "Save the file")
  f.win_frame()
  f.check_strip()
  f.click(button)
  f.win_frame()
  f.win_frame()
  f.check_strip()
  // The pointer moves off the button and out of the window.
  f.driver.push_pointer(-1.0, -1.0, Move)
  f.win_frame()
  f.win_frame()
  f.check_strip()
  // A press on the empty strip reaches the app and changes nothing.
  f.driver.push_pointer(300.0, 18.0, Down)
  f.driver.push_pointer(300.0, 18.0, Up)
  f.win_frame()
  f.check_strip()
}

///|
test "a toast in the bottom right corner" {
  let (f, _, _) = bar_fx()
  let key = f.scope.signal(0UL)
  f.ui.toast(f.scope, () => key.get(), () => "Saved")
  f.win_frame()
  f.check_strip()
  key.set(7UL)
  f.win_frame()
  f.win_frame()
  f.check_strip()
}

///|
test "a context menu on the window root" {
  let (f, _, _) = bar_fx()
  assert_true(f.driver.on_context_menu(f.root, (_, _) => ()))
  f.win_frame()
  f.check_strip()
}

///|
test "content taller than the window" {
  let (f, _, _) = bar_fx()
  let body = @signal.NodeHandle::box(f.scope, f.scene(), 902UL, layout={
    ..@engine.LayoutStyle::default().with_h(Pt(603.0)),
    flex_shrink: 0.0,
  })
  f.root.append(body) |> ignore
  f.win_frame()
  f.check_strip()
  body.bind_layout(() => {
    ..@engine.LayoutStyle::default().with_h(Pt(605.0)),
    flex_shrink: 0.0,
  })
  f.win_frame()
  f.check_strip()
}

///|
test "a second region under the title bar retains its full width" {
  let (f, _, _) = bar_fx()
  f.driver.set_titlebar_insets({
    height: 36.0,
    safe_left: 78.0,
    safe_right: 138.0,
  })
  let tools = @signal.NodeHandle::box(f.scope, f.scene(), 903UL, layout={
    ..@engine.LayoutStyle::default().with_h(Pt(40.0)),
    flex_shrink: 0.0,
  })
  f.root.append(tools) |> ignore
  assert_true(f.driver.window_drag_region(tools))
  f.win_frame()
  assert_eq(
    f.driver.window_drag_rects(),
    Some([@nb.Rect::new(78, 4, 264, 32), @nb.Rect::new(4, 36, 472, 40)]),
  )
}

///|
test "insets read before the host sets them are reactive" {
  let f = layered_fx()
  let seen = []
  f.scope.effect(() => seen.push(f.driver.titlebar_insets().height))
  f.win_frame()
  f.driver.set_titlebar_insets({
    height: 36.0,
    safe_left: 78.0,
    safe_right: 0.0,
  })
  f.win_frame()
  f.driver.set_titlebar_insets({
    height: 44.0,
    safe_left: 78.0,
    safe_right: 0.0,
  })
  f.win_frame()
  assert_eq(seen, [0.0, 36.0, 44.0])
}

///|
test "a region marked after idle requests a frame" {
  let f = layered_fx()
  let strip = @signal.NodeHandle::box(f.scope, f.scene(), 900UL, layout={
    ..@engine.LayoutStyle::default().with_h(Pt(36.0)),
    flex_shrink: 0.0,
  })
  f.root.append(strip) |> ignore
  f.win_frame()
  f.win_frame()
  assert_false(f.driver.needs_frame())
  assert_true(f.driver.window_drag_region(strip))
  assert_true(f.driver.needs_frame())
}

///|
test "modal blocks drag regions" {
  let (f, _, _) = bar_fx()
  f.ui.dialog(f.scope, 904UL, () => true, "Modal", (_, _) => (), _ => ())
  |> ignore
  f.win_frame()
  f.win_frame()
  assert_eq(f.driver.window_drag_rects(), Some([]))
}

///|
test "a later nested mark reclaims just its area from an earlier interactive hit" {
  let f = layered_fx()
  let under = @signal.NodeHandle::box(
    f.scope,
    f.scene(),
    904UL,
    layout=@engine.LayoutStyle::default().with_h(Pt(36)),
  )
  let top = @signal.NodeHandle::box(
    f.scope,
    f.scene(),
    905UL,
    layout=@engine.LayoutStyle::default().with_w(Pt(40)).with_h(Pt(24)),
  )
  f.root.append(under) |> ignore
  under.append(top) |> ignore
  assert_true(f.driver.window_drag_region(f.root))
  assert_true(f.driver.register_action(under, 123))
  assert_true(f.driver.window_drag_region(top))
  f.win_frame()
  assert_eq(
    f.driver.window_drag_rects(),
    Some([@nb.Rect::new(4, 36, 472, 600), @nb.Rect::new(4, 4, 36, 20)]),
  )
}

///|
test "a region painted after a pointer handler remains draggable" {
  let (f, _, _) = bar_fx()
  assert_true(f.driver.on_drag(f.root, _ => ()))
  f.win_frame()
  f.check_strip()
}

///|
test "window_resize_region reports edge handles unclipped and separate from drag rects" {
  let f = fx()
  assert_true(f.driver.window_drag_region(f.root))
  f.win_frame()
  assert_eq(f.driver.window_resize_regions(), Some([]))
  let sub = f.scope.child()
  let corner = @signal.NodeHandle::box(
    sub,
    f.scene(),
    99UL,
    layout=@engine.LayoutStyle::default().with_w(Pt(16)).with_h(Pt(16)),
  )
  f.root.append(corner) |> ignore
  assert_true(f.driver.window_resize_region(corner, BottomRight))
  f.win_frame()
  assert_eq(
    f.driver.window_resize_regions(),
    Some([(BottomRight, @nb.Rect::new(0, 0, 16, 16))]),
  )
  f.driver.push_pointer(8.0, 8.0, Move)
  f.win_frame()
  assert_eq(f.driver.cursor(), Some(ResizeTopLeftBottomRight))
  sub.dispose()
  f.win_frame()
  assert_eq(f.driver.window_resize_regions(), Some([]))
}
