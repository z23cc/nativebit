///|
// Year, month and day positions in the same short form used for editing.
fn Locale::order(self : Locale) -> (Int32, Int32, Int32, String) {
  if self.short_date is Some((y, m, d, sep, _, _)) {
    return (y, m, d, sep)
  }
  if self.pack is Some(_) {
    let sep = self.item("sep")
    return match self.item("order") {
      "yMd" => (0, 1, 2, sep)
      "Mdy" => (2, 0, 1, sep)
      _ => (2, 1, 0, sep)
    }
  }
  match (self.language, self.region) {
    ("de", _) => (2, 1, 0, ".")
    ("en", "US") => (2, 0, 1, "/")
    ("en", "CA") => (0, 1, 2, "-")
    ("en", _) => (2, 1, 0, "/")
    _ => (0, 1, 2, "/")
  }
}

///|
fn Locale::month_name(self : Locale, month : Int32, short : Bool) -> String {
  if self.pack is Some(_) {
    return self.item((if short { "S" } else { "M" }) + month.to_string())
  }
  if self.east() {
    return "\{month}月"
  }
  let names = match (self.language == "de", short) {
    (true, true) => "Jan Feb Mär Apr Mai Jun Jul Aug Sep Okt Nov Dez"
    (true, false) =>
      "Januar Februar März April Mai Juni Juli August September Oktober November Dezember"
    (false, true) => "Jan Feb Mar Apr May Jun Jul Aug Sep Oct Nov Dec"
    _ =>
      "January February March April May June July August September October November December"
  }
  names.split(" ").to_array()[month - 1].to_owned()
}

///|
pub fn Locale::weekday(self : Locale, d : CalendarDate) -> String {
  if self.pack is Some(_) {
    return self.item("W" + d.weekday().to_string())
  }
  let names = match self.language {
    "de" => "Montag Dienstag Mittwoch Donnerstag Freitag Samstag Sonntag"
    "ja" =>
      "月曜日 火曜日 水曜日 木曜日 金曜日 土曜日 日曜日"
    "en" => "Monday Tuesday Wednesday Thursday Friday Saturday Sunday"
    _ => "星期一 星期二 星期三 星期四 星期五 星期六 星期日"
  }
  names.split(" ").to_array()[d.weekday()].to_owned()
}

///|
pub fn Locale::date(
  self : Locale,
  d : CalendarDate,
  style~ : DateStyle = Short,
) -> String {
  let y = date_digits(d.year, 4)
  let m = date_digits(d.month, 2)
  let day = date_digits(d.day, 2)
  if style is Short {
    let (year, month, date, sep) = self.order()
    let parts = ["", "", ""]
    parts[year] = y
    parts[month] = if self.short_date is Some((_, _, _, _, true, _)) {
      d.month.to_string()
    } else {
      m
    }
    parts[date] = if self.short_date is Some((_, _, _, _, _, true)) {
      d.day.to_string()
    } else {
      day
    }
    return if self.pack is Some(_) {
      self.localize(parts.join(sep))
    } else {
      parts.join(sep)
    }
  }
  if self.pack is Some(_) {
    return self.packed_date(d, if style is Medium { "medium" } else { "long" })
  }
  let month = self.month_name(d.month, style is Medium)
  if self.east() {
    return if style is Medium {
      "\{y}/\{d.month}/\{d.day}"
    } else {
      "\{y}年\{month}\{d.day}日"
    }
  }
  if self.language == "de" {
    return "\{d.day}. \{month} \{y}"
  }
  if self.region != "US" && self.region != "CA" {
    "\{d.day} \{month} \{y}"
  } else {
    "\{month} \{d.day}, \{y}"
  }
}

///|
pub fn Locale::parse_date(self : Locale, text : String) -> CalendarDate? {
  let (year, month, day, sep) = self.order()
  let parts = normalize_digits(text).split(sep).to_array()
  guard parts.length() == 3 else { return None }
  let n = []
  for i, p in parts {
    guard p.length() <= (if i == year { 4 } else { 2 }) &&
      p.iter().all(c => c is ('0'..<='9')) else {
      return None
    }
    n.push(@string.parse_int(p) catch { _ => return None })
  }
  CalendarDate::new(n[year], n[month], n[day])
}

///|
pub fn Locale::range(
  self : Locale,
  r : DateRange,
  style~ : DateStyle = Short,
) -> String {
  self.date(r.start, style~) + " – " + self.date(r.end, style~)
}

