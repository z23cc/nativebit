///|
/// The slice as Markdown. `read_markdown` gives the same document but for what Markdown has not:
/// underlines, colors and the size of pictures. Mentions and custom blocks are text then, empty
/// paragraphs go, and a line break in a heading below the second level or in code within a text is
/// a space. A style that ends at a space takes it out, and where Markdown has no way to change the
/// style within a word, the text around has only the styles that go through whole words. A table loses
/// the widths of its columns. One without a header, or with a line break or `\|` in code in a cell, is
/// HTML. Details are the tags of HTML with Markdown in between.
pub fn write_markdown(slice : Slice) -> String {
  let blocks = slice.to_blocks()
  blocks.drop_empty()
  let outline = blocks.outline(0, blocks.list.length())
  let out = StringBuilder()
  let put = (before : String, line : String) => {
    // No spaces at the end of an empty line.
    if line.is_empty() {
      out.write_view(before.trim_end())
    } else {
      out.write_string(before)
      out.write_string(line)
    }
    out.write_char('\n')
  }
  // For each open level what comes before a line in it.
  let mut open : Array[String] = []
  // Whether the list that an item is in at each level has ")" behind its numbers.
  let mut paren : Array[Bool] = []
  // Ends the details that block `i` is the last of, but for those in the first `kept` levels.
  let close = (i : Int32, kept : Int32) => {
    for d = open.length() - 1; d >= kept; d = d - 1 {
      if outline[i][d].level is Fold(_) {
        let before = open[:d].join("")
        put(before, "")
        put(before, "</details>")
      }
    }
  }
  for i, block in blocks.list {
    let levels = outline[i]
    let kept = if i > 0 { shared(blocks.list[i - 1], block) } else { 0 }
    close(i - 1, kept)
    let before = [..open[:kept]]
    let parens = [..paren[:kept]]
    if i > 0 && !is_tight(blocks.list[i - 1], block, levels, kept) {
      put(before.join(""), "")
    }
    let mut first = before.join("")
    let mut lines = markdown_lines(block)
    for d in kept..<levels.length() {
      let was = if d == kept && i > 0 {
        outline[i - 1].get(d).map(one => one.level)
      } else {
        None
      }
      let (mark, rest, is_paren) = match levels[d].level {
        Quote(_) => ("> ", "> ", false)
        Fold(_) => ("<details>", "", false)
        Item(_, Bullet) => ("- ", "  ", false)
        Item(_, Task(done)) =>
          (if done { "- [x] " } else { "- [ ] " }, "  ", false)
        Item(_, Ordered(n)) => {
          // Two lists beside each other are two only with another mark.
          let is_paren = match was {
            Some(Item(_, Ordered(m))) =>
              if n == m {
                paren[d]
              } else {
                !paren[d]
              }
            _ => false
          }
          let number = levels[d].number.clamp(min=0, max=max_start).to_string()
          let mark = number + (if is_paren { ") " } else { ". " })
          (mark, " ".repeat(mark.length()), is_paren)
        }
      }
      before.push(rest)
      parens.push(is_paren)
      if levels[d].level is Item(_, Task(_)) &&
        !(d + 1 == levels.length() && block.body is Paragraph(_)) {
        // Only text can come right behind the box.
        put(first + mark, "")
        first = before.join("")
        put(first, "")
      } else if levels[d].level is Fold(_) {
        put(first, mark)
        first = before.join("")
        if d + 1 == levels.length() && markdown_summary(block) is Some(text) {
          lines = ["<summary>\{text}</summary>"]
        } else {
          put(first, "")
        }
      } else {
        first += mark
      }
    }
    open = before
    paren = parens
    let rest = open.join("")
    for k, line in lines {
      put(if k == 0 { first } else { rest }, line)
    }
  }
  close(blocks.list.length() - 1, 0)
  out.to_string()
}

///|
/// The text of a block between the tags of a summary, which have to be on one line. `None` when it
/// cannot be there. Then it is the first block behind the tag of the details.
fn markdown_summary(block : Block) -> String? {
  guard block.body is Paragraph(text) && !text.text.contains_char('\n') else {
    return None
  }
  if is_blank(text.text) {
    return Some("&#32;")
  }
  Some(markdown_inlines(text, one_line=true)).filter(text => {
    !text.contains("</summary>")
  })
}

