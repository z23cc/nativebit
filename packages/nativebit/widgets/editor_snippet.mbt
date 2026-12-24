///|
priv struct Stop {
  id : Int32
  mut a : Int32
  mut b : Int32
}

///|
priv struct Snippet {
  stops : Array[Stop]
  order : Array[Int32]
  mut index : Int32
}

///|
// Nested defaults contribute text to the enclosing placeholder. First option
// wins in a choice. Variables have no environment here and use their fallback.
fn parse_snippet(s : String, base : Int32) -> (String, Array[Stop])? {
  let stops = []
  let values = Map([])
  let mut i = 0
  let take = (c : UInt16) => {
    if s.get(i) != Some(c) {
      return false
    }
    i += 1
    true
  }
  fn read(depth : Int32, choice : Bool) -> String? {
    guard depth < 32 else { return None }
    let out = StringBuilder()
    let mut pos = base
    let mut skip = false
    while i < s.length() {
      guard pos - base <= 1000000 else { return None }
      if (choice && s[i] == '|') || (!choice && depth > 0 && s[i] == '}') {
        break
      }
      if choice && take(',') {
        skip = true
        continue
      }
      if !choice && take('$') {
        let brace = take('{')
        let start = i
        let numeric = i < s.length() && ascii_digit(s[i])
        let mut id = 0
        while i < s.length() &&
              (if numeric { ascii_digit(s[i]) } else { assist_word_unit(s[i]) }) {
          guard id < 100000000 else { return None }
          id = id * 10 + (if numeric { s[i].to_int() - 48 } else { 0 })
          i += 1
        }
        guard i > start else { return None }
        let list = brace && take('|')
        if list || (brace && take(':')) {
          guard read(depth + 1, list) is Some(value) && (!list || take('|')) else {
            return None
          }
          if numeric {
            if !values.contains(id) {
              values[id] = value
            }
          } else {
            out.write_string(value)
            pos += value.length()
          }
        }
        guard !brace || take('}') else { return None }
        if numeric {
          let value = values.get(id).unwrap_or("")
          if depth == 0 {
            stops.push({ id, a: pos, b: pos + value.length(), })
          }
          out.write_string(value)
          pos += value.length()
        }
      } else {
        if s[i] == '\\' &&
          i + 1 < s.length() &&
          (
            s[i + 1] is ('$' | '}' | '\\') ||
            (choice && s[i + 1] is (',' | '|'))
          ) {
          i += 1
        }
        let end = @engine.next_code_point(s, i)
        if !skip {
          out.write_view(s[i:end])
          pos += end - i
        }
        i = end
      }
    }
    guard pos - base <= 1000000 else { return None }
    Some(out.to_string())
  }
  // An identifier can be mirrored before the occurrence that gives its default.
  guard read(0, false) is Some(first) else { return None }
  let text = if values.is_empty() {
    first
  } else {
    stops.clear()
    i = 0
    guard read(0, false) is Some(expanded) else { return None }
    expanded
  }
  let end = base + text.length()
  if !stops.any(t => t.id == 0) {
    stops.push({ id: 0, a: end, b: end, })
  }
  Some((text, stops))
}

///|
fn EditorAssist::end_snippet(self : EditorAssist) -> Unit {
  self.snippet = None
  self.editor.clear_secondary_selections() |> ignore
}

///|
fn EditorAssist::snippet_tab(self : EditorAssist, key : UInt32) -> Bool {
  guard self.snippet is Some(s) &&
    (key == @engine.sel_insert_tab || key == @engine.sel_insert_backtab) else {
    return false
  }
  s.index = (s.index + (if key == @engine.sel_insert_tab { 1 } else { -1 })).max(
    0,
  )
  let id = s.order[s.index]
  let ranges = s.stops.filter_map(t => {
    if t.id == id {
      Some((t.a, t.b))
    } else {
      None
    }
  })
  if id == 0 {
    self.snippet = None
  }
  self.editor.set_selections(ranges) |> ignore
  true
}

///|
fn Snippet::shift(self : Snippet, lo : Int32, hi : Int32, end : Int32) -> Bool {
  let id = self.order[self.index]
  guard self.stops.search_by(t => t.id == id && t.a <= lo && hi <= t.b)
    is Some(index) else {
    return false
  }
  self.stops[index].b += end - hi
  for j in (index + 1)..<self.stops.length() {
    self.stops[j].a += end - hi
    self.stops[j].b += end - hi
  }
  true
}

///|
/// All ranges refer to committed UTF-16 source before the edit.
/// Expand LSP placeholders in the primary text only.
pub fn EditorAssist::insert_completion(
  self : EditorAssist,
  text : String,
  range~ : (Int32, Int32) = self.editor.selection_range(),
  snippet~ : Bool = false,
  additional~ : Array[(Int32, Int32, String)] = [],
) -> Bool {
  let ed = self.editor
  guard !self.scope.is_disposed() &&
    !ed.is_composing() &&
    !ed.driver.graph().is_write_gate_closed() else {
    return false
  }
  ed.resync() |> ignore
  let all = additional + [(range.0, range.1, text)]
  all.sort_by((a, b) => a.0.compare(b.0))
  let mut start = range.0
  let mut last = -1
  let mut index = 0
  for i, (a, b, value) in all {
    guard a >= last && a <= b && ed.known.get_view(start=a, end=b) is Some(_) else {
      return false
    }
    last = b.max(a + 1)
    if a < range.0 {
      start += value.length() - (b - a)
    }
    if a == range.0 {
      index = i
    }
  }
  let (insert, stops) = if snippet {
    guard parse_snippet(text, start) is Some(parsed) else { return false }
    parsed
  } else {
    (text, [])
  }
  let ranges = all.map(t => (t.0, t.1))
  ranges.insert(0, ranges.remove(index))
  let inserts = all.map(t => t.2)
  inserts[index] = insert
  guard ed.apply_ranges(ed.selections(), ranges, "", replacements=inserts) else {
    return false
  }
  self.snippet = None
  if snippet {
    let order = []
    for t in stops {
      if t.id > 0 && !order.contains(t.id) {
        order.push(t.id)
      }
    }
    order.sort()
    order.push(0)
    self.snippet = Some({ stops, order, index: -1, })
    self.snippet_tab(@engine.sel_insert_tab) |> ignore
  }
  true
}
