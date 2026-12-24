///|
/// Shown for all that is selected when the selection goes over blocks. No text of a document has it
/// and no input method makes it, so the end of the blocks cannot be mistaken for what is typed over
/// them.
let selected_blocks = "\u{2029}"

///|
/// The texts that a host was shown of an editor, as far back as it may still send an edit of one.
/// It keeps the rule of `@signal.HostEdit`.
///
/// A host is shown the block with the caret. Of a selection over blocks it is shown the text before
/// it and the text after it, with `selected_blocks` selected between them. An atom is U+FFFC.
priv struct HostText {
  editor : @richdoc.Editor
  mut session : UInt32
  /// The oldest first. The last one is what the host is to show now.
  views : Array[HostView]
  /// What changed in the document since the first of `views`, and how many edits were before.
  mut edits : Array[@richdoc.Edit]
  mut gone : Int32
}

///|
/// A text as the host has it: as it was published, with the edits that the host made in it since.
priv struct HostView {
  generation : UInt64
  /// The blocks of its start and its end.
  blocks : (UInt64, UInt64)
  /// Whether it is a block that is an atom, and the host put no text in its place.
  mut atom : Bool
  mut text : String
  mut selection : (Int32, Int32)
  mut marked : (Int32, Int32)?
  /// Where the text is in the document, from the start to the end of it. There is always one.
  mut parts : Array[HostPart]
  /// Whether something that the host put in went elsewhere than the host has it, for the selection
  /// had moved. What is between two parts is then not what the host has between them.
  mut scattered : Bool
  since : Int32
}

///|
/// A stretch of a text and its place in the document right after edit `since`.
priv struct HostPart {
  length : Int32
  from : @richdoc.Pos
  to : @richdoc.Pos
  /// It has no places inside: what touches it is for all of it.
  solid : Bool
  since : Int32
}

///|
fn HostText::HostText(editor : @richdoc.Editor) -> HostText {
  let view = HostView::look(editor, 1UL, 0)
  { editor, session: 0U, views: [view], edits: [], gone: 0, }
}

///|
/// How many edits there have been.
fn HostText::now(self : HostText) -> Int32 {
  self.gone + self.edits.length()
}

///|
fn HostText::current(self : HostText) -> HostView {
  self.views[self.views.length() - 1]
}

///|
/// What to publish. A host that is told of it in a new session knows no text before it.
fn HostText::mirror(self : HostText, session : UInt32?) -> @signal.TextMirror {
  if session is Some(session) {
    self.attend(session)
  }
  let { generation, text, selection, marked, .. } = self.current()
  { text, selection, marked, number: generation << @signal.host_edit_bits, }
}

///|
/// Where all of the text that is shown is.
fn HostText::whole(self : HostText) -> (@richdoc.Pos, @richdoc.Pos) {
  let { from, to, .. } = HostView::look(self.editor, 0UL, 0).ends()
  (from, to)
}

///|
fn HostText::attend(self : HostText, session : UInt32) -> Unit {
  guard session != self.session else { return }
  self.session = session
  let generation = self.current().generation + 1UL
  self.gone = self.now()
  self.edits = []
  self.views.clear()
  self.views.push(HostView::look(self.editor, generation, self.gone))
}

///|
/// Takes down what something else than the host did: edits, or a move of the selection. Whether a
/// composition of the host ended with it.
fn HostText::follow(self : HostText, edits : Array[@richdoc.Edit]) -> Bool {
  self.edits.append(edits)
  let lost = self.current().marked is Some(_) && !self.editor.is_composing()
  self.settle()
  lost
}

