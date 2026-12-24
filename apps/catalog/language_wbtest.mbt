///|
test "language changes preserve the mounted label and edited file count" {
  let app = Catalog::load(platform="test", width=390, page="labels")
  assert_eq(app.host().mount(), 0)
  let driver = app.host().driver()
  let scene = driver.scene()
  catalog_frame(app, 390)
  let label = scene.find_unique_by_key(1115UL)
  let click = (key : UInt64) => {
    let r = scene.abs_rect(scene.find_unique_by_key(key)).unwrap()
    driver.push_pointer(r.x + 5, r.y + 5, Down)
    driver.push_pointer(r.x + 5, r.y + 5, Up)
    catalog_frame(app, 390)
  }
  assert_true(scene.text_of(label) is Some(("3 files ready", _)))
  click(1116UL)
  click(1111UL)
  assert_true(scene.text_of(label) is Some(("2 Dateien bereit", _)))
  click(1112UL)
  assert_true(scene.text_of(label) is Some(("2 个文件已就绪", _)))
  click(1113UL)
  assert_true(scene.text_of(label) is Some(("ملفان جاهزان (2)", _)))
  click(1110UL)
  click(1116UL)
  assert_true(scene.text_of(label) is Some(("1 file ready", _)))
  app.host().close() |> ignore
}

///|
test "language negotiation, named arguments and Arabic integer forms" {
  assert_eq(Texts::preferred(["fr", "ZH_hans_CN", "de"]), "zh-hans")
  assert_eq(Texts::preferred([]), "en")
  assert_eq(Texts::new(() => "de-CH").greeting(name="Axel"), "Hallo, Axel")
  assert_eq(Texts::new(() => "xx").greeting(name="李"), "Welcome, 李")
  let ar = Texts::new(() => "ar-EG")
  assert_eq(ar.files(count=0), "لا ملفات جاهزة (0)")
  assert_eq(ar.files(count=1), "ملف واحد جاهز (1)")
  assert_eq(ar.files(count=-2), "ملفان جاهزان (-2)")
  assert_eq(ar.files(count=103), "103 ملفات جاهزة")
  assert_eq(ar.files(count=111), "111 ملفًا جاهزًا")
  assert_eq(ar.files(count=100), "100 ملف جاهز")
}