///|
fn TimeOfDay::label_hour(self : TimeOfDay, hour12 : Bool) -> String {
  if hour12 {
    ((self.hour + 11) % 12 + 1).to_string()
  } else {
    date_digits(self.hour, 2)
  }
}

///|
pub fn Locale::time(
  self : Locale,
  t : TimeOfDay,
  seconds~ : Bool = false,
  hour12~ : Bool = !self.hour24,
) -> String {
  let clock = t.label_hour(hour12) +
    ":" +
    date_digits(t.minute, 2) +
    (if seconds { ":" + date_digits(t.second, 2) } else { "" })
  if self.pack is Some(_) {
    let token = self.item(if t.hour < 12 { "am" } else { "pm" })
    return self.localize(
      if !hour12 {
        clock
      } else if self.item("clock").has_prefix("a") {
        token + " " + clock
      } else {
        clock + " " + token
      },
    )
  }
  if !hour12 {
    return clock
  }
  let am = t.hour < 12
  match self.language {
    "ja" => (if am { "午前" } else { "午後" }) + clock
    "zh-Hant" | "zh-Hans" => (if am { "上午" } else { "下午" }) + clock
    _ => clock + (if am { " AM" } else { " PM" })
  }
}

///|
pub fn Locale::list(self : Locale, items : Array[String]) -> String {
  guard items is [.. init, last] && !init.is_empty() else {
    return items.join("")
  }
  if self.pack is Some(_) {
    let mut out = items[0]
    for i = 1; i < items.length(); i = i + 1 {
      let k = if items.length() == 2 {
        "2"
      } else if i == items.length() - 1 {
        "end"
      } else if i == 1 {
        "start"
      } else {
        "middle"
      }
      let sep = self
        .item("list" + k)
        .replace_all(old="{0}", new="")
        .replace_all(old="{1}", new="")
      out = out + sep + items[i]
    }
    return out
  }
  let end = match self.language {
    "de" => " und "
    "en" => " and "
    "ja" => "、"
    _ => "和"
  }
  init.to_owned().join(if self.east() { "、" } else { ", " }) + end + last
}

///|
pub fn Locale::relative(
  self : Locale,
  count : Int32,
  unit : RelativeUnit,
) -> String {
  if self.pack is Some(_) {
    return self.span(
      count,
      match unit {
        Minutes => Minutes
        Hours => Hours
        Days => Days
      },
    )
  }
  let (names, days) = match self.language {
    "de" => ("Minute Minuten Stunde Stunden Tag Tagen", "gestern heute morgen")
    "ja" => ("分 分 時間 時間 日 日", "昨日 今日 明日")
    "zh-Hans" => ("分钟 分钟 小时 小时 天 天", "昨天 今天 明天")
    "zh-Hant" => ("分鐘 分鐘 小時 小時 天 天", "昨天 今天 明天")
    _ => ("minute minutes hour hours day days", "yesterday today tomorrow")
  }
  let n = count.to_int64().abs()
  if unit is Days && n <= 1L {
    return days.split(" ").to_array()[count + 1].to_owned()
  }
  let pos = match unit {
    Minutes => 0
    Hours => 2
    Days => 4
  }
  let name = names.split(" ").to_array()[pos + (if n == 1L { 0 } else { 1 })]
  let ago = count < 0
  match self.language {
    "de" => (if ago { "vor " } else { "in " }) + "\{n} \{name}"
    "en" => if ago { "\{n} \{name} ago" } else { "in \{n} \{name}" }
    _ if ago => "\{n}\{name}前"
    "zh-Hans" => "\{n}\{name}后"
    _ => "\{n}\{name}後"
  }
}

///|
/// Apply a numeric host pattern when display and parsing can share it.
/// A year always has four digits so every CalendarDate round trips.
pub fn Locale::with_short_date(self : Locale, pattern : String) -> Locale {
  guard pattern.length() <= 128 else { return self }
  let text = normalize_digits(pattern.replace_all(old="'", new=""))
  for sep in ["/", ".", "-", " "] {
    let fields = text.split(sep).to_array()
    if fields.length() != 3 {
      continue
    }
    let mut year = -1
    let mut month = -1
    let mut day = -1
    for i, f in fields {
      match f {
        "y" | "yy" | "yyyy" => year = i
        "M" | "MM" => month = i
        "d" | "dd" => day = i
        _ => ()
      }
    }
    if year >= 0 && month >= 0 && day >= 0 {
      return {
        ..self,
        short_date: Some(
          (year, month, day, sep, fields[month] == "M", fields[day] == "d"),
        ),
      }
    }
  }
  self
}
