///|
/// A kind of block with text.
#derive(Eq, Debug)
pub(all) enum TextKind {
  Paragraph
  Heading(HeadingLevel)
  /// Code in this language, which may be "".
  Code(String)
}

///|
#derive(Eq, Debug)
pub(all) enum ListKind {
  Bullet
  Ordered
  Task
}

///|
/// What a key, a menu or a toolbar asks for. A command works on the selection, and `Editor::run`
/// refuses one that has nothing to do there.
#derive(Eq, Debug)
pub(all) enum Command {
  /// Parts the block. In an empty item or quote it leaves that, and in code it starts a line.
  Enter
  /// Starts a line in the block.
  HardBreak
  /// Deletes the selection or the character before the caret. At the start of a block it takes off
  /// what the block is, one thing at a time, and then joins it to the one before.
  Backspace
  /// Deletes the selection or the character after the caret.
  Delete
  SelectAll
  /// Turns a style on, or off when all of the selection has it. At a caret it is for the next text.
  Toggle(Mark)
  SetColor(Ink?)
  SetHighlight(Ink?)
  /// Links the selection or the link at the caret. Without a link it takes links off.
  SetLink(Link?)
  SetKind(TextKind)
  /// Makes each block an item, or takes them out when all are items of this kind.
  ToggleList(ListKind)
  ToggleQuote
  /// Makes the blocks details, with the first as the summary, or takes those that all of them are in
  /// apart.
  ToggleDetails
  /// Ticks a task, whatever is selected: a block of it, and the id of its item in the `levels` of
  /// that. A block can be in several tasks.
  SetChecked(UInt64, UInt64, Bool)
  /// Puts the items into the one before them.
  Indent
  Outdent
  /// Moves the blocks, or the items they start, before the block or item in front of them.
  MoveUp
  MoveDown
  /// Moves the block with this id, with the item that it starts, between two blocks: before one or
  /// to the end. It comes into the lists and quotes that both of them are in.
  MoveTo(UInt64, Gap)
  InsertAtom(Atom)
  /// Puts a block in at the caret.
  InsertBlock(Body)
  /// Gives the block with this id other contents, whatever is selected.
  SetBody(UInt64, Body)
  /// In a cell the blocks become lines of text. A table goes into the cells from there on.
  Paste(Slice)
  Table(TableCommand)
}

///|
/// Does what the command says as one step of the history. With a `range` it does it there and takes
/// the text of that out first, as when the text asked for the command: "/head" typed for a menu.
pub fn Editor::run(
  self : Editor,
  command : Command,
  range? : (Pos, Pos),
  at_ms~ : UInt64,
) -> Update? {
  if range is Some((from, to)) {
    self.begin(text=Range(from, to))
    let done = self.step(Other, at_ms, () => {
      let (from, to) = moved(self.work.report.edits, (from, to))
      guard self.blocks.range(from, to) is (Range(_) as range) else {
        raise Refused
      }
      self.set_selection(range)
      if self.caret() is None {
        self.delete_selection()
      }
      if command.is_for_blocks() {
        self.leave_cell()
      }
      self.perform(command)
    })
    return self.finish(done)
  }
  if command is Backspace && self.state.rule {
    return self.undo()
  }
  self.begin_for(command)
  let kind : StepKind = match command {
    Backspace | Delete if self.caret() is Some(_) => Deleting
    Enter if self.fence() is Some(_) => Rule
    _ => Other
  }
  // An address is typed to its end with the line.
  let mut line = None
  let done = self.step(kind, at_ms, () => {
    if command is (Enter | HardBreak) && self.input_rules {
      line = self.caret().map(at => (self.blocks.list[at.0].id, at.1))
    }
    self.perform(command)
  })
  if done &&
    line is Some((id, at)) &&
    self.blocks.find(id) is Some(i) &&
    self.blocks.list[i].body is (Paragraph(text) | Heading(_, text)) {
    ignore(self.step(Rule, at_ms, () => self.address_rule(i, text, at)))
  }
  self.finish(done)
}

///|
/// Whether it is about blocks. In a cell it is for the table then, and not for the text.
fn Command::is_for_blocks(self : Command) -> Bool {
  self
  is (SelectAll
  | ToggleList(_)
  | ToggleQuote
  | ToggleDetails
  | SetChecked(_)
  | Indent
  | Outdent
  | MoveUp
  | MoveDown
  | MoveTo(_)
  | SetBody(_)
  | Table(_)) ||
  (self is Paste(slice) && slice.only_table() is Some(_))
}

///|
/// Begins a command at the selection.
fn Editor::begin_for(
  self : Editor,
  command : Command,
  probe~ : Bool = false,
) -> Unit {
  if command.is_for_blocks() {
    self.begin(probe~)
  } else {
    self.begin(text=self.state.selection, probe~)
  }
}

///|
/// Whether `run` would do something. It changes nothing and stops at the first thing that `run`
/// would do.
pub fn Editor::can(self : Editor, command : Command) -> Bool {
  if command is Backspace && self.state.rule {
    return !self.locked
  }
  self.begin_for(command, probe=true)
  let done = self.step(Other, 0UL, () => self.perform(command))
  ignore(self.finish(false))
  done
}

