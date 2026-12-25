///|
/// How much a reader takes in before it stops. Text from elsewhere can be of any size.
let max_units : Int32 = 2000000

///|
let max_blocks : Int32 = 20000

///|
/// How many pieces of one style each a block of a page may have. A block is laid out as a whole, in
/// time that grows with its lines times its pieces: 4000 take a tenth of a second, 400000 minutes.
let max_runs : Int32 = 4000

///|
/// What came of a text in a format that has no errors.
pub struct Imported {
  document : Document
  /// Whether the text was larger than the limits, so that its end is missing.
  cut : Bool
  priv whole : Bool
  priv closed : Bool
}

///|
/// What to paste of it. A paragraph at the start goes into the text at the caret, as people expect
/// of lines from elsewhere, and that text goes on in the last block, unless it is code. What
/// `Editor::copy` gave comes through `write_html` as it was.
pub fn Imported::to_slice(self : Imported) -> Slice {
  let { document: { blocks, }, closed, .. } = self
  if self.whole {
    { head: no_inlines, blocks, closed, }
  } else if blocks.length() > 1 &&
    blocks[0].body is Paragraph(text) &&
    blocks[0].levels.is_empty() &&
    !text.is_empty() {
    { head: text, blocks: ReadOnlyArray::from_array(blocks[1:]), closed, }
  } else {
    { ..self.document.to_slice(), closed, }
  }
}

///|
/// Why a text is no document.
#derive(Eq, Debug)
pub(all) suberror FormatError {
  /// It says where and what is wrong.
  Invalid(String)
  /// It has more text or more blocks than the limits.
  TooLarge
}

///|
/// All of the document, to write it or to paste it. A single paragraph is only text, which goes
/// into the block that it is pasted in.
pub fn Document::to_slice(self : Document) -> Slice {
  if self.blocks.length() == 1 &&
    self.blocks[0].body is Paragraph(text) &&
    self.blocks[0].levels.is_empty() {
    Slice::text(text)
  } else {
    { head: no_inlines, blocks: self.blocks, closed: true, }
  }
}

///|
/// The blocks of a slice as those of a document, with its head as a paragraph.
fn Slice::to_blocks(self : Slice) -> Blocks {
  let list = self.blocks.iter().collect()
  if !self.head.is_empty() || list.is_empty() {
    list.insert(0, { id: 0UL, levels: no_levels, body: Paragraph(self.head), })
  }
  { list, index: Map([]), numbered: 0, outlines: Map([]), cells: Map([]), }
}

///|
/// Collects the blocks that a reader finds, up to the limit.
priv struct Collector {
  blocks : Array[Block]
  mut serial : UInt64
  mut cut : Bool
  /// Whether the first block is one of its own, see `Imported::to_slice`.
  mut whole : Bool
  /// What the source says of the end of a block, with the count of blocks up to it: whether the text
  /// that it is pasted in stays behind it.
  mut end : (Int32, Bool)
  most : Int32
  /// How many more cells all tables may have. A row with one cell can fill up to 64 of them, so it
  /// can be far more than there is text.
  mut cells : Int32
  /// How much text all addresses may have together. One that stands once in the source can be in
  /// each of many runs, so the document could be far larger than what it was read from.
  mut link_units : Int32
  /// The HTML in a Markdown file, see `Collector::take_html`.
  html : Array[String]
}

///|
/// A collector for a text of `units`.
fn Collector::Collector(most : Int32, units : Int32) -> Collector {
  {
    blocks: [],
    serial: 0UL,
    cut: false,
    whole: false,
    end: (-1, false),
    most,
    cells: most,
    link_units: units + 1000000,
    html: [],
  }
}

///|
fn Collector::id(self : Collector) -> UInt64 {
  self.serial += 1UL
  self.serial
}

///|
fn Collector::add(
  self : Collector,
  levels : ArrayView[Level],
  body : Body,
) -> Unit {
  if self.blocks.length() < self.most {
    let id = self.id()
    self.blocks.push(Block::new(body, levels=levels.iter().collect(), id~))
  } else {
    self.cut = true
  }
}

///|
/// Adds a table of rows of any length, as far as there is room for its cells.
fn Collector::add_table(
  self : Collector,
  levels : ArrayView[Level],
  columns : Array[Column],
  rows : Array[Array[Inlines]],
  header~ : Bool,
) -> Unit {
  let longest = rows.iter().fold(init=1, (n, row) => n.max(row.length()))
  let wide = longest.min(max_columns)
  let high = rows.length().min(max_cells.min(self.cells) / wide)
  if high > 0 {
    self.cells -= high * wide
    let columns = columns[:wide.min(columns.length())].to_owned()
    let rows = rows[:high].to_owned()
    self.add(levels, Table(Table::new(rows, columns~, header~)))
  }
  if longest > wide || rows.length() > high {
    self.cut = true
  }
}

///|
/// Whether there is room for one more use of this address.
fn Collector::affords(self : Collector, url : String, title : String) -> Bool {
  let units = url.length() + title.length()
  let fits = units <= self.link_units
  if fits {
    self.link_units -= units
  }
  fits
}

///|
fn Collector::done(self : Collector) -> Imported {
  let { blocks, cut, whole, .. } = self
  let closed = if self.end.0 == blocks.length() {
    self.end.1
  } else {
    blocks.last() is Some({ body: Code(_, _), .. })
  }
  { document: Document::new(blocks), cut, whole, closed, }
}

///|
/// The first `most` units of a text, and whether there were more.
fn capped(text : String, most : Int32) -> (String, Bool) {
  if text.length() > most {
    (text[:align_down(text, most)].to_owned(), true)
  } else {
    (text, false)
  }
}

///|
/// The text of a slice, with a line or more for each block. Items have their marker and are
/// indented by two spaces, quotes have ">".
pub fn write_text(slice : Slice) -> String {
  let blocks = slice.to_blocks()
  let outline = blocks.outline(0, blocks.list.length())
  let out = StringBuilder()
  for i, block in blocks.list {
    if i > 0 {
      out.write_char('\n')
    }
    for one in outline[i] {
      out.write_string(
        match one.level {
          Quote(_) => "> "
          Fold(_) => ""
          Item(_, _) if !one.first => "  "
          Item(_, Bullet) => "- "
          Item(_, Ordered(_)) => "\{one.number}. "
          Item(_, Task(done)) => if done { "[x] " } else { "[ ] " }
        },
      )
    }
    out.write_string(block.body.shown_text())
  }
  out.to_string()
}

///|
/// A paragraph for each line.
pub fn read_text(
  text : String,
  max_units~ : Int32 = max_units,
  max_blocks~ : Int32 = max_blocks,
) -> Imported {
  let (text, cut) = capped(text, max_units)
  let out = Collector(max_blocks, text.length())
  for line in clean(text).split("\n") {
    out.add([][:], Paragraph(from_clean(line.to_owned(), plain_style)))
  }
  out.cut = out.cut || cut
  out.done()
}

///|
/// What stands for the block where there is only text.
fn Body::shown_text(self : Body) -> String {
  match self {
    Paragraph(text) | Heading(_, text) => text.plain_text()
    Code(_, code) => code
    Picture(picture) => picture.alt
    Custom(custom) => custom.text
    Table(table) => table.plain_text()
    Divider => "---"
  }
}
