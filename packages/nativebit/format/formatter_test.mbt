///|
test "all packs format dates, prices and relative units" {
  let d = @widgets.CalendarDate::new(2026, 12, 24).unwrap()
  for
    (f, month) in [
      (@es.locale, "diciembre"),
      (@fr.locale, "décembre"),
      (@pt.locale, "dezembro"),
      (@it.locale, "dicembre"),
      (@nl.locale, "december"),
      (@ru.locale, "декабрь"),
      (@ko.locale, "12월"),
      (@ar.locale, "ديسمبر"),
      (@he.locale, "דצמבר"),
      (@tr.locale, "Aralık"),
      (@pl.locale, "grudzień"),
      (@hi.locale, "दिसंबर"),
    ] {
    assert_true(f.parse_date(f.date(d)) == Some(d))
    assert_eq(f.parse_number(f.number(-1234567.89)), Some(-1234567.89))
    assert_false(f.percent(0.5).contains("#"))
    assert_eq(f.month(12), Some(month), msg=f.language)
    assert_eq(f.month(0), None)
    assert_false(f.weekday(d).is_empty())
    assert_true(f.currency(1234.5, "EUR").contains("€"))
    for
      unit in [
        @format.SpanUnit::Seconds,
        Minutes,
        Hours,
        Days,
        Weeks,
        Months,
        Years,
      ] {
      for n in [-2147483648, -21, -1, 0, 1, 2, 3, 5, 11, 1000000] {
        let s = f.span(n, unit)
        assert_false(s.is_empty() || s.contains("{"), msg=f.language)
      }
    }
  }
  assert_eq(@es.locale.date(d, style=Long), "24 de diciembre de 2026")
  assert_eq(@es.locale.weekday(d), "jueves")
  assert_eq(@es.locale.currency(1234.5, "EUR"), "1234,50 €")
  assert_eq(@fr.locale.number(1234.5), "1 234,5")
  assert_eq(@pt.locale.currency(1234.5, "EUR"), "€ 1.234,50")
  assert_eq(@nl.locale.currency(-1234.5, "EUR"), "€ -1.234,50")
  assert_eq(@ru.locale.date(d, style=Long), "24 декабря 2026 г.")
  assert_eq(@hi.locale.number(1234567.89), "12,34,567.89")
  assert_eq(@ar.locale.number(1234.5), "١٬٢٣٤٫٥")
  assert_eq(@ar.locale.span(2, Weeks), "خلال أسبوعين")
  assert_eq(@pl.locale.span(3, Weeks), "za 3 tygodnie")
  assert_eq(@es.locale.span(-1, Days), "ayer")
  assert_eq(@es.locale.span(2, Seconds), "dentro de 2 segundos")
  assert_eq(@format.span(@format.en_us, 2, Years), "in 2 years")
  assert_eq(@format.span(@format.de_de, -3, Months), "vor 3 Monaten")
}

///|
test "an unknown locale falls back as a whole" {
  let d = @widgets.CalendarDate::new(2026, 12, 24).unwrap()
  let packs = [@es.locale, @pt.locale]
  assert_eq(@format.select("ES_es", packs).region, "ES")
  assert_eq(@format.select("pt", packs).region, "BR")
  let mx = @format.select("es-MX", packs)
  assert_eq(mx.date(d, style=Long), "24 de diciembre de 2026")
  assert_eq(mx.currency(1234.5, "MXN"), "$1,234.50")
  assert_eq(@format.select("es-XX", packs).region, "ES")
  for tag in ["xx-ES", "fr-FR", ""] {
    let f = @format.select(tag, packs)
    assert_eq(f.language, "en")
    assert_eq(f.date(d), "12/24/2026")
    assert_eq(f.date(d, style=Long), "December 24, 2026")
    assert_eq(f.currency(1234.5, "EUR"), "€1,234.50")
    assert_eq(f.span(2, Weeks), "in 2 weeks")
  }
}

///|
test "regional overrides are resolved together" {
  for
    (tag, pack) in [
      ("es-MX", @es.locale),
      ("es-US", @es.locale),
      ("es-AR", @es.locale),
      ("es-CO", @es.locale),
      ("fr-CA", @fr.locale),
      ("fr-CH", @fr.locale),
      ("fr-BE", @fr.locale),
      ("pt-PT", @pt.locale),
      ("it-CH", @it.locale),
      ("nl-BE", @nl.locale),
      ("ar-SA", @ar.locale),
      ("ar-AE", @ar.locale),
    ] {
    let l = @format.select(tag, [pack])
    assert_eq(l.language + "-" + l.region, tag)
    let d = @widgets.CalendarDate::new(1, 2, 3).unwrap()
    assert_true(l.parse_date(l.date(d)) == Some(d))
    assert_eq(l.parse_number(l.number(-12345.6)), Some(-12345.6))
  }
  assert_eq(@es.locale.list(["a", "b", "c"]), "a, b y c")
  assert_eq(@tr.locale.percent(0.5), "%50")
}

///|
test "short date override retains localized digits and long date" {
  let date = @widgets.CalendarDate::new(2026, 12, 4).unwrap()
  let ar = @ar.locale.with_short_date("yyyy.MM.dd")
  assert_eq(ar.date(date), "٢٠٢٦.١٢.٠٤")
  assert_true(ar.parse_date(ar.date(date)) == Some(date))
  assert_eq(ar.date(date, style=Long), @ar.locale.date(date, style=Long))
  assert_eq(@es.locale.with_short_date("bad").date(date), @es.locale.date(date))
}
