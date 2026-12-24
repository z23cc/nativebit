///|
#derive(Eq)
pub struct Locale {
  language : String
  region : String
  hour24 : Bool
  first_day : Int32
  priv short_date : (Int32, Int32, Int32, String, Bool, Bool)?
  priv pack : Map[String, String]?
}

///|
pub fn Locale::new(
  tag : String,
  region~ : String = "",
  first_day? : Int32,
  hour24? : Bool,
) -> Locale {
  let parts = tag.to_lower().replace_all(old="_", new="-").split("-").to_array()
  let mut area = match parts {
    _ if region != "" => region.to_lower()
    [_, r, ..] if r.length() == 2 => r.to_owned()
    [_, script, r, ..] if script.length() == 4 && r.length() == 2 =>
      r.to_owned()
    _ => ""
  }
  let (language, default_area) = match parts {
    ["zh", "hant" | "tw" | "hk" | "mo", ..] => ("zh-Hant", "tw")
    ["zh", "hans" | "cn" | "sg" | "my", ..] => ("zh-Hans", "cn")
    ["zh", ..] if area is ("tw" | "hk" | "mo") => ("zh-Hant", "tw")
    ["zh", ..] => ("zh-Hans", "cn")
    ["ja", ..] => ("ja", "jp")
    ["de", ..] => ("de", "de")
    _ => ("en", "us")
  }
  if area is ("" | "zz") {
    area = default_area
  }
  let sunday = area is ("us" | "ca" | "br" | "tw" | "jp" | "hk" | "mo")
  let first_day = match first_day {
    Some(n) if n >= 1 && n <= 7 => n
    _ => if sunday { 7 } else { 1 }
  }
  {
    language,
    pack: None,
    short_date: None,
    region: area.to_upper(),
    first_day,
    hour24: hour24.unwrap_or(
      !(area is ("us" | "ca" | "au" | "tw" | "hk" | "sg" | "my" | "mo")),
    ),
  }
}

///|
pub fn Ui::with_locale(self : Ui, locale : () -> Locale) -> Ui {
  let words = words_for_language(() => locale().language)
  { ..self, locale: Some(locale), words, }
}

///|
fn Ui::locale_now(self : Ui) -> Locale? {
  self.locale.map(read => read())
}

///|
fn Locale::east(self : Locale) -> Bool {
  self.language.has_prefix("zh") || self.language == "ja"
}

///|
fn Locale::separators(self : Locale) -> (String, String) {
  if self.pack is Some(_) {
    return (self.item("group"), self.item("decimal"))
  }
  match (self.language, self.region) {
    ("de", "CH") => ("’", ".")
    ("de", _) => (".", ",")
    _ => (",", ".")
  }
}

///|
fn Locale::group(self : Locale, text : String) -> String {
  if self.pack is Some(_) {
    return self.packed_group(text)
  }
  let (sep, point) = self.separators()
  let parts = text.split(".").to_array()
  let whole = parts[0]
  let buf = StringBuilder()
  for i = 0; i < whole.length(); i = i + 1 {
    if i > 0 && whole[i - 1] != 45 && (whole.length() - i) % 3 == 0 {
      buf.write_string(sep)
    }
    buf.write_char(whole[i].to_int().unsafe_to_char())
  }
  if parts.length() > 1 {
    buf.write_string(point + parts[1].to_owned())
  }
  buf.to_string()
}

///|
fn Locale::digits(self : Locale, d : Decimal, precision : Int32?) -> String {
  let value = d.round(precision.unwrap_or(10).clamp(min=0, max=10), Nearest)
  self.group((if precision is None { value.trimmed() } else { value }).text())
}

///|
pub fn Locale::number(self : Locale, n : Double, precision? : Int32) -> String {
  Decimal::of(n).map(d => self.digits(d, precision)).unwrap_or("")
}

///|
pub fn Locale::percent(self : Locale, n : Double, precision? : Int32) -> String {
  guard Decimal::of(n) is Some(d) else { return "" }
  let value = self.digits({ ..d, coef: d.coef * 100N, }, precision)
  if self.pack is Some(_) {
    return self
      .item("percent")
      .replace_all(old="#,##,##0", new=value)
      .replace_all(old="#,##0", new=value)
  }
  value + (if self.language == "de" { " %" } else { "%" })
}

