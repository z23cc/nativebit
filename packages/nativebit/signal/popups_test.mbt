///|
#cfg(target="native")
test "viewport menu remains in the owner focus order and its picture survives until exit completion" {
  let (d, main) = layered()
  let sc = d.root_scope()
  let button = lbtn(d, sc, main, 10UL, 10)
  let scene = d.scene()
  scene.set_popup_host(
    Some({
      owner: () => { x: -150.0, y: 40.0, scale: 1.0, },
      screen: (_, _) => {
        work: @nb.Rect::new(-1200.0, 0.0, 2400.0, 800.0),
        scale: 1.0,
      },
    }),
  )
  let open = sc.signal(false)
  let mut done = 0
  assert_true(
    d.show_layer(
      sc,
      () => open.get(),
      @signal.LayerSpec::new(
        11UL,
        placement=ViewportOffset(375.0, 285.0),
        autofocus=true,
        restore_focus=true,
        exit_phase=true,
        dismiss_on_outside=true,
      ),
      (s, m) => lbtn(d, s, m, 12UL, 12, w=480.0, h=60.0) |> ignore,
      on_dismiss=_ => open.set(false),
      on_exit_done=() => done += 1,
    ),
  )
  ignore(lframe(d))
  lclick(d, button)
  assert_eq(invoked(d), [10])
  open.set(true)
  assert_true(lframe(d) is Staged(_))
  assert_eq(scene.popup_packets().length(), 1)
  let first = scene.popup_packets()[0]
  assert_eq(scene.focused_id(), scene.find_by_key(12UL))
  assert_eq(scene.window_rect(first.id).unwrap().x, 375.0)
  lclick_at(d, 420.0, 310.0)
  assert_eq(invoked(d), [12])
  d.push_key(esc()) |> ignore
  assert_false(open.peek())
  let result = lframe(d, submit=_ => {
    let last = scene.popup_packets()[0]
    try! assert_eq(first.id, last.id)
    try! assert_true(last.passive)
    try! assert_eq(first.bounds, last.bounds)
    Accepted
  })
  assert_true(result is Staged(Accepted))
  assert_eq(done, 0)
  assert_eq(scene.focused_id(), button.id())
  ignore(lframe(d))
  assert_eq(done, 1)
  assert_true(scene.popup_packets().is_empty())
}

///|
#cfg(target="native")
test "moving a window closes its accepted menus top down without an exit packet or a second dismissal" {
  let (d, main) = layered()
  let sc = d.root_scope()
  let scene = d.scene()
  scene.set_popup_host(
    Some({
      owner: () => { x: 0.0, y: 0.0, scale: 1.0, },
      screen: (_, _) => {
        work: @nb.Rect::new(0.0, 0.0, 1200.0, 800.0),
        scale: 1.0,
      },
    }),
  )
  lbtn(d, sc, main, 10UL, 10) |> ignore
  let order = []
  let done = []
  for (key, anchor) in [(11UL, 10UL), (12UL, 111UL)] {
    let open = sc.signal(true)
    assert_true(
      d.show_layer(
        sc,
        () => open.get(),
        @signal.LayerSpec::new(key, anchor_key=anchor, exit_phase=true),
        (s, m) => lbtn(d, s, m, key + 100UL, 12) |> ignore,
        on_dismiss=_ => {
          order.push(key)
          open.set(false)
        },
        on_exit_done=() => done.push(key),
      ),
    )
  }
  ignore(lframe(d))
  let shown = scene.popup_packets()
  assert_eq(shown.length(), 2)
  d.dismiss_window_popups(shown)
  ignore(lframe(d))
  assert_true(scene.popup_packets().is_empty())
  assert_eq(shown.length(), 2)
  d.dismiss_window_popups(shown)
  assert_eq(order, [12UL, 11UL])
  assert_eq(done, [12UL, 11UL])
}