///|
fn Editor::perform(self : Editor, command : Command) -> Unit raise Stop {
  match command {
    Enter if self.whole is None && !self.blocks.has_cells(self.state.selection) =>
      self.enter()
    // A cell is one text.
    Enter | HardBreak => {
      ignore(self.put(from_clean("\n", self.typing_style())))
      self.state = { ..self.state, pending: None, }
    }
    Backspace =>
      if self.caret() is Some((i, at)) {
        self.backspace(i, at)
      } else {
        self.delete_selection()
      }
    Delete =>
      if self.caret() is Some((i, at)) {
        self.delete(i, at)
      } else {
        self.delete_selection()
      }
    SelectAll => {
      let blocks = self.blocks
      let last = blocks.list[blocks.list.length() - 1]
      let all = blocks.settled(
        Range({ text: blocks.list[0].id, offset: 0, }, {
          text: last.id,
          offset: last.extent(),
        }),
      )
      if all != self.state.selection {
        self.touch(selects=true)
        self.state = { ..self.state, selection: all, pending: None, }
      }
    }
    Toggle(mark) => {
      let on = !self.style().has(mark)
      self.restyle(style => style.with_mark(mark, on))
    }
    SetColor(color) => self.restyle(style => { ..style, color, })
    SetHighlight(highlight) => self.restyle(style => { ..style, highlight, })
    SetLink(link) => self.set_link(link)
    SetKind(kind) => self.set_kind(kind)
    ToggleList(kind) => self.toggle_list(kind)
    ToggleQuote => self.toggle_quote()
    ToggleDetails => self.toggle_details()
    SetChecked(id, item, done) => self.set_checked(id, item, done)
    Indent => self.indent()
    Outdent => self.outdent()
    MoveUp => self.move_blocks(true)
    MoveDown => self.move_blocks(false)
    MoveTo(id, gap) => self.move_to(id, gap)
    InsertAtom(atom) => {
      let span = self.blocks.span(self.state.selection)
      guard !(self.blocks.list[span.first].body is Code(_, _)) else {
        raise Refused
      }
      ignore(self.put(Inlines::atom(atom, style=self.typing_style())))
      self.state = { ..self.state, pending: None, }
    }
    InsertBlock(body) => self.insert_block(self.named(Block::new(body).body))
    SetBody(id, body) => {
      guard self.blocks.find(id) is Some(i) else { raise Refused }
      self.set_body(i, Block::new(body).body)
    }
    Paste(slice) => self.paste(slice)
    Table(command) => self.table_command(command)
  }
}

///|
/// Gives a block another body. Rows and columns of a table that are not in the old one get ids.
fn Editor::set_body(self : Editor, i : Int32, body : Body) -> Unit raise Stop {
  let old = self.blocks.list[i]
  let block = { ..old, body: self.named(body, old~), }
  self.edit(Before(old.id), self.blocks.boundary(i + 1), {
    ..no_slice,
    blocks: [block],
  })
}

///|
/// The block and the offset of the caret, `None` when something is selected.
fn Editor::caret(self : Editor) -> (Int32, Int32)? {
  guard self.state.selection is Range(a, b) && a == b else { return None }
  self.blocks.find(a.text).map(i => (i, a.offset))
}

///|
fn Editor::gaps(self : Editor, span : Span) -> (Gap, Gap) {
  let gap = (i : Int32, offset : Int32) => {
    self.blocks.gap({ text: self.blocks.list[i].id, offset, }).unwrap_or(End)
  }
  (gap(span.first, span.from), gap(span.last, span.to))
}

///|
/// Makes the edit between two gaps. An item that was in one whose head went is then in the place of
/// that one, for it would draw two markers in one line.
fn Editor::cut(
  self : Editor,
  from : Gap,
  to : Gap,
  inserted : Slice,
) -> Unit raise Stop {
  let blocks = self.blocks
  let next = match to {
    At(pos) => blocks.find(pos.text).map(i => i + 1)
    Before(id) => blocks.find(id)
    End => None
  }
  let after = next.bind(i => blocks.list.get(i))
  let mut was = match (next, after) {
    (Some(i), Some(block)) if i > 0 => shared(blocks.list[i - 1], block)
    _ => 0
  }
  self.edit(from, to, inserted)
  guard after is Some(block) && blocks.find(block.id) is Some(i) else { return }
  let mut d = if i > 0 { shared(blocks.list[i - 1], block) } else { 0 }
  while d < was {
    let levels = blocks.list[i].levels
    if levels.get(d) is Some(Item(_, _)) &&
      levels.get(d + 1) is Some(Item(_, _)) {
      self.drop_level(i, d)
      was -= 1
    } else {
      d += 1
    }
  }
}

