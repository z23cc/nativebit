///|
/// Quotes and items nest this deep, as in the markdown package. A block drops the levels below.
let max_levels : Int32 = 32

///|
#derive(Eq, Debug)
pub(all) enum HeadingLevel {
  H1
  H2
  H3
  H4
  H5
  H6
}

///|
/// 1 to 6.
pub fn HeadingLevel::to_int(self : HeadingLevel) -> Int32 {
  match self {
    H1 => 1
    H2 => 2
    H3 => 3
    H4 => 4
    H5 => 5
    H6 => 6
  }
}

///|
/// The level for 1 to 6. Other numbers take the nearest.
pub fn HeadingLevel::of(n : Int32) -> HeadingLevel {
  match n {
    2 => H2
    3 => H3
    4 => H4
    5 => H5
    _ => if n > 5 { H6 } else { H1 }
  }
}

///|
/// What an item draws beside its first block.
#derive(Eq, Debug)
pub(all) enum Marker {
  Bullet
  /// The number its list starts at. The number of the item itself comes from its place.
  Ordered(Int32)
  /// Whether the task is done.
  Task(Bool)
}

///|
/// A container around a block, with its id.
#derive(Eq, Debug)
pub(all) enum Level {
  Quote(UInt64)
  Item(UInt64, Marker)
}

///|
/// A block of the app: `kind` says which, `data` is the app's own, and `text` stands for it where
/// there is only text.
#derive(Eq, Debug)
pub(all) struct Custom {
  kind : String
  data : String
  text : String
}

///|
#derive(Eq, Debug)
pub(all) enum Body {
  Paragraph(Inlines)
  Heading(HeadingLevel, Inlines)
  /// The language and the code.
  Code(String, String)
  Divider
  Picture(Picture)
  Custom(Custom)
}

///|
/// A block of a document.
///
/// `levels` are the quotes and list items around it, from the outside in. Each block names its own,
/// so any list of blocks is a document and none has to be repaired. How they are read together:
///
/// - Neighbors are in one container when their levels name the same containers down to it: a quote
///   or an item with the same id at the same depth. What is between two stretches of a container
///   parts them: they are read as two that happen to have one id, and are one again when it goes.
/// - The first block of an item is its head. It shows the marker, and its marker is that of the
///   whole item. Another marker beside the same id, which edits of two peers can leave, says nothing
///   until its block becomes a head. `SetChecked` writes one marker into all of them.
/// - Items beside each other in the same container are one list. Those with `Ordered(n)` of the same
///   `n` count on from `n`.
#derive(Eq, Debug)
pub struct Block {
  /// Names the block, and its text in a `Pos`. No other block of the document has it. The upper
  /// half is the site that made it, see `Editor::new`.
  id : UInt64
  levels : ReadOnlyArray[Level]
  body : Body
}

///|
/// A block with clean text and at most 32 levels. The id 0 is none: `Document::new` gives one. A
/// list starts at 0 to 999999999.
pub fn Block::new(
  body : Body,
  levels~ : Array[Level] = [],
  id~ : UInt64 = 0UL,
) -> Block {
  {
    id,
    levels: if levels.is_empty() {
      no_levels
    } else {
      ReadOnlyArray::from_array(
        levels[:max_levels]
        .iter()
        .map(level => {
          match level {
            Item(id, Ordered(n)) =>
              Item(id, Ordered(n.clamp(min=0, max=999999999)))
            _ => level
          }
        })
        .collect(),
      )
    },
    body: body.cleaned(),
  }
}

///|
let no_levels : ReadOnlyArray[Level] = []

///|
fn Body::cleaned(self : Body) -> Body {
  match self {
    Paragraph(_) | Heading(_, _) | Divider => self
    Code(language, code) => Code(clean_line(language), clean(code))
    Picture(picture) => Picture(picture.cleaned())
    Custom(custom) =>
      Custom({
        kind: clean_line(custom.kind),
        data: clean(custom.data),
        text: clean(custom.text),
      })
  }
}

///|
/// The text of a paragraph, a heading or code. The other blocks have none and are atoms: they are
/// selected and deleted as a whole.
pub fn Body::inlines(self : Body) -> Inlines? {
  match self {
    Paragraph(text) | Heading(_, text) => Some(text)
    Code(_, code) => Some(from_clean(code, plain_style))
    Divider | Picture(_) | Custom(_) => None
  }
}