///|
/// Makes an edit of the host and calls `report` with what it did. Whether the host still composes
/// although the editor does not.
fn HostText::apply(
  self : HostText,
  edit : @signal.HostEdit,
  at_ms : UInt64,
  report : (@richdoc.Update) -> Unit,
) -> Bool {
  let editor = self.editor
  let counts = edit.number > 0UL
  let view = if counts {
    self.attend(edit.session)
    let generation = edit.number >> @signal.host_edit_bits
    // The edits of a session come in order.
    while self.views.length() > 1 && self.views[0].generation < generation {
      ignore(self.views.remove(0))
    }
    if self.views[0].generation == generation {
      Some(self.views[0])
    } else {
      None
    }
  } else {
    Some(self.current())
  }
  let (change, range, in_view) = match (edit.range, view) {
    (None, _) => (edit.change, None, None)
    (Some(_), None) => return false
    (Some(range), Some(view)) => view.read(edit.change, range)
  }
  let did = (update : @richdoc.Update?) => {
    if update is Some(update) {
      self.edits.append(update.edits)
      report(update)
    }
  }
  if range is Some(_) {
    did(editor.commit(None, at_ms~))
  }
  let named = range is Some(_)
  let range = match (range, view) {
    (Some(range), Some(view)) => self.place_now(view, range)
    _ => None
  }
  let meant = if range is None && view is Some(view) {
    self.place_now(view, view.target())
  } else {
    None
  }
  let before = editor.composition()
  let since = self.now()
  match change {
    Insert("") | Compose("", _) if named && range is None => ()
    Insert(text) => did(editor.insert(text, range?, at_ms~))
    Compose(text, caret) => did(editor.compose(text, caret~, range?, at_ms~))
    Settle => did(editor.commit(None, at_ms~))
  }
  if range is Some((_, end)) && change is Insert(text) {
    let caret = self.inserted(since, text).map_or(end, made => made.1)
    editor.select(caret, caret)
  }
  guard counts else {
    self.settle()
    return false
  }
  guard view is Some(view) else {
    self.settle()
    return false
  }
  view.take(change, in_view, text => {
    let length = text.length()
    let made = if change is Compose(_, _) {
      editor.composition().map(at => (at.0, at.1, self.now()))
    } else {
      self.inserted(since, text)
    }
    let (from, to, since) = match (made, before, range) {
      (Some(made), _, _) => made
      (None, Some((from, to)), _) | (None, None, Some((from, to))) =>
        (from, to, since)
      (None, None, None) => {
        let (from, to) = self.whole()
        (from, to, self.now())
      }
    }
    if meant is Some((meant, _)) && meant != from {
      view.scattered = true
    }
    let solid = from.text != to.text || to.offset - from.offset != length
    { length, from, to, solid, since, }
  })
  let lost = view.marked is Some(_) && !editor.is_composing()
  // Long before the numbers of one text could run into those of the next.
  let worn = (edit.number & ((1UL << @signal.host_edit_bits) - 1UL)) >
    1UL << (@signal.host_edit_bits - 1)
  self.settle(renew=worn)
  lost
}

///|
/// Where edit number `since`, which put in `text`, put it, right after it. What it joined to the text
/// may be part of the edit as well.
fn HostText::inserted(
  self : HostText,
  since : Int32,
  text : String,
) -> (@richdoc.Pos, @richdoc.Pos, Int32)? {
  guard self.edits.get(since - self.gone) is Some({ from, inserted, .. }) else {
    return None
  }
  let (from, length) : (@richdoc.Pos, Int32) = match
    (inserted.blocks.get(0), from) {
    (Some(block), _) =>
      (
        { text: block.id, offset: 0, },
        block.body.inlines().map_or(1, text => text.length()),
      )
    (None, At(from)) => (from, inserted.head.length())
    _ => return None
  }
  let length = length.min(@richdoc.Inlines::new(text).length())
  Some((from, { ..from, offset: from.offset + length, }, since + 1))
}

