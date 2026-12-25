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
