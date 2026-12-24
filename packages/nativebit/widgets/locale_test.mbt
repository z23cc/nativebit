///|
test "localized numbers agree on grouping, rounding and minus marks" {
  let us = @widgets.Locale::new("en")
  let de = @widgets.Locale::new("de-DE")
  let sw = @widgets.Locale::new("de_CH")
  assert_eq(sw.number(-1234567.5), "-1’234’567.5")
  assert_eq(sw.parse_number("-1’234’567.5"), Some(-1234567.5))
  for minus in ["-", "−", "－", "﹣", "\u061c-", "\u200f−"] {
    assert_eq(de.parse_number(minus + "１．２３４，５"), Some(-1234.5))
    assert_eq(
      us.parse_number("\u2066" + minus + "1,234.50\u2069"),
      Some(-1234.5),
    )
  }
  for
    invalid in [
      "", "+", "--1", "1-", ",123", "1.000,000", "1,,234", "12,34", "1234,567", "1,234.5,67",
      "1,2-3", "1\u202e2", "1e2",
    ] {
    assert_eq(us.parse_number(invalid), None, msg=invalid)
  }
  for n in [0.0 / 0.0, 1.0 / 0.0, -1.0 / 0.0] {
    assert_eq(us.number(n), "")
    assert_eq(de.percent(n), "")
    assert_eq(de.currency(n, "EUR"), "")
    assert_eq(de.bytes(n), "")
    assert_eq(us.compact(n), "")
  }
  assert_eq(de.number(-0.0), "0")
  assert_eq(de.number(-0.001, precision=2), "0,00")
  assert_eq(de.number(-1.005, precision=2), "-1,01")
  assert_eq(de.percent(-0.12345, precision=2), "-12,35 %")
  assert_eq(us.percent(0.1), "10%")
  assert_eq(us.currency(-1234.5, "USD"), "-$1,234.50")
  assert_eq(de.currency(-1234.5, "EUR"), "-1.234,50 €")
  assert_eq(@widgets.Locale::new("ja").currency(313.5, "JPY"), "￥314")
  assert_eq(de.bytes(1536), "1,5 KiB")
  assert_eq(us.compact(1200), "1.2K")
  assert_eq(de.compact(1200000), "1,2 Mio.")
  assert_eq(@widgets.Locale::new("zh-CN").compact(12000), "1.2万")
  assert_eq(@widgets.Locale::new("zh-TW").compact(12000), "1.2萬")
  assert_eq(@widgets.Locale::new("ja").compact(120000000), "1.2億")
}

