///|
pub using @graphemes {type SmartQuotes}

///|
/// Turn smart punctuation on for this buffer with `quotes`, or off with
/// `None`, through the same hook as `TextBuffer::set_replacements` (the
/// two share one slot, so the last call wins). It applies to typed
/// characters only: not during a composition, not to pasted or
/// programmatic text, and only when the field's filter and length limit
/// admit the replacement. The replacement is one history step of its
/// own, so an undo takes it back first. Callers do not enable it for
/// code or secret fields (secret fields use `SecretBuffer`, which never
/// sees this).
pub fn TextBuffer::set_smart_punctuation(
  self : TextBuffer,
  quotes : SmartQuotes?,
) -> Unit {
  guard quotes is Some(quotes) else {
    self.shortcut = None
    return
  }
  self.keep_history()
  self.shortcut = Some((field, end, typed) => {
    guard typed.length() == 1 else { return None }
    let source = field.state.text
    guard end <= source.length() else { return None }
    let before = source.unsafe_substring(start=0, end~)
    guard @graphemes.smart_punctuate(before, typed, quotes)
      is Some((back, replacement)) else {
      return None
    }
    let from = end - back
    if !field.multiline &&
      @engine.sanitize_single_line(replacement) != replacement {
      return None
    }
    let plan = field.plan(from, end, replacement, false)
    if plan.kept != replacement {
      return None
    }
    if field.history is Some(h) {
      h.stack = h.stack.checkpoint()
    }
    Some((from, plan))
  })
}
