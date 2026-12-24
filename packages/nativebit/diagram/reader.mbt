///|
/// This is no diagram that the package can show whole.
priv suberror Refused {
  Refused
}

///|
let max_source : Int32 = 50000

///|
let max_label : Int32 = 1000

///|
let max_nodes : Int32 = 500

///|
let max_links : Int32 = 500

///|
let max_groups : Int32 = 200

///|
let max_depth : Int32 = 8

///|
/// Reads the text of a diagram from its start to its end.
priv struct Reader {
  text : Array[Char]
  mut at : Int32
}

///|
/// Whether settings before a chart rename or move its main branch. Every other key says how a
/// chart looks, and Mermaid reads over keys it does not know.
fn moves_branch(settings : StringView) -> Bool {
  settings.contains("mainBranchName") || settings.contains("mainBranchOrder")
}

///|
/// The text without what says nothing about the diagram itself: front matter, directives and
/// comments.
fn Reader::new(source : String) -> Reader raise Refused {
  guard source.length() <= max_source else { raise Refused }
  // Directives may stand anywhere, over several lines.
  let parts = source.split("%%{").to_array()
  for i in 1..<parts.length() {
    guard parts[i].find("}%%") is Some(end) else { raise Refused }
    guard !moves_branch(parts[i][:end]) else { raise Refused }
    parts[i] = parts[i][end + 3:]
  }
  let kept = []
  let mut in_front = false
  for line in parts.join("").split("\n") {
    let line = line.trim(chars=" \t\r\u{FEFF}")
    if line == "---" && (in_front || kept.is_empty()) {
      in_front = !in_front
    } else if in_front {
      guard !moves_branch(line) else { raise Refused }
    } else if !line.has_prefix("%%") && !(line.is_empty() && kept.is_empty()) {
      kept.push(line.to_owned())
    }
  }
  { text: kept.join("\n").to_array(), at: 0, }
}

///|
/// The first stand of `mark` outside a quoted stretch, or -1 where there is none.
fn outside_quotes(text : String, mark : Char) -> Int32 {
  let mut quoted = false
  for i, c in text.to_array() {
    if c == '"' {
      quoted = !quoted
    } else if c == mark && !quoted {
      return i
    }
  }
  -1
}

///|
/// The last stand of `mark` outside a quoted stretch before `end`, or -1.
fn last_outside_quotes(text : String, mark : Char, end : Int32) -> Int32 {
  let mut quoted = false
  let mut found = -1
  let chars = text.to_array()
  for i in 0..<end.min(chars.length()) {
    if chars[i] == '"' {
      quoted = !quoted
    } else if chars[i] == mark && !quoted {
      found = i
    }
  }
  found
}

///|
/// The character so many places on, and NUL after the last.
fn Reader::peek(self : Reader, ahead~ : Int32 = 0) -> Char {
  self.text.get(self.at + ahead).unwrap_or('\u{0}')
}

///|
fn Reader::has(self : Reader, mark : String) -> Bool {
  let mut i = 0
  for c in mark {
    guard self.peek(ahead=i) == c else { return false }
    i += 1
  }
  true
}

///|
fn Reader::take(self : Reader, mark : String) -> Bool {
  let has = self.has(mark)
  if has {
    self.at += mark.char_length()
  }
  has
}

///|
/// Goes on while the characters are such, and answers with them.
fn Reader::run(self : Reader, such : (Char) -> Bool) -> String {
  let start = self.at
  while self.at < self.text.length() && such(self.text[self.at]) {
    self.at += 1
  }
  self.since(start)
}

///|
fn Reader::since(self : Reader, start : Int32) -> String {
  String::from_array(self.text[start:self.at])
}

///|
fn is_blank(c : Char) -> Bool {
  c is (' ' | '\t' | '\u{A0}' | '\u{3000}')
}

///|
fn Reader::blanks(self : Reader) -> Unit {
  self.run(is_blank) |> ignore
}

///|
/// The rest of the statement: to the end of the line, or to a `;` that is not in quotes.
fn Reader::statement(self : Reader) -> String raise Refused {
  let mut quoted = false
  let text = self.run(c => {
    quoted = quoted != (c == '"')
    c != '\n' && (quoted || c != ';')
  })
  guard !quoted else { raise Refused }
  text.trim(chars=" \t").to_owned()
}

///|
/// Whether nothing more of a statement follows.
fn Reader::is_done(self : Reader) -> Bool {
  self.at >= self.text.length() || self.peek() is ('\n' | ';')
}

