///|
/// A projection of one immutable source snapshot. Both coordinate spaces use
/// zero-based lines. Only complete lines between paired braces can be hidden.
pub struct FoldMap {
  priv source : String
  priv starts : Array[Int32]
  priv ends : Map[Int32, Int32]
  priv folded : Map[Int32, Bool]
  priv rows : Array[Int32]
  priv inverse : Array[Int32]
}

///|
pub fn FoldMap::new(text : String) -> FoldMap {
  let starts = [0]
  let stack : Array[Int32] = []
  let ends : Map[Int32, Int32] = Map([])
  let mut i = 0
  while i < text.length() {
    let after = assist_skip(text, i)
    if after > i {
      i = after
      continue
    }
    let ch = text[i]
    i += 1
    let line = starts.length() - 1
    if ch == 0x0a {
      starts.push(i)
    } else if ch == 0x7b {
      stack.push(line)
    } else if ch == 0x7d {
      if stack.pop() is Some(open) && line > open + 1 {
        ends[open] = line
      }
    }
  }
  let rows = Array::makei(starts.length(), i => i)
  { source: text, starts, ends, folded: {}, rows, inverse: rows.copy(), }
}

///|
fn FoldMap::project(self : FoldMap) -> Unit {
  self.rows.clear()
  let mut hidden_until = 0
  for i in 0..<self.starts.length() {
    if i < hidden_until {
      self.inverse[i] = -1
    } else {
      self.inverse[i] = self.rows.length()
      self.rows.push(i)
      if self.is_folded(i) {
        hidden_until = self.ends[i]
      }
    }
  }
}

///|
pub fn FoldMap::is_folded(self : FoldMap, line : Int32) -> Bool {
  self.folded.contains(line)
}

///|
pub fn FoldMap::toggle(self : FoldMap, line : Int32) -> Bool {
  guard self.ends.contains(line) else { return false }
  if self.is_folded(line) {
    self.folded.remove(line)
  } else {
    self.folded[line] = true
  }
  self.project()
  true
}

///|
pub fn FoldMap::unfold_all(self : FoldMap) -> Unit {
  self.folded.clear()
  self.project()
}

///|
/// Reveal a source line without expanding unrelated regions.
pub fn FoldMap::reveal(self : FoldMap, line : Int32) -> Unit {
  guard line >= 0 && line < self.starts.length() && self.inverse[line] < 0 else {
    return
  }
  for start in self.folded.keys().to_array() {
    if start < line && line < self.ends[start] {
      self.folded.remove(start)
    }
  }
  self.project()
}

///|
pub fn FoldMap::source_line(self : FoldMap, visible : Int32) -> Int32? {
  self.rows.get(visible)
}

///|
pub fn FoldMap::visible_line(self : FoldMap, line : Int32) -> Int32? {
  if self.inverse.get(line) is Some(i) && i >= 0 {
    Some(i)
  } else {
    None
  }
}

///|
fn FoldMap::line_text(self : FoldMap, line : Int32) -> StringView {
  let end = if self.starts.get(line + 1) is Some(next) {
    if next >= 2 && self.source[next - 2] == 0x0d {
      next - 2
    } else {
      next - 1
    }
  } else {
    self.source.length()
  }
  self.source[self.starts[line]:end]
}

///|
pub fn FoldMap::visible_text(self : FoldMap) -> String {
  let out = StringBuilder()
  for i, line in self.rows {
    if i > 0 {
      let prev = self.rows[i - 1]
      let end = self.starts[prev + 1]
      out.write_view(
        self.source[self.starts[prev] + self.line_text(prev).length():end],
      )
    }
    out.write_view(self.line_text(line))
  }
  out.to_string()
}
