///|
/// Where a link leads. `Link::new` is the only way to make one, so every link of a document, of a
/// pasted text or of a file has a target that is safe to hand to a browser.
#derive(Debug)
pub struct Link {
  url : String
  title : String
}

///|
/// Many runs share one link, whose address can be long.
pub impl Eq for Link with fn equal(self, other) {
  physical_equal(self, other) ||
  (self.url == other.url && self.title == other.title)
}

///|
/// The schemes that a link may have.
let schemes : Map[String, Unit] = { "http": (), "https": (), "mailto": () }

///|
/// Lets links have one more scheme, as that of the app's own addresses: in all documents of the
/// process, and for all that makes a link, reading and typing and pasting. Ask for it before the
/// first document is read. `false` when the name is none, and for `javascript`, `vbscript`, `data`
/// and `blob`, whose addresses are code or a page that anybody wrote.
pub fn allow_scheme(name : String) -> Bool {
  let name = name.to_lower()
  guard name is [first, .. rest] &&
    first is ('a'..<='z') &&
    rest.iter().all(c => c is ('a'..<='z' | '0'..<='9' | '+' | '-' | '.')) &&
    !(name is ("javascript" | "vbscript" | "data" | "blob")) else {
    return false
  }
  schemes[name] = ()
  true
}

///|
/// A link to an http, https or mailto address, to one with a scheme that `allow_scheme` let in, or
/// to a relative one, which has no scheme. `None` for any other scheme, and for a target with a
/// space or a control character in it.
pub fn Link::new(url : String, title~ : String = "") -> Link? {
  let url = clean_line(url.trim().to_owned())
  guard !url.is_empty() else { return None }
  for i in 0..<url.length() {
    let unit = url.code_unit_at(i).to_int()
    // Browsers read `\` as `/`.
    if unit <= 0x20 || unit is (0x7F..<=0xA0) || unit == '\\' {
      return None
    }
  }
  if scheme_of(url) is Some(scheme) && !schemes.contains(scheme) {
    return None
  }
  Some({ url, title: clean_line(title), })
}

///|
/// The scheme of an address in small letters, `None` for a relative one.
fn scheme_of(url : String) -> String? {
  for i in 0..<url.length() {
    match url.code_unit_at(i) {
      ':' =>
        return if i > 0 { Some(url[:i].to_lower().to_owned()) } else { None }
      '/' | '?' | '#' => return None
      _ => ()
    }
  }
  None
}

///|
/// Whether the target has a scheme.
pub fn Link::is_absolute(self : Link) -> Bool {
  scheme_of(self.url) is Some(_)
}

///|
/// No longer address is found in typed text.
let max_address : Int32 = 2000

///|
/// The link of a text that is an address as people write it: one with its scheme, one that starts
/// with `www.`, or a mail address. `None` for any other text.
pub fn Link::of_address(text : String) -> Link? {
  let text = text.trim().to_owned()
  guard text.length() <= max_address else { return None }
  let small = text.to_lower()
  if small.has_prefix("www.") {
    let host = small[4:]
    guard host.find(".") is Some(dot) && dot > 0 && dot + 1 < host.length() else {
      return None
    }
    Link::new("https://\{text}")
  } else if small.find("://") is Some(end) && end > 0 {
    // What comes behind it starts with a letter, a digit or the `[` of a number.
    guard small.get(end + 3) is Some(unit) &&
      (is_word(unit.to_int()) || unit == '[' || unit > 0x7F) else {
      return None
    }
    Link::new(text).filter(link => link.is_absolute())
  } else if is_mail(small) {
    Link::new("mailto:\{text}")
  } else if small.has_prefix("mailto:") && is_mail(small[7:]) {
    Link::new(text)
  } else {
    None
  }
}

///|
fn is_mail(text : StringView) -> Bool {
  guard text.find("@") is Some(at) else { return false }
  let host = text[at + 1:]
  at > 0 &&
  text[:at]
  .iter()
  .all(c => c is ('a'..<='z' | '0'..<='9' | '.' | '_' | '%' | '+' | '-')) &&
  host.iter().all(c => c is ('a'..<='z' | '0'..<='9' | '.' | '-')) &&
  !host.has_prefix(".") &&
  !host.has_prefix("-") &&
  host.rev_find(".") is Some(dot) &&
  dot > 0 &&
  dot + 2 < host.length()
}

///|
/// The address that ends right before `end` in a text, and where it starts and ends. Marks of a
/// sentence around it are none of it.
fn address_before(text : String, end : Int32) -> (Link, Int32, Int32)? {
  let unit = (i : Int32) => text.code_unit_at(i).to_int()
  let floor = (end - max_address).max(0)
  let mut from = end
  while from > floor && !is_space(unit(from - 1)) && unit(from - 1) != 0xFFFC {
    from -= 1
  }
  guard from < end && (from == 0 || from > floor) else { return None }
  // Text of a script without spaces goes right up to an address.
  let word = text[from:end].to_lower()
  let start = ["https://", "http://", "www."].fold(init=word.length(), (
    at,
    mark,
  ) => word.find(mark).map_or(at, found => found.min(at)))
  if start is (1..<_) && start < word.length() {
    let before = unit(from + start - 1)
    if is_opening(before) || before is (':' | ',') || before > 0x2E80 {
      from += start
    }
  }
  while from < end && is_opening(unit(from)) {
    from += 1
  }
  let mut to = from
  while to < end && !is_wide_mark(unit(to)) {
    to += 1
  }
  while to > from && is_closing(text[from:to]) {
    to -= 1
  }
  Link::of_address(text[from:to].to_owned()).map(link => (link, from, to))
}

///|
fn is_opening(unit : Int32) -> Bool {
  unit is ('(' | '[' | '{' | '<' | '"' | '\'' | '“' | '‘') ||
  is_wide_mark(unit)
}

///|
/// The marks of a sentence in Chinese and Japanese.
fn is_wide_mark(unit : Int32) -> Bool {
  unit
  is (0x3001..<=0x3002
  | 0x3008..<=0x3011
  | 0xFF01
  | 0xFF08..<=0xFF09
  | 0xFF0C
  | 0xFF1A..<=0xFF1B
  | 0xFF1F)
}

///|
/// Whether the last character is one of the sentence. A bracket is when none in the address opened
/// it.
fn is_closing(address : StringView) -> Bool {
  let count = (c : Char) => address.iter().filter(d => d == c).count()
  match address {
    [.., '.' | ',' | ';' | ':' | '!' | '?' | '"' | '\'' | '>' | '”' | '’'] =>
      true
    [.., ')'] => count(')') > count('(')
    [.., ']'] => count(']') > count('[')
    [.., '}'] => count('}') > count('{')
    _ => false
  }
}
