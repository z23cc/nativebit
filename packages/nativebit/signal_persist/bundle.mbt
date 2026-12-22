///|
/// The persist bundle text format, shared with the Elm runtime so a bundle
/// written by either frontend reads back in the other: a header with the
/// bundle, app and UI slice versions, one line per scroll anchor with exact
/// IEEE-754 bit patterns, and the escaped app payload.

///|
fn u64_to_hex(v : UInt64) -> String {
  let digits = "0123456789abcdef"
  let sb = StringBuilder()
  for i = 15; i >= 0; i = i - 1 {
    let nib = ((v >> (i * 4)) & 0xFUL).to_int()
    sb.write_char(digits.code_unit_at(nib).to_int().unsafe_to_char())
  }
  sb.to_string()
}

///|
fn parse_u64_hex(s : String) -> UInt64? {
  if s.length() == 0 || s.length() > 16 {
    return None
  }
  let mut acc = 0UL
  for i = 0; i < s.length(); i = i + 1 {
    let c = s.code_unit_at(i).to_int()
    let d = if c >= 48 && c <= 57 {
      c - 48
    } else if c >= 97 && c <= 102 {
      c - 97 + 10
    } else if c >= 65 && c <= 70 {
      c - 65 + 10
    } else {
      return None
    }
    acc = (acc << 4) | d.to_uint64()
  }
  Some(acc)
}

///|
fn parse_i32_dec(s : String) -> Int32? {
  if s.length() == 0 {
    return None
  }
  let mut neg = false
  let mut start = 0
  if s.code_unit_at(0).to_int() == 45 {
    neg = true
    start = 1
    if s.length() == 1 {
      return None
    }
  }
  let mut acc : Int64 = 0L
  for i = start; i < s.length(); i = i + 1 {
    let c = s.code_unit_at(i).to_int()
    if c < 48 || c > 57 {
      return None
    }
    acc = acc * 10L + (c - 48).to_int64()
    if acc > 2147483648L {
      return None
    }
  }
  let signed = if neg { -acc } else { acc }
  if signed < -2147483648L || signed > 2147483647L {
    return None
  }
  Some(signed.to_int())
}

///|
fn escape_payload(s : String) -> String {
  let sb = StringBuilder()
  for i = 0; i < s.length(); i = i + 1 {
    let cu = s.code_unit_at(i).to_int()
    if cu == 92 {
      sb.write_string("\\\\")
    } else if cu == 10 {
      sb.write_string("\\n")
    } else if cu == 13 {
      sb.write_string("\\r")
    } else {
      sb.write_char(cu.unsafe_to_char())
    }
  }
  sb.to_string()
}

///|
fn unescape_payload(s : String) -> String? {
  let sb = StringBuilder()
  let mut i = 0
  while i < s.length() {
    let cu = s.code_unit_at(i).to_int()
    if cu == 92 {
      if i + 1 >= s.length() {
        return None
      }
      let nx = s.code_unit_at(i + 1).to_int()
      if nx == 92 {
        sb.write_char('\\')
      } else if nx == 110 {
        sb.write_char('\n')
      } else if nx == 114 {
        sb.write_char('\r')
      } else {
        return None
      }
      i = i + 2
    } else {
      sb.write_char(cu.unsafe_to_char())
      i = i + 1
    }
  }
  Some(sb.to_string())
}

///|
fn split_lines_lf(s : String) -> Array[String] {
  let out : Array[String] = []
  let mut start = 0
  for i = 0; i < s.length(); i = i + 1 {
    if s.code_unit_at(i).to_int() == 10 {
      out.push(s.unsafe_substring(start~, end=i))
      start = i + 1
    }
  }
  if start <= s.length() {
    out.push(s.unsafe_substring(start~, end=s.length()))
  }
  out
}

///|
fn split_spaces(s : String) -> Array[String] {
  let out : Array[String] = []
  let mut start = 0
  for i = 0; i < s.length(); i = i + 1 {
    if s.code_unit_at(i).to_int() == 32 {
      if i > start {
        out.push(s.unsafe_substring(start~, end=i))
      }
      start = i + 1
    }
  }
  if start < s.length() {
    out.push(s.unsafe_substring(start~, end=s.length()))
  }
  out
}

