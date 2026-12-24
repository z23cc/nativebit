///|
/// Does what the keys say, a second apart, so that each is a step of its own: `⏎` Enter, `↵` a line
/// break, `⌫` Backspace, `⌦` Delete, `⇥` and `⇤` Tab, `←` and `→` the caret by one unit in the
/// block, `↑` to the start of the block before. Everything else is typed.
fn Editor::play(self : Editor, keys : String) -> Unit {
  ignore(self.play_edits(keys))
}

///|
/// The same, with what a peer is to apply.
fn Editor::play_edits(self : Editor, keys : String) -> Array[Edit] {
  let edits = []
  for key in keys {
    let at_ms = clock.val
    clock.val += 1000UL
    let update = match key {
      '⏎' => self.run(Enter, at_ms~)
      '↵' => self.run(HardBreak, at_ms~)
      '⌫' => self.run(Backspace, at_ms~)
      '⌦' => self.run(Delete, at_ms~)
      '⇥' => self.run(Indent, at_ms~)
      '⇤' => self.run(Outdent, at_ms~)
      '←' | '→' | '↑' => {
        if self.state.selection is Range(_, focus) {
          let pos = match key {
            '←' => { ..focus, offset: focus.offset - 1, }
            '→' => { ..focus, offset: focus.offset + 1, }
            _ => {
              let i = self.index_of(focus.text).unwrap_or(0)
              { text: self.blocks.list[(i - 1).max(0)].id, offset: 0, }
            }
          }
          self.select(pos, pos)
        }
        None
      }
      _ => self.insert(key.to_string(), at_ms~)
    }
    if update is Some(update) {
      edits.append(update.edits)
    }
  }
  edits
}

///|
let clock : Ref[UInt64] = Ref(1000000UL)

///|
fn played(keys : String) -> Editor {
  let editor = Editor::new(Document::new([]))
  editor.play(keys)
  editor
}

///|
fn Editor::now(self : Editor, command : Command) -> Bool {
  clock.val += 1000UL
  self.run(command, at_ms=clock.val) is Some(_)
}

///|
/// Selects from an offset in one block to an offset in another.
fn Editor::pick(self : Editor, a : (Int32, Int32), b : (Int32, Int32)) -> Unit {
  let pos = (at : (Int32, Int32)) => {
    text: self.blocks.list[at.0].id,
    offset: at.1,
  }
  self.select(pos(a), pos(b))
}

///|
/// The document in a line for each block, with `|` for the caret, or `‹` and `›` around what is
/// selected. An item shows its marker at its head and is indented else.
fn Editor::draw(self : Editor) -> String {
  let lines = []
  let outline = self.outline(0, self.count())
  let span = self.blocks.span(self.state.selection)
  for i, block in self.blocks.list {
    let line = StringBuilder()
    for level in outline[i] {
      line.write_string(
        match level.level {
          Quote(_) => "> "
          Fold(_) => if level.first { "▾ " } else { "  " }
          Item(_, _) if !level.first => "  "
          Item(_, Bullet) => "- "
          Item(_, Ordered(_)) => "\{level.number}. "
          Item(_, Task(done)) => if done { "[x] " } else { "[ ] " }
        },
      )
    }
    let mark = (offset : Int32) => {
      if span.is_caret() {
        if i == span.first && offset == span.from {
          line.write_char('|')
        }
      } else {
        if i == span.first && offset == span.from {
          line.write_char('‹')
        }
        if i == span.last && offset == span.to {
          line.write_char('›')
        }
      }
    }
    match block.body {
      Paragraph(_) => ()
      Heading(level, _) => {
        line.write_string("#".repeat(level.to_int()))
        line.write_char(' ')
      }
      Code(language, _) => line.write_string("`\{language}` ")
      _ => ()
    }
    match block.body.inlines() {
      Some(text) => {
        for run in text.runs {
          let name = style_name(run.style)
          if !name.is_empty() {
            line.write_string("{\{name}:")
          }
          for offset in run.start..<run.end {
            mark(offset)
            match run.atom {
              Some(atom) => line.write_string("[\{atom.label()}]")
              None if text.text.code_unit_at(offset) == '\n' =>
                line.write_char('↵')
              None if !splits_pair(text.text, offset) =>
                line.write_view(
                  text.text[offset:offset +
                  (if splits_pair(text.text, offset + 1) { 2 } else { 1 })],
                )
              None => ()
            }
          }
          if !name.is_empty() {
            line.write_char('}')
          }
        }
        mark(text.length())
      }
      None if block.body is Table(table) && self.selected_in(block.id) is None =>
        line.write_string(self.draw_table(table))
      None => {
        mark(0)
        line.write_string(
          match block.body {
            Table(table) => self.draw_table(table)
            Divider => "---"
            Picture(picture) => "(\{picture.url})"
            Custom(custom) => "(\{custom.kind})"
            _ => ""
          },
        )
        mark(1)
      }
    }
    lines.push(line.to_string())
  }
  lines.join("\n")
}

///|
/// `(a:b/c:d)` for two rows of two cells, with the caret or the ends of what is selected in them.
fn Editor::draw_table(self : Editor, table : Table) -> String {
  let cell = (row : Int32, column : Int32) => {
    let text = table.rows[row].texts[column].text
    let name = table.cell(row, column)
    guard self.state.selection is Range(a, b) else { return text }
    let marks = if a == b {
      [(a, "|")]
    } else if self.blocks.is_forward(self.state.selection) || a.text != b.text {
      [(b, "›"), (a, "‹")]
    } else {
      [(a, "›"), (b, "‹")]
    }
    marks.fold(init=text, (text, mark) => {
      if mark.0.text == name {
        "\{text[:mark.0.offset]}\{mark.1}\{text[mark.0.offset:]}"
      } else {
        text
      }
    })
  }
  let rows = Array::makei(table.rows.length(), i => {
    Array::makei(table.columns.length(), k => cell(i, k)).join(":")
  })
  "(\{rows.join("/")})"
}

///|
fn style_name(style : Style) -> String {
  let out = StringBuilder()
  for
    one in (
      [(Bold, 'b'), (Italic, 'i'), (Underline, 'u'), (Strike, 's'), (Code, 'c')] :
      Array[(Mark, Char)]) {
    if style.has(one.0) {
      out.write_char(one.1)
    }
  }
  if style.link is Some(link) {
    out.write_string("l=\{link.url}")
  }
  if style.color is Some(_) {
    out.write_char('k')
  }
  if style.highlight is Some(_) {
    out.write_char('h')
  }
  out.to_string()
}