///|
fn Editor::delete_selection(self : Editor) -> Unit raise Stop {
  // With all of its cells the table goes.
  if self.blocks.area(self.state.selection)
    is Some((_, table, { top, left, bottom, right, })) &&
    (
      top + left > 0 ||
      bottom + 1 < table.rows.length() ||
      right + 1 < table.columns.length()
    ) {
    self.touch()
    ignore(self.fill(no_inlines))
    return
  }
  let span = self.blocks.span(self.state.selection)
  if span.is_caret() {
    raise Refused
  }
  self.touch()
  let (from, to) = self.gaps(span)
  let first = self.blocks.list[span.first]
  self.cut(from, to, no_slice)
  if first.body.is_text() {
    self.set_caret(first.id, span.from)
  } else {
    self.set_selection(
      self.blocks.caret_near(
        (span.first + span.from).min(self.blocks.list.length()),
        true,
      ),
    )
  }
  self.state = { ..self.state, pending: None, }
}

///|
/// Deletes from one offset to another in the text of a block.
fn Editor::delete_text(
  self : Editor,
  i : Int32,
  from : Int32,
  to : Int32,
) -> Unit raise Stop {
  let id = self.blocks.list[i].id
  self.edit(
    At({ text: id, offset: from, }),
    At({ text: id, offset: to, }),
    no_slice,
  )
  self.set_caret(id, from)
  self.state = { ..self.state, pending: None, }
}

///|
fn Editor::backspace(self : Editor, i : Int32, at : Int32) -> Unit raise Stop {
  let blocks = self.blocks
  let block = blocks.list[i]
  if at > 0 {
    let from = @graphemes.prev_boundary(block.body.raw_text(), at)
    self.delete_text(i, from, at)
    return
  }
  let depth = block.levels.length() - 1
  if depth >= 0 && blocks.head_of(i, depth) == i {
    match block.levels[depth] {
      Item(_, _) => self.lift(i, depth)
      Quote(_) => self.set_levels(i, without(block.levels, depth))
      Fold(_) => self.drop_level(i, depth)
    }
    return
  }
  if block.body is Code(_, _) ||
    (block.body is Heading(_, _) && (i == 0 || block.extent() == 0)) {
    self.set_text_kind(i, Paragraph)
    return
  }
  guard i > 0 else { raise Refused }
  let before = blocks.list[i - 1]
  if !before.body.is_text() {
    self.select_atom_beside(i, before)
  } else if before.extent() == 0 && before.levels == block.levels {
    self.cut(Before(before.id), Before(block.id), no_slice)
  } else {
    self.join(before, block)
  }
}

///|
fn Editor::delete(self : Editor, i : Int32, at : Int32) -> Unit raise Stop {
  let blocks = self.blocks
  let block = blocks.list[i]
  if at < block.extent() {
    let to = @graphemes.next_boundary(block.body.raw_text(), at)
    self.delete_text(i, at, to)
    return
  }
  guard blocks.list.get(i + 1) is Some(next) else { raise Refused }
  if !next.body.is_text() {
    self.select_atom_beside(i, next)
  } else if block.extent() == 0 && block.levels == next.levels {
    self.cut(Before(block.id), Before(next.id), no_slice)
    self.set_caret(next.id, 0)
  } else {
    self.join(block, next)
  }
}

///|
/// Selects an atom beside block `i`, which goes when there is nothing in it.
fn Editor::select_atom_beside(
  self : Editor,
  i : Int32,
  atom : Block,
) -> Unit raise Stop {
  self.touch()
  let block = self.blocks.list[i]
  if block.extent() == 0 {
    self.cut(Before(block.id), self.blocks.boundary(i + 1), no_slice)
  }
  self.state = { ..self.state, selection: Atom(atom.id), pending: None, }
}

///|
/// Joins two neighbors with text, with the caret between.
fn Editor::join(self : Editor, first : Block, next : Block) -> Unit raise Stop {
  let end : Pos = { text: first.id, offset: first.extent(), }
  self.cut(At(end), At({ text: next.id, offset: 0, }), no_slice)
  self.set_caret(end.text, end.offset)
  self.state = { ..self.state, pending: None, }
}

