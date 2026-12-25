///|
/// The code unit at `i`, or -1 outside the text.
fn at(s : String, i : Int32) -> Int32 {
  if i >= 0 && i < s.length() {
    s.code_unit_at(i).to_int()
  } else {
    -1
  }
}

///|
fn slice(s : String, start : Int32, end : Int32) -> String {
  if start >= end {
    ""
  } else {
    s[start:end].to_owned()
  }
}

///|
/// The code point that starts at `i`, or -1 at the end.
fn point_at(s : String, i : Int32) -> Int32 {
  let c = at(s, i)
  if c >= 0xD800 && c < 0xDC00 {
    let d = at(s, i + 1)
    if d >= 0xDC00 && d < 0xE000 {
      return 0x10000 + ((c - 0xD800) << 10) + (d - 0xDC00)
    }
  }
  c
}

///|
/// The code point that ends before `i`, or -1 at the start.
fn point_before(s : String, i : Int32) -> Int32 {
  let c = at(s, i - 1)
  if c >= 0xDC00 && c < 0xE000 {
    let p = point_at(s, i - 2)
    if p >= 0x10000 {
      return p
    }
  }
  c
}

///|
fn is_blank(c : Int32) -> Bool {
  c == ' ' || c == '\t'
}

///|
fn is_digit(c : Int32) -> Bool {
  c >= '0' && c <= '9'
}

