///|
pub using @widgets {type SpanUnit}

///|
pub fn table(tag : String, rows : String) -> Locale {
  Locale::table(tag, rows)
}

///|
pub fn select(tag : String, packs : Array[Locale]) -> Locale {
  Locale::select(tag, packs)
}

///|
pub fn span(
  locale : Locale,
  count : Int32,
  unit : SpanUnit,
  numeric~ : Bool = false,
) -> String {
  locale.span(count, unit, numeric~)
}
