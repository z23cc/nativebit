///|
/// The document that Markdown says, as `@markdown.parse` reads it. A paragraph that is only a picture
/// is a picture block. A link or picture with an address that `Link::new` or `Picture::new` refuses
/// is only its text. HTML in it is text, but for a table with an empty line before and behind it and
/// none within: `read_html` reads that. All tables together have at most `max_blocks` cells.
pub fn read_markdown(
  text : String,
  max_units~ : Int32 = max_units,
  max_blocks~ : Int32 = max_blocks,
) -> Imported {
  let (text, cut) = capped(text, max_units)
  let out = Collector(max_blocks, text.length())
  out.markdown_blocks(@markdown.parse(out.take_html(text)).blocks, [])
  out.cut = out.cut || cut
  out.done()
}

///|
/// Stands on both sides of the number of a line of HTML. No text has a meaning for it.
let html_mark : Char = '\u{E000}'

///|
/// The text with a word in place of each line of a table in HTML, for the parser knows none. What is
/// before a line stays, so in code, where the word becomes the line again, it is as it was.
fn Collector::take_html(self : Collector, text : String) -> String {
  // It only changes letters of ASCII.
  let lower = text.to_lower()
  guard lower.contains("<table") && !text.contains_char(html_mark) else {
    return text
  }
  let lines = text.split("\n").collect()
  let tags = lower.split("\n").collect()
  let is_empty = (i : Int32) => {
    match lines.get(i) {
      Some(line) => line.trim(chars=" \t\r>").is_empty()
      None => true
    }
  }
  let out = []
  let mut i = 0
  // Behind the last table.
  let mut last = -1
  while i < lines.length() {
    let line = lines[i]
    let mut from = i
    let mut end = i + 1
    // An item starts right behind a text, too, and a table behind another one.
    if tags[i].find("<table") is Some(at) &&
      line[:at].trim(chars=" \t>-*+.)0123456789").is_empty() &&
      (i == last || is_empty(i - 1) || !line[:at].trim(chars=" \t>").is_empty()) {
      let before = if line[:at].contains(">") { " \t>" } else { " \t" }
      // How many are open behind a line. It is a table when the last one ends with the line.
      let count = (i : Int32) => {
        tags[i].split("<table").count() - tags[i].split("</table").count()
      }
      let mut open = count(i)
      while open > 0 &&
            !is_empty(end) &&
            !(lines[end].trim_start(chars=before)
            is ([.. "```", ..] | [.. "~~~", ..])) {
        open += count(end)
        end += 1
      }
      if open <= 0 && tags[end - 1].trim_end().has_suffix("</table>") {
        from = end
        last = end
      }
      for k in i..<from {
        let line = lines[k].trim_end(chars="\r")
        let start = if k == i {
          at
        } else {
          line.length() - line.trim_start(chars=before).length()
        }
        out.push("\{line[:start]}\{html_mark}\{self.html.length()}\{html_mark}")
        // The spaces count in a `pre`.
        let spaces = if k == i || before == " \t>" { start } else { 0 }
        self.html.push(line[spaces:].to_owned())
      }
    }
    // Each line is looked at once, also when many of them start a table that does not end.
    for line in lines[from:end] {
      out.push(line.to_owned())
    }
    i = end
  }
  out.join("\n")
}

///|
/// Text of the parser with the HTML that was taken out, and that HTML if there is nothing else.
fn Collector::restored(self : Collector, text : String) -> (String, String?) {
  guard !self.html.is_empty() && text.contains_char(html_mark) else {
    return (text, None)
  }
  let all = StringBuilder()
  let html = []
  let mut alone = true
  for i, part in text.split(html_mark.to_string()).collect() {
    if i % 2 == 0 {
      all.write_view(part)
      alone = alone && part.trim().is_empty()
    } else if whole_number(part.to_owned()).bind(n => self.html.get(n))
      is Some(line) {
      all.write_view(line.trim_start(chars=" \t"))
      html.push(line)
    }
  }
  (all.to_string(), if alone { Some(html.join("\n")) } else { None })
}

