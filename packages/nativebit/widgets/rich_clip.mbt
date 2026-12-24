///|
/// The selection for the clipboard, and with `cut` it goes.
fn RichEditor::copy(self : RichEditor, cut : Bool) -> @signal.Clip? {
  let slice = self.doc.copy()
  guard !slice.is_empty() else { return None }
  if cut {
    self.run(Delete) |> ignore
    self.reveal()
  }
  Some({ text: @richdoc.write_text(slice), html: @richdoc.write_html(slice), })
}

///|
/// Pastes what may come from anywhere. The HTML goes in as `read_html` understands it. The text alone
/// does when the user asks for that with `bare`, in code, and when there is no use in the HTML or too
/// much of it. A paste that is too large as text as well changes nothing.
fn RichEditor::paste(
  self : RichEditor,
  clip : @signal.Clip,
  bare : Bool,
) -> Unit {
  guard !self.is_locked() else { return }
  let is_plain = bare || self.is_in_code()
  if !is_plain && self.paste_address(clip.text) {
    self.reveal()
    return
  }
  let read = if is_plain || clip.html.is_empty() {
    None
  } else {
    let read = @richdoc.read_html(clip.html, allow=self.allow)
    if read.cut || read.to_slice().is_empty() {
      None
    } else {
      Some(read)
    }
  }
  let read = match read {
    Some(read) => read
    None => @richdoc.read_text(clip.text)
  }
  if read.cut {
    self.rejected += 1
    self.wake()
  } else {
    self.run(Paste(read.to_slice())) |> ignore
    self.reveal()
  }
}

///|
/// Whether the next text is code: in a block of it, or in a line as such.
fn RichEditor::is_in_code(self : RichEditor) -> Bool {
  let doc = self.doc
  let (a, b) = self.ends()
  let first = match (doc.index_of(a.text), doc.index_of(b.text)) {
    (Some(i), Some(j)) => i.min(j)
    _ => return false
  }
  doc.block(first) is Some({ body: Code(_, _), .. }) || doc.style().code
}

///|
/// A text that is all one address is a link: that of the selected words when some of one block are
/// selected, and else with the address as its text. Whether it was one.
fn RichEditor::paste_address(self : RichEditor, text : String) -> Bool {
  guard @richdoc.Link::of_address(text) is Some(link) else { return false }
  let words = match self.doc.selection() {
    Range(a, b) if a.text == b.text && a != b =>
      self.doc
      .index_of(a.text)
      .bind(i => self.doc.block(i))
      .bind(block => block.body.inlines())
      .map(all => {
        all.slice(a.offset.min(b.offset), a.offset.max(b.offset)).plain_text()
      })
    _ => None
  }
  // An address that is selected is the text of a link, which would say one place and lead to another.
  if words is Some(words) && @richdoc.Link::of_address(words) is None {
    self.run(SetLink(Some(link)))
  } else {
    let text = @richdoc.Inlines::new(text.trim().to_owned(), style={
      ..@richdoc.Style::plain(),
      link: Some(link),
    })
    self.run(Paste(@richdoc.Slice::text(text)))
  }
}

///|
/// The link of the character that is drawn at a place.
fn RichEditor::link_at(
  self : RichEditor,
  point : @signal.TextPoint,
) -> @richdoc.Link? {
  let { text, offset, } = self.source_pos(point)
  guard self.doc.index_of(text) is Some(i) &&
    self.doc.block(i) is Some(block) &&
    block.body.inlines() is Some(all) &&
    all.slice(offset, offset + 1).runs().get(0) is Some(run) else {
    return None
  }
  run.style.link
}
