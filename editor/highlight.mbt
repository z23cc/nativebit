///|
fn ascii_digit(c : UInt16) -> Bool {
  c >= 0x30 && c <= 0x39
}

///|
fn identifier_unit(c : UInt16) -> Bool {
  (c >= 0x41 && c <= 0x5A) || (c >= 0x61 && c <= 0x7A) || c == 0x5F || c >= 0x80
}

///|
fn syntax_spans(text : String, language : Language) -> Array[@engine.TextSpan] {
  let spans = []
  guard language is MoonBit else { return spans }
  let keyword = @nb.Color::rgb(194, 160, 249)
  let literal = @nb.Color::rgb(157, 219, 161)
  let comment = @nb.Color::rgb(145, 163, 181)
  let number = @nb.Color::rgb(246, 181, 130)
  let n = text.length()
  for start = 0; start < n; {
    let c = text[start]
    let mut end = start + 1
    let color = if c == 0x2F && end < n && text[end] == 0x2F {
      while end < n && text[end] != 0x0A {
        end += 1
      }
      Some(comment)
    } else if c == 0x22 || c == 0x27 {
      while end < n && text[end] != 0x0A {
        let next = text[end]
        end += 1
        if next == c {
          break
        }
        if next == 0x5C && end < n && text[end] != 0x0A {
          end += 1
        }
      }
      Some(literal)
    } else if (c == 0x23 || c == 0x24) && end < n && text[end] == 0x7C {
      while end < n && text[end] != 0x0A {
        end += 1
      }
      Some(literal)
    } else if ascii_digit(c) {
      while end < n && (identifier_unit(text[end]) || ascii_digit(text[end])) {
        end += 1
      }
      Some(number)
    } else if identifier_unit(c) {
      while end < n && (identifier_unit(text[end]) || ascii_digit(text[end])) {
        end += 1
      }
      match text[start:end] {
        "as"
        | "async"
        | "break"
        | "catch"
        | "const"
        | "continue"
        | "derive"
        | "else"
        | "enum"
        | "extern"
        | "fn"
        | "for"
        | "guard"
        | "if"
        | "impl"
        | "in"
        | "is"
        | "let"
        | "loop"
        | "match"
        | "mut"
        | "priv"
        | "pub"
        | "raise"
        | "return"
        | "struct"
        | "suberror"
        | "test"
        | "trait"
        | "try"
        | "type"
        | "while"
        | "with" => Some(keyword)
        "false" | "true" => Some(literal)
        _ => None
      }
    } else {
      None
    }
    if color is Some(color) {
      spans.push({ start, end, color, })
    }
    continue end
  }
  spans
}

///|
fn State::display_spans(self : State) -> Array[@engine.TextSpan] {
  if self.edit.has_marked() {
    return []
  }
  if self.matches.is_empty() {
    return self.syntax
  }
  let result = []
  let query_len = self.query.committed_text().length()
  let (start, finish) = self.edit.selection_range()
  let mut syntax_index = 0
  let mut covered = 0
  for at in self.matches {
    while syntax_index < self.syntax.length() {
      let span = self.syntax[syntax_index]
      if span.start >= at {
        break
      }
      let left = span.start.max(covered)
      let right = span.end.min(at)
      if left < right {
        result.push({ ..span, start: left, end: right, })
      }
      if span.end > at {
        break
      }
      syntax_index += 1
    }
    let end = at + query_len
    let color = if at == start && end == finish {
      @nb.Color::rgb(255, 220, 123)
    } else {
      @nb.Color::rgb(128, 217, 232)
    }
    result.push({ start: at, end, color, })
    covered = end
  }
  for index in syntax_index..<self.syntax.length() {
    let span = self.syntax[index]
    if span.end > covered {
      result.push({ ..span, start: span.start.max(covered), })
    }
  }
  result
}
