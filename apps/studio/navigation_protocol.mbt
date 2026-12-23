///|
fn uri_hex(b : Byte) -> Int32? {
  match b {
    b'0'..<=b'9' => Some(b.to_int() - 48)
    b'A'..<=b'F' => Some(b.to_int() - 55)
    b'a'..<=b'f' => Some(b.to_int() - 87)
    _ => None
  }
}

///|
fn definition_path(root : String, uri : String) -> String? {
  guard root.has_prefix("/") &&
    uri.strip_prefix("file://") is Some(path) &&
    path.has_prefix("/") else {
    return None
  }
  let raw = @utf8.encode(path)
  let bytes : Array[Byte] = []
  let mut i = 0
  while i < raw.length() {
    let b = raw[i]
    if b == b'%' {
      guard raw.length() - i >= 3 &&
        uri_hex(raw[i + 1]) is Some(hi) &&
        uri_hex(raw[i + 2]) is Some(lo) else {
        return None
      }
      let decoded = (hi * 16 + lo).to_byte()
      // An escape may never introduce a new path component.
      guard decoded != b'/' else { return None }
      bytes.push(decoded)
      i += 3
    } else {
      guard b != b'?' && b != b'#' && b != b' ' else { return None }
      bytes.push(b)
      i += 1
    }
  }
  let absolute = @utf8.decode(Bytes::from_array(bytes)) catch {
    _ => return None
  }
  for c in absolute {
    if c < ' ' || c == '\\' || c == '\u007f' {
      return None
    }
  }
  for part in absolute[1:].split("/") {
    if part == "" || part == "." || part == ".." {
      return None
    }
  }
  let prefix = root.trim_end(chars="/").to_owned() + "/"
  guard absolute.strip_prefix(prefix[:]) is Some(relative) &&
    relative.has_suffix(".mbt") else {
    return None
  }
  Some(relative.to_owned())
}

///|
fn navigation_position(pos : Json) -> (Int32, Int32)? {
  guard pos is { "line": Number(l, ..), "character": Number(c, ..), .. } &&
    l >= 0 &&
    l <= 2147483647.0 &&
    l.floor() == l &&
    c >= 0 &&
    c <= 2147483647.0 &&
    c.floor() == c else {
    return None
  }
  Some((l.to_int(), c.to_int()))
}

///|
fn navigation_span(range : Json) -> ((Int32, Int32), (Int32, Int32))? {
  guard range is { "start": start, "end": end, .. } &&
    navigation_position(start) is Some(a) &&
    navigation_position(end) is Some(b) &&
    a < b else {
    return None
  }
  Some((a, b))
}

///|
fn definition_location(root : String, result : Json) -> (String, Json)? {
  let location = match result {
    Array(items) => {
      guard items.length() == 1 else { return None }
      items[0]
    }
    item => item
  }
  let (uri, range) = match location {
    { "uri": String(uri), "range": range, .. }
    | { "targetUri": String(uri), "targetSelectionRange": range, .. } =>
      (uri, range)
    _ => return None
  }
  guard definition_path(root, uri) is Some(path) &&
    navigation_span(range) is Some(_) else {
    return None
  }
  Some((path, range))
}

///|
fn definition_range(source : String, range : Json) -> (Int32, Int32)? {
  guard navigation_span(range) is Some((a, b)) else { return None }
  let mut line = 0
  let mut start = 0
  let mut left = 0
  while start <= source.length() {
    let mut end = start
    while end < source.length() && source[end] != '\r' && source[end] != '\n' {
      end += 1
    }
    if line == a.0 {
      guard a.1 <= end - start else { return None }
      left = start + a.1
    }
    if line == b.0 {
      guard b.1 <= end - start &&
        source.get_view(start=left, end=start + b.1) is Some(_) else {
        return None
      }
      return Some((left, start + b.1))
    }
    if end == source.length() {
      break
    }
    start = end + 1
    if source[end] == '\r' && start < source.length() && source[start] == '\n' {
      start += 1
    }
    line += 1
  }
  None
}

///|
fn hover_line(value : String) -> String? {
  for raw in value.split("\n") {
    let line = raw.trim()
    if line.is_empty() || line.has_prefix("```") || line.has_prefix("~~~") {
      continue
    }
    let out = StringBuilder()
    let mut size = 0
    let mut space = false
    for c in line.trim(chars="`").trim() {
      if c.is_whitespace() || c < ' ' {
        space = size > 0
        continue
      }
      let width = if c.to_int() > 0xffff { 2 } else { 1 }
      if size + width + (if space { 1 } else { 0 }) > 160 {
        break
      }
      if space {
        out.write_char(' ')
        size += 1
        space = false
      }
      out.write_char(c)
      size += width
    }
    if size > 0 {
      return Some(out.to_string())
    }
  }
  None
}

///|
fn marked_line(item : Json) -> String? {
  match item {
    String(value) | { "language": String(_), "value": String(value), .. } =>
      hover_line(value)
    _ => None
  }
}

///|
fn symbol_info(result : Json) -> String? {
  guard result is { "contents": contents, .. } else { return None }
  match contents {
    { "kind": "markdown" | "plaintext", "value": String(value), .. } =>
      hover_line(value)
    Array(items) => {
      for item in items {
        if marked_line(item) is Some(line) {
          return Some(line)
        }
      }
      None
    }
    item => marked_line(item)
  }
}

///|
/// Locations carry no file version. Check both word boundaries before trusting
/// a cached cross-file range, including a caret just past the reference.
fn matches_reference(
  source : String,
  offset : Int32,
  target : String,
  selection : (Int32, Int32),
) -> Bool {
  let (start, end) = selection
  guard start < end && @engine.word_range_at(target, start) == selection else {
    return false
  }
  let symbol = target.get_view(start~, end~)
  fn matches(at : Int32) -> Bool {
    let (left, right) = @engine.word_range_at(source, at)
    source.get_view(start=left, end=right) == symbol
  }
  matches(offset) || (offset > 0 && matches(offset - 1))
}
