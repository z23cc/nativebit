///|
/// How much text a document has. What parts two blocks or two cells counts nothing. A line break in
/// a block and an atom in its text are a character each, and no word.
#derive(Eq, Debug)
pub struct Counts {
  /// As a reader sees them: an emoji of a family is one.
  characters : Int32
  /// The length of the texts as strings.
  units : Int32
  /// Runs with a letter or a digit, and in Chinese and Japanese each character, which is also how
  /// the caret moves by words.
  words : Int32
}

///|
/// The counts of each text, their sum, and which texts may have changed since.
priv struct Tally {
  counts : Map[UInt64, Counts]
  changed : Map[UInt64, Unit]
  mut sum : Counts
}

///|
let no_counts : Counts = { characters: 0, units: 0, words: 0, }

///|
/// How much text there is. The first call looks at the whole document, and those after it only at
/// the texts that have changed.
pub fn Editor::counts(self : Editor) -> Counts {
  let blocks = self.document_blocks()
  if self.tally is None {
    self.tally = Some({ counts: Map([]), changed: Map([]), sum: no_counts, })
    self.recount(blocks.list)
  }
  guard! self.tally is Some(tally)
  for id in tally.changed.keys() {
    let was = tally.counts.get(id).unwrap_or(no_counts)
    let now = Counts::of(blocks.text(id).map_or("", text => text.text))
    if now.units == 0 {
      tally.counts.remove(id)
    } else {
      tally.counts[id] = now
    }
    let { characters, units, words, } = tally.sum
    tally.sum = {
      characters: characters + now.characters - was.characters,
      units: units + now.units - was.units,
      words: words + now.words - was.words,
    }
  }
  tally.changed.clear()
  tally.sum
}

///|
/// The texts of these blocks may have changed.
fn Editor::recount(self : Editor, blocks : Array[Block]) -> Unit {
  guard self.tally is Some({ changed, .. }) else { return }
  for block in blocks {
    block.each_text(id => changed[id] = ())
  }
}

///|
/// Calls `f` with what `Pos` has for the text of the block, or for that of each cell.
pub fn Block::each_text(self : Block, f : (UInt64) -> Unit) -> Unit {
  if self.body is Table(table) {
    table.names().each(f)
  } else {
    f(self.id)
  }
}

///|
fn Counts::of(text : String) -> Counts {
  let (characters, units) = characters_in(text)
  { characters, units, words: count_words(text), }
}

///|
/// How many characters a text has, or its start with at most `most` of them, and where that ends.
fn characters_in(text : String, most~ : Int32 = 2147483647) -> (Int32, Int32) {
  for n = 0, at = 0; n < most && at < text.length(); {
    continue n + 1, @graphemes.next_boundary(text, at)
  } nobreak {
    (n, at)
  }
}

///|
/// Refuses each step here that would leave more than `most` characters, unless it adds none. A paste
/// is cut to what fits, and a composition when it ends. Undo, redo and peers may go over it.
pub fn Editor::limit(self : Editor, most : Int32?) -> Unit {
  self.most = most
}

///|
/// The characters, when there is a limit.
fn Editor::size(self : Editor) -> Int32 {
  self.most.map_or(0, _ => self.counts().characters)
}

///|
/// How far the document is over the limit, or over `was` when that is more.
fn Editor::over(self : Editor, was : Int32) -> Int32 {
  self.size() - self.most.unwrap_or(0).max(was)
}

///|
/// The start of a slice that there is room for, when the size was `was` before the step.
fn Editor::fit(self : Editor, slice : Slice, was : Int32) -> Slice raise Stop {
  guard self.most is Some(_) else { return slice }
  let room = -self.over(was)
  let head = slice.head.slice(0, characters_in(slice.head.text, most=room).1)
  let mut left = room - characters_in(slice.head.text).0
  let blocks = []
  for block in slice.blocks {
    let texts = if block.body is Table(table) {
      table.rows.iter().flat_map(row => row.texts.iter().map(text => text.text))
    } else {
      Iter::singleton(block.body.raw_text())
    }
    let size = texts.fold(init=0, (n, text) => n + characters_in(text).0)
    if size <= left {
      blocks.push(block)
    } else if left > 0 && block.body.is_text() {
      let end = characters_in(block.body.raw_text(), most=left).1
      blocks.push(block.part(0, end))
    }
    left -= size
  }
  let out = { ..slice, head, blocks: ReadOnlyArray::from_array(blocks), }
  guard !out.is_empty() || slice.is_empty() else { raise Refused }
  out
}

///|
/// Ends a composition that is over the limit, without the end of its text. Not under the lock.
fn Editor::trim_composition(self : Editor) -> Bool {
  guard self.state.compose is Some(was) else { return false }
  let over = self.over(self.size() - was.grown)
  guard over > 0 else { return false }
  let end = characters_in(was.text, most=characters_in(was.text).0 - over).1
  // The host sent all of the text, so its place is as of before this edit.
  let placed = self.work.placed
  let text = was.text[:end].to_owned()
  // The step may be in another cell.
  let here : Pos = { text: self.blocks.list[0].id, offset: 0, }
  self.leave_cell()
  let done = self.compose_text(text, (end, end), None, was.entry.at_ms)
  ignore(self.enter_cell(Range(here, here)))
  guard done else { return false }
  self.work.placed = placed
  self.end_compose()
  true
}

///|
/// Marks as in "don't", "3.14" and "a_b" are within a word, as Unicode has them.
fn count_words(text : String) -> Int32 {
  let mut words = 0
  // Whether a letter (1) or a digit (2) was last, and which of them was before one of those marks.
  let mut last = 0
  let mut joined = 0
  for c in text {
    let kind = match c {
      // What belongs to the character before it.
      '_'
      | '\u{300}'..<='\u{36F}'
      | '\u{200C}'..<='\u{200F}'
      | '\u{20D0}'..<='\u{20FF}'
      | '\u{FE00}'..<='\u{FE0F}'
      | '\u{E0000}'..<='\u{E01EF}' => continue
      '\'' | '’' | '.' => -3
      ',' | ';' => -2
      '·' => -1
      '0'..<='9' | '\u{FF10}'..<='\u{FF19}' => 2
      '\u{FFFC}' => 0
      c if c.is_whitespace() || @markdown.is_punctuation(c.to_int()) => 0
      '\u{3005}'..<='\u{3007}'
      | '\u{3040}'..<='\u{9FFF}'
      | '\u{F900}'..<='\u{FAFF}'
      | '\u{20000}'..<='\u{3FFFF}' => 3
      _ => 1
    }
    if kind == 3 || (kind > 0 && last == 0 && joined != kind) {
      words += 1
    }
    joined = if kind < 0 { -kind & last } else { 0 }
    last = if kind is (1 | 2) { kind } else { 0 }
  }
  words
}
