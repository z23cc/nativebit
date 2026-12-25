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
/// - a straight quote opens after nothing, a space or an opening mark, and
///   after a character of Chinese or Japanese unless one is open; otherwise
///   it closes, and a single quote between letters is an apostrophe;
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
  match typed {
    "\"" | "'" => {
      let (open, close) = if typed == "'" {
        (quotes.single_open, quotes.single_close)
      } else {
        (quotes.double_open, quotes.double_close)
      }
      let opens = match before[:] {
        []
        | [
          ..,
          ' '
          | '\t'
          | '\n'
          | '('
          | '['
          | '{'
          | '<'
          | '—'
          | '–'
          | '“'
          | '‘'
          | '«'
          | '‹'
          | '„'
          | '‚'
          | '\u{202F}',
        ] => true
        [.., c] if c >= '\u{2E80}' && !open.is_empty() && !close.is_empty() =>
          // An apostrophe is a closing mark that nothing opened.
          before.split(open).count() <= before.split(close).count()
        _ => false
      }
      Some((0, if opens { open } else { close }))
    }
    "-" =>
      if before.has_suffix("–") {
        Some((1, "—"))
      } else if before.has_suffix("-") {
        Some((1, "–"))
      } else {
        None
      }
    "." => if before.has_suffix("..") { Some((2, "…")) } else { None }
    " " =>
      if n >= 2 && before.has_suffix(" ") {
        let cp = before.code_unit_at(n - 2).to_int()
        if cp < 0x2E80 &&
          (
            (letters[cp / 8].to_int() & (1 << (cp % 8))) != 0 ||
            cp is ('0'..<='9' | ')' | ']' | '}' | '”' | '’' | '»' | '›') ||
            (cp == '“' && quotes.double_close == "“") ||
            (cp == '‘' && quotes.single_close == "‘")
          ) {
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
