///|
priv struct SyntaxRules {
  mut refresh : (Int32) -> Bool
  lex : (StringView, Int32) -> (Array[@engine.TextRun], Int32)
  comment : String
  pairs : String
  indent : (StringView) -> String
}

///|
/// Configure before mounting. State starts at zero. Equal states must produce
/// the same colours for any following lines. Return sorted line-relative runs.
/// Lines over 8192 UTF-16 units pass through unchanged without calling lex.
/// Pairs are adjacent ASCII open/close characters, e.g. "()[]".
pub fn CodeEditor::set_syntax(
  self : CodeEditor,
  lex : (StringView, Int32) -> (Array[@engine.TextRun], Int32),
  comment~ : String = "",
  pairs~ : String = "",
  indent~ : (StringView) -> String = _ => "",
) -> Unit {
  self.rules = Some({
    refresh: _ => false,
    lex,
    comment,
    pairs: if pairs.length() % 2 == 0 &&
      pairs[:].find_by(c => c.to_int() > 127) is None {
      pairs
    } else {
      ""
    },
    indent,
  })
  self.syntax = None
}

///|
fn CodeEditor::type_code(self : CodeEditor, op : @engine.EditOp) -> Unit {
  let at = op.start_u16
  let st = self.doc.state()
  if self.rules is Some(r) &&
    op.kind is Insert &&
    op.inserted.length() == 1 &&
    self.multi.peek().is_empty() {
    let pair = r.pairs[:].find(op.inserted[:])
    let close = pair is Some(i) && i % 2 == 0
    let extra = if op.inserted == "\n" {
      let start = @engine.paragraph_range_at(st.text, at).0
      if at - start <= 8192 {
        (r.indent)(st.text[start:at])
      } else {
        ""
      }
    } else if close {
      let i = pair.unwrap() + 1
      r.pairs[i:i + 1].to_owned()
    } else {
      ""
    }
    if !extra.is_empty() {
      let next = st.apply_insert_text(at + 1, 0, extra, multiline=true)
      let pos = if close { at + 1 } else { next.focus }
      if self.driver.set_edit_state(self.doc, {
          ..next,
          anchor: pos,
          focus: pos,
        }) {
        self.record({
          ..op,
          inserted: op.inserted + extra,
          sel_after: (pos, pos),
        })
        return
      }
    }
  }
  self.record(op)
}

///|
pub fn CodeEditor::toggle_comment(self : CodeEditor) -> Bool {
  let prefix = match self.rules {
    Some(r) => r.comment
    None => if self.language is MoonBit { "//" } else { "" }
  }
  guard !prefix.is_empty() && !self.is_composing() else { return false }
  self.resync() |> ignore
  let source = self.known
  let ranges = self.selections()
  let mut indent = source.length()
  let mut remove = true
  let lines = Map([])
  for (a, b) in ranges {
    let mut line = @engine.paragraph_range_at(source, a)
    while true {
      let (start, end) = line
      let mut at = start
      while at < end && source[at] is (9 | 32) {
        at += 1
      }
      if at < end && !(source[at] is (10 | 13)) {
        indent = indent.min(at - start)
        remove = remove && source[at:end].has_prefix(prefix[:])
        lines[start] = at
      }
      if end >= b {
        break
      }
      line = @engine.paragraph_range_at(source, end)
    }
  }
  guard !lines.is_empty() else { return false }
  let targets = []
  for start, at in lines {
    targets.push(
      if remove {
        (at, at + prefix.length())
      } else {
        (start + indent, start + indent)
      },
    )
  }
  self.apply_ranges(
    ranges,
    targets,
    if remove {
      ""
    } else {
      prefix
    },
    preserve=true,
  )
}

///|
fn CodeEditor::replace_range(
  self : CodeEditor,
  lo : Int32,
  hi : Int32,
  text : String,
) -> Bool {
  self.resync() |> ignore
  self.apply_ranges([self.selection_range()], [(lo, hi)], text)
}

///|
pub fn CodeEditor::match_bracket(self : CodeEditor) -> Bool {
  let s = self.text()
  let pairs = match self.rules {
    Some(r) => r.pairs
    None => "()[]{}"
  }
  let pos = self.doc.state().focus
  guard !self.is_composing() else { return false }
  for at in [pos, pos - 1] {
    if at >= 0 && at < s.length() && pairs[:].find_code_unit(s[at]) is Some(i) {
      let step = if i % 2 == 0 { 1 } else { -1 }
      let mut depth = 1
      for j = at + step; j >= 0 && j < s.length(); j = j + step {
        if s[j] == pairs[i + step] {
          depth -= 1
        } else if s[j] == pairs[i] {
          depth += 1
        }
        if depth == 0 {
          return self.select_range(j, j + 1)
        }
      }
    }
  }
  false
}
