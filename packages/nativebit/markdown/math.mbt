///|
/// Reads the formulas in a text, for `parse` and `Stream`. Without it `$` is a character like any
/// other, and nothing of this is linked.
struct MathSyntax {
  read : (MathSearch) -> MathMark
}

///|
priv struct MathSearch {
  text : String
  /// Where the first mark is, and whether its line begins there.
  start : Int32
  first : Bool
  /// The search is for the lines that belong together, in a text that still has its line starts. Only
  /// a formula of its own can take lines, so no other is looked for.
  lines : Bool
  /// Each line has the marks of a quote in front, a blank one too.
  quoted : Bool
  growing : Bool
  /// For each closing mark the offset up to which there is none, so that no part of the text is
  /// searched for it twice.
  missing : FixedArray[Int32]
}

///|
/// TeX between the marks that Markdown writers and language models use: `$…$` and `\(…\)` in a line,
/// `$$…$$` and `\[…\]` for a formula of its own.
///
/// - A `$` opens only before something that is no blank and not after a letter or a digit, and closes
///   only after something that is no blank and not before a digit. So `$5 and $10` is text.
/// - `\[` opens at the start of a line or before a blank. Elsewhere it is an escaped bracket.
/// - A blank line ends a formula that nothing closed, which is then text. `\$` is never a mark.
/// - Lines from one that begins with `$$` or `\[` up to its end are nothing but TeX. A `-` or `=` at
///   the start of one of them begins no list and no heading.
pub fn MathSyntax::tex() -> MathSyntax {
  { read: read_math, }
}

///|
priv enum MathMark {
  Closed(Formula, Int32)
  /// The text may still bring what closes it. For now all the rest is TeX.
  Unclosed
  NoMath
}

///|
/// The kinds of formulas by their closing mark, in the order of `MathSearch::missing`.
let closing_marks : FixedArray[String] = ["$", "$$", "\\)", "\\]"]

///|
fn read_math(search : MathSearch) -> MathMark {
  let { text: s, start, first, lines, quoted, growing, missing, } = search
  let next = at(s, start + 1)
  let kind = if at(s, start) == '$' {
    if next == '$' {
      1
    } else if next < 0 || is_space(next) || is_alnum(at(s, start - 1)) {
      return NoMath
    } else {
      0
    }
  } else if at(s, start) == '\\' && next == '(' {
    2
  } else if at(s, start) == '\\' && next == '[' {
    guard first || is_space(at(s, start + 2)) else { return NoMath }
    3
  } else {
    return NoMath
  }
  let display = kind == 1 || kind == 3
  guard (display || !lines) && missing[kind] <= start else { return NoMath }
  let mark = closing_marks[kind]
  let from = start + (if kind == 0 { 1 } else { 2 })
  let mut p = from
  let mut line = from
  let mut blank = false
  while p < s.length() {
    let c = at(s, p)
    if c == at(mark, 0) && (mark.length() == 1 || at(s, p + 1) == at(mark, 1)) {
      let end = p + mark.length()
      let tex = slice(s, from, p).trim().to_owned()
      let after = at(s, end)
      if tex.is_empty() ||
        (kind == 0 && (is_space(at(s, p - 1)) || is_digit(after))) ||
        // The digit after it may be the next that is written.
        (kind == 0 && after < 0 && growing) {
        return NoMath
      }
      return Closed(
        { tex, display, source: slice(s, start, end), link: None, },
        end,
      )
    }
    if c == '\n' || (c == '\r' && at(s, p + 1) != '\n') {
      if blank {
        break
      }
      line = p + 1
      blank = true
    } else if !is_space(c) && !(quoted && c == '>') {
      blank = false
    }
    p += if c == '\\' && !(at(s, p + 1) is ('\n' | '\r')) { 2 } else { 1 }
  }
  if p >= s.length() && growing && display {
    return Unclosed
  }
  missing[kind] = if p >= s.length() { s.length() } else { line }
  NoMath
}
