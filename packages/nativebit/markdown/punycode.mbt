///|
/// Punycode (RFC 3492) of one domain label, without the `xn--` prefix.
/// The code points of `s` (surrogate pairs joined).
fn code_points(s : String) -> Array[Int32] {
  let out : Array[Int32] = []
  let mut i = 0
  while i < s.length() {
    let u = s.code_unit_at(i).to_int()
    if u >= 0xD800 && u < 0xDC00 && i + 1 < s.length() {
      let v = s.code_unit_at(i + 1).to_int()
      if v >= 0xDC00 && v < 0xE000 {
        out.push(0x10000 + ((u - 0xD800) << 10) + (v - 0xDC00))
        i += 2
        continue
      }
    }
    out.push(u)
    i += 1
  }
  out
}

///|
fn punycode_encode(label : String) -> String {
  let input = code_points(label)
  let out = StringBuilder()
  let mut basic = 0
  for cp in input {
    if cp < 0x80 {
      out.write_char(cp.unsafe_to_char())
      basic += 1
    }
  }
  if basic > 0 && basic < input.length() {
    out.write_char('-')
  }
  let mut n = 128
  let mut delta = 0
  let mut bias = 72
  let mut handled = basic
  let adapt = (d : Int32, points : Int32, first : Bool) => {
    let mut d = if first { d / 700 } else { d / 2 }
    d += d / points
    let mut k = 0
    while d > 455 {
      d /= 35
      k += 36
    }
    k + 36 * d / (d + 38)
  }
  while handled < input.length() {
    let mut m = 0x7FFFFFFF
    for cp in input {
      if cp >= n && cp < m {
        m = cp
      }
    }
    delta += (m - n) * (handled + 1)
    n = m
    for cp in input {
      if cp < n {
        delta += 1
      } else if cp == n {
        let mut q = delta
        let mut k = 36
        while true {
          let t = if k <= bias {
            1
          } else if k >= bias + 26 {
            26
          } else {
            k - bias
          }
          if q < t {
            break
          }
          let digit = t + (q - t) % (36 - t)
          out.write_char(
            (if digit < 26 {
              'a'.to_int() + digit
            } else {
              '0'.to_int() + digit - 26
            }).unsafe_to_char(),
          )
          q = (q - t) / (36 - t)
          k += 36
        }
        out.write_char(
          (if q < 26 { 'a'.to_int() + q } else { '0'.to_int() + q - 26 }).unsafe_to_char(),
        )
        bias = adapt(delta, handled + 1, handled == basic)
        delta = 0
        handled += 1
      }
    }
    delta += 1
    n += 1
  }
  out.to_string()
}

///|
/// The script class of a letter, for telling whether a host mixes
/// scripts: 1 Latin, 2 Greek, 3 Cyrillic, 4 Hebrew, 5 Arabic, 6 Indic,
/// 7 Han, 8 Japanese kana, 9 Hangul, 10 Armenian or Georgian, 11 Thai,
/// and 0 for anything that is not a letter of these.
fn script_of(cp : Int32) -> Int32 {
  if (cp >= 0x41 && cp <= 0x5A) ||
    (cp >= 0x61 && cp <= 0x7A) ||
    (cp >= 0xC0 && cp <= 0x24F) {
    1
  } else if cp >= 0x370 && cp <= 0x3FF {
    2
  } else if cp >= 0x400 && cp <= 0x4FF {
    3
  } else if cp >= 0x590 && cp <= 0x5FF {
    4
  } else if cp >= 0x600 && cp <= 0x6FF {
    5
  } else if cp >= 0x900 && cp <= 0x97F {
    6
  } else if cp >= 0x4E00 && cp <= 0x9FFF {
    7
  } else if cp >= 0x3040 && cp <= 0x30FF {
    8
  } else if cp >= 0xAC00 && cp <= 0xD7AF {
    9
  } else if (cp >= 0x530 && cp <= 0x58F) || (cp >= 0x10A0 && cp <= 0x10FF) {
    10
  } else if cp >= 0x0E00 && cp <= 0x0E7F {
    11
  } else {
    0
  }
}

///|
/// The host of a link address, and whether it is the whole address.
fn link_host(url : String) -> String? {
  let mark = find_in(url, "//")
  guard mark >= 0 else { return None }
  let after = mark + 2
  let rest = slice(url, after, url.length())
  let mut end = rest.length()
  for i in 0..<rest.length() {
    let c = at(rest, i)
    if c == '/' || c == '?' || c == '#' {
      end = i
      break
    }
  }
  let authority = slice(rest, 0, end)
  let mut at_sign = 0
  for i in 0..<authority.length() {
    if at(authority, i) == '@' {
      at_sign = i + 1
    }
  }
  let host_port = slice(authority, at_sign, authority.length())
  let mut host_end = host_port.length()
  for i in 0..<host_port.length() {
    if at(host_port, i) == ':' {
      host_end = i
      break
    }
  }
  Some(slice(host_port, 0, host_end))
}

///|
/// What hovering a link to `url` should say when its host is an
/// internationalized name whose letters mix scripts: the address as
/// written, with the punycode host after it. `None` when the ordinary
/// address says enough.
pub fn idn_hover(url : String) -> String? {
  let host = match link_host(url) {
    Some(host) => host
    None => return None
  }
  // No name in the DNS is longer, and the encoding is quadratic.
  guard host.length() <= 253 else { return None }
  let mut scripts = 0
  let mut mask = 0
  let mut non_ascii = false
  for cp in code_points(host) {
    if cp >= 0x80 {
      non_ascii = true
    }
    let s = script_of(cp)
    if s > 0 && (mask & (1 << s)) == 0 {
      mask = mask | (1 << s)
      scripts += 1
    }
  }
  guard non_ascii && scripts >= 2 else { return None }
  // The punycode form, label by label.
  let labels = host.split(".")
  let ascii = labels
    .map(part => {
      let label = part.to_owned()
      let mut plain = true
      for cp in code_points(label) {
        if cp >= 0x80 {
          plain = false
        }
      }
      if plain {
        label
      } else {
        "xn--" + punycode_encode(label)
      }
    })
    .join(".")
  Some(url + " (" + ascii + ")")
}

///|
/// The link that the source names once. Without a title of its own it is hovered by its address
/// when `idn_hover` has more to say. This is worked out here and not for each piece of text in
/// the link, because one definition can stand behind 100,000 of them. Such a link has number 0
/// until `Inlines::collect` counts it.
fn found_link(url : String, title~ : String = "") -> Link {
  if title == "" && idn_hover(url) is Some(hover) {
    Link::new(url, title=hover, number=0)
  } else {
    Link::new(url, title~)
  }
}
