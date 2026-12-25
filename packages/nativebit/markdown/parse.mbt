///|
/// Reads Markdown: CommonMark's headings, paragraphs, quotes, lists, code, rules, links, images,
/// emphasis and link definitions, and GitHub's tables, task lists, `~~strikethrough~~` and bare
/// addresses.
///
/// What differs from CommonMark:
///
/// - HTML is text, as written.
/// - Emphasis beside CJK text needs no blanks around it, a bare address ends where CJK text goes
///   on, and a line break between two CJK characters is no blank.
/// - Of the named character references only the common ones are read.
/// - Quotes and list items nest 32 deep. Deeper markers are text.
/// - A single `~` is no strikethrough, since `1~5` is a range. A table has at most 128 columns.
///
/// Any text gives a document, in time linear in its length. Formulas are read with `math`, and
/// without it their marks are text.
pub fn parse(text : String, math? : MathSyntax) -> Document {
  let stream = Stream::new(math?)
  stream.update(text, growing=false)
  { blocks: stream.blocks(), }
}

///|
/// Reads a text that is still being written. Only its end is read again when it grows: the blocks
/// before the last one stay as they are, and are the very same values.
///
/// While the text grows, what is open at its end shows as if it were closed, so that nothing jumps
/// when the rest arrives: `**bold` is bold, `[a](htt` is `a`, and a marker or a fence with nothing
/// after it yet is not shown. A formula shows as it is written until its end arrives. The document of
/// the finished text is the one that `parse` gives.
///
/// A link definition can change any block before it. A text that has one is read whole each time.
struct Stream {
  math : MathSyntax?
  mut text : String
  /// The blocks before `from`, an offset in `text`, and those after it.
  settled : Array[Block]
  mut tail : Array[Block]
  mut from : Int32
  mut kept : Int32
  mut grew : Bool
}

///|
pub fn Stream::new(math? : MathSyntax) -> Stream {
  { math, text: "", settled: [], tail: [], from: 0, kept: 0, grew: true, }
}

///|
/// Takes the whole text as it is now. `growing` says that more may come.
pub fn Stream::update(
  self : Stream,
  text : String,
  growing~ : Bool = true,
) -> Unit {
  self.grew = text.has_prefix(self.text)
  if !self.grew {
    self.settled.clear()
    self.from = 0
  }
  self.text = text
  self.kept = self.settled.length()
  let tail = slice(text, self.from, text.length())
  let mut blocks = Blocks::new(tail, self.math)
  let mut settled = blocks.read(growing~)
  if (!blocks.definitions.is_empty() || !blocks.footnotes.is_empty()) &&
    self.from > 0 {
    self.settled.clear()
    self.kept = 0
    self.from = 0
    blocks = Blocks::new(text, self.math)
    settled = blocks.read(growing~)
  }
  let whole = !blocks.definitions.is_empty() || !blocks.footnotes.is_empty()
  self.tail = []
  for node in blocks.open[0].children {
    let block = blocks.build(node)
    if !whole && node.start < settled {
      self.settled.push(block)
    } else {
      self.tail.push(block)
    }
  }
  if !blocks.footnotes.is_empty() {
    self.tail = blocks.finish_footnotes(self.tail)
  }
  if !whole {
    self.from += settled
  }
}

///|
/// Footnote numbers in first-use order.
priv struct Notes {
  numbers : Map[String, Int32]
  order : Array[String]
}

///|
fn Notes::number(self : Notes, id : String) -> Int32 {
  match self.numbers.get(id) {
    Some(n) => n
    None => {
      self.order.push(id)
      self.numbers[id] = self.order.length()
      self.order.length()
    }
  }
}

///|
fn fix_note_inlines(notes : Notes, inlines : Array[Inline]) -> Array[Inline] {
  inlines.map(inline => {
    match inline {
      Text(span) =>
        if span.tag is Footnote &&
          span.link is Some(link) &&
          link.url.has_prefix("#fn-") {
          let id = slice(link.url, 4, link.url.length())
          Text({ ..span, text: notes.number(id).to_string(), })
        } else {
          Text(span)
        }
      other => other
    }
  })
}

///|
fn fix_note_blocks(notes : Notes, blocks : Array[Block]) -> Array[Block] {
  blocks.map(block => {
    match block {
      Paragraph(a) => Paragraph(fix_note_inlines(notes, a))
      Heading(n, a) => Heading(n, fix_note_inlines(notes, a))
      Quote(children) => Quote(fix_note_blocks(notes, children))
      List(data) =>
        List({
          ..data,
          items: data.items.map(item => {
            ..item,
            blocks: fix_note_blocks(notes, item.blocks),
          }),
        })
      Table(data) =>
        Table({
          ..data,
          header: data.header.map(cell => fix_note_inlines(notes, cell)),
          rows: data.rows.map(row => {
            row.map(cell => fix_note_inlines(notes, cell))
          }),
        })
      Details(open, summary, children) =>
        Details(
          open,
          fix_note_inlines(notes, summary),
          fix_note_blocks(notes, children),
        )
      other => other
    }
  })
}

