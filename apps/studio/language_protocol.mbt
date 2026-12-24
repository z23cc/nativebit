///|
fn lsp_uri(path : String) -> String {
  let out = StringBuilder()
  out.write_string("file://")
  for b in @utf8.encode(path) {
    match b {
      b'A'..<=b'Z'
      | b'a'..<=b'z'
      | b'0'..<=b'9'
      | b'-'
      | b'_'
      | b'.'
      | b'~'
      | b'/' => out.write_char(b.to_int().unsafe_to_char())
      _ => {
        out.write_char('%')
        for digit in [b.to_int() >> 4, b.to_int() & 15] {
          out.write_char(
            (digit + (if digit < 10 { 48 } else { 55 })).unsafe_to_char(),
          )
        }
      }
    }
  }
  out.to_string()
}

///|
fn lsp_position(
  source : String,
  offset : Int32,
  scalars~ : Bool = false,
) -> Json {
  let mut line = 0
  let mut start = 0
  for i in 0..<offset.clamp(min=0, max=source.length()) {
    if source[i] == '\n' {
      line += 1
      start = i + 1
    }
  }
  {
    "line": Json::number(line.to_double()),
    "character": Json::number(
      (if scalars {
        source[start:offset].char_length()
      } else {
        offset - start
      }).to_double(),
    ),
  }
}

///|
fn lsp_line_starts(source : String) -> Array[Int32] {
  let starts = [0]
  for i in 0..<source.length() {
    if source[i] == '\n' {
      starts.push(i + 1)
    }
  }
  starts
}

///|
/// Convert wire columns once, before range validation and preview. An endpoint
/// may be at the line's end, where there is no nth character to look up.
fn editor_range(
  source : String,
  starts : Array[Int32],
  range : Json,
  scalars : Bool,
) -> Json? {
  if !scalars {
    return Some(range)
  }
  fn convert(pos : Json) -> Json? {
    guard navigation_position(pos) is Some((line, column)) &&
      starts.get(line) is Some(start) else {
      return None
    }
    let mut end = if line + 1 < starts.length() {
      starts[line + 1] - 1
    } else {
      source.length()
    }
    if end > start && source[end - 1] == '\r' {
      end -= 1
    }
    guard column <= end - start else { return None }
    let mut units = 0
    let mut remaining = column
    for c in source[start:end] {
      if remaining == 0 {
        break
      }
      units += c.utf16_len()
      remaining -= 1
    }
    guard remaining == 0 else { return None }
    Some({
      "line": Json::number(line.to_double()),
      "character": Json::number(units.to_double()),
    })
  }
  guard range is { "start": a, "end": b, .. } &&
    convert(a) is Some(left) &&
    convert(b) is Some(right) else {
    return None
  }
  Some({ "start": left, "end": right })
}

///|
fn lsp_diagnostics(
  source : String,
  items : Json,
  scalars~ : Bool = false,
) -> Array[@widgets.EditorDiagnostic] {
  lsp_issues(source, items, scalars).map(entry => entry.0)
}

///|
fn lsp_offsets(source : String, starts : Array[Int32]) -> (Json) -> Int32? {
  pos => {
    guard navigation_position(pos) is Some((line, column)) &&
      starts.get(line) is Some(start) else {
      return None
    }
    let mut end = if line + 1 < starts.length() {
      starts[line + 1] - 1
    } else {
      source.length()
    }
    if end > start && source[end - 1] == '\r' {
      end -= 1
    }
    guard column <= end - start else { return None }
    let value = start + column
    guard source.get_view(start~, end=value) is Some(_) else { return None }
    Some(value)
  }
}

