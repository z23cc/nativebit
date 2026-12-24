///|
let assist_keywords : Array[String] = [
  "as", "async", "break", "catch", "const", "continue", "derive", "else", "enum",
  "extern", "false", "fn", "for", "guard", "if", "impl", "in", "is", "let", "loop",
  "match", "mut", "priv", "pub", "raise", "return", "struct", "suberror", "test",
  "trait", "true", "try", "type", "while", "with",
]

///|
fn assist_word_unit(unit : UInt16) -> Bool {
  // A supplementary character such as an emoji is a boundary, never half a word.
  (identifier_unit(unit) && (unit < 0xD800 || unit > 0xDFFF)) ||
  ascii_digit(unit)
}

///|
/// Skip one quoted literal, line comment or MoonBit multiline string line.
/// A code unit outside these constructs leaves the cursor unchanged.
fn assist_skip(text : String, at : Int32) -> Int32 {
  let c = text[at]
  let mut i = at + 1
  if (c == 0x2F && text.get(i) == Some(0x2F)) ||
    ((c == 0x23 || c == 0x24) && text.get(i) == Some(0x7C)) {
    while i < text.length() && text[i] != 0x0A {
      i += 1
    }
    return i
  }
  if c == 0x22 || c == 0x27 {
    while i < text.length() && text[i] != 0x0A {
      let unit = text[i]
      i += 1
      if unit == c {
        break
      }
      if unit == 0x5C && i < text.length() && text[i] != 0x0A {
        i += 1
      }
    }
    return i
  }
  at
}

///|
/// Request completion. True means a provider accepted the request or
/// the local list opened.
pub fn EditorAssist::complete(self : EditorAssist) -> Bool {
  guard self.editor.language() is MoonBit &&
    self.request_completion() is Some(request) else {
    return false
  }
  if self.provider is Some(provider) && provider(request) {
    return true
  }
  self.complete_local(request)
}

///|
/// Resolve a pending request with lexical suggestions after a provider failure.
/// Never open a fresh list if the original request was cancelled or superseded.
pub fn EditorAssist::complete_local(
  self : EditorAssist,
  request : CompletionRequest,
) -> Bool {
  guard self.editor.language() is MoonBit &&
    self.current_completion() is Pending(current) &&
    physical_equal(current, request) else {
    return false
  }
  let items = []
  let seen : Map[String, Bool] = Map([])
  fn offer(name : StringView) -> Unit {
    if name.length() > request.prefix.length() &&
      name.has_prefix(request.prefix[:]) {
      let symbol = name.to_owned()
      if !seen.contains(symbol) {
        seen[symbol] = true
        items.push(symbol)
      }
    }
  }
  for keyword in assist_keywords {
    offer(keyword[:])
  }
  let source = request.source
  for i = 0; i < source.length(); {
    let after = assist_skip(source, i)
    if after > i {
      continue after
    }
    if assist_word_unit(source[i]) {
      let mut end = i + 1
      while end < source.length() && assist_word_unit(source[end]) {
        end += 1
      }
      if !ascii_digit(source[i]) && i != request.start {
        offer(source[i:end])
      }
      continue end
    }
    continue i + 1
  }
  self.publish_completions(request, items) && !items.is_empty()
}

///|
/// A lexical delimiter check for MoonBit. No compiler or language server is
/// required. True means the scan ran, including when the result is empty.
pub fn EditorAssist::diagnose(self : EditorAssist, ui? : Ui) -> Bool {
  let tr : (WidgetText, String) -> String = ui
    .map(u => u.words)
    .unwrap_or((_, en) => en)
  guard self.editor.language() is MoonBit &&
    self.request_diagnostics() is Some(request) else {
    return false
  }
  let source = request.source
  let stack : Array[(UInt16, Int32)] = []
  let issues : Array[EditorDiagnostic] = []
  fn report(at : Int32, reason : String) -> Unit {
    let delimiter = source[at:at + 1]
    issues.push({
      start: at,
      end: at + 1,
      severity: Error,
      message: "\{reason} '\{delimiter}'",
    })
  }
  for i = 0; i < source.length(); {
    let after = assist_skip(source, i)
    if after > i {
      continue after
    }
    match source[i] {
      0x28 => stack.push((0x29, i))
      0x5B => stack.push((0x5D, i))
      0x7B => stack.push((0x7D, i))
      0x29 | 0x5D | 0x7D =>
        if stack.last() is Some((expected, _)) && expected == source[i] {
          stack.pop() |> ignore
        } else {
          report(
            i,
            tr(UnexpectedClosingDelimiter, "Unexpected closing delimiter"),
          )
        }
      _ => ()
    }
    continue i + 1
  }
  for (_, at) in stack {
    report(at, tr(UnclosedDelimiter, "Unclosed delimiter"))
  }
  self.publish_diagnostics(request, issues)
}