///|
fn Editor::enter(self : Editor) -> Unit raise Stop {
  let blocks = self.blocks
  if self.state.selection is Atom(id) {
    let i = blocks.find(id).unwrap_or(0)
    self.add_paragraph(i + 1, blocks.list[i].levels)
    return
  }
  let style = self.typing_style()
  if self.fence() is Some(language) && self.caret() is Some((i, at)) {
    self.delete_text(i, 0, at)
    self.set_text_kind(i, Code(language))
    return
  }
  let start = self.start_for_text()
  let i = blocks.find(start.text).unwrap_or(0)
  let at = start.offset
  let block = blocks.list[i]
  let { levels, body, .. } = block
  let length = block.extent()
  let depth = levels.length() - 1
  if body is Code(_, code) {
    if at == length && (code == "\n" || code.has_suffix("\n\n")) {
      self.delete_text(i, (at - 2).max(0), at)
      self.add_paragraph(i + 1, levels)
    } else {
      self.set_caret(block.id, at)
      ignore(self.put(from_clean("\n", plain_style)))
    }
    return
  }
  // An empty line leaves details only at their end: before that they would part, and the summary goes
  // on into them.
  let stays = depth >= 0 &&
    levels[depth] is Fold(_) &&
    (blocks.head_of(i, depth) == i || blocks.end_of(i, depth) > i + 1)
  if length == 0 && depth >= 0 && !stays {
    match levels[depth] {
      Quote(_) | Fold(_) => self.set_levels(i, without(levels, depth))
      Item(_, _) =>
        if blocks.head_of(i, depth) == i {
          self.lift(i, depth)
        } else {
          self.part_item(i, depth)
        }
    }
    return
  }
  let fresh = {
    ..block,
    id: self.fresh_id(),
    levels: if depth >= 0 && levels[depth] is Item(_, _) {
      with_level(levels, depth, self.next_item(levels[depth]))
    } else {
      levels
    },
  }
  if at == 0 && length > 0 {
    // The text keeps its block, and an empty one goes before it.
    let is_head = depth < 0 || blocks.head_of(i, depth) == i
    let above = {
      ..fresh,
      levels: if is_head {
        fresh.levels
      } else {
        levels
      },
      body: Paragraph(no_inlines),
    }
    self.edit(Before(block.id), Before(block.id), {
      ..no_slice,
      blocks: [above],
    })
    return
  }
  let body = if at == length || body is Paragraph(_) {
    Body::Paragraph(no_inlines)
  } else {
    body.with_inlines(no_inlines)
  }
  self.edit(At(start), At(start), { ..no_slice, blocks: [{ ..fresh, body, }], })
  if depth >= 0 && levels[depth] is Item(_, _) {
    self.rehome(i + 2, depth, levels[depth], Some(fresh.levels[depth]))
  }
  self.set_caret(fresh.id, 0)
  // What was asked for goes on in the next block, but not a link.
  let style = { ..style, link: None, }
  self.state = {
    ..self.state,
    pending: if at == length && style != plain_style {
      Some(style)
    } else {
      None
    },
  }
}

///|
/// Puts an empty paragraph with the caret before block `i`.
fn Editor::add_paragraph(
  self : Editor,
  i : Int32,
  levels : ReadOnlyArray[Level],
) -> Unit raise Stop {
  let id = self.fresh_id()
  let gap = self.blocks.boundary(i)
  self.edit(gap, gap, {
    ..no_slice,
    blocks: [{ id, levels, body: Paragraph(no_inlines), }],
  })
  self.state = { ..self.state, pending: None, }
  self.set_caret(id, 0)
}

///|
/// The language when the caret is behind "```" or "```language" and nothing else is in the
/// paragraph.
fn Editor::fence(self : Editor) -> String? {
  guard self.input_rules &&
    self.caret() is Some((i, at)) &&
    self.blocks.list[i].body is Paragraph(text) &&
    text.is_plain() &&
    at == text.length() &&
    text.text is [.. "```", .. language] &&
    !language.iter().any(c => c is ('`' | ' ' | '\t' | '\n')) else {
    return None
  }
  Some(language.to_owned())
}

///|
/// The style that text gets at a selection. `pending` is what was asked for there. Else it is that
/// of the text it replaces or follows. A link goes on only between two parts of it.
fn Editor::style_for(self : Editor, span : Span, pending : Style?) -> Style {
  if pending is Some(style) {
    return style
  }
  guard self.blocks.list[span.first].body
    is (Paragraph(text) | Heading(_, text)) else {
    return plain_style
  }
  let left = text.style_at(span.from - 1)
  let right = text.style_at(span.from)
  let style = match (left, right) {
    (Some(left), Some(right)) => if span.is_caret() { left } else { right }
    (Some(style), None) | (None, Some(style)) => style
    (None, None) => return plain_style
  }
  if style.link is None {
    return style
  }
  let end = match self.blocks.list[span.last].body {
    Paragraph(text) | Heading(_, text) => text.style_at(span.to)
    _ => None
  }
  let holds = (side : Style?) => side is Some(side) && side.link == style.link
  if holds(left) && holds(end) {
    style
  } else {
    { ..style, link: None, }
  }
}

///|
/// The style of the next text.
fn Editor::typing_style(self : Editor) -> Style {
  self.style_for(self.blocks.span(self.state.selection), self.state.pending)
}

