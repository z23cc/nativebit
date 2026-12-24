///|
pub fn RichEditor::on_copy_picture(
  self : RichEditor,
  png : (@richdoc.Picture) -> Bytes?,
  done : (@signal.CopyResult) -> Unit,
) -> Unit {
  self.copy_picture = Some((png, done))
}

///|
/// The selection for the clipboard, and with `cut` it goes. The text of one block has none of the
/// markers around it, which the HTML has.
fn RichEditor::copy(self : RichEditor, cut : Bool) -> @signal.Clip? {
  let slice = self.doc.copy()
  guard !slice.is_empty() else { return None }
  if !cut && self.copy_picture is Some((get, done)) {
    let picture = match slice.blocks {
      [{ body: Picture(p), .. }] if slice.head.is_empty() => Some(p)
      [] if slice.head.runs() is [{ atom: Some(Picture(p)), .. }] => Some(p)
      _ => None
    }
    if picture is Some(p) && get(p) is Some(bytes) {
      self.driver.copy_data(Png(bytes), done)
      return None
    }
  }
  if cut {
    self.run(Delete) |> ignore
    self.reveal()
  }
  let shown = if slice.blocks is [one] && slice.head.is_empty() {
    @richdoc.Document::new([@richdoc.Block::new(one.body)]).to_slice()
  } else {
    slice
  }
  Some({ text: @richdoc.write_text(shown), html: @richdoc.write_html(slice), })
}

///|
/// Pastes what may come from anywhere. What it is, in this order:
///
/// - The text alone, when the user asks for that with `bare`, and in code. Only an empty block of
///   code gives way to HTML that starts with one.
/// - The HTML as `read_html` understands it, when there is a use in it, not too much of it, and it
///   says more than an address.
/// - A link, when the text is an address.
/// - The text. When that is too large as well, nothing changes.
fn RichEditor::paste(
  self : RichEditor,
  clip : @signal.Clip,
  bare : Bool,
) -> Unit {
  guard !self.is_locked() else { return }
  let code = self.code_here()
  let link = if bare || code is Some(_) {
    None
  } else {
    @richdoc.Link::of_address(clip.text)
  }
  let read = if bare || clip.html.is_empty() || code == Some(false) {
    None
  } else {
    let read = @richdoc.read_html(clip.html, allow=self.allow)
    let slice = read.to_slice()
    if read.cut ||
      slice.is_empty() ||
      (code is Some(_) && !slice.replaces_code()) ||
      (link is Some(link) && is_address_alone(slice, link)) {
      None
    } else {
      Some(read)
    }
  }
  if read is None && link is Some(link) {
    self.paste_link(link, clip.text)
    self.reveal()
    return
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
/// Whether HTML has the address and no style, label or block of its own. A browser may end the
/// target with a slash that the text has not.
fn is_address_alone(slice : @richdoc.Slice, link : @richdoc.Link) -> Bool {
  let is_it = (one : @richdoc.Link) => {
    one.title.is_empty() &&
    one.url.trim_end(chars="/") == link.url.trim_end(chars="/")
  }
  slice.blocks.is_empty() &&
  @richdoc.Link::of_address(slice.head.plain_text()) is Some(text) &&
  is_it(text) &&
  slice.head
  .runs()
  .iter()
  .all(run => {
    run.atom is None &&
    { ..run.style, link: None, } == @richdoc.Style::plain() &&
    run.style.link.map_or(true, is_it)
  })
}

///|
/// Whether the next text is code, in a block of it or in a line as such. `Some(true)` is for a block
/// in which nothing is left then.
fn RichEditor::code_here(self : RichEditor) -> Bool? {
  let doc = self.doc
  let (a, b) = self.ends()
  guard (doc.index_of(a.text), doc.index_of(b.text)) is (Some(i), Some(j)) else {
    return None
  }
  let start = if i <= j { a.offset } else { b.offset }
  match doc.block(i.min(j)) {
    Some({ body: Code(_, code), .. }) =>
      Some(code.is_empty() || (i != j && start == 0))
    _ => if doc.style().code { Some(false) } else { None }
  }
}

///|
/// Makes the selected words of one block a link, or puts the address in as one.
fn RichEditor::paste_link(
  self : RichEditor,
  link : @richdoc.Link,
  text : String,
) -> Unit {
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
  let command : @richdoc.Command = if words is Some(words) &&
    @richdoc.Link::of_address(words) is None {
    SetLink(Some(link))
  } else {
    let text = @richdoc.Inlines::new(text.trim().to_owned(), style={
      ..@richdoc.Style::plain(),
      link: Some(link),
    })
    Paste(@richdoc.Slice::text(text))
  }
  self.run(command) |> ignore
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
    block.body.inlines() is Some(all) else {
    return None
  }
  all.style_at(offset).bind(style => style.link)
}