///|
/// Takes out the paragraphs without text, which no Markdown says. One that is all of an item or
/// a quote stays, and so does a summary.
fn Blocks::drop_empty(self : Blocks) -> Unit {
  let list = self.list
  let empty = (i : Int32) => {
    match list[i].body {
      Paragraph(text) => is_blank(text.text)
      Custom(custom) => is_blank(custom.text)
      _ => false
    }
  }
  let kept = []
  for i, block in list {
    let depth = block.levels.length() - 1
    let alone = depth >= 0 &&
      (i == 0 || shared(list[i - 1], block) <= depth) &&
      (
        i + 1 == list.length() ||
        shared(block, list[i + 1]) <= depth ||
        block.levels[depth] is Fold(_)
      )
    if !empty(i) || alone {
      kept.push(block)
    }
  }
  list.clear()
  list.append(kept)
}

///|
fn is_blank(text : String) -> Bool {
  text.iter().all(c => c is (' ' | '\t' | '\n'))
}

///|
/// Whether an item can come right below the block before it.
fn is_tight(
  before : Block,
  block : Block,
  levels : Array[OutlineLevel],
  kept : Int32,
) -> Bool {
  guard before.body is Paragraph(text) &&
    !is_blank(text.text) &&
    !(block.body is Paragraph(text) && is_blank(text.text)) &&
    kept < levels.length() &&
    // Behind a tag of HTML there is an empty line.
    !(before.levels.last() is Some(Fold(_))) &&
    !before.levels[kept:].iter().any(level => level is Fold(_)) else {
    return false
  }
  // It starts a list in the text of the item before, where only some may.
  let sibling = before.levels.length() > kept
  match levels[kept].level {
    Quote(_) | Fold(_) => false
    Item(_, Ordered(_)) => sibling || (kept > 0 && levels[kept].number == 1)
    Item(_, _) => sibling || kept > 0
  }
}

///|
fn markdown_lines(block : Block) -> Array[String] {
  let split = (text : String) => {
    text.split("\n").map(line => line.to_owned()).collect()
  }
  match block.body {
    Paragraph(text) => split(markdown_inlines(text, one_line=false))
    Heading(H1 | H2 as level, text) if text.text.contains_char('\n') => {
      let lines = split(markdown_inlines(text, one_line=false))
      lines.push(if level is H1 { "===" } else { "---" })
      lines
    }
    Heading(level, text) => {
      let text = markdown_inlines(text, one_line=true)
      // A word of "#" at the end would close the heading.
      let head = text.trim_end(chars="#")
      let text = if head.length() < text.length() && head is [.., ' ' | '\t'] {
        "\{head}\\\{text[head.length():]}"
      } else {
        text
      }
      ["#".repeat(level.to_int()) + " " + text]
    }
    Code(language, code) => {
      let fence = fence_for(code, 3)
      let open = StringBuilder()
      open.write_string(fence)
      for c in language.trim() {
        match c {
          // The parser takes one word, and no backtick can be in this line.
          ' ' => break
          '`' => ()
          '\\' | '&' => {
            open.write_char('\\')
            open.write_char(c)
          }
          _ => open.write_char(c)
        }
      }
      let lines = [open.to_string()]
      if !code.is_empty() {
        lines.append(split(code))
      }
      lines.push(fence)
      lines
    }
    Divider => [if block.levels.is_empty() { "---" } else { "***" }]
    Picture(picture) => [markdown_picture(picture)]
    Custom(custom) =>
      split(markdown_inlines(Inlines::new(custom.text), one_line=false))
    Table(table) => {
      let fits = table.header &&
        table.rows.all(row => {
          row.texts.all(text => {
            // In code nothing says a backslash before a bar.
            !text.text.contains_char('\n') &&
            !(text.runs.any(run => run.style.code) &&
            text.plain_text().contains("\\|"))
          })
        })
      if fits {
        return markdown_table(table)
      }
      let out = StringBuilder()
      write_html_table(out, table, "")
      [out.to_string()]
    }
  }
}