///|
/// What a toolbar shows: the style of the next text at a caret, with the link that the caret is at,
/// or what all of the selected text has.
pub fn Editor::style(self : Editor) -> Style {
  if self.enter_cell(self.state.selection) {
    let style = self.style()
    self.leave_cell()
    return style
  }
  let span = self.blocks.span(self.state.selection)
  if span.is_caret() {
    let style = self.style_for(span, self.state.pending)
    return { ..style, link: self.link_at_caret().map(found => found.0), }
  }
  let mut all : Style? = None
  // Whether a text after it can still matter.
  let add = (text : Inlines, from : Int32, to : Int32) => {
    for run in text.runs {
      if run.start < to && run.end > from {
        all = Some(all.map_or(run.style, style => style.common(run.style)))
      }
    }
    all != Some(plain_style)
  }
  for i in span.first..<=span.last {
    let goes_on = if self.cells_in(span, i) is Some((table, area)) {
      table.rows
      .iter()
      .drop(area.top)
      .take(area.bottom + 1 - area.top)
      .all(row => {
        row.texts
        .iter()
        .drop(area.left)
        .take(area.right + 1 - area.left)
        .all(text => add(text, 0, text.length()))
      })
    } else if self.rich_part(span, i) is Some((text, from, to)) {
      add(text, from, to)
    } else {
      true
    }
    if !goes_on {
      break
    }
  }
  all.unwrap_or(plain_style)
}

///|
/// The table that block `i` is, with its selected cells.
fn Editor::cells_in(self : Editor, span : Span, i : Int32) -> (Table, Area)? {
  guard self.blocks.list[i].body is Table(table) else { return None }
  if self.blocks.area(self.state.selection) is Some((_, _, area)) {
    return Some((table, area))
  }
  if (i == span.first && span.from > 0) || (i == span.last && span.to == 0) {
    return None
  }
  let bottom = table.rows.length() - 1
  let right = table.columns.length() - 1
  Some((table, { top: 0, left: 0, bottom, right, }))
}

///|
fn Style::common(self : Style, other : Style) -> Style {
  if self == other {
    return self
  }
  {
    bold: self.bold && other.bold,
    italic: self.italic && other.italic,
    underline: self.underline && other.underline,
    strike: self.strike && other.strike,
    code: self.code && other.code,
    link: if self.link == other.link {
      self.link
    } else {
      None
    },
    color: if self.color == other.color {
      self.color
    } else {
      None
    },
    highlight: if self.highlight == other.highlight {
      self.highlight
    } else {
      None
    },
  }
}

///|
/// The text of block `i` that can have a style, with the part of it in the span.
fn Editor::rich_part(
  self : Editor,
  span : Span,
  i : Int32,
) -> (Inlines, Int32, Int32)? {
  guard self.blocks.list[i].body is (Paragraph(text) | Heading(_, text)) else {
    return None
  }
  let from = if i == span.first { span.from } else { 0 }
  let to = if i == span.last { span.to } else { text.length() }
  if from < to {
    Some((text, from, to))
  } else {
    None
  }
}

///|
/// Changes the style of the selected text, or that of the next text at a caret.
fn Editor::restyle(self : Editor, f : (Style) -> Style) -> Unit raise Stop {
  let span = self.blocks.span(self.state.selection)
  if span.is_caret() {
    guard !(self.blocks.list[span.first].body is Code(_, _)) else {
      raise Refused
    }
    self.touch()
    self.state = { ..self.state, pending: Some(f(self.typing_style())), }
    return
  }
  for i in span.first..<=span.last {
    if self.rich_part(span, i) is Some((text, from, to)) {
      self.restyle_part(i, text, from, to, f)
    } else if self.cells_in(span, i) is Some((table, area)) {
      self.edit_cells(table, area, text => text.restyled(0, text.length(), f))
    }
  }
}

///|
fn Editor::restyle_part(
  self : Editor,
  i : Int32,
  text : Inlines,
  from : Int32,
  to : Int32,
  f : (Style) -> Style,
) -> Unit raise Stop {
  let id = self.blocks.list[i].id
  self.edit(
    At({ text: id, offset: from, }),
    At({ text: id, offset: to, }),
    Slice::text(text.restyled(from, to, f)),
  )
}

///|
/// The link that the caret is in or at an end of, and where that starts and ends in the block.
fn Editor::link_at_caret(self : Editor) -> (Link, Int32, Int32)? {
  guard self.caret() is Some((i, at)) &&
    self.blocks.list[i].body is (Paragraph(text) | Heading(_, text)) else {
    return None
  }
  // The link that the runs so far end in.
  let mut open : (Link, Int32, Int32)? = None
  for run in text.runs {
    match (open, run.style.link) {
      (Some((link, from, _)), Some(next)) if link == next =>
        open = Some((link, from, run.end))
      (Some((_, _, to)), _) if to >= at => return open
      (_, _) if run.start > at => return None
      (_, Some(link)) => open = Some((link, run.start, run.end))
      (_, None) => open = None
    }
  }
  open.filter(found => found.2 >= at)
}

///|
fn Editor::set_link(self : Editor, link : Link?) -> Unit raise Stop {
  if self.caret() is Some((i, _)) {
    guard self.link_at_caret() is Some((_, from, to)) &&
      self.blocks.list[i].body.inlines() is Some(text) else {
      raise Refused
    }
    self.restyle_part(i, text, from, to, style => { ..style, link, })
  } else {
    self.restyle(style => { ..style, link, })
  }
}

