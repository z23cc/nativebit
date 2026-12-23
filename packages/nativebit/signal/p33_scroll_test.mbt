///|
test "P33 consecutive fixed row requests align the last row using live geometry" {
  let (driver, list, _) = virtual_list_fixture()
  let scroll = driver.watch_scroll(list.node())
  p33_frame(driver)
  scroll.fixed_row(list, 50, align=Start)
  scroll.fixed_row(list, 60, align=Start)
  p33_frame(driver)
  assert_eq(scroll.offset().1, 1200.0)
  assert_eq(
    driver.scene().abs_rect(list.row_id(60).unwrap()).unwrap().y,
    driver.scene().abs_rect(list.id()).unwrap().y,
  )
}

///|
test "P33 consecutive variable row requests align the last row using live geometry" {
  let f = var_fixture(500, i => Float::from_int(28 + i % 3 * 4))
  let scroll = f.driver.watch_scroll(f.list.node())
  var_frame(f)
  var_frame(f)
  // Both rows are already measured, so no estimate changes under the request.
  scroll.variable_row(f.list, 4, align=Start)
  scroll.variable_row(f.list, 8, align=Start)
  var_frame(f)
  var_frame(f)
  assert_eq(first_visible(f), (8, 0.0))
  assert_eq(scroll.offset().1, f.list.row_top(8))
}
