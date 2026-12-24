///|
test "live widget words use parent plural rules and preserve argument boundaries" {
  let sc = @signal.Scope::root(@signal.Graph::new())
  defer sc.dispose()
  let tag = sc.signal("ru-RU")
  let p = Translations::new(sc, () => tag.get())
  let forms =
    #|{"Results":{"one":"{count} one {name}","few":"{name} {count} few","many":"{count} many {name}"}}
  assert_true(p.add_translations("ru", forms) is Ok(_))
  assert_eq(p.widget(Results("{count}", -2)), Some("{count} -2 few"))
  assert_eq(p.widget(Results("A", 21)), Some("21 one A"))
  assert_eq(p.widget(Results("B", 12)), Some("12 many B"))
  assert_eq(p.widget(Results("C", -2147483648)), Some("-2147483648 many C"))
  assert_true(p.add_translations("xx", forms) is Err(_))
  assert_true(
    p.add_translations("zh-Hant", "{\"Copy\":\"複製文字\"}") is Ok(_),
  )
  tag.set("ZH_tw")
  assert_eq(p.widget(Copy), Some("複製文字"))
  assert_eq(p.widget(SpellingLanguage), None)
}