///|
/// Gives a block of text another kind.
fn Editor::set_text_kind(
  self : Editor,
  i : Int32,
  kind : TextKind,
) -> Unit raise Stop {
  let block = self.blocks.list[i]
  let body : Body = match kind {
    Paragraph => Paragraph(no_inlines)
    Heading(level) => Heading(level, no_inlines)
    Code(language) => Code(clean_line(language), "")
  }
  self.remark(i, { ..block, body, })
}

///|
fn Editor::set_kind(self : Editor, kind : TextKind) -> Unit raise Stop {
  let blocks = self.blocks
  let span = blocks.span(self.state.selection)
  let picked = blocks.list[span.first:span.last + 1]
  let levels = picked[0].levels
  if kind is Code(language) &&
    picked.length() > 1 &&
    picked.iter().all(b => b.body.is_text() && b.levels == levels) &&
    !picked.iter().all(b => b.body is Code(_, _)) {
    // Lines beside each other are one piece of code.
    let id = self.fresh_id()
    let code = StringBuilder()
    for i, block in picked {
      if i > 0 {
        code.write_char('\n')
      }
      if block.body.inlines() is Some(text) {
        code.write_string(text.plain_text())
      }
    }
    let code = code.to_string()
    self.edit(Before(picked[0].id), blocks.boundary(span.last + 1), {
      ..no_slice,
      blocks: [{ id, levels, body: Code(clean_line(language), code), }],
    })
    self.set_selection(
      Range({ text: id, offset: 0, }, { text: id, offset: code.length(), }),
    )
    return
  }
  for i in span.first..<=span.last {
    if blocks.list[i].body.is_text() {
      self.set_text_kind(i, kind)
    }
  }
}

///|
fn Editor::insert_block(self : Editor, body : Body) -> Unit raise Stop {
  if self.whole is Some(_) {
    raise Refused
  }
  let blocks = self.blocks
  // Behind an atom that is selected, not in its place.
  let start = if self.state.selection is Atom(id) {
    { text: id, offset: 1, }
  } else {
    self.start_for_text()
  }
  let i = blocks.find(start.text).unwrap_or(0)
  let block = blocks.list[i]
  let at = start.offset
  let fresh = { ..block, id: self.fresh_id(), body, }
  let come : ReadOnlyArray[Block] = [fresh]
  let one = { ..no_slice, blocks: come, }
  let after = blocks.boundary(i + 1)
  if block.extent() == 0 {
    self.edit(Before(block.id), after, one)
  } else if at == 0 {
    self.edit(Before(block.id), Before(block.id), one)
  } else if at == block.extent() {
    self.edit(after, after, one)
  } else {
    let tail = { ..block.mark(), id: self.fresh_id(), }
    self.edit(At(start), At(start), { ..no_slice, blocks: [fresh, tail], })
  }
  let place = blocks.find(fresh.id).unwrap_or(0)
  if body is Table(table) {
    self.set_caret(table.cell(0, 0), 0)
  } else if body.is_text() {
    self.set_caret(fresh.id, fresh.extent())
  } else if blocks.list.get(place + 1) is Some(next) && next.body.is_text() {
    self.set_caret(next.id, 0)
  } else {
    self.add_paragraph(place + 1, fresh.levels)
  }
  self.state = { ..self.state, pending: None, }
}

///|
/// What is selected, to paste it elsewhere or to write it in a format. A block that is selected from
/// its start comes whole, and one that is alone when all of it is selected. Quotes and items around
/// all of it stay behind, unless all of them is selected. It is closed behind whole blocks and behind
/// the end of code.
pub fn Editor::copy(self : Editor) -> Slice {
  if self.enter_cell(self.state.selection) {
    let slice = self.copy()
    self.leave_cell()
    return slice
  }
  if self.blocks.area(self.state.selection) is Some((i, table, area)) {
    let block = { ..self.blocks.list[i], body: Table(table.part(area)), }
    return {
      ..no_slice,
      blocks: [{ ..block, levels: no_levels, }],
      closed: true,
    }
  }
  let list = self.blocks.list
  let span = self.blocks.span(self.state.selection)
  let first = list[span.first]
  let last = list[span.last]
  if span.first == span.last &&
    first.body.inlines() is Some(text) &&
    (span.is_caret() || span.from > 0 || span.to < first.extent()) {
    return Slice::text(text.slice(span.from, span.to))
  }
  let mut common = first.levels.length()
  for i in (span.first + 1)..<=span.last {
    common = common.min(shared(list[i - 1], list[i]))
  }
  let full = span.from == 0 && span.to == last.extent()
  while full &&
        common > 0 &&
        self.blocks.head_of(span.first, common - 1) == span.first &&
        self.blocks.end_of(span.last, common - 1) == span.last + 1 {
    common -= 1
  }
  // Without their summary these are none.
  let torn = []
  for d in common..<first.levels.length() {
    if first.levels[d] is Fold(id) &&
      (span.from > 0 || self.blocks.head_of(span.first, d) < span.first) {
      torn.push(id)
    }
  }
  let blocks = []
  let mut head = no_inlines
  for i in span.first..<=span.last {
    let block = list[i]
    let part = if i == span.first {
      if !block.body.is_text() && span.from > 0 {
        continue
      }
      if span.from > 0 {
        head = block.part(span.from, block.extent()).body
          .inlines()
          .unwrap_or(no_inlines)
        if head.is_empty() {
          blocks.push(empty_line)
        }
        continue
      }
      block
    } else if i == span.last && block.body.is_text() {
      block.part(0, span.to)
    } else if i == span.last && span.to == 0 {
      continue
    } else {
      block
    }
    let levels = block.levels[common:]
      .iter()
      .filter(level => !(level is Fold(id) && torn.contains(id)))
      .collect()
    blocks.push({ ..part, levels: ReadOnlyArray::from_array(levels), })
  }
  if span.first == span.last &&
    blocks is [{ body: Paragraph(text), levels, .. }] &&
    levels.is_empty() {
    Slice::text(text)
  } else {
    let closed = span.to == last.extent() &&
      (span.from == 0 || last.body is Code(_, _))
    { head, blocks: ReadOnlyArray::from_array(blocks), closed, }
  }
}