///|
test "local dates round trip and keep civil limits on all backends" {
  let us = @widgets.Locale::new("en")
  let de = @widgets.Locale::new("de-DE")
  let gb = @widgets.Locale::new("en-US", region="GB")
  let tw = @widgets.Locale::new("zh-Hant-CN")
  let ja = @widgets.Locale::new("ja-JP")
  let date = cal_day(10)
  assert_eq(us.date(date), "01/10/2024")
  assert_eq(gb.date(date), "10/01/2024")
  assert_eq(de.date(date), "10.01.2024")
  assert_eq(de.date(date, style=Long), "10. Januar 2024")
  assert_eq(tw.date(date, style=Long), "2024年1月10日")
  assert_eq(us.date(date, style=Medium), "Jan 10, 2024")
  assert_eq(gb.date(date, style=Long), "10 January 2024")
  assert_eq(ja.weekday(date), "水曜日")
  assert_eq(us.weekday(date), "Wednesday")
  assert_eq(tw.language, "zh-Hant")
  assert_eq(@widgets.Locale::new("zh-TW", region="US").language, "zh-Hant")
  assert_eq(@widgets.Locale::new("zh-CN", region="HK").language, "zh-Hans")
  assert_eq(@widgets.Locale::new("zh", region="HK").language, "zh-Hant")
  assert_eq(@widgets.Locale::new("zh-Hans-TW").language, "zh-Hans")
  assert_eq(@widgets.Locale::new("fr").region, "US")
  assert_eq(
    de.range(@widgets.DateRange::new(date, cal_day(15))),
    "10.01.2024 – 15.01.2024",
  )
  assert_eq(us.time(clock_time(0, 1)), "12:01 AM")
  assert_eq(gb.time(clock_time(13, 2, s=59), seconds=true), "13:02:59")
  assert_eq(tw.time(clock_time(12, 0), hour12=true), "下午12:00")
  assert_eq(ja.time(clock_time(23, 0), hour12=true), "午後11:00")
  for l in [de, us, gb, tw, ja, @widgets.Locale::new("en-CA")] {
    for
      d in [
        @widgets.CalendarDate::new(1, 1, 1).unwrap(),
        date,
        @widgets.CalendarDate::new(9999, 12, 31).unwrap(),
      ] {
      assert_eq(l.parse_date(l.date(d)).map(v => v.iso()), Some(d.iso()))
    }
  }
  for
    s in [
      "01.01.0000", "31.04.2024", "29.02.1900", "31.12.10000", "-1.01.2000", "12/31/2024",
    ] {
    assert_true(de.parse_date(s) is None)
  }
  assert_eq(
    de.parse_date("２９．０２．２０２４").unwrap().iso(),
    "2024-02-29",
  )
  assert_eq(us.relative(-3, Minutes), "3 minutes ago")
  assert_eq(de.relative(1, Hours), "in 1 Stunde")
  assert_eq(us.relative(-1, Days), "yesterday")
  assert_eq(tw.relative(-2147483648, Days), "2147483648天前")
  assert_eq(ja.relative(1, Days), "明日")
  assert_eq(us.list([]), "")
  assert_eq(us.list(["a", "b", "c"]), "a, b and c")
  assert_eq(de.list(["a", "b"]), "a und b")
  assert_eq(tw.list(["a", "b", "c"]), "a、b和c")
}

///|
test "numeric and date fields commit using the draft's original separators" {
  let f = fx()
  let tag = f.scope.signal("de")
  let ui = f.ui.with_locale(() => @widgets.Locale::new(tag.get()))
  let amount = f.scope.signal(1234.5)
  let date = f.scope.signal(cal_day(10))
  let number = ui.number_input(
    f.scope,
    f.root,
    50UL,
    "Amount",
    () => amount.get(),
    v => amount.set(v),
  )
  let field = ui.date_input(f.scope, f.root, 51UL, "Date", () => date.get(), v => {
    date.set(v)
  })
  f.frame()
  assert_eq(f.ax_of(number).value, "1.234,5")
  assert_eq(f.ax_of(field).value, "10.01.2024")
  fn type_in(node : @signal.NodeHandle, text : String) -> Unit raise {
    assert_true(f.driver.focus_id(node.id()))
    f.frame()
    f.driver.push_key(@signal.KeyInput::chord(f.driver.primary_mod(), 'a'))
    |> ignore
    f.driver.push_key(@signal.KeyInput::text(text)) |> ignore
    f.frame()
  }
  type_in(number, "−2.345,5")
  tag.set("en")
  f.frame()
  f.step_key(@engine.vk_return)
  assert_eq(amount.get(), -2345.5)
  assert_eq(f.ax_of(number).value, "-2,345.5")
  f.step_key(@engine.vk_up)
  assert_eq(amount.get(), -2344.5)
  type_in(field, "02/30/2024")
  f.step_key(@engine.vk_return)
  assert_true(has(f.ax_of(field).flags, ax_invalid))
  assert_eq(date.get().iso(), "2024-01-10")
  type_in(field, "02/29/2024")
  tag.set("de")
  f.frame()
  f.step_key(@engine.vk_return)
  assert_eq(date.get().iso(), "2024-02-29")
  assert_eq(f.ax_of(field).value, "29.02.2024")
}