///|
/// Numbers the footnote references of `blocks` in first-use order and
/// appends the definitions that are used, each opening with its number
/// linked back to the reference. A definition that refers to itself
/// numbers like any other; nothing is expanded twice.
fn Blocks::finish_footnotes(
  self : Blocks,
  blocks : Array[Block],
) -> Array[Block] {
  let notes : Notes = { numbers: Map([]), order: [], }
  let out = fix_note_blocks(notes, blocks)
  let mut i = 0
  while i < notes.order.length() {
    let id = notes.order[i]
    let raw = match self.footnotes.get(id) {
      Some(text) => text
      None => ""
    }
    let spans = fix_note_inlines(
      notes,
      read_inlines(
        raw,
        self.definitions,
        self.math,
        growing=false,
        footnotes=self.footnotes,
      ),
    )
    let para : Array[Inline] = [
      Text(Span::new("\{notes.numbers[id]}. ", link=Link::new("#fnref-" + id))),
      ..spans,
    ]
    out.push(Paragraph(para))
    i += 1
  }
  out
}

///|
/// How many blocks at the start the last update left as they were.
pub fn Stream::kept(self : Stream) -> Int32 {
  self.kept
}

///|
/// Whether the last update only added to the text: what stood in it still stands where it was.
pub fn Stream::grew(self : Stream) -> Bool {
  self.grew
}

///|
/// The blocks from `start` on.
pub fn Stream::blocks(self : Stream, start~ : Int32 = 0) -> Array[Block] {
  let start = start.max(0)
  let settled = self.settled.length()
  let blocks = self.settled[start.min(settled):].to_owned()
  blocks.append(self.tail[(start - settled).max(0).min(self.tail.length()):])
  blocks
}

///|
/// Turns what was read into the document. The nesting is bounded, so recursion is too.
fn Blocks::build(self : Blocks, node : Node) -> Block {
  let src = self.src
  let inlines = (range : Range, growing : Bool) => {
    let text = slice(src, range.start, range.end)
    // The row was split at its bars, so an escaped bar is one also in code.
    let text = if text.contains("\\|") {
      text.replace_all(old="\\|", new="|")
    } else {
      text
    }
    read_inlines(
      text,
      self.definitions,
      self.math,
      growing~,
      footnotes=self.footnotes,
    )
  }
  match node.kind {
    Root | Quote => Quote(node.children.map(child => self.build(child)))
    Paragraph => Paragraph(self.text_of(node))
    Heading(level) => Heading(level, self.text_of(node))
    Rule => Rule
    Fenced(_, _, _, info) => {
      let info = unescape(info.trim().to_owned())
      let mut end = 0
      while end < info.length() && !is_space(at(info, end)) {
        end += 1
      }
      Code({
        language: slice(info, 0, end),
        code: node_code(node, false),
        open: node.growing,
      })
    }
    Indented => {
      let code = node_code(node, true)
      Code({ language: "", code, open: node.growing, })
    }
    Table(align, header) => {
      let columns = align.length()
      let last = node.lines.length() - 1
      Table({
        align,
        header: split_row(src, header, columns).map(cell => {
          inlines(cell, node.growing && last < 0)
        }),
        rows: node.lines.mapi((i, line) => {
          let cells = split_row(src, line, columns)
          cells.mapi((k, cell) => {
            inlines(cell, node.growing && i == last && k == cells.length() - 1)
          })
        }),
      })
    }
    List(marker) =>
      List({
        start: marker.start,
        tight: !node.loose,
        items: node.children.map(item => self.build_item(item)),
      })
    Details(open) =>
      Details(
        open,
        if node.summary.unwrap_or("") is "" {
          []
        } else {
          read_inlines(
            node.summary.unwrap_or(""),
            self.definitions,
            self.math,
            growing=false,
            footnotes=self.footnotes,
          )
        },
        node.children.map(child => self.build(child)),
      )
    Item(_) => Quote([])
  }
}

///|
fn Blocks::build_item(self : Blocks, item : Node) -> ListItem {
  let mut checked = None
  if item.children is [{ kind: Paragraph, lines, .. }, ..] {
    let { start, end, } = lines[0]
    let c = at(self.src, start + 1)
    if end - start > 4 &&
      at(self.src, start) == '[' &&
      (c == ' ' || c == 'x' || c == 'X') &&
      at(self.src, start + 2) == ']' &&
      is_blank(at(self.src, start + 3)) {
      checked = Some(c != ' ')
      let mut from = start + 4
      while from < end && is_blank(at(self.src, from)) {
        from += 1
      }
      lines[0] = { start: from, end, }
    }
  }
  { checked, blocks: item.children.map(child => self.build(child)), }
}

///|
fn Blocks::text_of(self : Blocks, node : Node) -> Array[Inline] {
  let text = join_lines(self.src, node.lines)
  let mut end = text.length()
  while end > 0 && is_blank(at(text, end - 1)) {
    end -= 1
  }
  read_inlines(
    slice(text, 0, end),
    self.definitions,
    self.math,
    growing=node.growing,
    footnotes=self.footnotes,
  )
}

///|
/// The lines of code without the last line break, and without blank lines around it when nothing
/// but its indent says that it is code.
fn node_code(node : Node, trim : Bool) -> String {
  let code = node.code.to_string()
  let mut end = code.length()
  if trim {
    let mut p = end
    while p > 0 {
      p -= 1
      if at(code, p) == '\n' {
        end = p
      } else if !is_blank(at(code, p)) {
        break
      }
    }
  } else if end > 0 {
    end -= 1
  }
  slice(code, 0, end)
}
