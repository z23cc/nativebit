///|
test "window settings feed one locale and app overrides stay independent" {
  let source = @settings.Source::new(
    @settings.decode("de-DE,en-US\nCH\n2\n0\n100\n0\n0").unwrap(),
  )
  let root = @signal.Scope::root(@signal.Graph::new())
  defer root.dispose()
  let window = source.watch(root)
  let l = root.memo(() => from_window(window))
  assert_eq(l.get().number(1234.5), "1’234.5")
  assert_false(l.get().hour24)
  assert_eq(l.get().first_day, 2)
  source.publish(@settings.decode("zh\nHK\n7\n1\n100\n1\n1").unwrap())
  root.graph().flush() |> ignore
  assert_eq(l.get().language, "zh-Hant")
  assert_eq(l.get().first_day, 7)
  assert_true(l.get().hour24)
  assert_eq(de_de.number(1234.5), "1.234,5")
  assert_eq(en_us.first_day, 7)
  assert_eq(en_gb.first_day, 1)
  assert_eq(ja_jp.language, "ja")
  assert_eq(zh_hans.compact(12000), "1.2万")
  assert_eq(zh_hant.compact(12000), "1.2萬")
}
