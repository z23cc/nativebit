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
    assert_eq(f.month(12), Some(month), msg=f.tag)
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
        assert_false(s.is_empty() || s.contains("{"), msg=f.tag)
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
  assert_eq(@format.select("ES_es", packs).tag, "es-ES")
  assert_eq(@format.select("pt", packs).tag, "pt-BR")
  for tag in ["xx-ES", "es-MX", "fr-FR", ""] {
    let f = @format.select(tag, packs)
    assert_eq(f.tag, "en-US")
    assert_eq(f.date(d), "12/24/2026")
    assert_eq(f.date(d, style=Long), "December 24, 2026")
    assert_eq(f.currency(1234.5, "EUR"), "€1,234.50")
    assert_eq(f.span(2, Weeks), "in 2 weeks")
  }
}