///|
fn markdown_table(table : Table) -> Array[String] {
  let lines = table.rows
    .iter()
    .map(row => {
      let cells = row.texts
        .iter()
        .map(text => markdown_inlines(text, one_line=true, cell=true))
      "| \{cells.join(" | ")} |"
    })
    .collect()
  let aligns = table.columns
    .iter()
    .map(column => {
      match column.align {
        None => "---"
        Some(Left) => ":--"
        Some(Center) => ":-:"
        Some(Right) => "--:"
      }
    })
  lines.insert(1, "| \{aligns.join(" | ")} |")
  lines
}

///|
/// Backticks that are in no part of the text: `least` or more.
fn fence_for(text : String, least : Int32) -> String {
  let mut most = 0
  let mut run = 0
  for c in text {
    run = if c == '`' { run + 1 } else { 0 }
    most = most.max(run)
  }
  "`".repeat(least.max(most + 1))
}

///|
fn markdown_picture(picture : Picture) -> String {
  "![\{escaped(picture.alt, "", "")}](\{markdown_target(picture.url, picture.title)})"
}

///|
/// The address and the title of a link or a picture.
fn markdown_target(url : String, title : String) -> String {
  let out = StringBuilder()
  let angled = url.is_empty() || url.contains_char(' ')
  if angled {
    out.write_char('<')
  }
  for c in url {
    // A bar would end the cell of a table.
    if c is ('\\' | '<' | '>' | '(' | ')' | '&' | '|') {
      out.write_char('\\')
    }
    out.write_char(c)
  }
  if angled {
    out.write_char('>')
  }
  if !title.is_empty() {
    out.write_string(" \"")
    for c in title {
      if c is ('\\' | '"' | '&' | '|') {
        out.write_char('\\')
      }
      out.write_char(c)
    }
    out.write_char('"')
  }
  out.to_string()
}

///|
/// A part of a text on its way to Markdown.
priv struct Chunk {
  text : String
  style : Style
  atom : Atom?
}

///|
/// What stands around text.
#derive(Eq)
priv enum Wrap {
  Link(Link)
  Mark(Mark)
}

///|
fn Style::wraps(self : Style) -> Array[Wrap] {
  let out = []
  if self.link is Some(link) {
    out.push(Wrap::Link(link))
  }
  for mark in ([Strike, Bold, Italic] : Array[Mark]) {
    if self.has(mark) {
      out.push(Mark(mark))
    }
  }
  out
}

///|
/// The text as Markdown, in one line for a heading or for the cell of a table.
fn markdown_inlines(
  text : Inlines,
  one_line~ : Bool,
  cell~ : Bool = false,
) -> String {
  let pieces = markdown_pieces(text, one_line)
  let out = marked(pieces, cell)
  // Within a word Markdown reads some marks as text. A word has one style then.
  if changes_in_word(pieces) && !reads_as(out, pieces, cell) {
    marked(markdown_pieces(text, one_line, by_word=true), cell)
  } else {
    out
  }
}

///|
fn changes_in_word(pieces : Array[Chunk]) -> Bool {
  for i in 1..<pieces.length() {
    let a = pieces[i - 1]
    let b = pieces[i]
    if !a.is_gap() && !b.is_gap() && a.style.emphasis() != b.style.emphasis() {
      return true
    }
  }
  false
}

///|
/// Whether the parser finds the text of the pieces in it, as a paragraph or as a cell.
fn reads_as(markdown : String, pieces : Array[Chunk], cell : Bool) -> Bool {
  let source = if cell { "| \{markdown} |\n| --- |" } else { markdown }
  let inlines = match @markdown.parse(source).blocks {
    [Paragraph(inlines)] if !cell => inlines
    [Table({ header: [inlines], .. })] => inlines
    _ => return false
  }
  let found = inlines
    .iter()
    .map(one => {
      match one {
        Text(span) => span.text
        Image(_) => "\u{FFFC}"
        Math(formula) => formula.source
      }
    })
    .join("")
  found.trim() == pieces.iter().map(piece => piece.text).join("").trim()
}

///|
/// The styles that asterisks and tildes stand for.
fn Style::emphasis(self : Style) -> (Bool, Bool, Bool) {
  (self.bold, self.italic, self.strike)
}

