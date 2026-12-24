///|
test "one tray per app, replace in place, clean up the right generation" {
  let icon : @tray.Icon = {
    image: @engine.PixelBuffer::new(32, 32).unwrap(),
    template: true,
    tooltip: "同步",
    title: "42",
    menu: [
      @menu.MenuRow::submenu(1U, 0U, "Tools"),
      @menu.MenuRow::action(7U, 1U, "Pin", checked=true),
      @menu.MenuRow::action(8U, 1U, "Next", enabled=false),
      ..@menu.standard_menu(AppQuit, 9U, 0U, words=s => s, app="Notes"),
    ],
  }
  let port = @tray.Source::new()
  let sc = @signal.Scope::root(@signal.Graph::new())
  let shown = []
  let mut cleared = 0
  let events = []
  let on_event = e => events.push(e)
  assert_true(port.show(sc, icon, on_event) is Err(Absent(Unsupported)))
  port.connect(
    (i, bytes) => {
      let rows = @menu.decode_menu_snapshot(bytes) catch { _ => return false }
      guard rows.items == i.menu else { return false }
      shown.push(i.title)
      true
    },
    () => cleared += 1,
  )
  guard port.show(sc, icon, on_event) is Ok(item) else { fail("show") }
  assert_true(port.show(sc, icon, on_event) is Err(Busy))
  let replacement = {
    ..icon,
    title: "43",
    menu: [@menu.MenuRow::action(3U, 0U, "New")],
  }
  assert_true((item.update)(replacement) is Ok(_))
  for
    bad in [
      { ..icon, tooltip: "bad\u0000tip", },
      { ..icon, image: @engine.PixelBuffer::new(1, 2).unwrap(), },
      { ..icon, menu: [icon.menu[1]], },
      { ..icon, menu: [icon.menu[0], icon.menu[0]], },
    ] {
    assert_true((item.update)(bad) is Err(Invalid))
  }
  let r = @nb.Rect::new(720, 0, 20, 20)
  port.send(Click(r))
  port.send(Secondary(r))
  port.send(Pick(3U))
  assert_true(events is [Click(a), Secondary(b), Pick(3U)] && a == r && b == r)
  sc.dispose()
  port.send(Pick(3U))
  assert_eq(events.length(), 3)
  let next = @signal.Scope::root(@signal.Graph::new())
  assert_true(port.show(next, icon, on_event) is Ok(_))
  (item.remove)()
  assert_true((item.update)(icon) is Err(Closed))
  port.close()
  next.dispose()
  assert_eq(cleared, 2)
  assert_eq(shown, ["42", "43", "42"])
}
