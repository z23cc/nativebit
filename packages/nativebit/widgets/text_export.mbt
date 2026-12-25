///|
/// The selected fragment, using the rich editor's clipboard format.
pub fn TextView::selected_markdown(self : TextView) -> String {
  self.fragment().map_or("", @richdoc.write_markdown)
}

///|
/// HTML for the selected fragment. A table includes its header.
pub fn TextView::selected_html(self : TextView) -> String {
  self.fragment().map_or("", @richdoc.write_html)
}

///|
fn fragment_runs(
  parts : Array[@markdown.Inline],
  from : Int32,
  until : Int32,
) -> @richdoc.Inlines {
  let runs = []
  let mut at = 0
  for part in parts {
    let text = shown_text([part])
    let a = (from - at).max(0)
    let b = (until - at).min(text.length())
    at += text.length()
    if a >= b {
      continue
    }
    let span = match part {
      Text(span) => span
      Math(m) => @markdown.Span::new(m.source, link?=m.link)
      Image(i) => @markdown.Span::new(i.alt, link?=i.link)
    }
    let value = if part is Math(_) { span.text } else { text[a:b].to_owned() }
    let style : @richdoc.Style = {
      ..@richdoc.Style::plain(),
      bold: span.strong,
      italic: span.emphasis,
      strike: span.strikethrough,
      code: span.code,
      link: span.link.bind(l => @richdoc.Link::new(l.url, title=l.title)),
    }
    runs.push(@richdoc.Inlines::new(value, style~))
  }
  @richdoc.Inlines::concat(runs)
}

///|
/// Look back from a continuation only as far as the first row of its item.
fn TextRows::levels_for(
  self : TextRows,
  i : Int32,
  previous : Array[@richdoc.Level],
) -> Array[@richdoc.Level] {
  self.rows[i].levels.mapi((depth, level) => {
    if level is { marker: None, bar: Through | NoBar, .. } &&
      previous.get(depth) is Some(prior) {
      return prior
    }
    let mut j = i
    while j > 0 &&
          self.rows[j].levels[depth]
          is { marker: None, bar: Through | NoBar, .. } &&
          self.rows[j - 1].levels.length() > depth {
      j -= 1
    }
    let row = self.rows[j]
    let marker : @richdoc.Marker = match row.levels[depth].marker {
      None => return Quote(row.key)
      Some(Task(done)) => Task(done)
      Some(Sign(s)) if s.has_suffix(".") =>
        Ordered(@string.parse_int(s[:s.length() - 1]) catch { _ => 1 })
      _ => Bullet
    }
    Item(row.key, marker)
  })
}

///|
fn TextView::fragment(self : TextView) -> @richdoc.Slice? {
  guard self.region is Some(region) &&
    region.has_selection() &&
    region.selection() is Some((p, q)) &&
    self.finder.article is Some(rows) else {
    return None
  }
  guard rows.item_index(p.key) is Some(i) && rows.item_index(q.key) is Some(j) else {
    return None
  }
  let (first, a, last, b) = if i < j || (i == j && p.offset < q.offset) {
    (i, p.offset, j, q.offset)
  } else {
    (j, q.offset, i, p.offset)
  }
  let blocks = []
  let empty = @richdoc.Inlines::new("")
  let mut around = []
  // The level of each of the details around. As in the editor, there is none without the start of its
  // summary, and none for a summary alone.
  let folds : Map[Int32, @richdoc.Level] = Map([])
  for r in rows.locate(first).0..<=rows.locate(last).0 {
    let row = rows.rows[r]
    let start = rows.starts[r]
    if row.body is Disclosure(_, _, _) && start == last && b == 0 {
      break
    }
    around = rows.levels_for(r, around)
    let depth = row.folds.length()
    if row.body is Disclosure(_, _, _) &&
      (start > first || (a == 0 && start < last)) {
      folds[depth - 1] = Fold(row.key)
    }
    let levels = around.copy()
    for i = depth - 1; i >= 0; i = i - 1 {
      if folds.get(i) is Some(level) {
        levels.insert(row.folds[i], level)
      }
    }
    let cut = (index : Int32, parts : Array[@markdown.Inline]) => {
      let n = start + index
      if n < first || n > last {
        return empty
      }
      fragment_runs(
        parts,
        if n == first {
          a
        } else {
          0
        },
        if n == last {
          b
        } else {
          0x7fffffff
        },
      )
    }
    let body : @richdoc.Body = match row.body {
      Words(level~, parts, ..) => {
        let text = cut(0, parts)
        if level > 0 {
          Heading(@richdoc.HeadingLevel::of(level), text)
        } else {
          Paragraph(text)
        }
      }
      Disclosure(parts, _, _) => Paragraph(cut(0, parts))
      Grid(t) => {
        let w = t.align.length()
        let header = Array::makei(w, k => {
          let cell = table_cell(t, 0, k)
          if first >= start + w {
            fragment_runs(cell, 0, 0x7fffffff)
          } else {
            cut(k, cell)
          }
        })
        let grid = [header]
        for
          y in ((first - start) / w).max(1)..<=((last - start) / w).min(
            t.rows.length(),
          ) {
          grid.push(Array::makei(w, x => cut(y * w + x, table_cell(t, y, x))))
        }
        // The writer has a smaller table limit than Markdown. Repeat the
        // header over each band instead of silently dropping selected cells.
        let table = @richdoc.Table::new(grid)
        let wide = table.columns.length()
        if wide < w || table.rows.length() < grid.length() {
          for x = 0; x < w; x = x + wide {
            let until = (x + wide).min(w)
            let cells = grid.map(row => row[x:until].to_owned())
            let height = (table.rows.length() - 1).max(1)
            for y = 1; y <= cells.length(); y = y + height {
              let band = [cells[0], ..cells[y:(y + height).min(cells.length())]]
              blocks.push(
                @richdoc.Block::new(Table(@richdoc.Table::new(band)), levels~),
              )
              if y + height >= cells.length() {
                break
              }
            }
          }
          continue
        }
        Table(table)
      }
      Code(c) => {
        let lo = if start == first { a } else { 0 }
        let hi = if start == last { b } else { c.code.length() }
        Code(c.language, c.code[lo:hi].to_owned())
      }
      Formula(_, ..) | Fence(_) => {
        if (first == start && a > 0) || (last == start && b == 0) {
          continue
        }
        match row.body {
          Fence(f) => Code(f.block.language, f.block.code)
          _ => Paragraph(@richdoc.Inlines::new(row.body.written(0)))
        }
      }
      Rule => Divider
      Picture(_) | End => continue
    }
    blocks.push(@richdoc.Block::new(body, levels~, id=row.key))
  }
  Some({ head: empty, blocks: ReadOnlyArray::from_array(blocks), closed: true, })
}