///|
/// Adds blocks inside of `levels`. The parser nests them 32 deep at most.
fn Collector::markdown_blocks(
  self : Collector,
  blocks : Array[@markdown.Block],
  levels : Array[Level],
) -> Unit {
  if blocks.is_empty() && !levels.is_empty() && !self.cut {
    self.add(levels[:], Paragraph(no_inlines))
  }
  for block in blocks {
    // What was cut is missing at the end alone.
    if self.cut {
      return
    }
    match block {
      Paragraph([Image({ link: None, .. } as image)]) =>
        match self.picture_of(image) {
          Some(picture) => self.add(levels[:], Picture(picture))
          None => self.add(levels[:], Paragraph(Inlines::new(image.alt)))
        }
      Paragraph([Text({ text, .. })]) if self.restored(text).1 is Some(html) => {
        let count = self.blocks.length()
        self.html_blocks(html, [..levels], _ => false)
        if self.blocks.length() == count && !self.cut {
          self.add(levels[:], Paragraph(no_inlines))
        }
      }
      Paragraph(inlines) =>
        self.add(levels[:], Paragraph(self.from_markdown(inlines)))
      Heading(level, inlines) =>
        self.add(
          levels[:],
          Heading(HeadingLevel::of(level), self.from_markdown(inlines)),
        )
      Quote(blocks) =>
        self.markdown_blocks(blocks, [..levels, Quote(self.id())])
      List(list) =>
        for item in list.items {
          let (blocks, checked) = match item {
            { checked: Some(done), blocks, } => (blocks, Some(done))
            // The parser reads a task without text as text. `write_markdown` makes one when a
            // task starts with another block.
            {
              blocks: [
                Paragraph([Text({ text: "[ ]" | "[x]" | "[X]" as box, .. })]),
                .. rest,
              ],
              ..
            } => (rest.to_owned(), Some(box != "[ ]"))
            { blocks, .. } => (blocks, None)
          }
          let marker : Marker = match (checked, list.start) {
            (Some(done), _) => Task(done)
            (None, Some(n)) => Ordered(n)
            (None, None) => Bullet
          }
          self.markdown_blocks(blocks, [..levels, Item(self.id(), marker)])
        }
      Code(code) =>
        self.add(levels[:], Code(code.language, self.restored(code.code).0))
      Table({ align, header, rows, }) => {
        let columns = align.map(align => {
          let align : Align? = match align {
            Natural => None
            Left => Some(Left)
            Center => Some(Center)
            Right => Some(Right)
          }
          ({ id: 0UL, align, width: None, } : Column)
        })
        let rows = [header, ..rows].map(cells => {
          cells.map(cell => self.from_markdown(cell))
        })
        self.add_table(levels[:], columns, rows, header=true)
      }
      Rule => self.add(levels[:], Divider)
      Details(_, summary, blocks) => {
        // Without a summary the first block is it.
        let levels = [..levels, Level::Fold(self.id())]
        if !summary.is_empty() {
          let text = self.from_markdown(summary)
          let text = if is_blank(text.text) { no_inlines } else { text }
          self.add(levels[:], Paragraph(text))
        }
        if summary.is_empty() || !blocks.is_empty() {
          self.markdown_blocks(blocks, levels)
        }
      }
    }
  }
}

///|
fn Collector::from_markdown(
  self : Collector,
  inlines : Array[@markdown.Inline],
) -> Inlines {
  let link_of = (link : @markdown.Link?) => {
    link
    .filter(link => self.affords(link.url, link.title))
    .bind(link => Link::new(link.url, title=link.title))
  }
  let out = InlinesBuilder()
  for one in inlines {
    match one {
      Text(span) =>
        out.add_text(self.restored(span.text).0, {
          ..plain_style,
          bold: span.strong,
          italic: span.emphasis,
          strike: span.strikethrough,
          code: span.code || span.tag is @markdown.Keyboard,
          link: link_of(span.link),
        })
      Image(image) => {
        let style = { ..plain_style, link: link_of(image.link), }
        match self.picture_of(image) {
          Some(picture) => out.add_atom(Picture(picture), style)
          None => out.add_text(image.alt, style)
        }
      }
      // `parse` finds none unless it is asked to.
      Math(formula) =>
        out.add_text(formula.source, {
          ..plain_style,
          link: link_of(formula.link),
        })
    }
  }
  out.done()
}

///|
fn Collector::picture_of(self : Collector, image : @markdown.Image) -> Picture? {
  if !self.affords(image.url, image.title) {
    return None
  }
  picture_url(image.url).map(url => {
    Picture::new(url, alt=image.alt, title=image.title)
  })
}
