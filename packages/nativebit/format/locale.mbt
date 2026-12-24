///|
pub using @widgets {type Locale, type DateStyle, type RelativeUnit}

///|
pub fn from_window(
  window : @settings.Window,
  packs~ : Array[Locale] = [],
  clock? : @signal.Memo[@settings.Clock],
) -> Locale {
  let locale = window_locale(window, packs)
  if clock is Some(c) && c.get().short_date_pattern is Some(pattern) {
    locale.with_short_date(pattern)
  } else {
    locale
  }
}

///|
fn window_locale(window : @settings.Window, packs : Array[Locale]) -> Locale {
  if !packs.is_empty() {
    let tag = window.languages.get().get(0).unwrap_or("en")
    let area = window.region.get()
    let lang = tag.split("-").to_array()[0].to_owned()
    return Locale::select(
      if area == "" || lang == "zh" {
        tag
      } else {
        lang + "-" + area
      },
      packs,
      first_day=window.first_day.get(),
      hour24=window.hour24.get(),
    )
  }
  Locale::new(
    window.languages.get().get(0).unwrap_or("en"),
    region=window.region.get(),
    first_day=window.first_day.get(),
    hour24=window.hour24.get(),
  )
}

///|
pub let en_us : Locale = Locale::new("en-US")

///|
pub let en_gb : Locale = Locale::new("en-GB")

///|
pub let de_de : Locale = Locale::new("de-DE")

///|
pub let zh_hans : Locale = Locale::new("zh-Hans")

///|
pub let zh_hant : Locale = Locale::new("zh-Hant")

///|
pub let ja_jp : Locale = Locale::new("ja-JP")

///|
/// Read in a reactive text builder. The application controls normal refresh
/// cadence via now_ms. Clock revisions invalidate the text immediately.
pub fn relative_time(
  locale : Locale,
  clock : @signal.Memo[@settings.Clock],
  at_ms : Int64,
  now_ms~ : () -> Int64,
) -> String {
  clock.get() |> ignore
  let seconds = (at_ms.to_double() - now_ms().to_double()) / 1000.0
  let magnitude = seconds.abs()
  if magnitude < 60 {
    locale.span(seconds.to_int(), Seconds)
  } else if magnitude < 3600 {
    locale.span((seconds / 60).to_int(), Minutes)
  } else if magnitude < 86400 {
    locale.span((seconds / 3600).to_int(), Hours)
  } else {
    locale.span(
      (seconds / 86400).clamp(min=-2147483647.0, max=2147483647.0).to_int(),
      Days,
    )
  }
}
