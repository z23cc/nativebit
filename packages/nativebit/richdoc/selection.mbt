///|
/// What is selected. Both ends of a range are places of the document, and an edit moves them with
/// the text they are at, so there always is a selection and it is always in the document.
#derive(Eq, Debug)
pub(all) enum Selection {
  /// From the anchor, where it began, to the focus, the end that moves. The two are one place for a
  /// caret, which is always in a text.
  Range(Pos, Pos)
  /// A block that is an atom, as a whole.
  Atom(UInt64)
}

///|
/// A selection looked up: the block and the offset of its start and of its end.
priv struct Span {
  first : Int32
  from : Int32
  last : Int32
  to : Int32
}

///|
fn Span::is_caret(self : Span) -> Bool {
  self.first == self.last && self.from == self.to
}

///|
/// Where a place goes that is not between two characters.
priv enum Edge {
  /// Out of a surrogate pair only. A text that an input method replaces can be part of what a reader
  /// takes for one character, as an accent is.
  Exact
  /// To the start of the character. Both ends of what is selected go outward.
  Start
  /// To its end, where the caret is after typing.
  End
}

///|
/// The nearest selection to two places that the document has. `None` when one of their blocks is
/// gone.
fn Blocks::settle(
  self : Blocks,
  anchor : Pos,
  focus : Pos,
  edge : Edge,
) -> Selection? {
  guard self.find(anchor.text) is Some(a) && self.find(focus.text) is Some(f) else {
    return None
  }
  let order = if a == f { anchor.offset.compare(focus.offset) } else { a - f }
  let (anchor_edge, focus_edge) : (Edge, Edge) = if edge is Exact || order == 0 {
    (edge, edge)
  } else if order < 0 {
    (Start, End)
  } else {
    (End, Start)
  }
  let anchor = self.settle_pos(a, anchor, anchor_edge)
  let focus = self.settle_pos(f, focus, focus_edge)
  // Between two atoms, and in one, is no text for a caret.
  if !self.list[f].body.is_text() &&
    (
      a == f ||
      (
        !self.list[a].body.is_text() &&
        (
          (a == f - 1 && anchor.offset == 1 && focus.offset == 0) ||
          (a == f + 1 && anchor.offset == 0 && focus.offset == 1)
        )
      )
    ) {
    Some(Atom(focus.text))
  } else {
    Some(Range(anchor, focus))
  }
}

///|
fn Blocks::settle_pos(self : Blocks, i : Int32, pos : Pos, edge : Edge) -> Pos {
  let block = self.list[i]
  if block.body.is_text() {
    let text = block.body.raw_text()
    { ..pos, offset: edge.of(text, align_down(text, pos.offset)), }
  } else {
    { ..pos, offset: pos.offset.clamp(min=0, max=1), }
  }
}

///|
/// The edge of the character that `offset` is in, or `offset` between two.
fn Edge::of(self : Edge, text : String, offset : Int32) -> Int32 {
  if self is Exact || offset == 0 || offset == text.length() {
    return offset
  }
  let start = @graphemes.prev_boundary(text, offset)
  let end = @graphemes.next_boundary(text, start)
  if end == offset || self is End {
    end
  } else {
    start
  }
}

///|
/// Whether the focus is after the anchor.
fn Blocks::is_forward(self : Blocks, selection : Selection) -> Bool {
  guard selection is Range(anchor, focus) else { return true }
  if anchor.text == focus.text {
    anchor.offset < focus.offset
  } else {
    self.find(anchor.text).unwrap_or(0) < self.find(focus.text).unwrap_or(0)
  }
}

///|
fn Blocks::span(self : Blocks, selection : Selection) -> Span {
  match selection {
    Atom(id) => {
      let i = self.find(id).unwrap_or(0)
      { first: i, from: 0, last: i, to: 1, }
    }
    Range(anchor, focus) => {
      let a = (self.find(anchor.text).unwrap_or(0), anchor.offset)
      let f = (self.find(focus.text).unwrap_or(0), focus.offset)
      let (from, to) = if a <= f { (a, f) } else { (f, a) }
      { first: from.0, from: from.1, last: to.0, to: to.1, }
    }
  }
}

///|
/// The nearest selection that the document has after an edit.
fn Blocks::settled(self : Blocks, selection : Selection) -> Selection {
  let (anchor, focus) = match selection {
    Range(anchor, focus) => (anchor, focus)
    Atom(id) => ({ text: id, offset: 0, }, { text: id, offset: 1, })
  }
  self
  .settle(anchor, focus, End)
  .unwrap_or_else(() => self.caret_near(0, false))
}

///|
/// Where the selection is after an edit. `forward` says that the focus was after the anchor.
/// `Blocks::settled` finds the place in the document.
fn Selection::follow(
  self : Selection,
  edit : Edit,
  forward : Bool,
) -> Selection {
  match self {
    Range(anchor, focus) => {
      // Text that comes right at an end of the selection stays outside.
      let inner = anchor != focus
      Range(
        edit.map(anchor, after=inner && forward),
        edit.map(focus, after=inner && !forward),
      )
    }
    Atom(id) => {
      let pos = edit.map({ text: id, offset: 0, }, after=false)
      if pos.text == id {
        self
      } else {
        Range(pos, pos)
      }
    }
  }
}

///|
/// A caret in the nearest text at or after boundary `i`, else before it. With `back` it looks
/// before it first. A document without text there has the atom selected.
fn Blocks::caret_near(self : Blocks, i : Int32, back : Bool) -> Selection {
  let before = i - 1
  let at_end = (k : Int32) => {
    let block = self.list[k]
    let pos : Pos = { text: block.id, offset: block.extent(), }
    Selection::Range(pos, pos)
  }
  let at_start = (k : Int32) => {
    let pos : Pos = { text: self.list[k].id, offset: 0, }
    Selection::Range(pos, pos)
  }
  let has_before = before >= 0 && self.list[before].body.is_text()
  let has_after = i < self.list.length() && self.list[i].body.is_text()
  if has_before && (back || !has_after) {
    at_end(before)
  } else if has_after {
    at_start(i)
  } else if i < self.list.length() {
    Atom(self.list[i].id)
  } else {
    Atom(self.list[before].id)
  }
}
