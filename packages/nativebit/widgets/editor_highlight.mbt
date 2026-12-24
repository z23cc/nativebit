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
  let moon = @grammars.moonbit.scanner()
  scope.memo(() => {
    if rules is Some(r) && (r.refresh)(previous.length()) {
      previous = []
    }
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
          None => (token_runs(moon.line(text, 0).0, true), 0)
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
fn token_runs(
  tokens : Array[@grammars.Token],
  dark : Bool,
) -> Array[@engine.TextRun] {
  tokens.map(t => {
    let rgb = @nb.Color::rgb
    let c = match t.kind {
      Keyword => if dark { rgb(194, 160, 249) } else { rgb(110, 44, 158) }
      Literal => if dark { rgb(157, 219, 161) } else { rgb(17, 105, 55) }
      Number => if dark { rgb(246, 181, 130) } else { rgb(145, 60, 13) }
      Comment => if dark { rgb(145, 163, 181) } else { rgb(83, 99, 116) }
      TypeName => if dark { rgb(120, 214, 220) } else { rgb(0, 94, 102) }
      Function => if dark { rgb(141, 192, 255) } else { rgb(24, 78, 160) }
      Property => if dark { rgb(208, 218, 235) } else { rgb(61, 78, 108) }
      Tag => if dark { rgb(255, 160, 184) } else { rgb(159, 31, 63) }
      Constant => if dark { rgb(250, 207, 114) } else { rgb(118, 76, 8) }
    }
    @engine.TextRun::colored(t.start, t.end, c)
  })
}
