///|
fn ascii_digit(c : UInt16) -> Bool {
  c >= 0x30 && c <= 0x39
}

///|
fn identifier_unit(c : UInt16) -> Bool {
  (c >= 0x41 && c <= 0x5A) || (c >= 0x61 && c <= 0x7A) || c == 0x5F || c >= 0x80
}

///|
priv struct HighlightLine {
  text : StringView
  before : Int32
  after : Int32
  spans : Array[@engine.TextRun]
}

///|
#derive(Eq)
priv struct HighlightResult {
  spans : Array[@engine.TextRun]
  relexed_lines : Int32
}

///|
/// Number of lines lexed on the last highlighting pass over the committed
/// document. Reading this runs any pending pass. Plain text always returns zero.
pub fn CodeEditor::last_relexed_lines(self : CodeEditor) -> Int32 {
  self.highlight().relexed_lines
}

///|
/// Plain fields that never ask for spans can omit the lexer entirely.
fn CodeEditor::highlight(self : CodeEditor) -> HighlightResult {
  if self.syntax is Some(memo) {
    return memo.get()
  }
  let memo = syntax_memo(self.scope, self.source, self.language, self.rules)
  self.syntax = Some(memo)
  memo.get()
}

///|
fn syntax_memo(
  scope : @signal.Scope,
  source : @signal.Memo[String],
  language : CodeLanguage,
  rules : SyntaxRules?,
) -> @signal.Memo[HighlightResult] {
  let mut previous : Array[HighlightLine] = []
  scope.memo(() => {
    guard language is MoonBit || rules is Some(_) else {
      return { spans: [], relexed_lines: 0, }
    }
    let lines = source.get().split("\n").to_array()
    let delta = lines.length() - previous.length()
    let mut suffix = lines.length()
    if delta != 0 {
      while suffix > 0 &&
            suffix > delta &&
            lines[suffix - 1] == previous[suffix - delta - 1].text {
        suffix -= 1
      }
    }
    let next : Array[HighlightLine] = Array(capacity=lines.length())
    let spans : Array[@engine.TextRun] = []
    let mut offset = 0
    let mut relexed_lines = 0
    let mut state = 0
    for i, text in lines {
      let old = if i >= suffix { i - delta } else { i }
      let (tokens, after) = if old < previous.length() &&
        previous[old].before == state &&
        text == previous[old].text {
        (previous[old].spans, previous[old].after)
      } else if text.length() > 8192 {
        ([], state)
      } else {
        relexed_lines += 1
        match rules {
          Some(r) => (r.lex)(text, state)
          None => (highlight_line(text), 0)
        }
      }
      // Keep only views into the new document, even for reused lines.
      next.push({ text, spans: tokens, before: state, after, })
      state = after
      for span in tokens {
        if span.start >= 0 &&
          span.start < span.end &&
          span.end <= text.length() &&
          (
            spans.is_empty() ||
            spans[spans.length() - 1].end <= offset + span.start
          ) {
          spans.push(span.with_range(offset + span.start, offset + span.end))
        }
      }
      offset += text.length() + 1
    }
    previous = next
    { spans, relexed_lines, }
  })
}

///|
fn highlight_line(text : StringView) -> Array[@engine.TextRun] {
  let spans : Array[@engine.TextRun] = []
  let keyword = @nb.Color::rgb(194, 160, 249)
  let literal = @nb.Color::rgb(157, 219, 161)
  let comment = @nb.Color::rgb(145, 163, 181)
  let number = @nb.Color::rgb(246, 181, 130)
  let n = text.length()
  for start = 0; start < n; {
    let c = text[start]
    let mut end = start + 1
    let color = if c == 0x2F && end < n && text[end] == 0x2F {
      end = n
      Some(comment)
    } else if c == 0x22 || c == 0x27 {
      while end < n {
        let next = text[end]
        end += 1
        if next == c {
          break
        }
        if next == 0x5C && end < n {
          end += 1
        }
      }
      Some(literal)
    } else if (c == 0x23 || c == 0x24) && end < n && text[end] == 0x7C {
      end = n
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
      spans.push(@engine.TextRun::colored(start, end, color))
    }
    continue end
  }
  spans
}
