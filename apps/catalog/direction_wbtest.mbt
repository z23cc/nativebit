///|
test "the reading switch mirrors the mounted page and keeps controls live" {
  let app = Catalog::load(platform="test", width=390, page="labels")
  assert_eq(app.host().mount(), 0)
  let d = app.host().driver()
  let s = d.scene()
  catalog_frame(app, 390)
  let at = key => s.abs_rect(s.find_unique_by_key(key)).unwrap()
  let press = key => {
    let r = at(key)
    d.push_pointer(r.x + r.w / 2, r.y + r.h / 2, Down)
    d.push_pointer(r.x + r.w / 2, r.y + r.h / 2, Up)
    catalog_frame(app, 390)
  }
  let label = s.find_unique_by_key(1115UL)
  assert_true(at(1110UL).x < at(1111UL).x)
  press(1119UL)
  assert_true(at(1110UL).x > at(1111UL).x)
  press(1111UL)
  assert_true(s.text_of(label) is Some(("3 Dateien bereit", _)))
  press(1119UL)
  assert_true(at(1110UL).x < at(1111UL).x)
  assert_true(s.text_of(label) is Some(("3 Dateien bereit", _)))
  app.host().close() |> ignore
}
