///|
/// Expand one word on a typed separator. The lookup is synchronous and must not edit the buffer.
/// Pass None to disable. Pasting, composition and programmatic assignments stay literal.
pub fn TextBuffer::set_replacements(
  self : TextBuffer,
  lookup : ((String) -> String?)?,
) -> Unit {
  guard lookup is Some(find) else {
    self.shortcut = None
    return
  }
  self.keep_history()
  let separators = " \t\n.,!?;:()[]{}，。！？；：、"
  self.shortcut = Some((field, end, typed) => {
    guard end > 0 && typed.length() == 1 && separators.contains(typed) else {
      return None
    }
    let source = field.state.text
    let mut start = end
    while start > 0 &&
          !separators.iter().any(c => c.to_int() == source[start - 1].to_int()) {
      start -= 1
    }
    guard start < end &&
      find(source[start:end].to_owned()) is Some(value) &&
      !value.is_empty() else {
      return None
    }
    let insert = value + typed
    if !field.multiline && @engine.sanitize_single_line(insert) != insert {
      return None
    }
    let plan = field.plan(start, end, insert, false)
    if plan.kept != insert {
      return None
    }
    if field.history is Some(h) {
      h.stack = h.stack.checkpoint()
    }
    Some((start, plan))
  })
}
