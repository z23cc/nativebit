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
  let tally = self.tally.unwrap_or_else(() => {
    counts: Map([]),
    changed: Map([]),
    sum: no_counts,
  })
  if self.tally is None {
    self.tally = Some(tally)
    self.recount(blocks.list)
  }
  for id in tally.changed.keys() {
    let was = tally.counts.get(id).unwrap_or(no_counts)
    let now = match blocks.text(id) {
      Some(text) => Counts::of(text.text)
      None => no_counts
    }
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
    for row in 0..<table.rows.length() {
      for column in 0..<table.columns.length() {
        f(table.cell(row, column))
      }
    }
  } else {
    f(self.id)
  }
}

///|
fn Counts::of(text : String) -> Counts {
  let mut characters = 0
  for at = 0; at < text.length(); at = @graphemes.next_boundary(text, at) {
    characters += 1
  }
  { characters, units: text.length(), words: count_words(text), }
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
