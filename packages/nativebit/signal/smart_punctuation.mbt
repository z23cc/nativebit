///|
/// The quotation marks of one locale for smart punctuation.
#derive(Eq, Debug)
pub(all) struct SmartQuotes {
  double_open : String
  double_close : String
  single_open : String
  single_close : String
}

///|
pub fn SmartQuotes::new(
  double_open : String,
  double_close : String,
  single_open : String,
  single_close : String,
) -> SmartQuotes {
  { double_open, double_close, single_open, single_close, }
}

///|
/// English-style curly quotes.
pub fn SmartQuotes::english() -> SmartQuotes {
  {
    double_open: "“",
    double_close: "”",
    single_open: "‘",
    single_close: "’",
  }
}

///|
/// What typing `typed` (one character) after `before` (the text before the
/// caret) should become: `Some((back, text))` replaces the last `back`
/// characters of `before` plus the typed character with `text`, `None`
/// keeps the typed character as it is.
///
/// - a straight quote opens after nothing, a space or an opening mark,
///   and closes otherwise; a single quote between letters is an apostrophe;
/// - a second `-` makes an en dash, a third an em dash;
/// - a third `.` makes an ellipsis;
/// - a second space after a word makes `". "`.
pub fn smart_punctuate(
  before : String,
  typed : String,
  quotes : SmartQuotes,
) -> (Int32, String)? {
  guard typed.length() == 1 else { return None }
  let n = before.length()
  let last_is = (want : String) => {
    n >= want.length() &&
    before.unsafe_substring(start=n - want.length(), end=n) == want
  }
  let last_char = () => {
    if n == 0 {
      ""
    } else {
      before.unsafe_substring(start=n - 1, end=n)
    }
  }
  let opens = () => {
    let c = last_char()
    n == 0 ||
    c == " " ||
    c == "\t" ||
    c == "\n" ||
    c == "(" ||
    c == "[" ||
    c == "{" ||
    c == "<" ||
    c == "—" ||
    c == "–"
  }
  match typed {
    "\"" =>
      Some((0, if opens() { quotes.double_open } else { quotes.double_close }))
    "'" => {
      let c = last_char()
      let letter = n > 0 &&
        c.iter().all(ch => ch.is_ascii_alphabetic() || ch.to_int() > 127)
      Some(
        (
          0,
          if letter {
            quotes.single_close
          } else if opens() {
            quotes.single_open
          } else {
            quotes.single_close
          },
        ),
      )
    }
    "-" =>
      if last_is("–") {
        Some((1, "—"))
      } else if last_is("-") {
        Some((1, "–"))
      } else {
        None
      }
    "." => if last_is("..") { Some((2, "…")) } else { None }
    " " =>
      if n >= 2 && last_is(" ") {
        // Only after a letter, a digit, a closing bracket or a closing
        // quote: "Hello! " and "Wait… " keep their two spaces.
        let prev = before.unsafe_substring(start=n - 2, end=n - 1)
        let word = prev
          .iter()
          .all(ch => {
            ch.is_ascii_alphabetic() ||
            ch.is_ascii_digit() ||
            (ch.to_int() > 127 && ch.to_int() != 0x2026)
          })
        if word ||
          prev == ")" ||
          prev == "]" ||
          prev == "}" ||
          prev == "”" ||
          prev == "’" ||
          prev == "»" ||
          prev == "›" {
          Some((1, ". "))
        } else {
          None
        }
      } else {
        None
      }
    _ => None
  }
}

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
    guard smart_punctuate(before, typed, quotes) is Some((back, replacement)) else {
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