///|
pub fn Locale::currency(
  self : Locale,
  n : Double,
  code : String,
  precision? : Int32,
) -> String {
  if self.pack is Some(_) {
    return self.packed_currency(n, code, precision?)
  }
  let places = precision.unwrap_or(if code == "JPY" { 0 } else { 2 })
  let value = self.number(n, precision=places)
  guard value != "" else { return "" }
  let symbol = match code {
    "USD" => "$"
    "GBP" => "£"
    "EUR" => "€"
    "JPY" => if self.language == "ja" { "￥" } else { "JP¥" }
    "CNY" => if self.language == "zh-Hans" { "¥" } else { "CN¥" }
    "TWD" => "NT$"
    "HKD" => "HK$"
    _ => code
  }
  if self.language == "de" && self.region != "CH" {
    return value + " " + symbol
  }
  let prefix = symbol + (if symbol == code { " " } else { "" })
  if value.has_prefix("-") {
    "-" + prefix + value[1:].to_owned()
  } else {
    prefix + value
  }
}

///|
fn Locale::scaled(
  self : Locale,
  n : Double,
  base : Double,
  units : String,
) -> String {
  guard n.is_finite() else { return "" }
  let names = units.split("|").to_array()
  let mut v = n
  let mut i = 0
  while i + 1 < names.length() && v.abs() >= base - 0.05 {
    v = v / base
    i += 1
  }
  self.group(Decimal::of(v).unwrap().round(1, Nearest).trimmed().text()) +
  names[i].to_owned()
}

///|
pub fn Locale::compact(self : Locale, n : Double) -> String {
  if self.pack is Some(_) {
    return self.number(n)
  }
  match self.language {
    "zh-Hans" => self.scaled(n, 10000, "|万|亿|万亿")
    "ja" => self.scaled(n, 10000, "|万|億|兆")
    "zh-Hant" => self.scaled(n, 10000, "|萬|億|兆")
    "de" if n.abs() < 999950 => self.number(n)
    "de" => self.scaled(n, 1000, "|| Mio.| Mrd.| Bio.")
    _ => self.scaled(n, 1000, "|K|M|B|T")
  }
}

///|
pub fn Locale::bytes(self : Locale, n : Double) -> String {
  self.scaled(n, 1024, " B| KiB| MiB| GiB| TiB| PiB| EiB")
}

///|
fn Locale::decimal(self : Locale, text : String) -> Decimal? {
  let (sep, point) = self.separators()
  let s = normalize_digits(text)
  let parts = s.split(point).to_array()
  guard parts.length() <= 2 else { return None }
  let groups = parts[0].split(sep).to_array()
  if groups.length() > 1 {
    let step = if self.pack is Some(_) &&
      self.item("grouping").contains("#,##,") {
      2
    } else {
      3
    }
    for i, g in groups {
      let sign = i == 0 && (g.has_prefix("-") || g.has_prefix("+"))
      let n = g.length() - (if sign { 1 } else { 0 })
      let width = if i + 1 == groups.length() { 3 } else { step }
      guard n >= 1 && n <= width && (i == 0 || n == width) else { return None }
    }
  }
  let fraction = match parts {
    [_, f] if f.contains(sep) => return None
    [_, f] => "." + f.to_owned()
    _ => ""
  }
  number_parse(groups.join("") + fraction)
}

///|
pub fn Locale::parse_number(self : Locale, text : String) -> Double? {
  self.decimal(text).bind(d => d.to_double())
}

///|
fn normalize_digits(text : String) -> String {
  let b = StringBuilder()
  for c in trim_spaces(text) {
    if !"\u200e\u200f\u061c\u2066\u2067\u2068\u2069".contains(c.to_string()) {
      b.write_char(digit_form(c))
    }
  }
  b.to_string()
}

///|
pub(all) enum DateStyle {
  Short
  Medium
  Long
}

///|
pub(all) enum RelativeUnit {
  Minutes
  Hours
  Days
}
