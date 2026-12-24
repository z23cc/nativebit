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

///|
test "window short date and relative text follow the same revision" {
  let source = @settings.Source::new(
    @settings.decode("en-US\nUS\n7\n0\n100\n0\n0").unwrap(),
  )
  let sc = @signal.Scope::root(@signal.Graph::new())
  defer sc.dispose()
  let window = source.watch(sc)
  let clock = source.clock(sc)
  let date = @widgets.CalendarDate::new(2026, 12, 4).unwrap()
  let locale = sc.memo(() => from_window(window, clock~))
  let mut now = 0L
  let text = sc.memo(() => {
    relative_time(locale.get(), clock, 120000L, now_ms=() => now)
  })
  assert_eq(text.get(), "in 2 minutes")
  source.publish_clock("Etc/UTC\nyyyy'-'MM'-'d")
  sc.graph().flush() |> ignore
  assert_eq(locale.get().date(date), "2026-12-4")
  assert_true(locale.get().parse_date("2026-12-4") == Some(date))
  assert_eq(locale.get().date(date, style=Long), "December 4, 2026")
  now = 180000L
  source.publish_clock("Etc/UTC\nyyyy'-'MM'-'d", adjusted=true)
  sc.graph().flush() |> ignore
  assert_eq(text.get(), "1 minute ago")
}