///|
fn marked(pieces : Array[Chunk], cell : Bool) -> String {
  let out = StringBuilder()
  let open : Array[Wrap] = []
  // The ones of them with underscores.
  let underscored : Array[Wrap] = []
  // How many asterisks were just written that end something.
  let mut ended = 0
  let close = () => {
    let mark = match open.pop() {
      Some(Link(link)) => "](\{markdown_target(link.url, link.title)})"
      Some(Mark(mark) as wrap) =>
        if underscored.last() == Some(wrap) {
          ignore(underscored.pop())
          "_".repeat(delimiter(mark).length())
        } else {
          delimiter(mark)
        }
      None => ""
    }
    out.write_string(mark)
    ended = if mark is ['*', ..] { ended + mark.length() } else { 0 }
  }
  for i, piece in pieces {
    ended = 0
    let mut wanted = piece.style.wraps()
    if piece.is_gap() {
      // A delimiter beside a space is text, so a space ends what has to end behind it, and starts
      // nothing but a link.
      let next = match pieces.get(i + 1) {
        Some(next) => next.style.wraps()
        None => []
      }
      while open.iter().any(wrap => !next.contains(wrap)) {
        close()
      }
      wanted = wanted.filter(wrap => wrap is Link(_) || open.contains(wrap))
    }
    while open.iter().any(wrap => !wanted.contains(wrap)) {
      close()
    }
    // What goes on the longest is outside, so that less has to be closed on the way.
    let length = (wrap : Wrap) => {
      let mut end = i
      while end < pieces.length() && pieces[end].style.wraps().contains(wrap) {
        end += 1
      }
      end - i
    }
    let missing = wanted.filter(wrap => !open.contains(wrap))
    missing.sort_by((a, b) => length(b) - length(a))
    for wrap in missing {
      let mut mark = match wrap {
        Link(_) => "["
        Mark(mark) => delimiter(mark)
      }
      if ended > 0 && mark is ['*', ..] && ended + mark.length() > 3 {
        // More than three asterisks beside each other are read as something else.
        mark = "_".repeat(mark.length())
        underscored.push(wrap)
      }
      ended = 0
      out.write_string(mark)
      open.push(wrap)
    }
    match piece.atom {
      Some(Picture(picture)) => out.write_string(markdown_picture(picture))
      _ => {
        let before = if i > 0 { pieces[i - 1].text } else { "\n" }
        let after = if i + 1 < pieces.length() {
          pieces[i + 1].text
        } else {
          "\n"
        }
        out.write_string(
          if piece.text == "\n" {
            "\\\n"
          } else if piece.style.code {
            let code = code_span(piece.text)
            // A cell ends at a bar, in code too.
            if cell {
              code.replace_all(old="|", new="\\|")
            } else {
              code
            }
          } else {
            escaped(piece.text, before, after)
          },
        )
      }
    }
  }
  while !open.is_empty() {
    close()
  }
  out.to_string()
}

///|
fn delimiter(mark : Mark) -> String {
  match mark {
    Bold => "**"
    Strike => "~~"
    _ => "*"
  }
}

///|
/// Text in backticks, with a space inside where the parser takes one off.
fn code_span(text : String) -> String {
  let fence = fence_for(text, 1)
  let pad = if text.has_prefix("`") ||
    text.has_suffix("`") ||
    (text.has_prefix(" ") && text.has_suffix(" ") && !is_blank(text)) {
    " "
  } else {
    ""
  }
  fence + pad + text + pad + fence
}