///|
fn Editor::paste(self : Editor, slice : Slice) -> Unit raise Stop {
  if slice.is_empty() {
    raise Refused
  }
  let in_cells = self.blocks.has_cells(self.state.selection)
  if in_cells && slice.only_table() is Some(table) {
    return self.paste_cells(table)
  }
  let size = self.size()
  if in_cells || self.whole is Some(_) {
    self.most.map(_ => self.put(no_inlines)) |> ignore
    ignore(self.put(self.fit(Slice::text(slice.in_one_text()), size).head))
    self.state = { ..self.state, pending: None, }
    return
  }
  let blocks = self.blocks
  let start = self.start_for_text()
  let i = blocks.find(start.text).unwrap_or(0)
  let block = blocks.list[i]
  let at = start.offset
  self.set_caret(start.text, at)
  self.state = { ..self.state, pending: None, }
  if block.body is Code(_, _) && !(block.extent() == 0 && slice.replaces_code()) {
    let text = Slice::text(from_clean(slice.raw_text(), plain_style))
    ignore(self.put(self.fit(text, size).head))
    return
  }
  let slice = self.fit(slice, size)
  let slice = if block.extent() > 0 && slice.head.is_empty() {
    slice.without_block()
  } else {
    slice
  }
  if slice.blocks.is_empty() {
    ignore(self.put(slice.head))
    return
  }
  let breaks = slice.starts_empty()
  let whole = slice.head.is_empty() && !(breaks && block.extent() > 0)
  let slice = if breaks && !whole {
    { ..slice, blocks: ReadOnlyArray::from_array(slice.blocks[1:]), }
  } else {
    slice
  }
  // Items go beside the item that they are pasted into, and other blocks into it.
  let depth = block.levels.length() - 1
  let first = slice.blocks[0].levels
  let beside = depth >= 0 &&
    block.levels[depth] is Item(_, _) &&
    first.get(0) is Some(Item(_, _))
  let mut around = if beside { depth } else { depth + 1 }
  if whole && block.extent() == 0 {
    // What a cut left goes with the quotes and items that hold nothing else and that come back.
    let back = slice.rest().levels
    for d = depth; d >= 0; d = d - 1 {
      guard blocks.head_of(i, d) == i && blocks.end_of(i, d) == i + 1 else {
        break
      }
      let left = block.levels[d:]
      if left.length() <= back.length() &&
        left
        .iter()
        .zip(back.iter())
        .all(pair => {
          pair
          is ((Quote(_), Quote(_))
          | (Item(_, _), Item(_, _))
          | (Fold(_), Fold(_)))
        }) {
        around = d
      }
    }
  }
  let come = self.renewed(slice.blocks, block.levels[:around])
  let end = come[come.length() - 1]
  let mut fold = around
  while end.levels.get(fold) is Some(level) && !(level is Fold(_)) {
    fold += 1
  }
  // Details that came would hide the text behind them, but not what goes on in their summary.
  let is_hidden = come.get(come.length() - 2) is Some(before) &&
    shared(before, end) > fold
  // Code would lose the atoms, links and styles of the text behind it, which then stays a block.
  let joins = !slice.closed &&
    !is_hidden &&
    end.body.is_text() &&
    !(end.body is Code(_, _) &&
    block.body.inlines() is Some(text) &&
    !text.slice(at, block.extent()).is_plain())
  // What all that is behind the paste goes on in: never in details that came. Behind whole blocks it
  // is at most in the item beside its own.
  let most = if slice.closed || is_hidden || !end.body.is_text() {
    fold.min(block.levels.length())
  } else {
    fold
  }
  let around = end.levels[:most.min(end.levels.length())]
  let is_head = depth >= 0 && blocks.head_of(i, depth) == i
  let mut follows = true
  if whole && block.extent() == 0 {
    self.edit(Before(block.id), blocks.boundary(i + 1), {
      ..no_slice,
      blocks: ReadOnlyArray::from_array(come),
    })
  } else if whole && at == 0 {
    let joins = joins && come.length() > 1
    follows = joins || !is_head
    let to = if joins { At(start) } else { Before(block.id) }
    self.edit(Before(block.id), to, {
      ..no_slice,
      blocks: ReadOnlyArray::from_array(come),
    })
  } else {
    if !joins && at < block.extent() {
      come.push({
        ..block.mark(),
        id: self.fresh_id(),
        levels: ReadOnlyArray::from_iter(around.iter()),
      })
    }
    self.edit(At(start), At(start), {
      ..no_slice,
      head: slice.head,
      blocks: ReadOnlyArray::from_array(come),
    })
  }
  let last = come[come.length() - 1]
  if beside && follows {
    let next = blocks.find(last.id).unwrap_or(0) + 1
    self.rehome(next, depth, block.levels[depth], around.get(depth))
  }
  if end.body.is_text() {
    self.set_caret(end.id, end.extent())
  } else {
    let next = blocks.find(end.id).unwrap_or(0) + 1
    self.set_selection(blocks.caret_near(next, false))
  }
}

