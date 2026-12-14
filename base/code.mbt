///|
priv enum Ink {
  Key
  Quoted
  Numeric
  Literal
  Hit
}

///|
priv struct Token {
  start : Int32
  end : Int32
  ink : Ink
}

///|
/// A document owns UTF-16 token offsets, independent of palette and wrapping.
pub struct CodeDocument {
  text : String
  priv tokens : Array[Token]
}

///|
fn is_digit(unit : UInt16) -> Bool {
  unit >= '0' && unit <= '9'
}

///|
/// Lex incomplete drafts too. Validation is left to the JSON parser.
pub fn CodeDocument::json(text : String) -> CodeDocument {
  let tokens : Array[Token] = []
  let n = text.length()
  let mut i = 0
  while i < n {
    let start = i
    let ch = text[i]
    i += 1
    if ch == '"' {
      while i < n && text[i] != '\n' && text[i] != '\r' {
        let c = text[i]
        i += 1
        if c == '"' {
          break
        }
        if c == '\\' && i < n {
          i += 1
        }
      }
      let mut next = i
      while next < n &&
            (
              text[next] == ' ' ||
              text[next] == '\t' ||
              text[next] == '\n' ||
              text[next] == '\r'
            ) {
        next += 1
      }
      tokens.push({
        start,
        end: i,
        ink: if next < n && text[next] == ':' {
          Key
        } else {
          Quoted
        },
      })
    } else if ch == '-' || is_digit(ch) {
      while i < n &&
            (
              is_digit(text[i]) ||
              text[i] == '-' ||
              text[i] == '+' ||
              text[i] == 'e' ||
              text[i] == 'E' ||
              text[i] == '.'
            ) {
        i += 1
      }
      tokens.push({ start, end: i, ink: Numeric, })
    } else if ch >= 'a' && ch <= 'z' {
      while i < n && text[i] >= 'a' && text[i] <= 'z' {
        i += 1
      }
      match text[start:i] {
        "true" | "false" | "null" =>
          tokens.push({ start, end: i, ink: Literal, })
        _ => ()
      }
    }
  }
  { text, tokens, }
}

///|
pub fn CodeDocument::plain(text : String) -> CodeDocument {
  { text, tokens: [], }
}

///|
fn Ink::color(self : Ink, t : Theme) -> @nb.Color {
  let dark = t.bg_surface.g() < 128
  match self {
    Key =>
      if dark {
        @nb.Color::rgb(142, 196, 255)
      } else {
        @nb.Color::rgb(33, 81, 160)
      }
    Quoted => t.accent
    Numeric =>
      if dark {
        @nb.Color::rgb(255, 190, 118)
      } else {
        @nb.Color::rgb(157, 66, 5)
      }
    Literal =>
      if dark {
        @nb.Color::rgb(210, 169, 255)
      } else {
        @nb.Color::rgb(116, 53, 171)
      }
    Hit =>
      if dark {
        @nb.Color::rgb(255, 203, 101)
      } else {
        @nb.Color::rgb(178, 52, 1)
      }
  }
}

///|
fn spans_in(
  tokens : Array[Token],
  start : Int32,
  end : Int32,
  theme : Theme,
) -> Array[@engine.TextSpan] {
  let mut lo = 0
  let mut hi = tokens.length()
  while lo < hi {
    let mid = (lo + hi) / 2
    if tokens[mid].end <= start {
      lo = mid + 1
    } else {
      hi = mid
    }
  }
  let result : Array[@engine.TextSpan] = []
  for i = lo; i < tokens.length() && tokens[i].start < end; i = i + 1 {
    let token = tokens[i]
    result.push({
      start: token.start.max(start) - start,
      end: token.end.min(end) - start,
      color: token.ink.color(theme),
    })
  }
  result
}

///|
/// Use with text_input_view(code=...) on the same text, including marked text.
pub fn CodeDocument::spans(
  self : CodeDocument,
  theme : Theme,
) -> Array[@engine.TextSpan] {
  spans_in(self.tokens, 0, self.text.length(), theme)
}

///|
/// One visible row. The line number counts hard breaks only.
pub struct CodeRow {
  text : String
  number : Int32
  continuation : Bool
  priv start : Int32
  priv tokens : Array[Token]
}

///|
pub fn CodeRow::spans(self : CodeRow, theme : Theme) -> Array[@engine.TextSpan] {
  spans_in(self.tokens, self.start, self.start + self.text.length(), theme)
}

///|
/// Wrap by approximate display cells. With a nonempty literal query, keep only
/// matching fragments and color each match, including both sides of a soft break.
/// The second result counts non-overlapping occurrences, not rendered fragments.
pub fn CodeDocument::rows(
  self : CodeDocument,
  columns : Int32,
  query~ : String = "",
) -> (Array[CodeRow], Int32) {
  let text = self.text
  let search = !query.is_empty()
  let hits : Array[Token] = []
  let out : Array[CodeRow] = []
  let mut offset = 0
  let mut number = 1
  let mut first = 0
  let width = columns.max(1)
  for part in text.split("\n") {
    let line = part.trim_end(chars="\r")
    if search {
      let mut pos = 0
      while pos < line.length() {
        guard line[pos:].find(query) is Some(delta) else { break }
        let start = offset + pos + delta
        pos += delta + query.length()
        hits.push({ start, end: offset + pos, ink: Hit, })
      }
    }
    let end = offset + line.length()
    let mut cursor = offset
    while cursor < end || cursor == offset {
      let start = cursor
      let mut count = 0
      while cursor < end {
        let ch = text[cursor]
        let cells = if ch == '\t' { 8 } else if ch > 127 { 2 } else { 1 }
        if cursor > start && count + cells > width {
          break
        }
        count += cells
        cursor += if ch.is_leading_surrogate() &&
          cursor + 1 < end &&
          text[cursor + 1].is_trailing_surrogate() {
          2
        } else {
          1
        }
      }
      while first < hits.length() && hits[first].end <= start {
        first += 1
      }
      if !search || (first < hits.length() && hits[first].start < cursor) {
        out.push({
          text: text[start:cursor].to_owned(),
          number,
          continuation: start > offset,
          start,
          tokens: if search {
            hits
          } else {
            self.tokens
          },
        })
      }
      if cursor >= end {
        break
      }
    }
    offset += part.length() + 1
    number += 1
  }
  (out, hits.length())
}

///|
/// Return a one-based line and Unicode scalar column at a UTF-16 caret offset.
pub fn code_position(text : String, offset : Int32) -> (Int32, Int32) {
  let end = offset.clamp(min=0, max=text.length())
  let mut line = 1
  let mut start = 0
  for i in 0..<end {
    if text[i] == '\n' {
      line += 1
      start = i + 1
    }
  }
  (line, text.char_length(start~, end~) + 1)
}