///|
/// Serialize `(app_version, app_payload, UiPersistSlice)` using lossless IEEE-754 hex bit patterns.
pub fn encode_persist_bundle(
  app_version : Int32,
  app_payload : String,
  ui_slice : @engine.UiPersistSlice,
) -> String {
  let sb = StringBuilder()
  sb.write_string("NBPS 1 ")
  sb.write_string(app_version.to_string())
  sb.write_char(' ')
  sb.write_string(ui_slice.version.to_string())
  sb.write_char(' ')
  sb.write_string(u64_to_hex(ui_slice.focused_key))
  sb.write_char(' ')
  sb.write_string(ui_slice.scrolls.length().to_string())
  sb.write_char('\n')
  for anchor in ui_slice.scrolls {
    match anchor {
      PlainScroll(key, sx_bits, sy_bits) => {
        sb.write_string("P ")
        sb.write_string(u64_to_hex(key))
        sb.write_char(' ')
        sb.write_string(u64_to_hex(sx_bits))
        sb.write_char(' ')
        sb.write_string(u64_to_hex(sy_bits))
        sb.write_char('\n')
      }
      VirtualListAnchor(key, first_row, off_bits, row_h_bits) => {
        sb.write_string("V ")
        sb.write_string(u64_to_hex(key))
        sb.write_char(' ')
        sb.write_string(first_row.to_string())
        sb.write_char(' ')
        sb.write_string(u64_to_hex(off_bits))
        sb.write_char(' ')
        sb.write_string(u64_to_hex(row_h_bits))
        sb.write_char('\n')
      }
    }
  }
  sb.write_string("A ")
  sb.write_string(escape_payload(app_payload))
  sb.to_string()
}

///|
/// Decode a serialized persist bundle; returns `None` on format or version mismatch.
pub fn decode_persist_bundle(
  text : String,
) -> (Int32, String, @engine.UiPersistSlice)? {
  let lines = split_lines_lf(text)
  if lines.length() < 2 {
    return None
  }
  let hdr = split_spaces(lines[0])
  if hdr.length() != 6 || hdr[0] != "NBPS" {
    return None
  }
  let bundle_ver = match parse_i32_dec(hdr[1]) {
    Some(v) => v
    None => return None
  }
  if bundle_ver != 1 {
    return None
  }
  let app_ver = match parse_i32_dec(hdr[2]) {
    Some(v) => v
    None => return None
  }
  let ui_ver = match parse_i32_dec(hdr[3]) {
    Some(v) => v
    None => return None
  }
  if ui_ver != @engine.ui_persist_slice_version {
    return None
  }
  let focused_key = match parse_u64_hex(hdr[4]) {
    Some(k) => k
    None => return None
  }
  let scroll_count = match parse_i32_dec(hdr[5]) {
    Some(n) if n >= 0 => n
    _ => return None
  }
  if lines.length() != scroll_count + 2 {
    return None
  }
  let scrolls : Array[@engine.ScrollAnchor] = []
  for i = 0; i < scroll_count; i = i + 1 {
    let parts = split_spaces(lines[1 + i])
    if parts.is_empty() {
      return None
    }
    if parts[0] == "P" {
      if parts.length() != 4 {
        return None
      }
      match
        (
          parse_u64_hex(parts[1]),
          parse_u64_hex(parts[2]),
          parse_u64_hex(parts[3]),
        ) {
        (Some(k), Some(sx), Some(sy)) => scrolls.push(PlainScroll(k, sx, sy))
        _ => return None
      }
    } else if parts[0] == "V" {
      if parts.length() != 5 {
        return None
      }
      match
        (
          parse_u64_hex(parts[1]),
          parse_i32_dec(parts[2]),
          parse_u64_hex(parts[3]),
          parse_u64_hex(parts[4]),
        ) {
        (Some(k), Some(fr), Some(off), Some(rh)) =>
          scrolls.push(VirtualListAnchor(k, fr, off, rh))
        _ => return None
      }
    } else {
      return None
    }
  }
  let app_line = lines[scroll_count + 1]
  if app_line.length() < 2 ||
    app_line.code_unit_at(0).to_int() != 65 ||
    app_line.code_unit_at(1).to_int() != 32 {
    return None
  }
  let app_raw = app_line.unsafe_substring(start=2, end=app_line.length())
  let app_payload = match unescape_payload(app_raw) {
    Some(s) => s
    None => return None
  }
  Some((app_ver, app_payload, { version: ui_ver, focused_key, scrolls, }))
}