///|
/// Text up to the first of the marks that close it, and which of them that is. In quotes it may have
/// these marks, too. `Refused` when it is not closed, or when a bare one has marks that Mermaid does
/// not take.
fn Reader::label(
  self : Reader,
  closers : Array[String],
) -> (String, Int32) raise Refused {
  self.run(c => is_blank(c) || c == '\n') |> ignore
  let quoted = if self.take("\"") {
    let text = self.run(c => c != '"')
    guard self.take("\"") else { raise Refused }
    text
  } else {
    ""
  }
  let start = self.at
  while self.at < self.text.length() {
    for i, closer in closers {
      let end = self.at
      if self.take(closer) {
        let bare = String::from_array(self.text[start:end])
        return (clean(quoted + bare), i)
      }
    }
    guard !(self.peek() is ('[' | ']' | '(' | ')' | '{' | '}' | '|' | '"')) else {
      raise Refused
    }
    self.at += 1
  }
  raise Refused
}

///|
/// Reads over what `accTitle` or `accDescr` says. The answer is no where nothing of the kind follows.
fn Reader::skip_told(self : Reader, brace~ : Bool) -> Bool {
  self.blanks()
  if brace && self.take("{") {
    self.run(c => c != '}') |> ignore
    self.take("}") |> ignore
    return true
  }
  let told = self.peek() == ':'
  if told {
    self.run(c => c != '\n') |> ignore
  }
  told
}

///|
/// A label without the quotes around it.
fn bare(text : StringView) -> String raise Refused {
  match text.trim() {
    ['"', .. inner, '"'] => clean(inner)
    text => clean(text)
  }
}

///|
/// What a label says: its entities and line breaks as characters, and no styles. A `plain` one has
/// none: there, only `<br>` and entities mean anything. `Refused` for an entity that is not known.
fn clean(text : StringView, plain~ : Bool = false) -> String raise Refused {
  let mut text = text.trim(chars=" \n\t")
  if !plain && text is ['`', .. inner, '`'] {
    guard inner.length() <= max_label else { raise Refused }
    let lines = inner
      .split("\n")
      .map(s => {
        match @markdown.parse(s.to_owned()).blocks {
          [Paragraph(spans)] => @markdown.plain_text(spans)
          _ => s.to_owned()
        }
      })
    text = lines.join("\n")[:]
  }
  let r : Reader = { text: text.to_array(), at: 0, }
  let out = StringBuilder()
  while r.at < r.text.length() {
    let start = r.at
    let c = r.peek()
    r.at += 1
    if !plain && c == '\\' && r.take("n") {
      out.write_char('\n')
      continue
    }
    if c == '<' {
      r.take("/") |> ignore
      let name = r.run(c => c.is_ascii_alphabetic()).to_lower()
      let rest = r.run(c => c != '>' && c != '<')
      if r.take(">") && (rest is ("" | "/") || rest.has_prefix(" ")) {
        if name == "br" {
          out.write_char('\n')
          continue
        }
        if !plain && tags.contains(name) {
          continue
        }
      }
    }
    if c is ('&' | '#') {
      r.take("#") |> ignore
      let name = r.run(c => {
        c.is_ascii_alphabetic() || c.is_ascii_digit() || c == '_'
      })
      if name != "" && r.take(";") {
        guard entity(name) is Some(c) else { raise Refused }
        out.write_char(c)
        continue
      }
    }
    r.at = start + 1
    out.write_char(c)
  }
  let lines = out.to_string().split("\n").map(line => line.trim(chars=" \t"))
  lines.join("\n").trim(chars="\n").to_owned()
}

///|
/// The tags that only change how a text looks.
let tags : Array[String] = [
  "b", "i", "u", "s", "em", "strong", "small", "code", "sub", "sup", "span", "div",
  "p", "font", "center",
]

///|
fn entity(name : String) -> Char? {
  match name {
    "lt" => Some('<')
    "gt" => Some('>')
    "amp" => Some('&')
    "quot" => Some('"')
    "apos" => Some('\'')
    "nbsp" => Some(' ')
    "le" => Some('≤')
    "ge" => Some('≥')
    "infin" => Some('∞')
    _ => {
      let mut code = 0
      for c in name {
        guard c.is_ascii_digit() && code < 0x10FFFF else { return None }
        code = code * 10 + (c.to_int() - 48)
      }
      if code >= 32 {
        code.to_char()
      } else {
        None
      }
    }
  }
}
