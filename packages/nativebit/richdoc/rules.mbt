///|
/// Turns Markdown that was typed right before the caret into what it says, if there is any.
fn Editor::apply_rules(self : Editor, at_ms : UInt64) -> Unit {
  guard self.input_rules else { return }
  if self.smart is Some(_) {
    ignore(
      self.step(Rule, at_ms, () => {
        guard self.caret() is Some((i, at)) && at > 0 else { raise Refused }
        match self.blocks.list[i].body {
          Paragraph(text) | Heading(_, text) =>
            if !self.smart_rule(i, text, at) {
              raise Refused
            }
          _ => raise Refused
        }
      }),
    )
  }
  ignore(
    self.step(Rule, at_ms, () => {
      guard self.caret() is Some((i, at)) && at > 0 else { raise Refused }
      match self.blocks.list[i].body {
        Paragraph(text) | Heading(_, text) =>
          if self.block_rule(i, text, at) {
            ()
          } else if text.text.code_unit_at(at - 1) == ' ' {
            self.address_rule(i, text, at - 1)
          } else {
            self.inline_rule(i, text, at)
          }
        _ => raise Refused
      }
    }),
  )
}

///|
/// Markdown for the block: all that is before the caret. Whether there is any.
fn Editor::block_rule(
  self : Editor,
  i : Int32,
  text : Inlines,
  at : Int32,
) -> Bool raise Stop {
  // Long enough for a number or the name of a language. A cell has no blocks.
  if self.whole is Some(_) ||
    at > 24 ||
    text.style_at(at - 1) is Some({ code: true, .. }) {
    return false
  }
  let block = self.blocks.list[i]
  let typed = text.text[:at]
  let is_paragraph = block.body is Paragraph(_)
  if typed is ("---" | "*** " | "___ ") && is_paragraph && at == text.length() {
    self.delete_text(i, 0, at)
    self.insert_block(Divider)
    return true
  }
  guard typed is [.. mark, ' '] else { return false }
  if mark.length() <= 6 && !mark.is_empty() && mark.iter().all(c => c == '#') {
    self.delete_text(i, 0, at)
    self.set_text_kind(i, Heading(HeadingLevel::of(mark.length())))
    return true
  }
  if !is_paragraph {
    return false
  }
  let marker : Marker = match mark {
    "-" | "*" | "+" => Bullet
    "[ ]" | "[]" => Task(false)
    "[x]" | "[X]" => Task(true)
    ">" => {
      self.delete_text(i, 0, at)
      self.toggle_quote()
      return true
    }
    [.. "```", .. language] if at == text.length() &&
      !language.contains_char('`') => {
      self.delete_text(i, 0, at)
      self.set_text_kind(i, Code(language.to_owned()))
      return true
    }
    _ =>
      match list_number(mark) {
        Some(n) => Ordered(n)
        None => return false
      }
  }
  let depth = block.levels.length() - 1
  let is_head = depth >= 0 &&
    block.levels[depth] is Item(_, _) &&
    self.blocks.head_of(i, depth) == i
  if is_head {
    // "- [ ] " is typed in an item already.
    guard marker is Task(_) else { return false }
    self.delete_text(i, 0, at)
    let item = Level::Item(block.levels[depth].id(), marker)
    self.change_levels(i, depth, levels => with_level(levels, depth, item))
    return true
  }
  if block.levels.length() >= max_levels {
    return false
  }
  self.delete_text(i, 0, at)
  let depth = depth + 1
  let marker = match marker {
    Ordered(number) => self.marker_at(i, depth, Ordered, number~)
    _ => marker
  }
  self.set_levels(
    i,
    with_new_level(block.levels, depth, Item(self.fresh_id(), marker)),
  )
  true
}

///|
/// The number in "1." or "1)".
fn list_number(mark : StringView) -> Int32? {
  guard mark is [.. digits, '.' | ')'] &&
    digits.length() is (1..<=9) &&
    digits.iter().all(c => c is ('0'..<='9')) else {
    return None
  }
  Some(digits.iter().fold(init=0, (n, c) => n * 10 + (c.to_int() - '0')))
}