///|
/// The place that a range of a text has now. `None` when nothing of the text it was in is left, or
/// when it is not in one place.
fn HostText::place_now(
  self : HostText,
  view : HostView,
  range : (Int32, Int32),
) -> (@richdoc.Pos, @richdoc.Pos)? {
  let (start, end) = range
  if view.scattered && view.cut_parts(start, end).length() > 1 {
    return None
  }
  let editor = self.editor
  let now = (pos, since, after) => {
    self.edits[since - self.gone:].fold(init=pos, (pos, edit) => {
      edit.map(pos, after~)
    })
  }
  let is_before = (a : @richdoc.Pos, b : @richdoc.Pos) => {
    let (i, j) = (editor.index_of(a.text), editor.index_of(b.text))
    i < j || (i == j && a.offset < b.offset)
  }
  // A place whose text went may be where the host put in something since, on either side of it. The
  // rest of the text says on which: all of it is still in its order.
  let to = {
    let (pos, since) = view.place(end, true)
    let mut to = now(pos, since, false)
    if !view.scattered {
      for part in view.cut_parts(0, end) {
        let pos = now(part.to, part.since, false)
        if is_before(to, pos) {
          to = pos
        }
      }
    }
    to
  }
  let from = if start == end {
    to
  } else {
    let (pos, since) = view.place(start, false)
    let mut from = now(pos, since, true)
    if !view.scattered {
      for part in view.cut_parts(start, view.text.length()) {
        let pos = now(part.from, part.since, true)
        if is_before(pos, from) {
          from = pos
        }
      }
    }
    from
  }
  guard editor.index_of(from.text) is Some(a) &&
    editor.index_of(to.text) is Some(b) &&
    editor.block(a) is Some(first) &&
    first.body.inlines() is Some(_) else {
    return None
  }
  // Others put something else in for all of it.
  if a > b || (a == b && from.offset > to.offset) {
    Some((from, from))
  } else {
    Some((from, to))
  }
}

///|
/// Compares what the host has with what it should have. When the two differ, the text gets another
/// number, and what the host still sends for the one before finds its places in that.
fn HostText::settle(self : HostText, renew~ : Bool = false) -> Unit {
  let last = self.views.length() - 1
  let had = self.views[last]
  let has = HostView::look(self.editor, had.generation + 1UL, self.now())
  if !renew && had.is_same(has) {
    self.views[last] = { ..has, generation: had.generation, }
  } else if !had.composes_same(has) {
    self.views.push(has)
  }
  while self.views.length() > 1 &&
        (
          self.views.length() > max_host_views ||
          self.now() - self.views[0].since > max_host_edits
        ) {
    ignore(self.views.remove(0))
  }
  let old = self.views[0].since - self.gone
  if old > 0 && old * 2 >= self.edits.length() {
    self.edits = self.edits[old:].to_owned()
    self.gone += old
  }
}

///|
/// A host is some edits behind. One that is further behind loses only the place of an edit with a
/// range.
let max_host_views = 64

///|
let max_host_edits = 1024

///|
/// The view with nothing in it yet but the blocks that it is of.
fn HostView::look(
  editor : @richdoc.Editor,
  generation : UInt64,
  since : Int32,
) -> HostView {
  let out = StringBuilder()
  let parts : Array[HostPart] = []
  let done = (
    blocks,
    atom,
    selection : (Int32, Int32),
    marked : (Int32, Int32)?,
  ) => {
    generation,
    blocks,
    atom,
    text: out.to_string(),
    selection,
    marked,
    parts,
    scattered: false,
    since,
  }
  match editor.selection() {
    Atom(id) => {
      show_part(editor, id, (0, 1), since, out, parts)
      done((id, id), true, (0, 1), None)
    }
    Range(anchor, focus) if anchor.text == focus.text => {
      let id = anchor.text
      show_part(editor, id, (0, 0x7FFF_FFFF), since, out, parts)
      let at = match editor.shown(id) {
        Some(shown) => (pos : @richdoc.Pos) => shown.from_source(pos.offset)
        None => pos => pos.offset
      }
      let (a, b) = (at(anchor), at(focus))
      let marked = editor.composition().map(range => (at(range.0), at(range.1)))
      done((id, id), false, (a.min(b), a.max(b)), marked)
    }
    Range(anchor, focus) => {
      let forward = editor.index_of(anchor.text).unwrap_or(0) <
        editor.index_of(focus.text).unwrap_or(0)
      let (from, to) = if forward { (anchor, focus) } else { (focus, anchor) }
      show_part(editor, from.text, (0, from.offset), since, out, parts)
      let at = parts.fold(init=0, (sum, part) => sum + part.length)
      out.write_string(selected_blocks)
      parts.push({ length: 1, from, to, solid: true, since, })
      show_part(editor, to.text, (to.offset, 0x7FFF_FFFF), since, out, parts)
      done((from.text, to.text), false, (at, at + 1), None)
    }
  }
}

