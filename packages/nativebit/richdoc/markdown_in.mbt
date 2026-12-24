///|
/// The kind of the custom block that holds a table of a Markdown file. Its `data` is the Markdown
/// of the table, which `write_markdown` writes again, and its `text` has a line for each row.
pub let markdown_table : String = "markdown-table"

///|
/// The document that Markdown says, as `@markdown.parse` reads it. HTML in it is text. A paragraph
/// that is only a picture is a picture block. A link or picture with an address that `Link::new`
/// or `Picture::new` refuses is only its text.
pub fn read_markdown(
  text : String,
  max_units~ : Int32 = max_units,
  max_blocks~ : Int32 = max_blocks,
) -> Imported {
  let (text, cut) = capped(text, max_units)
  let out = Collector(max_blocks, text.length())
  out.markdown_blocks(@markdown.parse(text).blocks, [])
  out.cut = out.cut || cut
  out.done()
}

///|
/// Adds blocks inside of `levels`. The parser nests them 32 deep at most.
fn Collector::markdown_blocks(
  self : Collector,
  blocks : Array[@markdown.Block],
  levels : Array[Level],
) -> Unit {
  if blocks.is_empty() && !levels.is_empty() {
    self.add(levels[:], Paragraph(no_inlines))
  }
  for block in blocks {
    match block {
      Paragraph([Image({ link: None, .. } as image)]) =>
        match self.picture_of(image) {
          Some(picture) => self.add(levels[:], Picture(picture))
          None => self.add(levels[:], Paragraph(Inlines::new(image.alt)))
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
      Code(code) => self.add(levels[:], Code(code.language, code.code))
      Table(table) => self.add(levels[:], Custom(self.table_block(table)))
      Rule => self.add(levels[:], Divider)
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
        out.add_text(span.text, {
          ..plain_style,
          bold: span.strong,
          italic: span.emphasis,
          strike: span.strikethrough,
          code: span.code,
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

///|
fn Collector::table_block(self : Collector, table : @markdown.Table) -> Custom {
  let data = StringBuilder()
  let text = StringBuilder()
  // A row with fewer cells than the header stays short: many of them would fill up to far more
  // text than there was.
  let row = (cells : Array[Array[@markdown.Inline]]) => {
    if cells.is_empty() {
      data.write_string("| ")
    }
    for i, inlines in cells {
      let cell = self.from_markdown(inlines)
      data.write_string("| ")
      let written = markdown_inlines(cell, one_line=true, cell=true)
      if !written.is_empty() {
        data.write_string(written)
        data.write_char(' ')
      }
      if i > 0 {
        text.write_char('\t')
      }
      text.write_string(clean_line(cell.plain_text()))
    }
    data.write_char('|')
  }
  row(table.header)
  data.write_char('\n')
  for align in table.align {
    data.write_string(
      match align {
        Natural => "| --- "
        Left => "| :-- "
        Center => "| :-: "
        Right => "| --: "
      },
    )
  }
  data.write_char('|')
  for cells in table.rows {
    data.write_char('\n')
    text.write_char('\n')
    row(cells)
  }
  { kind: markdown_table, data: data.to_string(), text: text.to_string(), }
}
