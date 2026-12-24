///|
test "a live pack switches typed messages, formatters and mounted widget words on one signal" {
  let d = @signal.SceneDriver::new(@signal.Graph::new())
  let root = d.mount_root(1UL).unwrap()
  let sc = root.scope()
  let tag = sc.signal("de-AT")
  let t = LiveTexts::new(sc, () => tag.get())
  let ui = @widgets.Ui::new(d, sc).with_translations(t.packs)
  let copy = sc.memo(() => ui.menu_word("Copy"))
  let greeting = sc.memo(() => t.greeting(name="{count}"))
  let date = demo_day(16)
  let amount = sc.memo(() => t.packs.number(1234.5))
  let day = sc.memo(() => t.packs.date(date))
  assert_eq(amount.get(), "1.234,5")
  assert_eq(day.get(), "16.12.2026")
  assert_eq(copy.get(), "Kopieren")
  assert_eq(greeting.get(), "Hallo, {count}")
  let json =
    #|{"greeting":"Bonjour {name} {name}", "Copy":"Copier", "AboutApp":"À propos de {name}",
    #| "files":{"one":"{count} fichier","many":"{count} millions","other":"{count} fichiers"}}
  assert_true(t.packs.add_translations("fr", json) is Ok(_))
  tag.set("fr_FR")
  assert_eq(copy.get(), "Copier")
  assert_eq(ui.menu_word("About {app}"), "À propos de {app}")
  assert_eq(greeting.get(), "Bonjour {count} {count}")
  assert_eq(t.files(count=0), "0 fichier")
  assert_eq(t.files(count=-1), "-1 fichier")
  assert_eq(t.files(count=1000000), "1000000 millions")
  assert_eq(t.files(count=2), "2 fichiers")
  assert_eq(amount.get(), "1 234,5")
  assert_eq(day.get(), "16/12/2026")
  assert_true(
    t.packs.add_translations("fr-FR", "{\"Copy\":\"Copie\"}") is Ok(_),
  )
  assert_eq(copy.get(), "Copie")
  assert_true(t.packs.add_translations("fr-FR", "{\"Copy\":null}") is Ok(_))
  assert_eq(copy.get(), "Copier")
  tag.set("de")
  assert_true(t.packs.add_translations("de", "{\"Copy\":\"Neu\"}") is Ok(_))
  assert_eq(copy.get(), "Neu")
  assert_eq(greeting.get(), "Hallo, {count}")
  assert_eq(t.files(count=1), "1 Datei bereit")
  assert_eq(Texts::new(() => tag.get()).files(count=1), t.files(count=1))
}

///|
test "runtime validation names errors and never publishes half a pack" {
  let sc = @signal.Scope::root(@signal.Graph::new())
  defer sc.dispose()
  let t = LiveTexts::new(sc, () => "en")
  assert_true(
    t.packs.add_translations("en", "{\"greeting\":\"Hi {name}\"}") is Ok(_),
  )
  for
    (k, value) in [
      ("greeting", "\"{bad}\""),
      ("greeting", "\"{name}}\""),
      ("files", "{\"one\":\"{count}\"}"),
      ("greeting", "nullx"),
      ("Results", "{\"one\":\"{na{count}me}\",\"other\":\"{name} {count}\"}"),
      ("Copy", "3"),
      ("unknown", "null"),
      ("greeting", "\"{name}\\u0001\""),
    ] {
    let bad = "{\"Paste\":\"different\",\"" + k + "\":" + value + "}"
    guard t.packs.add_translations("en", bad) is Err(msg) else { fail(bad) }
    assert_true(msg.contains(k) || value == "nullx")
    assert_eq(t.packs.lookup("Paste", []), None)
    assert_eq(t.greeting(name="A"), "Hi A")
  }
  for data in ["{", "[]", "{}", "{\"Copy\":\"A\",\"Copy\":\"B\"}"] {
    assert_true(t.packs.add_translations("en", data) is Err(_))
  }
  for tag in ["", "1", "fr-", "en--us", "x.x"] {
    assert_true(t.packs.add_translations(tag, "{\"Copy\":\"A\"}") is Err(_))
  }
}