///|
/// What is between two of these takes the style.
let delimiters : ReadOnlyArray[(String, (Style) -> Style)] = [
  ("**", style => { ..style, bold: true, }),
  ("__", style => { ..style, bold: true, }),
  ("~~", style => { ..style, strike: true, }),
  ("==", style => { ..style, highlight: Some(Tone(Yellow)), }),
  ("*", style => { ..style, italic: true, }),
  ("_", style => { ..style, italic: true, }),
  ("`", style => { ..style, code: true, }),
]

///|
/// Markdown in the text that ends at the caret.
fn Editor::inline_rule(
  self : Editor,
  i : Int32,
  text : Inlines,
  at : Int32,
) -> Unit raise Stop {
  if text.style_at(at - 1) is Some({ code: true, .. }) {
    raise Refused
  }
  let found = if text.text.code_unit_at(at - 1) == ')' {
    link_rule(text, at)
  } else {
    delimiter_rule(text, at)
  }
  // The text goes on as it was before.
  let style = self.typing_style()
  let id = self.blocks.list[i].id
  match found {
    Atom(from, atom) => {
      self.edit(
        At({ text: id, offset: from, }),
        At({ text: id, offset: at, }),
        Slice::text(Inlines::atom(atom)),
      )
      self.set_caret(id, from + 1)
    }
    Styled(open~, from~, to~, f) => {
      // The text between stays, so what a peer writes in it is there after an undo.
      self.delete_text(i, to, at)
      self.delete_text(i, open, from)
      if self.blocks.list[i].body.inlines() is Some(text) {
        self.restyle_part(i, text, open, open + to - from, f)
      }
      self.set_caret(id, open + to - from)
    }
  }
  self.state = { ..self.state, pending: Some(style), }
}

///|
/// Makes a link of the address that ends at `end`. The caret stays.
fn Editor::address_rule(
  self : Editor,
  i : Int32,
  text : Inlines,
  end : Int32,
) -> Unit raise Stop {
  let selection = self.state.selection
  guard address_before(text.text, end) is Some((link, from, to)) &&
    text.slice(from, to).runs
    .iter()
    .all(run => run.style is { link: None, code: false, .. }) else {
    raise Refused
  }
  self.restyle_part(i, text, from, to, style => { ..style, link: Some(link), })
  self.set_selection(selection)
}

///|
/// What Markdown in a text says.
priv enum Found {
  /// It is this, from there to the caret.
  Atom(Int32, Atom)
  /// It starts at `open`, and the text between `from` and `to` gets another style.
  Styled(open~ : Int32, from~ : Int32, to~ : Int32, (Style) -> Style)
}

///|
fn delimiter_rule(text : Inlines, at : Int32) -> Found raise Stop {
  let all = text.text
  let unit = (i : Int32) => {
    if i >= 0 && i < all.length() {
      all.code_unit_at(i).to_int()
    } else {
      0
    }
  }
  for one in delimiters {
    let (mark, f) = one
    let n = mark.length()
    let c = mark.code_unit_at(0).to_int()
    let end = at - n
    guard end > n &&
      unit(end) == c &&
      unit(at - 1) == c &&
      unit(end - 1) != c &&
      !is_space(unit(end - 1)) else {
      continue
    }
    let mut p = end - n - 1
    while p >= 0 && unit(p) != '\n' {
      if unit(p) == c && unit(p + n - 1) == c {
        break
      }
      p -= 1
    }
    // Not in a word, as in snake_case, nor beside another one of its kind.
    guard p >= 0 &&
      unit(p) == c &&
      unit(p + n) != c &&
      unit(p - 1) != c &&
      !is_space(unit(p + n)) &&
      !is_word(unit(p - 1)) &&
      text.style_at(p) is Some({ code: false, .. }) else {
      continue
    }
    return Styled(open=p, from=p + n, to=end, f)
  }
  raise Refused
}