///|
/// The text alone, without a copy, and "" for an atom.
fn Body::raw_text(self : Body) -> String {
  match self {
    Paragraph(text) | Heading(_, text) => text.text
    Code(_, code) => code
    Divider | Picture(_) | Custom(_) => ""
  }
}

///|
fn Body::is_text(self : Body) -> Bool {
  self is (Paragraph(_) | Heading(_, _) | Code(_, _))
}

///|
/// The same kind of block with other text. Code keeps only the characters, an atom nothing.
fn Body::with_inlines(self : Body, text : Inlines) -> Body {
  match self {
    Paragraph(_) => Paragraph(text)
    Heading(level, _) => Heading(level, text)
    Code(language, _) => Code(language, text.plain_text())
    Divider | Picture(_) | Custom(_) => self
  }
}

///|
/// How many places of `Pos` follow the first: the length of the text, or 1 for an atom.
fn Block::extent(self : Block) -> Int32 {
  if self.body.is_text() {
    self.body.raw_text().length()
  } else {
    1
  }
}

///|
/// The opening mark of the block: the block without its text.
fn Block::mark(self : Block) -> Block {
  { ..self, body: self.body.with_inlines(no_inlines), }
}

///|
/// The block between two offsets of its text.
fn Block::part(self : Block, from : Int32, to : Int32) -> Block {
  guard self.body.inlines() is Some(text) else { return self }
  { ..self, body: self.body.with_inlines(text.slice(from, to)), }
}

///|
/// Whether this names the same container as `other`, whatever the marker.
fn Level::is_same(self : Level, other : Level) -> Bool {
  match (self, other) {
    (Quote(a), Quote(b)) => a == b
    (Item(a, _), Item(b, _)) => a == b
    _ => false
  }
}

///|
fn Level::id(self : Level) -> UInt64 {
  match self {
    Quote(id) | Item(id, _) => id
  }
}

///|
/// How many containers two neighbors share.
fn shared(a : Block, b : Block) -> Int32 {
  let most = a.levels.length().min(b.levels.length())
  let mut n = 0
  while n < most && a.levels[n].is_same(b.levels[n]) {
    n += 1
  }
  n
}

///|
/// A document as a value, for files and for a look back. It has one block at least, and no two
/// blocks with one id.
#derive(Eq, Debug)
pub struct Document {
  blocks : ReadOnlyArray[Block]
}

///|
/// A document of `blocks`. One that has no id, or the id of an earlier block, gets a new one.
/// Without a block it is one empty paragraph.
pub fn Document::new(blocks : Array[Block]) -> Document {
  let seen : Map[UInt64, Unit] = Map([])
  let taken : Map[UInt64, Unit] = Map([])
  let mut last = 0UL
  each_id(blocks[:], id => {
    taken[id] = ()
    if id <= last_serial {
      last = last.max(id)
    }
  })
  let out = blocks.map(block => {
    let block = if block.id == 0UL || seen.contains(block.id) {
      last = free_serial(taken, 0UL, last)
      { ..block, id: last, }
    } else {
      block
    }
    seen[block.id] = ()
    block
  })
  if out.is_empty() {
    out.push(Block::new(Paragraph(no_inlines), id=1UL))
  }
  { blocks: ReadOnlyArray::from_array(out), }
}

///|
/// The lower half of an id ends here. The next one would be of another site.
let last_serial : UInt64 = 0xFFFFFFFFUL

///|
/// The next lower half after `serial` whose id at the site is not taken, which it is then. After
/// the last one it goes on from the first.
fn free_serial(
  taken : Map[UInt64, Unit],
  site : UInt64,
  serial : UInt64,
) -> UInt64 {
  let mut serial = serial
  while true {
    serial = if serial >= last_serial { 1UL } else { serial + 1UL }
    if !taken.contains(site + serial) {
      break
    }
  }
  taken[site + serial] = ()
  serial
}

///|
/// Calls `f` with the ids of the blocks and of what they are in.
fn each_id(blocks : ArrayView[Block], f : (UInt64) -> Unit) -> Unit {
  for block in blocks {
    f(block.id)
    for level in block.levels {
      f(level.id())
    }
  }
}