///|
test "a mounted calendar follows every week origin and time segments follow the hour cycle" {
  let f = fx()
  let tag = f.scope.signal("en")
  let day = f.scope.signal(7)
  let ui = f.ui.with_locale(() => {
    @widgets.Locale::new(tag.get(), first_day=day.get())
  })
  let picks = []
  ui.calendar(f.scope, f.root, 10UL, "Day", () => Some(cal_day(10)), d => {
    picks.push(d.day)
  })
  |> ignore
  ui.time_field(f.scope, f.root, 30UL, "Time", () => clock_time(13, 10), _ => ())
  |> ignore
  f.frame()
  assert_true(f.ax().any(n => n.value == "PM"))
  f.step_key(@engine.vk_tab)
  f.step_key(@engine.vk_home)
  f.step_key(@engine.vk_return)
  assert_eq(picks, [7])
  tag.set("de")
  day.set(3)
  f.frame()
  assert_false(f.ax().any(n => n.value == "PM"))
  assert_true(f.ax().any(n => n.label == "10.01.2024"))
  f.step_key(@engine.vk_home)
  f.step_key(@engine.vk_return)
  assert_eq(picks, [7, 3])
  tag.set("zh-TW")
  f.frame()
  assert_true(f.ax().any(n => n.value == "下午"))
}

///|
test "mounted picker follows the live date, range and time pattern" {
  let f = layered_fx()
  let tag = f.scope.signal("en-US")
  let ui = f.ui.with_locale(() => @widgets.Locale::new(tag.get()))
  let start = cal_day(10)
  let span = @widgets.DateRange::new(start, cal_day(12))
  let instant : @widgets.CalendarDateTime = {
    date: start,
    time: clock_time(13, 15),
  }
  let single = ui.date_picker(f.scope, f.root, 91UL, "Date", () => start, _ => {
    ()
  })
  let range = ui.date_range_picker(
    f.scope,
    f.root,
    92UL,
    "Range",
    () => Some(span),
    _ => (),
  )
  let both = ui.date_time_picker(
    f.scope,
    f.root,
    93UL,
    "Both",
    () => Some(instant),
    _ => (),
  )
  f.frame()
  assert_eq(f.ax_of(single).value, "01/10/2024")
  assert_eq(f.ax_of(range).value, "01/10/2024 – 01/12/2024")
  assert_eq(f.ax_of(both).value, "01/10/2024 1:15 PM")
  tag.set("zh-TW")
  f.frame()
  assert_eq(f.ax_of(both).value, "2024/01/10 下午1:15")
  tag.set("de-DE")
  f.frame()
  assert_eq(f.ax_of(single).value, "10.01.2024")
  assert_eq(f.ax_of(range).value, "10.01.2024 – 12.01.2024")
  assert_eq(f.ax_of(both).value, "10.01.2024 13:15")
}

///|
test "language fallback retains the supplied region and local week" {
  let date = @widgets.CalendarDate::new(2026, 12, 24).unwrap()
  for (tag, area, start) in [("fr-FR", "FR", 1), ("pt-BR", "BR", 7)] {
    let l = @widgets.Locale::new(tag)
    assert_eq(l.region, area)
    assert_eq(l.language, "en")
    assert_eq(l.first_day, start)
    assert_eq(l.date(date), "24/12/2026")
    assert_eq(l.time(clock_time(14, 5)), "14:05")
  }
  assert_eq(@widgets.Locale::new("fr", region="BR").region, "BR")
  assert_eq(@widgets.Locale::new("de-ZZ").region, "DE")
}

///|
test "only twelve hour labels drop the leading zero" {
  let time = clock_time(14, 5)
  for
    (tag, text) in [
      ("en", "2:05 PM"),
      ("zh-TW", "下午2:05"),
      ("ja", "午後2:05"),
    ] {
    let l = @widgets.Locale::new(tag)
    assert_eq(l.time(time, hour12=true), text)
    assert_eq(l.time(clock_time(2, 5), hour12=false), "02:05")
  }
}