///|
/// Writes the part of a block between two of its places, with its places. It is one part without
/// length when there is nothing and nothing before it.
fn show_part(
  editor : @richdoc.Editor,
  id : UInt64,
  range : (Int32, Int32),
  since : Int32,
  out : StringBuilder,
  parts : Array[HostPart],
) -> Unit {
  let (from, to) = range
  let pos = (offset : Int32) => ({ text: id, offset, } : @richdoc.Pos)
  let add = (text : StringView, a : Int32, b : Int32, solid : Bool) => {
    out.write_view(text)
    parts.push({
      length: text.length(),
      from: pos(a),
      to: pos(b),
      solid,
      since,
    })
  }
  match editor.shown(id) {
    Some(shown) => {
      let mut source = 0
      for run in shown.runs {
        let text = shown.text[run.start:run.end]
        let start = source
        if run.atom is Some(_) {
          source += 1
          if start >= from && source <= to {
            add(text, start, source, true)
          }
        } else {
          source += text.length()
          let a = start.max(from)
          let b = source.min(to)
          if a < b {
            add(text[a - start:b - start], a, b, false)
          }
        }
      }
    }
    None => if from <= 0 && to >= 1 { add("\u{FFFC}", 0, 1, true) }
  }
  if parts.is_empty() {
    add("", from, from, false)
  }
}

///|
fn HostView::is_same(self : HostView, other : HostView) -> Bool {
  self.blocks == other.blocks &&
  self.selection == other.selection &&
  self.marked == other.marked &&
  self.text == other.text
}

///|
/// Whether both have one composition with the same text and caret. What is around it waits until it
/// is over: a new text would end it on Windows.
fn HostView::composes_same(self : HostView, other : HostView) -> Bool {
  guard self.marked is Some((a, a_end)) && other.marked is Some((b, b_end)) else {
    return false
  }
  self.selection.0 - a == other.selection.0 - b &&
  self.selection.1 - a == other.selection.1 - b &&
  self.text[a:a_end] == other.text[b:b_end]
}

///|
/// The part from the start of the first part to the end of the last.
fn HostView::ends(self : HostView) -> HostPart {
  { ..self.parts[0], to: self.parts[self.parts.length() - 1].to, }
}

///|
/// What an edit without a range is for.
fn HostView::target(self : HostView) -> (Int32, Int32) {
  self.marked.unwrap_or(self.selection)
}

///|
/// What an edit with a range is for the document, and its range in this text. The first range is
/// `None` when the edit says no more than one that has none.
fn HostView::read(
  self : HostView,
  change : @signal.HostChange,
  range : (Int32, Int32),
) -> (@signal.HostChange, (Int32, Int32)?, (Int32, Int32)?) {
  let range = self.clamp(range)
  if self.atom || range == self.target() {
    return (change, None, Some(range))
  }
  match change {
    Insert(text) =>
      match self.typed(range, text) {
        Some(text) => (Insert(text), None, None)
        None => (change, Some(range), Some(range))
      }
    Compose(_, _) => (change, Some(range), Some(range))
    Settle => (change, None, None)
  }
}