///|
/// `[text](address)`, or a picture with `!` before it.
fn link_rule(text : Inlines, at : Int32) -> Found raise Stop {
  let all = text.text
  let mut open = at - 2
  while open > 0 &&
        !(all.code_unit_at(open) == '(' && all.code_unit_at(open - 1) == ']') {
    if is_space(all.code_unit_at(open).to_int()) {
      raise Refused
    }
    open -= 1
  }
  let mut start = open - 2
  while start >= 0 && all.code_unit_at(start) != '[' {
    if all.code_unit_at(start) is (']' | '\n') {
      raise Refused
    }
    start -= 1
  }
  guard start >= 0 &&
    Link::new(all[open + 1:at - 1].to_owned(), title="") is Some(link) else {
    raise Refused
  }
  if start > 0 && all.code_unit_at(start - 1) == '!' {
    let alt = text.slice(start + 1, open - 1).plain_text()
    Atom(start - 1, Picture(Picture::new(link.url, alt~)))
  } else if start + 1 < open - 1 {
    Styled(open=start, from=start + 1, to=open - 1, style => {
      ..style,
      link: Some(link),
    })
  } else {
    raise Refused
  }
}

///|
fn is_space(unit : Int32) -> Bool {
  unit is (0x20 | 0x09 | 0x0A | 0xA0 | 0x3000)
}

///|
/// Whether it is a letter or a digit of a script that parts words with spaces.
fn is_word(unit : Int32) -> Bool {
  unit is ('0'..<='9' | 'A'..<='Z' | 'a'..<='z' | 0xC0..<0x530)
}

///|
/// What typing one character should become under smart punctuation, as
/// in plain text fields: `Some((back, text))` replaces the last `back`
/// characters before the caret plus the typed character with `text`.
fn smart_match(
  before : String,
  typed : String,
  quotes : (String, String, String, String),
) -> (Int32, String)? {
  guard typed.length() == 1 else { return None }
  let (double_open, double_close, single_open, single_close) = quotes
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
        if opens() { double_open } else { double_close },
      ))
    "'" => {
      let c = last_char()
      let letter = n > 0 &&
        c.iter().all(
          ch =>
            ch.is_ascii_alphabetic() ||
            ch.is_ascii_digit() ||
            ch.to_int() > 127,
        )
      Some((
        0,
        if letter {
          single_close
        } else if opens() {
          single_open
        } else {
          single_close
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
        let word = prev.iter().all(
          ch =>
            ch.is_ascii_alphabetic() ||
            ch.is_ascii_digit() ||
            (ch.to_int() > 127 && ch.to_int() != 0x2026),
        )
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
/// Smart punctuation for the character just typed, in a paragraph or a
/// heading, outside inline code. Code blocks never reach this (their
/// body is not a paragraph), and "---" stays the divider's.
fn Editor::smart_rule(
  self : Editor,
  i : Int32,
  text : Inlines,
  at : Int32,
) -> Bool raise Stop {
  guard self.smart is Some(quotes) else { return false }
  if text.style_at(at - 1) is Some({ code: true, .. }) {
    return false
  }
  let plain = text.text
  guard at >= 1 && at <= plain.length() else { return false }
  if plain[:at] == "---" {
    return false
  }
  // Inside an unclosed backtick the text is inline code that is not
  // styled yet.
  let mut ticks = 0
  for c in plain[:at] {
    if c == '`' {
      ticks += 1
    }
  }
  if ticks % 2 == 1 {
    return false
  }
  let typed = plain[at - 1:at].to_owned()
  let before = plain[:at - 1].to_owned()
  guard smart_match(before, typed, quotes) is Some((back, replacement)) else {
    return false
  }
  let from = at - 1 - back
  let id = self.blocks.list[i].id
  self.delete_text(i, from, at)
  self.edit(
    At({ text: id, offset: from, }),
    At({ text: id, offset: from, }),
    Slice::text(Inlines::new(replacement, style=self.typing_style())),
  )
  self.set_caret(id, from + replacement.length())
  true
}
