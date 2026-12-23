///|
/// How much a reader takes in before it stops. Text from elsewhere can be of any size.
let max_units : Int32 = 2000000

///|
let max_blocks : Int32 = 20000

///|
/// What came of a text in a format that has no errors.
pub struct Imported {
  document : Document
  /// Whether the text was larger than the limits, so that its end is missing.
  cut : Bool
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
    { head: no_inlines, blocks: self.blocks, }
  }
}

///|
/// The blocks of a slice as those of a document, with its head as a paragraph.
fn Slice::to_blocks(self : Slice) -> Blocks {
  let list = self.blocks.iter().collect()
  if !self.head.is_empty() || list.is_empty() {
    list.insert(0, { id: 0UL, levels: no_levels, body: Paragraph(self.head), })
  }
  { list, index: Map([]), numbered: 0, }
}

///|
/// Collects the blocks that a reader finds, up to the limit.
priv struct Collector {
  blocks : Array[Block]
  mut serial : UInt64
  mut cut : Bool
  most : Int32
}

///|
fn Collector::Collector(most : Int32) -> Collector {
  { blocks: [], serial: 0UL, cut: false, most, }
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
fn Collector::done(self : Collector) -> Imported {
  { document: Document::new(self.blocks), cut: self.cut, }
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
  let out = Collector(max_blocks)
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
    Divider => "---"
  }
}