///|
/// The first line of what is copied from the end of a text on. Pasted into a text it is the break
/// alone.
let empty_line : Block = {
  id: 0UL,
  levels: no_levels,
  body: Paragraph(no_inlines),
}

///|
/// Whether the slice is lines of which the first one is empty.
fn Slice::starts_empty(self : Slice) -> Bool {
  self.head.is_empty() &&
  self.blocks.length() > 1 &&
  self.blocks[0].levels.is_empty() &&
  self.blocks[0].body is Paragraph(text) &&
  text.is_empty()
}

///|
/// The block that a cut of these blocks leaves without its text: the first, or the last when that
/// is an atom.
fn Slice::rest(self : Slice) -> Block {
  let first = self.blocks[0]
  if first.body.is_text() {
    first
  } else {
    self.blocks[self.blocks.length() - 1]
  }
}

///|
/// Whether an empty block of code gives way to it, as to what was cut there. Other code, and that
/// for any other slice, takes text alone.
pub fn Slice::replaces_code(self : Slice) -> Bool {
  self.head.is_empty() &&
  self.blocks.length() > 1 &&
  self.rest().body is Code(_, _)
}

///|
/// For a place with text in it: a block of text that is alone goes in as its text, and lines of code
/// without the quotes and items around them.
fn Slice::without_block(self : Slice) -> Slice {
  guard self.blocks is [block] && block.body.is_text() else { return self }
  match block.body {
    Code(_, code) if code.contains("\n") => ()
    body =>
      if body.inlines() is Some(text) && !text.is_empty() {
        return Slice::text(text)
      }
  }
  { ..self, blocks: [{ ..block, levels: no_levels, }], }
}

///|
/// Copies of blocks with new ids for them and for their containers, inside of `around`. So what is
/// pasted never goes on in what it was copied from.
fn Editor::renewed(
  self : Editor,
  blocks : ReadOnlyArray[Block],
  around : ArrayView[Level],
) -> Array[Block] raise Stop {
  let ids : Map[UInt64, UInt64] = Map([])
  let out = []
  for block in blocks {
    let levels = around.iter().collect()
    for level in block.levels {
      if levels.length() < max_levels {
        let id = match ids.get(level.id()) {
          Some(id) => id
          None => {
            let id = self.fresh_id()
            ids[level.id()] = id
            id
          }
        }
        levels.push(
          match level {
            Quote(_) => Quote(id)
            Item(_, marker) => Item(id, marker)
            Fold(_) => Fold(id)
          },
        )
      }
    }
    out.push({
      id: self.fresh_id(),
      levels: ReadOnlyArray::from_array(levels),
      body: self.named(block.body),
    })
  }
  out
}

///|
/// For a cell, which takes no blocks: all of it in one text, with a line or more for each block.
fn Slice::in_one_text(self : Slice) -> Inlines {
  let out = InlinesBuilder()
  out.add(self.head, 0, self.head.length())
  for i, block in self.blocks {
    if i > 0 || !self.head.is_empty() {
      out.add_text("\n", plain_style)
    }
    match block.body {
      Paragraph(text) | Heading(_, text) => out.add(text, 0, text.length())
      Picture(picture) => out.add_atom(Picture(picture), plain_style)
      Table(table) =>
        for r, row in table.rows {
          for k, text in row.texts {
            if r + k > 0 {
              out.add_text(if k == 0 { "\n" } else { "\t" }, plain_style)
            }
            out.add(text, 0, text.length())
          }
        }
      Divider => ()
      body => out.add_text(body.shown_text(), plain_style)
    }
  }
  out.done()
}

///|
/// The text alone, a line or more for each block.
fn Slice::raw_text(self : Slice) -> String {
  let out = StringBuilder()
  out.write_string(self.head.plain_text())
  for i, block in self.blocks {
    if i > 0 || !self.head.is_empty() {
      out.write_char('\n')
    }
    if !(block.body is Divider) {
      out.write_string(block.body.shown_text())
    }
  }
  out.to_string()
}
