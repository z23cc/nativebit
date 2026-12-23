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
/// The nearest selection to two places that the document has. `None` when one of their blocks is
/// gone.
fn Blocks::settle(self : Blocks, anchor : Pos, focus : Pos) -> Selection? {
  guard self.find(anchor.text) is Some(a) && self.find(focus.text) is Some(f) else {
    return None
  }
  let anchor = self.settle_pos(a, anchor)
  let focus = self.settle_pos(f, focus)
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
fn Blocks::settle_pos(self : Blocks, i : Int32, pos : Pos) -> Pos {
  let block = self.list[i]
  if block.body.is_text() {
    { ..pos, offset: align_down(block.body.raw_text(), pos.offset), }
  } else {
    { ..pos, offset: pos.offset.clamp(min=0, max=1), }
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
/// The nearest selection that the document has.
fn Blocks::settled(self : Blocks, selection : Selection) -> Selection {
  let (anchor, focus) = match selection {
    Range(anchor, focus) => (anchor, focus)
    Atom(id) => ({ text: id, offset: 0, }, { text: id, offset: 1, })
  }
  self.settle(anchor, focus).unwrap_or_else(() => self.caret_near(0, false))
}

///|
/// Where the selection is after an edit. `Blocks::settled` finds the place in the document.
fn Selection::follow(self : Selection, edit : Edit) -> Selection {
  match self {
    Range(anchor, focus) => {
      // Text that comes right at an end of the selection stays outside.
      let inner = anchor.text == focus.text
      Range(
        edit.map(anchor, after=inner && anchor.offset < focus.offset),
        edit.map(focus, after=inner && focus.offset < anchor.offset),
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
