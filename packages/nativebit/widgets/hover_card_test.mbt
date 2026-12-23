///|
fn hover_fixture(f : Fx, enabled~ : Bool = true) -> @signal.Signal[Bool] raise {
  let open = f.scope.signal(false)
  let anchor = f.ui.button(f.scope, f.root, 10UL, () => "Name", () => ())
  assert_true(
    f.ui.hover_card(
      f.scope,
      20UL,
      anchor,
      () => open.get(),
      v => open.set(v),
      (s, card) => {
        let _ = f.ui.button(s, card, 21UL, () => "Profile", () => ())
      },
      enabled=() => enabled,
    ),
  )
  f.at_ms(1000UL)
  open
}

///|
test "hover card delays opening and gives the pointer time to cross the gap" {
  let f = layered_fx()
  let open = hover_fixture(f)
  f.hover_key(10UL)
  f.at_ms(1010UL)
  f.at_ms(1509UL)
  assert_false(open.peek())
  f.at_ms(1510UL)
  assert_true(open.peek())
  f.at_ms(1520UL)
  f.driver.push_pointer(400.0, 600.0, Move)
  f.at_ms(1530UL)
  f.hover_key(21UL)
  f.at_ms(1700UL)
  f.at_ms(2700UL)
  assert_true(open.peek())
  f.driver.push_pointer(400.0, 600.0, Move)
  f.at_ms(2710UL)
  f.at_ms(2959UL)
  assert_true(open.peek())
  f.at_ms(2960UL)
  assert_false(open.peek())
}

///|
test "keyboard hover card leaves focus on its anchor and stays dismissed after Escape" {
  let f = layered_fx()
  let open = hover_fixture(f)
  f.press(@engine.vk_tab) |> ignore
  f.at_ms(1010UL)
  f.at_ms(1610UL)
  f.at_ms(1620UL)
  assert_true(open.peek() && f.on(10UL))
  f.press(@engine.vk_escape) |> ignore
  f.at_ms(1630UL)
  f.at_ms(2630UL)
  assert_false(open.peek())
  assert_true(f.on(10UL))
}

///|
test "disabled hover card ignores pointer and focus" {
  let f = layered_fx()
  let open = hover_fixture(f, enabled=false)
  f.hover_key(10UL)
  f.press(@engine.vk_tab) |> ignore
  f.at_ms(1010UL)
  f.at_ms(2010UL)
  assert_false(open.peek())
}
