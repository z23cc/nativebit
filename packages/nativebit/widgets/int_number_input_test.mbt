///|
test "int64 field reports the exact value to assistive technology" {
  let f = fx()
  let v = f.scope.signal(9007199254740993L)
  f.ui.int64_input(
    f.scope,
    f.root,
    79001UL,
    "Count",
    () => v.get(),
    x => v.set(x),
    scrub=true,
  )
  |> ignore
  f.frame()
  assert_eq(f.ax_by_key(79001UL).value, "9007199254740993")
}

///|
test "scrub drag shows what the app holds, accepted or refused" {
  let f = fx()
  let v = f.scope.signal(100L)
  f.ui.int64_input(
    f.scope,
    f.root,
    79002UL,
    "Count",
    () => v.get(),
    _ => (),
    scrub=true,
  )
  |> ignore
  f.frame()
  let handle = f.key_rect(@widgets.part_key(79002UL, 0x53435242UL))
  f.driver.push_pointer(handle.x + 4.0F, handle.y + 4.0F, Down)
  f.driver.push_pointer(handle.x + 44.0F, handle.y + 4.0F, Move)
  f.driver.push_pointer(handle.x + 44.0F, handle.y + 4.0F, Up)
  f.frame()
  // The app refused every change: the field still shows its value.
  assert_eq(v.get(), 100L)
  assert_eq(f.ax_by_key(79002UL).value, "100")
}

///|
test "scrub drag moves an accepted value by the pointer distance" {
  let f = fx()
  let v = f.scope.signal(100L)
  f.ui.int64_input(
    f.scope,
    f.root,
    79003UL,
    "Count",
    () => v.get(),
    x => v.set(x),
    scrub=true,
  )
  |> ignore
  f.frame()
  let handle = f.key_rect(@widgets.part_key(79003UL, 0x53435242UL))
  f.driver.push_pointer(handle.x + 4.0F, handle.y + 4.0F, Down)
  f.driver.push_pointer(handle.x + 44.0F, handle.y + 4.0F, Move)
  f.driver.push_pointer(handle.x + 44.0F, handle.y + 4.0F, Up)
  f.frame()
  assert_eq(v.get(), 120L)
  assert_eq(f.ax_by_key(79003UL).value, "120")
}

///|
test "integer field room includes 20 digits and the sign" {
  for scrub in [false, true] {
    let f = fx()
    let m = f.ui.metrics.peek()
    f.ui.int64_input(f.scope, f.root, 10UL, "Signed", () => 0L, _ => (), scrub~)
    |> ignore
    f.ui.uint64_input(
      f.scope,
      f.root,
      11UL,
      "Unsigned",
      () => 0UL,
      _ => (),
      scrub~,
    )
    |> ignore
    f.frame()
    let text = @engine.DeterministicMetricsShaper::new().shape_paragraph(
      "-18446744073709551615",
      m.font_size_pt,
      1000,
    )
    for key in [10UL, 11UL] {
      assert_true(f.key_rect(key).w - 2 * (m.padding_pt + 1) >= text.width_pt)
    }
  }
}

///|
test "number input keeps the app spin range for an incomplete draft" {
  let t = number_fixture(initial=12)
  t.replace("1e")
  let ax = @host.decode_nbax_v7(t.f.driver.encode_ax_packet_v7(1U).unwrap()).unwrap()
  let field = ax.nodes[ax.focused_idx]
  assert_true(field.role is SpinButton)
  assert_true(field.extension is Range(r) && r.value == 12)
}

///|
test "number scrub resets the grouped draft before Escape and blur" {
  let f = fx()
  let ui = f.ui.with_locale(() => @widgets.Locale::new("en"))
  let v = f.scope.signal(1214.0)
  let changes = []
  let field = ui.number_input(
    f.scope,
    f.root,
    10UL,
    "Count",
    () => v.get(),
    x => {
      changes.push(x)
      v.set(x)
    },
    scrub=true,
  )
  f.frame()
  assert_true(f.driver.focus_id(field.id()))
  f.frame()
  f.driver.push_key(@signal.KeyInput::chord(f.driver.primary_mod(), 'a'))
  |> ignore
  f.driver.push_key(@signal.KeyInput::text("1214")) |> ignore
  f.frame()
  let r = f.key_rect(@widgets.part_key(10UL, 0x53435242UL))
  f.driver.push_pointer(r.x + 4, r.y + 4, Down)
  f.driver.push_pointer(r.x + 44, r.y + 4, Move)
  f.driver.push_pointer(r.x + 44, r.y + 4, Up)
  f.frame()
  assert_eq(f.ax_of(field).value, "1,234")
  f.step_key(@engine.vk_escape)
  f.step_key(@engine.vk_tab)
  assert_eq(changes, [1234.0])
}