///|
fn HostView::clamp(self : HostView, range : (Int32, Int32)) -> (Int32, Int32) {
  let start = range.0.clamp(min=0, max=self.text.length())
  (start, range.1.clamp(min=start, max=self.text.length()))
}

///|
/// What text typed for the target gives the same as `text` for `range`.
fn HostView::typed(
  self : HostView,
  range : (Int32, Int32),
  text : String,
) -> String? {
  let (from, to) = self.target()
  let was = self.text
  let now = "\{was[:range.0]}\{text}\{was[range.1:]}"
  let end = now.length() - (was.length() - to)
  guard end >= from && now[:from] == was[:from] && now[end:] == was[to:] else {
    return None
  }
  let typed = now[from:end]
  if typed.contains(selected_blocks) {
    None
  } else {
    Some(typed.to_owned())
  }
}

///|
/// The place of an offset. It goes with the text before it, or without `before` with the text after
/// it.
fn HostView::place(
  self : HostView,
  offset : Int32,
  before : Bool,
) -> (@richdoc.Pos, Int32) {
  let mut start = 0
  for part in self.parts {
    let end = start + part.length
    if offset < end || (before && offset == end) {
      let into = offset - start
      let pos = if part.solid {
        if before && into > 0 {
          part.to
        } else {
          part.from
        }
      } else {
        { ..part.from, offset: part.from.offset + into, }
      }
      return (pos, part.since)
    }
    start = end
  }
  let last = self.parts[self.parts.length() - 1]
  (last.to, last.since)
}

///|
/// Makes the edit in the text as the host did. `part` says where the text of it went.
fn HostView::take(
  self : HostView,
  change : @signal.HostChange,
  range : (Int32, Int32)?,
  part : (String) -> HostPart,
) -> Unit {
  let (text, caret) = match change {
    Insert(text) => (text, None)
    Compose(text, caret) => (text, Some(caret))
    Settle => {
      if self.marked is Some((_, end)) {
        self.selection = (end, end)
      }
      self.marked = None
      return
    }
  }
  let (from, to) = range.unwrap_or(self.target())
  let length = text.length()
  let replaced = from < to
  let parts = self.cut_parts(0, from, replaced~)
  if length > 0 {
    parts.push(part(text))
    self.atom = false
  }
  parts.append(self.cut_parts(to, self.text.length(), replaced~))
  if parts.is_empty() {
    // All of the text went.
    let (pos, since) = self.place(from, true)
    parts.push({ length: 0, from: pos, to: pos, solid: false, since, })
  }
  self.parts = parts
  self.text = "\{self.text[:from]}\{text}\{self.text[to:]}"
  let at = (offset : Int32) => from + offset.clamp(min=0, max=length)
  match caret {
    Some((a, b)) if length > 0 => {
      self.selection = (at(a.min(b)), at(a.max(b)))
      self.marked = Some((from, from + length))
    }
    _ => {
      self.selection = (from + length, from + length)
      self.marked = None
    }
  }
}

///|
/// The parts between two offsets. A solid one goes as a whole, so where the rest of it is `replaced`
/// nothing is left in the place of a piece.
fn HostView::cut_parts(
  self : HostView,
  from : Int32,
  to : Int32,
  replaced~ : Bool = false,
) -> Array[HostPart] {
  let out = []
  let mut start = 0
  for part in self.parts {
    let end = start + part.length
    let a = start.max(from)
    let b = end.min(to)
    if a < b {
      out.push(
        if part.solid {
          if !replaced || b - a == part.length {
            { ..part, length: b - a, }
          } else if a == start {
            { ..part, length: b - a, to: part.from, }
          } else {
            { ..part, length: b - a, from: part.to, }
          }
        } else {
          let pos = (offset : Int32) => {
            ..part.from,
            offset: part.from.offset + offset - start,
          }
          { ..part, length: b - a, from: pos(a), to: pos(b), }
        },
      )
    }
    start = end
  }
  out
}
