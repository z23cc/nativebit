///|
pub using @widgets {type Locale, type DateStyle, type RelativeUnit}

///|
pub fn from_window(window : @settings.Window) -> Locale {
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
