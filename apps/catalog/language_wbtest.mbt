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

///|
test "ready words follow each window, regional tags and German result counts" {
  let driver = @signal.SceneDriver::new(@signal.Graph::new())
  let root = driver
    .mount_layered_root(
      1UL,
      layout=@engine.LayoutStyle::default().with_w(Pt(800)).with_h(Pt(600)),
    )
    .unwrap()
  let sc = root.scope()
  let language = sc.signal("de-CH")
  let en = @widgets.Ui::new(driver, sc)
  let ui = en.with_words(@words.for_language(() => language.get()))
  let title = sc.memo(() => @widgets.rich_entries(ui~)[2].label)
  let items = sc.signal([@widgets.CommandItem::new(1U, "A")])
  let model = sc.signal(@widgets.CommandPaletteModel::closed())
  assert_true(ui.command_palette(sc, 2UL, model, () => items.get(), _ => ()))
  let run = () => {
    driver.frame(@engine.DeterministicMetricsShaper::new()) |> ignore
  }
  run()
  model.set({ ..model.peek(), open: true, })
  run()
  let scene = driver.scene()
  let header = scene.find_unique_by_key(
    @widgets.part_key(2UL, 0x50414C5F48454144UL),
  )
  assert_true(
    scene.text_of(header) is Some(("Befehlspalette · 1 Ergebnis", _)),
  )
  items.set([])
  run()
  assert_true(
    scene.text_of(header) is Some(("Befehlspalette · 0 Ergebnisse", _)),
  )
  for
    (tag, label) in [
      ("de", "Überschrift 2"),
      ("zh_Hant_TW", "標題 2"),
      ("ZH-HANS", "标题 2"),
      ("ja-JP", "見出し 2"),
      ("ar", "Heading 2"),
      ("debug", "Heading 2"),
    ] {
    language.set(tag)
    assert_eq(title.get(), label)
    assert_eq(@widgets.rich_entries(ui=en)[2].label, "Heading 2")
  }

  for tag in ["zh", "zh-CN", "zh-SG", "zh_MY", "zh-Hans-TW", "zh-Hans-CN"] {
    language.set(tag)
    assert_eq(title.get(), "标题 2")
    assert_eq(Texts::preferred([tag]), "zh-hans")
    assert_eq(Texts::new(() => tag).files(count=2), "2 个文件已就绪")
  }
  for tag in ["zh-TW", "zh-HK", "zh-MO", "zh-Hant-CN", "zh_Hant_HK"] {
    language.set(tag)
    assert_eq(title.get(), "標題 2")
    assert_eq(Texts::preferred([tag, "de"]), "de")
  }
}