///|
/// The runs with each line break and each space at an end of a style on its own. Such a space has
/// only the styles of both sides, for a delimiter beside a space is text. `by_word` leaves a word
/// the styles that all of it has.
fn markdown_pieces(
  text : Inlines,
  one_line : Bool,
  by_word~ : Bool = false,
) -> Array[Chunk] {
  // What Markdown has not is gone first, so that a run is as long as it can be.
  let flat = InlinesBuilder()
  for run in text.runs {
    let style = { ..run.style, underline: false, color: None, highlight: None, }
    match run.atom {
      Some(Picture(_) as atom) => flat.add_atom(atom, { ..style, code: false, })
      Some(Mention(mention)) => flat.add_text(mention.label, style)
      None => {
        let part = text.text[run.start:run.end].to_owned()
        flat.add_text(
          if one_line || style.code {
            part.replace_all(old="\n", new=" ")
          } else {
            part
          },
          style,
        )
      }
    }
  }
  let flat = flat.done()
  let pieces : Array[Chunk] = []
  for run in flat.runs {
    let { style, atom, .. } = run
    let push = (from : Int32, to : Int32) => {
      if from < to {
        pieces.push({ text: flat.text[from:to].to_owned(), style, atom, })
      }
    }
    if style.code || atom is Some(_) {
      push(run.start, run.end)
      continue
    }
    // Each line with the spaces at its ends apart.
    let unit = (i : Int32) => flat.text.code_unit_at(i).to_int()
    let mut line = run.start
    while line < run.end {
      let mut end = line
      while end < run.end && unit(end) != '\n' {
        end += 1
      }
      let mut from = line
      while from < end && is_space(unit(from)) {
        from += 1
      }
      let mut to = end
      while to > from && is_space(unit(to - 1)) {
        to -= 1
      }
      push(line, from)
      push(from, to)
      push(to, end)
      if end < run.end {
        push(end, end + 1)
      }
      line = end + 1
    }
  }
  // Breaks at the ends of a text are none in Markdown.
  while pieces.last() is Some({ text: "\n", style: { code: false, .. }, .. }) {
    ignore(pieces.pop())
  }
  let within = (style : Style, other : Style) => {
    ..style,
    bold: style.bold && other.bold,
    italic: style.italic && other.italic,
    strike: style.strike && other.strike,
  }
  if by_word {
    let mut start = 0
    while start < pieces.length() {
      let mut end = start + 1
      if !pieces[start].is_gap() {
        let mut all = pieces[start].style
        while pieces.get(end) is Some(piece) && !piece.is_gap() {
          all = within(all, piece.style)
          end += 1
        }
        for i in start..<end {
          pieces[i] = { ..pieces[i], style: within(pieces[i].style, all), }
        }
      }
      start = end
    }
  }
  let narrow = (from : Int32, to : Int32, step : Int32) => {
    let mut beside = plain_style
    let mut i = from
    while i != to {
      let piece = pieces[i]
      if piece.is_gap() {
        pieces[i] = { ..piece, style: within(piece.style, beside), }
      } else {
        beside = piece.style
      }
      i += step
    }
  }
  narrow(0, pieces.length(), 1)
  narrow(pieces.length() - 1, -1, -1)
  pieces
}

///|
/// Whether the piece is only space.
fn Chunk::is_gap(self : Chunk) -> Bool {
  self.atom is None &&
  !self.style.code &&
  is_space(self.text.code_unit_at(0).to_int())
}

///|
/// Text that is read as itself. `before` and `after` are what is beside it, "\n" at an end of a
/// line.
fn escaped(text : String, before : String, after : String) -> String {
  let length = text.length()
  let unit = (i : Int32) => {
    if i < 0 {
      if before.is_empty() {
        0
      } else {
        before.code_unit_at(before.length() - 1).to_int()
      }
    } else if i >= length {
      if after.is_empty() {
        0
      } else {
        after.code_unit_at(0).to_int()
      }
    } else {
      text.code_unit_at(i).to_int()
    }
  }
  let starts = unit(-1) == '\n'
  if is_space(unit(0)) && (starts || unit(length) == '\n') {
    // Only spaces, which go at the end of a line and are an indent at its start.
    return text
      .replace_all(old=" ", new="&#32;")
      .replace_all(old="\t", new="&#9;")
  }
  let mut digits = 0
  while digits < length && unit(digits) is ('0'..<='9') {
    digits += 1
  }
  let out = StringBuilder()
  let mut at = 0
  for c in text {
    let i = at
    at += c.utf16_len()
    let next = unit(at)
    let escape = match c {
      '\\' | '`' | '*' | '[' | ']' | '<' | '~' | '|' => true
      '_' => !(is_word(unit(i - 1)) && is_word(next))
      '&' => next == '#' || is_word(next)
      '!' => next == '[' || next == 0xFFFC || at == length
      '#' | '+' | '-' | '>' | '=' => starts && i == 0
      // "www.", "https://" and an address with "@" are links where they stand.
      '@' => i > 0 && at < length
      '.' =>
        (starts && i == digits && digits > 0) ||
        (unit(i - 1) is ('w' | 'W') && unit(i - 2) is ('w' | 'W'))
      ')' => starts && i == digits && digits > 0
      ':' => next == '/' || (starts && i == 0)
      _ => false
    }
    if escape {
      out.write_char('\\')
    }
    out.write_char(c)
  }
  out.to_string()
}