///|
fn lsp_issues(
  source : String,
  items : Json,
  scalars : Bool,
) -> Array[(@widgets.EditorDiagnostic, Json, Json)] {
  guard items is Array(batch) && !source.is_empty() else { return [] }
  let starts = lsp_line_starts(source)
  let offset = lsp_offsets(source, starts)
  let issues : Array[(@widgets.EditorDiagnostic, Json, Json)] = []
  for item in batch {
    guard item is { "range": wire, "message": String(message), .. } &&
      !message.is_empty() &&
      editor_range(source, starts, wire, scalars) is Some(range) &&
      range is { "start": left, "end": right, .. } &&
      offset(left) is Some(a) &&
      offset(right) is Some(b) &&
      a <= b else {
      continue
    }
    let mut start = a
    let mut end = b
    if a == b {
      if b == source.length() || source[b] == '\n' || source[b] == '\r' {
        guard a > 0 else { continue }
        start -= 1
        if source.get_view(start~, end~) is None {
          start -= 1
        }
      } else {
        end += 1
        if source.get_view(start~, end~) is None {
          end += 1
        }
      }
    }
    let severity : @widgets.DiagnosticSeverity = match item {
      { "severity": 2, .. } => Warning
      { "severity": 3 | 4, .. } => Info
      _ => Error
    }
    issues.push(
      (
        {
          start,
          end,
          severity,
          message: message.replace_all(old="\n", new=" "),
        },
        item,
        range,
      ),
    )
    if issues.length() == 256 {
      break
    }
  }
  issues
}

///|
priv struct Candidate {
  label : String
  text : String
  range : (Int32, Int32)?
  snippet : Bool
  additional : Array[(Int32, Int32, String)]
}

///|
fn lsp_candidates(
  result : Json,
  prefix : String,
  source : String,
) -> Array[Candidate] {
  let items = match result {
    Array(items) => items
    { "itemDefaults": _, .. } => return []
    { "items": Array(items), .. } => items
    _ => return []
  }
  let offset = lsp_offsets(source, lsp_line_starts(source))
  let edit = (item : Json) => {
    guard item is { "range": range, "newText": String(value), .. } &&
      range is { "start": left, "end": right, .. } &&
      offset(left) is Some(a) &&
      offset(right) is Some(b) &&
      a <= b else {
      return None
    }
    Some((a, b, value))
  }
  let found = []
  let seen : Map[String, Bool] = Map([])
  for item in items {
    guard item is { "label": String(label), .. } &&
      !(item is { "command": _, .. }) else {
      continue
    }
    let snippet = item is { "insertTextFormat": 2, .. }
    let (text, range) = match item {
      { "textEdit": raw, .. } => {
        guard edit(raw) is Some((a, b, value)) else { continue }
        (value, Some((a, b)))
      }
      { "insertText": String(s), .. } => (s, None)
      _ => (label, None)
    }
    let name = if snippet || range is Some(_) { label } else { text }
    guard name.has_prefix(prefix[:]) && !seen.contains(name) else { continue }
    let additional = match item {
      { "additionalTextEdits": Array(edits), .. } => {
        let all = edits.filter_map(edit)
        guard all.length() == edits.length() else { continue }
        all
      }
      { "additionalTextEdits": _, .. } => continue
      _ => []
    }
    if name == prefix && range is None && !snippet && additional.is_empty() {
      continue
    }
    seen[name] = true
    found.push({ label: name, text, range, snippet, additional, })
    if found.length() == 128 {
      break
    }
  }
  found
}

///|
fn publish_candidates(
  assist : @widgets.EditorAssist,
  req : @widgets.CompletionRequest,
  result : Json,
) -> Bool {
  let items = lsp_candidates(result, req.prefix, req.source)
  guard !items.is_empty() else { return false }
  assist.publish_completions(req, items.map(t => t.label), accept=(owner, label) => {
    guard items.search_by(item => item.label == label) is Some(i) else {
      return false
    }
    let { text, range, additional, snippet, .. } = items[i]
    owner.insert_completion(
      text,
      range=range.unwrap_or((req.start, req.end)),
      additional~,
      snippet~,
    )
  })
}
