///|
/// Documents and slices from a seed, small enough that edits often meet.
priv struct Dice {
  rand : @random.Rand
  mut serial : UInt64
}

///|
fn Dice::Dice(seed : UInt64) -> Dice {
  // Ids of a site that no editor of these tests has.
  { rand: @random.Rand::pcg(seed, 7UL), serial: 9UL << 32, }
}

///|
fn Dice::below(self : Dice, n : Int32) -> Int32 {
  self.rand.int(limit=n)
}

///|
fn[A] Dice::pick(self : Dice, from : Array[A]) -> A {
  from[self.below(from.length())]
}

///|
fn Dice::id(self : Dice) -> UInt64 {
  self.serial += 1UL
  self.serial
}

///|
fn Dice::style(self : Dice) -> Style {
  let mut style = plain_style
  if self.below(2) == 0 {
    return style
  }
  for mark in ([Bold, Italic, Underline, Strike, Code] : Array[Mark]) {
    if self.below(4) == 0 {
      style = style.with_mark(mark, true)
    }
  }
  if self.below(5) == 0 {
    style = { ..style, link: Link::new("https://example.com/a", title=""), }
  }
  if self.below(6) == 0 {
    style = { ..style, color: Some(Tone(Red)), }
  }
  if self.below(6) == 0 {
    style = {
      ..style,
      highlight: Some(Rgb({ r: b'\x10', g: b'\xF0', b: b'\x80', })),
    }
  }
  style
}

///|
fn Dice::word(self : Dice) -> String {
  self.pick([
    "a", "b ", "word", " two words ", "中文", "e\u{301}", "👩‍👩‍👧",
    "🇫🇷🇩🇪", "👍🏽", "\n", "**", "`", "# ", "- ", "1. ", "x*y_z",
    "가", "\t", ">", "&amp;", "<b>", "~~", "[a](b)", "\\", "|",
  ])
}

///|
fn Dice::inlines(self : Dice) -> Inlines {
  let out = InlinesBuilder()
  for _ in 0..<self.below(4) {
    if self.below(6) == 0 {
      let atom : Atom = if self.below(2) == 0 {
        Mention({ kind: "user", id: "7", label: "@ann", })
      } else {
        Picture(Picture::new("https://example.com/p.png", alt="pic"))
      }
      out.add(Inlines::atom(atom, style=self.style()), 0, 1)
    } else {
      out.add_text(self.word(), self.style())
    }
  }
  out.done()
}

///|
fn Dice::body(self : Dice) -> Body {
  match self.below(12) {
    0 | 1 => Heading(HeadingLevel::of(self.below(6) + 1), self.inlines())
    2 | 3 => Code(self.pick(["", "mbt"]), self.inlines().plain_text())
    4 => Divider
    5 => Picture(Picture::new("https://example.com/q.png", width=40))
    6 => Custom({ kind: "chart", data: "{}", text: "a chart", })
    _ => Paragraph(self.inlines())
  }
}

///|
fn Dice::marker(self : Dice) -> Marker {
  match self.below(4) {
    0 => Ordered(self.pick([1, 3]))
    1 => Task(self.below(2) == 0)
    _ => Bullet
  }
}

///|
/// Blocks that often go on in the containers of the one before.
fn Dice::blocks(self : Dice, count : Int32) -> Array[Block] {
  let out : Array[Block] = []
  let mut levels : Array[Level] = []
  for _ in 0..<count {
    levels = levels[:self.below(levels.length() + 1)].iter().collect()
    while levels.length() < 5 && self.below(2) == 0 {
      levels.push(
        if self.below(3) == 0 {
          Quote(self.id())
        } else {
          Item(self.id(), self.marker())
        },
      )
    }
    out.push(Block::new(self.body(), levels~, id=self.id()))
  }
  out
}

///|
fn Dice::document(self : Dice, count : Int32) -> Document {
  Document::new(self.blocks(count))
}

///|
/// A place of the document, sometimes one that is not.
fn Dice::pos(self : Dice, blocks : Blocks) -> Pos {
  let block = self.pick(blocks.list)
  { text: block.id, offset: self.below(block.extent() + 2) - self.below(2), }
}

///|
/// What must hold for the blocks of an editor after anything that happened to them.
fn check_blocks(blocks : Blocks) -> Unit raise {
  assert_true(!blocks.list.is_empty())
  assert_eq(blocks.index.length(), blocks.list.length())
  for i, block in blocks.list {
    assert_eq(blocks.find(block.id), Some(i))
    assert_true(block.id != 0UL)
    assert_true(block.levels.length() <= max_levels)
    match block.body {
      Paragraph(text) | Heading(_, text) => check_inlines(text)
      Code(_, code) => assert_eq(clean(code), code)
      _ => ()
    }
  }
}

///|
/// The one form that a text has.
fn check_inlines(text : Inlines) -> Unit raise {
  let mut at = 0
  let mut before : Run? = None
  for run in text.runs {
    assert_eq(run.start, at)
    assert_true(run.end > run.start)
    assert_true(!splits_pair(text.text, run.end))
    if run.atom is Some(_) {
      assert_eq(text.text[run.start:run.end].to_owned(), "\u{FFFC}")
      assert_eq(run.end, run.start + 1)
    } else {
      let part = text.text[run.start:run.end].to_owned()
      assert_eq(clean(part), part)
      if before is Some(before) && before.atom is None {
        assert_true(before.style != run.style)
      }
    }
    at = run.end
    before = Some(run)
  }
  assert_eq(at, text.text.length())
}