///|
fn is_letter(c : Int32) -> Bool {
  (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z')
}

///|
fn is_alnum(c : Int32) -> Bool {
  is_letter(c) || is_digit(c)
}

///|
fn is_ascii_punctuation(c : Int32) -> Bool {
  (c >= 33 && c <= 47) ||
  (c >= 58 && c <= 64) ||
  (c >= 91 && c <= 96) ||
  (c >= 123 && c <= 126)
}

///|
/// White space, or an end of the text.
fn is_space(c : Int32) -> Bool {
  c < 0 ||
  c == ' ' ||
  (c >= 9 && c <= 13) ||
  c == 0xA0 ||
  c == 0x1680 ||
  (c >= 0x2000 && c <= 0x200A) ||
  c == 0x2028 ||
  c == 0x2029 ||
  c == 0x202F ||
  c == 0x205F ||
  c == 0x3000
}

///|
/// Letters and punctuation of Chinese, Japanese and Korean, which put no spaces around emphasis.
fn is_cjk(c : Int32) -> Bool {
  (c >= 0x1100 && c <= 0x11FF) ||
  (c >= 0x2E80 && c <= 0xA4CF) ||
  (c >= 0xA960 && c <= 0xA97F) ||
  (c >= 0xAC00 && c <= 0xD7FF) ||
  (c >= 0xF900 && c <= 0xFAFF) ||
  (c >= 0xFE30 && c <= 0xFE4F) ||
  (c >= 0xFF00 && c <= 0xFFEF) ||
  (c >= 0x16FE0 && c <= 0x18DFF) ||
  (c >= 0x1AFF0 && c <= 0x1B2FF) ||
  (c >= 0x1F200 && c <= 0x1F2FF) ||
  (c >= 0x20000 && c <= 0x3FFFD)
}

///|
/// Punctuation and symbols: all of ASCII, and the blocks of Unicode that hold little else.
pub fn is_punctuation(c : Int32) -> Bool {
  is_ascii_punctuation(c) ||
  (c >= 0xA1 && c <= 0xBF && c != 0xAA && c != 0xB5 && c != 0xBA) ||
  c == 0xD7 ||
  c == 0xF7 ||
  (c >= 0x2010 && c <= 0x2027) ||
  (c >= 0x2030 && c <= 0x205E) ||
  (c >= 0x20A0 && c <= 0x20CF) ||
  (c >= 0x2190 && c <= 0x2BFF) ||
  (c >= 0x2E00 && c <= 0x2E7F) ||
  (c >= 0x3001 && c <= 0x3003) ||
  (c >= 0x3008 && c <= 0x3020) ||
  c == 0x30FB ||
  (c >= 0xFE10 && c <= 0xFE6F) ||
  (c >= 0xFF01 && c <= 0xFF0F) ||
  (c >= 0xFF1A && c <= 0xFF20) ||
  (c >= 0xFF3B && c <= 0xFF40) ||
  (c >= 0xFF5B && c <= 0xFF65) ||
  (c >= 0x1F000 && c <= 0x1FAFF)
}

///|
/// Whether `s` has `word`, given in lower case, at `i`.
fn has_word(s : String, i : Int32, word : String) -> Bool {
  guard i + word.length() <= s.length() else { return false }
  for k in 0..<word.length() {
    let c = at(s, i + k)
    let c = if c >= 'A' && c <= 'Z' { c + 32 } else { c }
    if c != at(word, k) {
      return false
    }
  } nobreak {
    true
  }
}

///|
fn entity(name : String) -> String? {
  let c = match name {
    "amp" => 38
    "lt" => 60
    "gt" => 62
    "quot" => 34
    "apos" => 39
    "nbsp" => 0xA0
    "copy" => 0xA9
    "reg" => 0xAE
    "trade" => 0x2122
    "deg" => 0xB0
    "plusmn" => 0xB1
    "micro" => 0xB5
    "para" => 0xB6
    "sect" => 0xA7
    "middot" => 0xB7
    "times" => 0xD7
    "divide" => 0xF7
    "cent" => 0xA2
    "pound" => 0xA3
    "yen" => 0xA5
    "euro" => 0x20AC
    "laquo" => 0xAB
    "raquo" => 0xBB
    "ndash" => 0x2013
    "mdash" => 0x2014
    "lsquo" => 0x2018
    "rsquo" => 0x2019
    "ldquo" => 0x201C
    "rdquo" => 0x201D
    "bull" => 0x2022
    "hellip" => 0x2026
    "larr" => 0x2190
    "uarr" => 0x2191
    "rarr" => 0x2192
    "darr" => 0x2193
    "harr" => 0x2194
    "rArr" => 0x21D2
    "ne" => 0x2260
    "le" => 0x2264
    "ge" => 0x2265
    "asymp" => 0x2248
    "infin" => 0x221E
    "minus" => 0x2212
    "radic" => 0x221A
    "sum" => 0x2211
    "frac12" => 0xBD
    "frac14" => 0xBC
    "frac34" => 0xBE
    "ouml" => 0xF6
    "auml" => 0xE4
    "uuml" => 0xFC
    "Ouml" => 0xD6
    "Auml" => 0xC4
    "Uuml" => 0xDC
    "szlig" => 0xDF
    "eacute" => 0xE9
    "egrave" => 0xE8
    "ensp" => 0x2002
    "emsp" => 0x2003
    "thinsp" => 0x2009
    "zwj" => 0x200D
    "zwnj" => 0x200C
    "shy" => 0xAD
    _ => return None
  }
  Some(c.unsafe_to_char().to_string())
}

///|
/// The text of the character reference at `i`, where an `&` is, and the offset after it.
fn read_entity(s : String, i : Int32) -> (String, Int32)? {
  let mut p = i + 1
  if at(s, p) == '#' {
    p += 1
    let hex = at(s, p) == 'x' || at(s, p) == 'X'
    if hex {
      p += 1
    }
    let start = p
    let mut n = 0
    while p - start < (if hex { 6 } else { 7 }) {
      let c = at(s, p)
      let digit = if is_digit(c) {
        c - 48
      } else if hex && c >= 'a' && c <= 'f' {
        c - 87
      } else if hex && c >= 'A' && c <= 'F' {
        c - 55
      } else {
        break
      }
      n = n * (if hex { 16 } else { 10 }) + digit
      p += 1
    }
    guard p > start && at(s, p) == ';' else { return None }
    let valid = n > 0 && n <= 0x10FFFF && !(n >= 0xD800 && n <= 0xDFFF)
    let c = if valid { n } else { 0xFFFD }
    return Some((c.unsafe_to_char().to_string(), p + 1))
  }
  while p - i <= 8 && is_alnum(at(s, p)) {
    p += 1
  }
  guard p > i + 1 && at(s, p) == ';' else { return None }
  match entity(slice(s, i + 1, p)) {
    Some(text) => Some((text, p + 1))
    None => None
  }
}

///|
/// `s` with its backslash escapes and character references read.
fn unescape(s : String) -> String {
  guard s.contains("\\") || s.contains("&") else { return s }
  let out = StringBuilder()
  let mut from = 0
  let mut i = 0
  while i < s.length() {
    let c = at(s, i)
    if c == '\\' && is_ascii_punctuation(at(s, i + 1)) {
      out.write_string(slice(s, from, i))
      from = i + 1
      i += 2
    } else if c == '&' && read_entity(s, i) is Some((text, next)) {
      out.write_string(slice(s, from, i))
      out.write_string(text)
      from = next
      i = next
    } else {
      i += 1
    }
  }
  out.write_string(slice(s, from, s.length()))
  out.to_string()
}
