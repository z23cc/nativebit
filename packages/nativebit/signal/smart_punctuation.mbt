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
      Some((
        0,
        if opens() { quotes.double_open } else { quotes.double_close },
      ))
    "'" => {
      let c = last_char()
      let letter = n > 0 &&
        c.iter().all(ch => ch.is_ascii_alphabetic() || ch.to_int() > 127)
      Some((
        0,
        if letter {
          quotes.single_close
        } else if opens() {
          quotes.single_open
        } else {
          quotes.single_close
        },
      ))
    }
    "-" =>
      if last_is("–") {
        Some((1, "—"))
      } else if last_is("-") {
        Some((1, "–"))
      } else {
        None
      }
    "." =>
      if last_is("..") {
        Some((2, "…"))
      } else {
        None
      }
    " " =>
      if n >= 2 && last_is(" ") {
        let prev = before.unsafe_substring(start=n - 2, end=n - 1)
        if prev != " " && prev != "." && prev != "。" {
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
/// `None`. It applies to typed characters only: not during a composition,
/// not to pasted or programmatic text, and the buffer keeps its history so
/// that the first undo takes back the replacement and shows the character
/// as typed. Callers do not enable it for code or secret fields (secret
/// fields use `SecretBuffer`, which never sees this).
pub fn TextBuffer::set_smart_punctuation(
  self : TextBuffer,
  quotes : SmartQuotes?,
) -> Unit {
  self.smart = quotes
  if quotes is Some(_) {
    self.keep_history()
  }
}
