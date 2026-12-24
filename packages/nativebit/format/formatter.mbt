///|
/// A language pack is selected as a whole, including its region.
pub struct Formatter {
  tag : String
  priv data : Map[String, String]
}

///|
/// Generated CLDR pack entry point.
pub fn table(tag : String, rows : String) -> Formatter {
  let data = Map([])
  for row in rows.split("|") {
    if row.split_once("=") is Some((k, v)) {
      data[k.to_owned()] = v.to_owned()
    }
  }
  { tag, data, }
}

///|
/// A bare language selects its imported default. An unsupported region or
/// language selects US English for every operation.
pub fn select(tag : String, packs : Array[Formatter]) -> Formatter {
  let key = tag.to_lower().replace_all(old="_", new="-")
  for f in packs {
    let id = f.tag.to_lower()
    if id == key ||
      (!key.is_empty() && !key.contains("-") && id.has_prefix(key + "-")) {
      return f
    }
  }
  table("en-US", "")
}

///|
fn Formatter::item(self : Formatter, key : String) -> String {
  self.data.get(key).unwrap_or("")
}

///|
fn Formatter::localize(self : Formatter, s : String) -> String {
  let digits = self.item("digits")
  if digits.length() != 10 || digits == "0123456789" {
    return s
  }
  let b = StringBuilder()
  for c in s {
    if c is ('0'..<='9') {
      b.write_char(digits[c.to_int() - 48].to_int().unsafe_to_char())
    } else {
      b.write_char(c)
    }
  }
  b.to_string()
}

///|
pub fn Formatter::number(
  self : Formatter,
  n : Double,
  precision? : Int32,
) -> String {
  let value = en_us.number(n, precision?)
  if value == "" || self.data.is_empty() {
    return value
  }
  let clean = value.replace_all(old=",", new="")
  let pieces = clean.split(".").to_array()
  let minus = clean.has_prefix("-")
  let whole = pieces[0]
  let length = whole.length() - (if minus { 1 } else { 0 })
  let group = self.item("group")
  let step = if self.item("grouping").contains("#,##,") { 2 } else { 3 }
  let b = StringBuilder()
  if minus {
    b.write_string(self.item("minusSign"))
  }
  let use_group = length >= (if self.item("min") == "2" { 5 } else { 4 })
  for i in 0..<length {
    let left = length - i
    if use_group && i > 0 && left >= 3 && (left - 3) % step == 0 {
      b.write_string(group)
    }
    b.write_char(whole[whole.length() - left].to_int().unsafe_to_char())
  }
  if pieces.length() == 2 {
    b.write_string(self.item("decimal"))
    b.write_string(pieces[1].to_owned())
  }
  self.localize(b.to_string())
}

///|
pub fn Formatter::currency(
  self : Formatter,
  n : Double,
  code : String,
  precision? : Int32,
) -> String {
  if self.data.is_empty() {
    return en_us.currency(n, code, precision?)
  }
  let places = precision.unwrap_or(if code == "JPY" { 0 } else { 2 })
  let raw = en_us.number(n, precision=places)
  if raw == "" {
    return ""
  }
  let amount = self.number(n.abs(), precision=places)
  let symbol = self.data.get("currency" + code).unwrap_or(code)
  let patterns = self.item("pattern").split(";").to_array()
  let pattern = if raw.has_prefix("-") {
    if patterns.length() > 1 {
      patterns[1].to_owned()
    } else {
      "-" + patterns[0].to_owned()
    }
  } else {
    patterns[0].to_owned()
  }
  let spaced = if pattern.contains("¤#") &&
    symbol.rev_iter().next() is Some('A'..<='Z' | 'a'..<='z') {
    symbol + " "
  } else {
    symbol
  }
  pattern
  .replace_all(old="#,##,##0.00", new=amount)
  .replace_all(old="#,##0.00", new=amount)
  .replace_all(old="-", new=self.item("minusSign"))
  .replace_all(old="¤", new=spaced)
}

///|
pub fn Formatter::weekday(
  self : Formatter,
  d : @widgets.CalendarDate,
) -> String {
  if self.data.is_empty() {
    en_us.weekday(d)
  } else {
    self.item("W" + d.weekday().to_string())
  }
}

///|
pub fn Formatter::month(self : Formatter, month : Int32) -> String? {
  guard @widgets.CalendarDate::new(2000, month, 1) is Some(d) else {
    return None
  }
  if self.data.is_empty() {
    return Some(en_us.date(d, style=Long).split(" ").to_array()[0].to_owned())
  }
  self.data.get("M" + month.to_string())
}

///|
fn two(n : Int32) -> String {
  if n < 10 {
    "0" + n.to_string()
  } else {
    n.to_string()
  }
}

///|
pub fn Formatter::date(
  self : Formatter,
  d : @widgets.CalendarDate,
  style~ : DateStyle = Short,
) -> String {
  if self.data.is_empty() {
    return en_us.date(d, style~)
  }
  let m = d.month.to_string()
  let key = match style {
    Short => "short"
    Medium => "medium"
    Long => "long"
  }
  self
  .item(key)
  .replace_all(old="{y}", new=self.localize(d.year.to_string()))
  .replace_all(old="{yy}", new=self.localize(two(d.year % 100)))
  .replace_all(old="{M}", new=self.localize(m))
  .replace_all(old="{MM}", new=self.localize(two(d.month)))
  .replace_all(old="{d}", new=self.localize(d.day.to_string()))
  .replace_all(old="{dd}", new=self.localize(two(d.day)))
  .replace_all(old="{MMM}", new=self.item("S" + m))
  .replace_all(old="{MMMM}", new=self.item("L" + m))
}

///|
pub(all) enum SpanUnit {
  Seconds
  Minutes
  Hours
  Days
  Weeks
  Months
  Years
}

///|
fn unit_key(unit : SpanUnit) -> String {
  match unit {
    Seconds => "second"
    Minutes => "minute"
    Hours => "hour"
    Days => "day"
    Weeks => "week"
    Months => "month"
    Years => "year"
  }
}

///|
pub fn Formatter::span(
  self : Formatter,
  count : Int32,
  unit : SpanUnit,
  numeric~ : Bool = false,
) -> String {
  if self.data.is_empty() {
    return span(en_us, count, unit, numeric~)
  }
  let key = unit_key(unit)
  if !numeric && self.data.get(key + count.to_string()) is Some(v) {
    return v
  }
  let direction = if count < 0 { "past" } else { "future" }
  let prefix = key + direction
  let form = @widgets.cardinal(self.tag, count)
  self.data
  .get(prefix + form)
  .unwrap_or(self.item(prefix + "other"))
  .replace_all(old="{0}", new=self.number(count.to_double().abs()))
}

///|
/// Seven relative units for the existing five built-in languages.
pub fn span(
  locale : Locale,
  count : Int32,
  unit : SpanUnit,
  numeric~ : Bool = false,
) -> String {
  let f = table(locale.language, span_data(locale.language))
  let key = unit_key(unit)
  if !numeric && f.data.get(key + count.to_string()) is Some(v) {
    return v
  }
  let prefix = key + (if count < 0 { "past" } else { "future" })
  f
  .item(prefix + @widgets.cardinal(locale.language, count))
  .replace_all(old="{0}", new=locale.number(count.to_double().abs()))
}
