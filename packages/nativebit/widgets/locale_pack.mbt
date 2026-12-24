///|
fn Locale::with_rows(self : Locale, rows : String) -> Locale {
  let data = Map([])
  for row in rows.split("|") {
    if row.split_once("=") is Some((k, v)) {
      data[k.to_owned()] = v.to_owned()
    }
  }
  { ..self, pack: Some(data), }
}

///|
pub fn Locale::table(tag : String, rows : String) -> Locale {
  let locale = Locale::new(tag).with_rows(rows)
  let language = tag.split("-").to_array()[0].to_owned()
  {
    ..locale,
    language,
    first_day: locale.week_start(),
    hour24: !locale.item("clock").contains("a"),
  }
}

///|
fn Locale::week_start(self : Locale) -> Int32 {
  match self.item("first") {
    "sun" => 7
    "sat" => 6
    _ => 1
  }
}

///|
pub fn Locale::select(
  tag : String,
  packs : Array[Locale],
  first_day? : Int32,
  hour24? : Bool,
) -> Locale {
  let parts = tag.to_lower().replace_all(old="_", new="-").split("-").to_array()
  let lang = parts[0].to_owned()
  let region = (match parts {
    [_, s, r, ..] if s.length() == 4 => r.to_owned()
    [_, r, ..] => r.to_owned()
    _ => ""
  }).to_upper()
  for pack in packs {
    if pack.language != lang || pack.pack is None {
      continue
    }
    let data = pack.pack.unwrap().copy()
    let prefix = region + "."
    let mut area = pack.region
    for k, v in pack.pack.unwrap() {
      if k.has_prefix(prefix) {
        data[k[prefix.length():].to_owned()] = v
        area = region
      }
    }
    let l = { ..pack, region: area, pack: Some(data), }
    return {
      ..l,
      first_day: first_day.unwrap_or(l.week_start()),
      hour24: hour24.unwrap_or(!l.item("clock").contains("a")),
    }
  }
  Locale::new(
    if lang is ("zh" | "ja" | "en" | "de") {
      tag
    } else {
      "en-US"
    },
    first_day?,
    hour24?,
  )
}

///|
fn Locale::item(self : Locale, key : String) -> String {
  self.pack.unwrap().get(key).unwrap_or("")
}

///|
pub fn Locale::month(self : Locale, month : Int32) -> String? {
  if month < 1 || month > 12 {
    None
  } else {
    Some(self.month_name(month, false))
  }
}

///|
fn Locale::localize(self : Locale, s : String) -> String {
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
fn Locale::packed_group(self : Locale, clean : String) -> String {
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
fn Locale::packed_currency(
  self : Locale,
  n : Double,
  code : String,
  precision? : Int32,
) -> String {
  let places = precision.unwrap_or(if code == "JPY" { 0 } else { 2 })
  let raw = self.number(n, precision=places)
  if raw == "" {
    return ""
  }
  let amount = self.number(n.abs(), precision=places)
  let symbol = self.pack.unwrap().get("currency" + code).unwrap_or(code)
  let patterns = self.item("pattern").split(";").to_array()
  let pattern = if raw.has_prefix(self.item("minusSign")) {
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
fn Locale::packed_date(self : Locale, d : CalendarDate, key : String) -> String {
  let m = d.month.to_string()
  self
  .item(key)
  .replace_all(old="{y}", new=self.localize(d.year.to_string()))
  .replace_all(old="{yy}", new=self.localize(date_digits(d.year % 100, 2)))
  .replace_all(old="{M}", new=self.localize(m))
  .replace_all(old="{MM}", new=self.localize(date_digits(d.month, 2)))
  .replace_all(old="{d}", new=self.localize(d.day.to_string()))
  .replace_all(old="{dd}", new=self.localize(date_digits(d.day, 2)))
  .replace_all(old="{MMM}", new=self.item("S" + m))
  .replace_all(old="{LLLL}", new=self.item("M" + m))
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
pub fn Locale::span(
  self : Locale,
  count : Int32,
  unit : SpanUnit,
  numeric~ : Bool = false,
) -> String {
  let data = match self.pack {
    Some(p) => p
    None => self.with_rows(span_data(self.language)).pack.unwrap()
  }
  let key = unit_key(unit)
  if !numeric && data.get(key + count.to_string()) is Some(v) {
    return v
  }
  let direction = if count < 0 { "past" } else { "future" }
  let prefix = key + direction
  let form = cardinal(self.language, count)
  data
  .get(prefix + form)
  .unwrap_or(data.get(prefix + "other").unwrap_or(""))
  .replace_all(old="{0}", new=self.number(count.to_double().abs()))
}
