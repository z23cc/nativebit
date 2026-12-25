///|
/// The language a code editor colours its document as.
#derive(Eq, Debug)
pub(all) enum CodeLanguage {
  PlainText
  MoonBit
}

///|
/// A code editor's document and its find and replace fields, on the Signal frontend. The
/// document is a multiline `TextBuffer` whose user edits reach the history one `EditOp` at a
/// time, a whole composition as one (rule L); find, replace, undo and redo are edits of the
/// program, which select their result and scroll it into view once. By default matches are literal,
/// case-sensitive and non-overlapping, counted in UTF-16 code units, and nothing here searches,
/// undoes or redoes while the document composes, nor replaces while any of its fields does.
///
/// The committed source is what the editor's text, matches and colours read: while the
/// document composes it stays the text the composition started from, and a composition the
/// code field discards (hidden, disabled or unmounted) puts that text back. A change of the
/// document the history did not make, such as `SceneDriver::reload_text`, starts a new history.
///
/// `Ui::code_editor` mounts it.
struct CodeEditor {
  driver : @signal.SceneDriver
  doc : @signal.TextBuffer
  query : @signal.TextBuffer
  replacement : @signal.TextBuffer
  language : CodeLanguage
  mut moved : ((Array[@engine.EditOp], Bool) -> Unit)?
  mut history : @engine.EditHistory
  multi : @signal.Signal[Array[(Int32, Int32)]]
  mut steps : Array[MultiStep]
  /// The committed source as `history` last left it.
  mut known : String
  /// Bumped on every change of `history`, so `can_undo` and `can_redo` are reactive.
  history_rev : @signal.Signal[Int32]
  /// The committed query, which changes less often than what its field shows.
  needle : @signal.Memo[String]
  scope : @signal.Scope
  source : @signal.Memo[String]
  mut rules : SyntaxRules?
  mut syntax : @signal.Memo[HighlightResult]?
  mut multi_hooks : MultiHooks?
  options : @signal.Signal[Int32]
  mut found : @signal.Memo[(Array[FindHit], String)]?
}

///|
let any_text : @signal.InputFilterSpec = {
  max_utf16_len: 0x7FFF_FFFF,
  allow: Any,
  drop_rejected: true,
}

///|
/// The Find and the Replace field, and the committed query. They keep tabs and long text exactly; a
/// single line still takes no line break.
fn find_fields(
  scope : @signal.Scope,
) -> (@signal.TextBuffer, @signal.TextBuffer, @signal.Memo[String]) {
  let query = @signal.TextBuffer::new(scope, filter=any_text)
  let replacement = @signal.TextBuffer::new(scope, filter=any_text)
  let needle = scope.memo(() => {
    query.display() |> ignore
    query.text()
  })
  (query, replacement, needle)
}

///|
/// An editor of `text` owned by `scope`, with an empty history and empty find fields.
pub fn CodeEditor::new(
  driver : @signal.SceneDriver,
  scope : @signal.Scope,
  text : String,
  language~ : CodeLanguage = PlainText,
) -> CodeEditor {
  let doc = @signal.TextBuffer::new(
    scope,
    initial=text,
    filter=any_text,
    multiline=true,
  )
  let (query, replacement, needle) = find_fields(scope)
  let source = scope.memo(() => {
    doc.display() |> ignore
    driver.committed_source(doc)
  })
  let editor : CodeEditor = {
    driver,
    doc,
    query,
    replacement,
    language,
    moved: None,
    history: @engine.EditHistory::empty(),
    known: text,
    multi: scope.signal([]),
    steps: [],
    history_rev: scope.signal(0),
    needle,
    scope,
    source,
    rules: None,
    syntax: None,
    multi_hooks: None,
    options: scope.signal(0),
    found: None,
  }
  editor
}

///|
/// The document buffer.
pub fn CodeEditor::buffer(self : CodeEditor) -> @signal.TextBuffer {
  self.doc
}

///|
/// The Find field's buffer.
pub fn CodeEditor::query_buffer(self : CodeEditor) -> @signal.TextBuffer {
  self.query
}

///|
/// The Replace field's buffer.
pub fn CodeEditor::replacement_buffer(self : CodeEditor) -> @signal.TextBuffer {
  self.replacement
}

///|
pub fn CodeEditor::language(self : CodeEditor) -> CodeLanguage {
  self.language
}

///|
/// The committed source: the latest committed document, and while it composes the text the
/// composition started from.
pub fn CodeEditor::text(self : CodeEditor) -> String {
  self.driver.committed_source(self.doc)
}

///|
pub fn CodeEditor::selection_range(self : CodeEditor) -> (Int32, Int32) {
  self.doc.selection()
}

///|
/// Matches of the committed query in the committed document. Reactive.
pub fn CodeEditor::match_count(self : CodeEditor) -> Int32 {
  self.results().get().0.length()
}

///|
/// The committed query. Reactive.
pub fn CodeEditor::query(self : CodeEditor) -> String {
  self.needle.get()
}

///|
/// Reactive.
pub fn CodeEditor::can_undo(self : CodeEditor) -> Bool {
  self.history_rev.get() |> ignore
  self.doc.display() |> ignore
  self.history.can_undo() && !self.doc.is_composing() && self.in_sync()
}

///|
/// Reactive.
pub fn CodeEditor::can_redo(self : CodeEditor) -> Bool {
  self.history_rev.get() |> ignore
  self.doc.display() |> ignore
  self.history.can_redo() && !self.doc.is_composing() && self.in_sync()
}

///|
/// Whether the history still describes the document.
fn CodeEditor::in_sync(self : CodeEditor) -> Bool {
  self.text() == self.known
}

///|
/// Starts a new history when the document changed behind the history's back. Whether the old
/// one still held.
fn CodeEditor::resync(self : CodeEditor) -> Bool {
  if self.in_sync() {
    return true
  }
  self.known = self.text()
  self.keep_ranges([])
  self.steps.clear()
  self.set_history(@engine.EditHistory::empty())
  false
}

///|
/// Whether an input method holds an uncommitted composition in the document or a find field.
pub fn CodeEditor::is_composing(self : CodeEditor) -> Bool {
  self.doc.is_composing() ||
  self.query.is_composing() ||
  self.replacement.is_composing()
}

///|
fn CodeEditor::set_history(
  self : CodeEditor,
  history : @engine.EditHistory,
) -> Unit {
  self.history = history
  self.history_rev.update(n => n + 1)
}

///|
/// Records one user edit of the document, which the buffer already shows; `Ui::code_editor`
/// routes the field's ops here. An edit of a document the history no longer describes starts a
/// new history.
pub fn CodeEditor::record(self : CodeEditor, op : @engine.EditOp) -> Unit {
  guard !self.doc.is_composing() else { return }
  let now = self.doc.text()
  let at = op.start_u16
  let rest = at + op.inserted.length()
  guard at >= 0 && rest <= now.length() else { return }
  let before = now.unsafe_substring(start=0, end=at) +
    op.removed +
    now.unsafe_substring(start=rest, end=now.length())
  let held = before == self.known
  if held && self.multi_hooks is Some(hooks) && (hooks.mirror)(self, op) {
    return
  }
  if !held {
    self.known = before
    self.history = @engine.EditHistory::empty()
    self.steps.clear()
  }
  self.keep_ranges([])
  self.push_single(op)
}

///|
/// Marks a successful save without touching the selection, undo or redo.
pub fn CodeEditor::checkpoint(self : CodeEditor) -> Unit {
  self.set_history(self.history.checkpoint())
}

///|
/// Installs `state` in the document as an edit of the program and scrolls its selection into
/// view once.
/// `false`, changing nothing, while a frame is in flight.
fn CodeEditor::show(self : CodeEditor, state : @engine.TextEditState) -> Bool {
  // Every program write passes here: a history the document left behind ends first.
  self.resync() |> ignore
  guard self.driver.set_edit_state(self.doc, state) || self.doc.state() == state else {
    return false
  }
  self.keep_ranges([])
  self.driver.reveal_selection(self.doc) |> ignore
  true
}

///|
/// Undoes the last edit and shows its selection. `false`, changing nothing, with nothing to
/// undo, while the document composes, after the document changed behind the history's back
/// (which drops the history) or while a frame is in flight.
pub fn CodeEditor::undo(self : CodeEditor) -> Bool {
  guard self.resync() && self.history.can_undo() && !self.doc.is_composing() else {
    return false
  }
  let (edit, history, applied) = self.history.undo(self.doc.state())
  guard applied && self.show(edit) else { return false }
  self.did_edit(self.history.changes(true), true)
  self.restore_ranges(self.history.undo_len(), true)
  self.set_history(history)
  true
}

///|
/// Redoes the last undone edit and shows its selection, under the same conditions as `undo`.
pub fn CodeEditor::redo(self : CodeEditor) -> Bool {
  guard self.resync() && self.history.can_redo() && !self.doc.is_composing() else {
    return false
  }
  let (edit, history, applied) = self.history.redo(self.doc.state())
  guard applied && self.show(edit) else { return false }
  self.did_edit(self.history.changes(false), false)
  self.restore_ranges(history.undo_len(), false)
  self.set_history(history)
  true
}

///|
/// Replaces the query, as typing it would. Refused while a frame is in flight.
pub fn CodeEditor::set_query(self : CodeEditor, text : String) -> Bool {
  self.driver.reload_text(self.query, text)
}

///|
/// Replaces the replacement text.
pub fn CodeEditor::set_replacement(self : CodeEditor, text : String) -> Bool {
  self.driver.reload_text(self.replacement, text)
}

///|
#derive(Eq)
priv struct FindHit {
  start : Int32
  end : Int32
  groups : Array[StringView]
}

///|
pub fn CodeEditor::find_options(
  self : CodeEditor,
  ignore_case~ : Bool = false,
  whole_word~ : Bool = false,
  regex~ : Bool = false,
) -> Unit {
  self.options.set(find_flags(ignore_case, whole_word, regex))
}

///|
fn find_flags(ignore_case : Bool, whole_word : Bool, regex : Bool) -> Int32 {
  (if ignore_case { 1 } else { 0 }) +
  (if whole_word { 2 } else { 0 }) +
  (if regex { 4 } else { 0 })
}

///|
fn CodeEditor::results(
  self : CodeEditor,
) -> @signal.Memo[(Array[FindHit], String)] {
  if self.found is Some(m) {
    return m
  }
  let m = self.scope.memo(() => {
    find_all(self.source.get(), self.needle.get(), self.options.get())
  })
  self.found = Some(m)
  m
}

///|
pub fn CodeEditor::find_error(self : CodeEditor) -> String {
  self.results().get().1
}

///|
/// Unicode 16 BMP casefold, falling back to lowercase for expansions. Each
/// seven-byte row is first:u16, last:u16, stride:u8, delta:u16 (little endian,
/// modulo 65536). Singletons have first == last. See ../graphemes/LICENSE-UNICODE.
let search_folds : Bytes = b"\xb5\x00\xb5\x00\x01\x07\x03\xc0\x00\xd6\x00\x01\x20\x00\xd8\x00\xde\x00\x01\x20\x00\x00\x01\x2e\x01\x02\x01\x00\x32\x01\x36\x01\x02\x01\x00\x39\x01\x47\x01\x02\x01\x00\x4a\x01\x76\x01\x02\x01\x00\x78\x01\x78\x01\x01\x87\xff\x79\x01\x7d\x01\x02\x01\x00\x7f\x01\x7f\x01\x01\xf4\xfe\x81\x01\x81\x01\x01\xd2\x00\x82\x01\x84\x01\x02\x01\x00\x86\x01\x86\x01\x01\xce\x00\x87\x01\x87\x01\x01\x01\x00\x89\x01\x8a\x01\x01\xcd\x00\x8b\x01\x8b\x01\x01\x01\x00\x8e\x01\x8e\x01\x01\x4f\x00\x8f\x01\x8f\x01\x01\xca\x00\x90\x01\x90\x01\x01\xcb\x00\x91\x01\x91\x01\x01\x01\x00\x93\x01\x93\x01\x01\xcd\x00\x94\x01\x94\x01\x01\xcf\x00\x96\x01\x96\x01\x01\xd3\x00\x97\x01\x97\x01\x01\xd1\x00\x98\x01\x98\x01\x01\x01\x00\x9c\x01\x9c\x01\x01\xd3\x00\x9d\x01\x9d\x01\x01\xd5\x00\x9f\x01\x9f\x01\x01\xd6\x00\xa0\x01\xa4\x01\x02\x01\x00\xa6\x01\xa6\x01\x01\xda\x00\xa7\x01\xa7\x01\x01\x01\x00\xa9\x01\xa9\x01\x01\xda\x00\xac\x01\xac\x01\x01\x01\x00\xae\x01\xae\x01\x01\xda\x00\xaf\x01\xaf\x01\x01\x01\x00\xb1\x01\xb2\x01\x01\xd9\x00\xb3\x01\xb5\x01\x02\x01\x00\xb7\x01\xb7\x01\x01\xdb\x00\xb8\x01\xb8\x01\x01\x01\x00\xbc\x01\xbc\x01\x01\x01\x00\xc4\x01\xc4\x01\x01\x02\x00\xc5\x01\xc5\x01\x01\x01\x00\xc7\x01\xc7\x01\x01\x02\x00\xc8\x01\xc8\x01\x01\x01\x00\xca\x01\xca\x01\x01\x02\x00\xcb\x01\xdb\x01\x02\x01\x00\xde\x01\xee\x01\x02\x01\x00\xf1\x01\xf1\x01\x01\x02\x00\xf2\x01\xf4\x01\x02\x01\x00\xf6\x01\xf6\x01\x01\x9f\xff\xf7\x01\xf7\x01\x01\xc8\xff\xf8\x01\x1e\x02\x02\x01\x00\x20\x02\x20\x02\x01\x7e\xff\x22\x02\x32\x02\x02\x01\x00\x3a\x02\x3a\x02\x01\x2b\x2a\x3b\x02\x3b\x02\x01\x01\x00\x3d\x02\x3d\x02\x01\x5d\xff\x3e\x02\x3e\x02\x01\x28\x2a\x41\x02\x41\x02\x01\x01\x00\x43\x02\x43\x02\x01\x3d\xff\x44\x02\x44\x02\x01\x45\x00\x45\x02\x45\x02\x01\x47\x00\x46\x02\x4e\x02\x02\x01\x00\x45\x03\x45\x03\x01\x74\x00\x70\x03\x72\x03\x02\x01\x00\x76\x03\x76\x03\x01\x01\x00\x7f\x03\x7f\x03\x01\x74\x00\x86\x03\x86\x03\x01\x26\x00\x88\x03\x8a\x03\x01\x25\x00\x8c\x03\x8c\x03\x01\x40\x00\x8e\x03\x8f\x03\x01\x3f\x00\x91\x03\xa1\x03\x01\x20\x00\xa3\x03\xab\x03\x01\x20\x00\xc2\x03\xc2\x03\x01\x01\x00\xcf\x03\xcf\x03\x01\x08\x00\xd0\x03\xd0\x03\x01\xe2\xff\xd1\x03\xd1\x03\x01\xe7\xff\xd5\x03\xd5\x03\x01\xf1\xff\xd6\x03\xd6\x03\x01\xea\xff\xd8\x03\xee\x03\x02\x01\x00\xf0\x03\xf0\x03\x01\xca\xff\xf1\x03\xf1\x03\x01\xd0\xff\xf4\x03\xf4\x03\x01\xc4\xff\xf5\x03\xf5\x03\x01\xc0\xff\xf7\x03\xf7\x03\x01\x01\x00\xf9\x03\xf9\x03\x01\xf9\xff\xfa\x03\xfa\x03\x01\x01\x00\xfd\x03\xff\x03\x01\x7e\xff\x00\x04\x0f\x04\x01\x50\x00\x10\x04\x2f\x04\x01\x20\x00\x60\x04\x80\x04\x02\x01\x00\x8a\x04\xbe\x04\x02\x01\x00\xc0\x04\xc0\x04\x01\x0f\x00\xc1\x04\xcd\x04\x02\x01\x00\xd0\x04\x2e\x05\x02\x01\x00\x31\x05\x56\x05\x01\x30\x00\xa0\x10\xc5\x10\x01\x60\x1c\xc7\x10\xc7\x10\x01\x60\x1c\xcd\x10\xcd\x10\x01\x60\x1c\xf8\x13\xfd\x13\x01\xf8\xff\x80\x1c\x80\x1c\x01\xb2\xe7\x81\x1c\x81\x1c\x01\xb3\xe7\x82\x1c\x82\x1c\x01\xbc\xe7\x83\x1c\x84\x1c\x01\xbe\xe7\x85\x1c\x85\x1c\x01\xbd\xe7\x86\x1c\x86\x1c\x01\xc4\xe7\x87\x1c\x87\x1c\x01\xdc\xe7\x88\x1c\x88\x1c\x01\xc3\x89\x89\x1c\x89\x1c\x01\x01\x00\x90\x1c\xba\x1c\x01\x40\xf4\xbd\x1c\xbf\x1c\x01\x40\xf4\x00\x1e\x94\x1e\x02\x01\x00\x9b\x1e\x9b\x1e\x01\xc6\xff\x9e\x1e\x9e\x1e\x01\x41\xe2\xa0\x1e\xfe\x1e\x02\x01\x00\x08\x1f\x0f\x1f\x01\xf8\xff\x18\x1f\x1d\x1f\x01\xf8\xff\x28\x1f\x2f\x1f\x01\xf8\xff\x38\x1f\x3f\x1f\x01\xf8\xff\x48\x1f\x4d\x1f\x01\xf8\xff\x59\x1f\x5f\x1f\x02\xf8\xff\x68\x1f\x6f\x1f\x01\xf8\xff\x88\x1f\x8f\x1f\x01\xf8\xff\x98\x1f\x9f\x1f\x01\xf8\xff\xa8\x1f\xaf\x1f\x01\xf8\xff\xb8\x1f\xb9\x1f\x01\xf8\xff\xba\x1f\xbb\x1f\x01\xb6\xff\xbc\x1f\xbc\x1f\x01\xf7\xff\xbe\x1f\xbe\x1f\x01\xfb\xe3\xc8\x1f\xcb\x1f\x01\xaa\xff\xcc\x1f\xcc\x1f\x01\xf7\xff\xd8\x1f\xd9\x1f\x01\xf8\xff\xda\x1f\xdb\x1f\x01\x9c\xff\xe8\x1f\xe9\x1f\x01\xf8\xff\xea\x1f\xeb\x1f\x01\x90\xff\xec\x1f\xec\x1f\x01\xf9\xff\xf8\x1f\xf9\x1f\x01\x80\xff\xfa\x1f\xfb\x1f\x01\x82\xff\xfc\x1f\xfc\x1f\x01\xf7\xff\x26\x21\x26\x21\x01\xa3\xe2\x2a\x21\x2a\x21\x01\x41\xdf\x2b\x21\x2b\x21\x01\xba\xdf\x32\x21\x32\x21\x01\x1c\x00\x60\x21\x6f\x21\x01\x10\x00\x83\x21\x83\x21\x01\x01\x00\xb6\x24\xcf\x24\x01\x1a\x00\x00\x2c\x2f\x2c\x01\x30\x00\x60\x2c\x60\x2c\x01\x01\x00\x62\x2c\x62\x2c\x01\x09\xd6\x63\x2c\x63\x2c\x01\x1a\xf1\x64\x2c\x64\x2c\x01\x19\xd6\x67\x2c\x6b\x2c\x02\x01\x00\x6d\x2c\x6d\x2c\x01\xe4\xd5\x6e\x2c\x6e\x2c\x01\x03\xd6\x6f\x2c\x6f\x2c\x01\xe1\xd5\x70\x2c\x70\x2c\x01\xe2\xd5\x72\x2c\x72\x2c\x01\x01\x00\x75\x2c\x75\x2c\x01\x01\x00\x7e\x2c\x7f\x2c\x01\xc1\xd5\x80\x2c\xe2\x2c\x02\x01\x00\xeb\x2c\xed\x2c\x02\x01\x00\xf2\x2c\xf2\x2c\x01\x01\x00\x40\xa6\x6c\xa6\x02\x01\x00\x80\xa6\x9a\xa6\x02\x01\x00\x22\xa7\x2e\xa7\x02\x01\x00\x32\xa7\x6e\xa7\x02\x01\x00\x79\xa7\x7b\xa7\x02\x01\x00\x7d\xa7\x7d\xa7\x01\xfc\x75\x7e\xa7\x86\xa7\x02\x01\x00\x8b\xa7\x8b\xa7\x01\x01\x00\x8d\xa7\x8d\xa7\x01\xd8\x5a\x90\xa7\x92\xa7\x02\x01\x00\x96\xa7\xa8\xa7\x02\x01\x00\xaa\xa7\xaa\xa7\x01\xbc\x5a\xab\xa7\xab\xa7\x01\xb1\x5a\xac\xa7\xac\xa7\x01\xb5\x5a\xad\xa7\xad\xa7\x01\xbf\x5a\xae\xa7\xae\xa7\x01\xbc\x5a\xb0\xa7\xb0\xa7\x01\xee\x5a\xb1\xa7\xb1\xa7\x01\xd6\x5a\xb2\xa7\xb2\xa7\x01\xeb\x5a\xb3\xa7\xb3\xa7\x01\xa0\x03\xb4\xa7\xc2\xa7\x02\x01\x00\xc4\xa7\xc4\xa7\x01\xd0\xff\xc5\xa7\xc5\xa7\x01\xbd\x5a\xc6\xa7\xc6\xa7\x01\xc8\x75\xc7\xa7\xc9\xa7\x02\x01\x00\xcb\xa7\xcb\xa7\x01\x99\x5a\xcc\xa7\xcc\xa7\x01\x01\x00\xd0\xa7\xd0\xa7\x01\x01\x00\xd6\xa7\xda\xa7\x02\x01\x00\xdc\xa7\xdc\xa7\x01\xbf\x59\xf5\xa7\xf5\xa7\x01\x01\x00\x70\xab\xbf\xab\x01\x30\x68\x21\xff\x3a\xff\x01\x20\x00"

///|
fn fold_unit(u : UInt16) -> UInt16 {
  if u < 128 {
    return if u is (65..<=90) { u + 32 } else { u }
  }
  let rows = search_folds
  fn read(at : Int32) -> Int32 {
    rows[at].to_int() | (rows[at + 1].to_int() << 8)
  }
  let cp = u.to_int()
  let index = last_before(rows.length() / 7, i => read(i * 7) <= cp)
  guard index >= 0 else { return u }
  let row = index * 7
  guard cp <= read(row + 2) && (cp - read(row)) % rows[row + 4].to_int() == 0 else {
    return u
  }
  (cp + read(row + 5)).to_uint16()
}

///|
let find_max_units = 65536

///|
/// What searching with a regular expression may cost.
let find_budget = 2000000

///|
fn find_all(
  text : String,
  query : String,
  flags : Int32,
) -> (Array[FindHit], String) {
  guard !query.is_empty() else { return ([], "") }
  if (flags & 4) != 0 && text.length() > find_max_units {
    return ([], "Search limit")
  }
  match find_in(query, flags) {
    Ok(search) =>
      match search(text, find_budget, (_, _) => true) {
        Some((hits, _)) => (hits, "")
        None => ([], "Search limit")
      }
    Err(message) => ([], message)
  }
}

///|
/// Finds the matches in a text and what that cost, or `None` when it is more than the budget. The
/// function says whether a match may be from one offset to another. After one that may not, the
/// next can start within it.
type TextSearch = (String, Int32, (Int32, Int32) -> Bool) -> (
  Array[FindHit],
  Int32,
)?

///|
/// Takes in a query that is not empty, to search any number of texts for it.
fn find_in(query : String, flags : Int32) -> Result[TextSearch, String] {
  fn add(
    fits : (Int32, Int32) -> Bool,
    hits : Array[FindHit],
    text : String,
    start : Int32,
    end : Int32,
    groups : Array[StringView],
  ) -> Bool {
    let word = (i : Int32) => {
      i >= 0 &&
      i < text.length() &&
      (identifier_unit(text[i]) || ascii_digit(text[i]))
    }
    if start < end &&
      ((flags & 2) == 0 || (!word(start - 1) && !word(end))) &&
      fits(start, end) {
      hits.push({ start, end, groups, })
      return true
    }
    false
  }
  if (flags & 4) == 0 {
    // KMP retains the overlapping suffix only when a boundary rejected a hit.
    let lower = (flags & 1) != 0
    let unit = (u : UInt16) => if lower { fold_unit(u) } else { u }
    let n = query.length()
    let needle = FixedArray::makei(n, i => unit(query[i]))
    let borders = FixedArray::make(n, 0)
    fn advance(from : Int32, u : UInt16) -> Int32 {
      let mut j = from
      while j > 0 && needle[j] != u {
        j = borders[j - 1]
      }
      if needle[j] == u {
        j + 1
      } else {
        0
      }
    }
    for i in 1..<n {
      borders[i] = advance(borders[i - 1], needle[i])
    }
    return Ok((text, _, fits) => {
      let hits = []
      let mut j = 0
      for i in 0..<text.length() {
        j = advance(j, unit(text[i]))
        if j == n {
          j = if add(fits, hits, text, i + 1 - n, i + 1, []) {
            0
          } else {
            borders[j - 1]
          }
        }
      }
      Some((hits, 0))
    })
  }
  // The DFA has no cancellation hook. Charge each search its entire remaining
  // input before entering core. Disallow nested counted expansion.
  guard query.length() <= 128 && query.split("{").count() <= 2 else {
    return Err("Search limit")
  }
  let pattern = if (flags & 1) != 0 { "(?i:\{query})" } else { query }
  let re = @string.Regex(pattern[:]) catch { _ => return Err("Invalid regex") }
  Ok((text, budget, fits) => {
    guard text.length() <= find_max_units else { return None }
    let hits = []
    let mut cost = 0
    for i = 0; i < text.length(); {
      cost += text.length() - i
      guard cost <= budget else { return None }
      guard re.execute(text[:], last_index=i) is Some(m) else { break }
      let at = m.before().length()
      let end = at + m.content().length()
      let groups = Array::makei(10, j => m.group(j).unwrap_or(""))
      let accepted = add(fits, hits, text, at, end, groups)
      if at == text.length() {
        break
      }
      continue if accepted { end } else { @engine.next_code_point(text, at) }
    }
    Some((hits, cost))
  })
}

///|
fn FindHit::expand(self : FindHit, value : String) -> String {
  guard !self.groups.is_empty() else { return value }
  let out = StringBuilder()
  let mut start = 0
  for i in 1..<value.length() {
    if value[i - 1] == 36 && ascii_digit(value[i]) {
      out.write_view(value[start:i - 1])
      out.write_view(self.groups[value[i].to_int() - 48])
      start = i + 1
    }
  }
  out.write_view(value[start:])
  out.to_string()
}

///|
/// The index of the first match at or after `offset`.
fn match_index(matches : Array[FindHit], offset : Int32) -> Int32 {
  match matches.binary_search_by(h => h.start.compare(offset)) {
    Ok(i) | Err(i) => i
  }
}

///|
/// The first match at or after `offset`, wrapping to the first.
fn next_match(matches : Array[FindHit], offset : Int32) -> FindHit {
  let index = match_index(matches, offset)
  if index == matches.length() {
    matches[0]
  } else {
    matches[index]
  }
}

///|
/// Selects `[start, finish)` and scrolls it into view once.
fn CodeEditor::select_range(
  self : CodeEditor,
  start : Int32,
  finish : Int32,
) -> Bool {
  self.show({
    ..self.doc.state(),
    anchor: start,
    focus: finish,
    affinity: Upstream,
    goal_x_pt: -1.0,
  })
}

///|
fn CodeEditor::find(self : CodeEditor, forward : Bool) -> Bool {
  let matches = self.results().peek().0
  guard !self.doc.is_composing() && !matches.is_empty() else { return false }
  let (start, finish) = self.doc.selection()
  let hit = if forward {
    next_match(matches, finish)
  } else {
    let index = match_index(matches, start)
    matches[if index == 0 { matches.length() - 1 } else { index - 1 }]
  }
  self.select_range(hit.start, hit.end)
}

///|
/// Selects the next match after the selection, wrapping.
pub fn CodeEditor::find_next(self : CodeEditor) -> Bool {
  self.find(true)
}

///|
/// Selects the match before the selection, wrapping.
pub fn CodeEditor::find_previous(self : CodeEditor) -> Bool {
  self.find(false)
}

///|
/// Replaces the selected match, or the next one, and selects the match after it.
pub fn CodeEditor::replace_current(self : CodeEditor) -> Bool {
  let matches = self.results().peek().0
  guard !self.is_composing() && !matches.is_empty() else { return false }
  let (start, finish) = self.doc.selection()
  let index = match_index(matches, start)
  let at = if index < matches.length() &&
    matches[index].start == start &&
    matches[index].end == finish {
    matches[index]
  } else {
    next_match(matches, finish)
  }
  if self.text()[at.start:at.end] == at.expand(self.replacement.text())[:] {
    let next = next_match(matches, at.end)
    return self.select_range(next.start, next.end)
  }
  guard self.replace_hits([at]) else { return false }
  let after = self.results().peek().0
  if !after.is_empty() {
    let start = next_match(after, self.doc.state().focus)
    self.select_range(start.start, start.end) |> ignore
  }
  true
}

///|
/// Replaces every match in one undoable edit and puts the caret after the first replacement.
pub fn CodeEditor::replace_all(self : CodeEditor) -> Bool {
  let matches = self.results().peek().0
  guard !self.is_composing() && !matches.is_empty() else { return false }
  self.replace_hits(matches)
}

///|
fn CodeEditor::replace_hits(self : CodeEditor, hits : Array[FindHit]) -> Bool {
  self.resync() |> ignore
  let replacement = self.replacement.text()
  self.apply_ranges(
    [self.selection_range()],
    hits.map(h => (h.start, h.end)),
    replacement,
    replacements=hits.map(h => h.expand(replacement)),
  )
}

///|
/// Selects and reveals a verified match of an external search without changing the document, the
/// find fields, the history or focus. `false` for a stale range, a query `search_text` refuses,
/// and while the document or either find field composes.
pub fn CodeEditor::reveal_range(
  self : CodeEditor,
  start : Int32,
  query : String,
) -> Bool {
  let source = self.doc.text()
  guard !self.is_composing() &&
    is_search_query(query) &&
    start >= 0 &&
    start <= source.length() - query.length() else {
    return false
  }
  let end = start + query.length()
  guard source.get_view(start~, end~) is Some(current) && current == query[:] else {
    return false
  }
  self.select_range(start, end)
}

///|
/// The document's colour spans as shown now: the syntax, with every match of the query on top
/// of it. Selection backgrounds and carets are separate decorations. None while composing.
///
/// The built-in colours suit a dark field. With `paper`, the colour of the field, they and the
/// matches move toward black or white until they can be read on it. The colours of `set_syntax`
/// belong to the app and stay.
pub fn CodeEditor::display_spans(
  self : CodeEditor,
  paper? : @nb.Color,
) -> Array[@engine.TextRun] {
  self.doc.display() |> ignore
  if self.doc.is_composing() {
    return []
  }
  let known : Array[(@nb.Color, @nb.Color)] = []
  let fit = (ink : @nb.Color) => {
    guard paper is Some(bg) else { return ink }
    for pair in known {
      if pair.0 == ink {
        return pair.1
      }
    }
    let shown = readable(ink, bg)
    known.push((ink, shown))
    shown
  }
  let raw = self.highlight().spans
  let kept = self.rules is Some(_) ||
    raw.iter().all(run => run.color().map(fit) == run.color())
  let syntax = if kept {
    raw
  } else {
    raw.map(run => {
      match run.color() {
        Some(ink) => @engine.TextRun::colored(run.start, run.end, fit(ink))
        None => run
      }
    })
  }
  let matches = self.results().get().0
  let highlights : Array[@engine.TextRun] = []
  let color = fit(@nb.Color::rgb(128, 217, 232))
  for hit in matches {
    highlights.push(@engine.TextRun::colored(hit.start, hit.end, color))
  }
  overlay_spans(syntax, highlights)
}

///|
fn overlay_spans(
  syntax : Array[@engine.TextRun],
  highlights : Array[@engine.TextRun],
) -> Array[@engine.TextRun] {
  guard !highlights.is_empty() else { return syntax }
  let result = []
  let mut syntax_index = 0
  let mut covered = 0
  for highlight in highlights {
    let at = highlight.start
    while syntax_index < syntax.length() {
      let span = syntax[syntax_index]
      if span.start >= at {
        break
      }
      let left = span.start.max(covered)
      let right = span.end.min(at)
      if left < right {
        result.push(span.with_range(left, right))
      }
      if span.end > at {
        break
      }
      syntax_index += 1
    }
    result.push(highlight)
    covered = highlight.end
  }
  for index in syntax_index..<syntax.length() {
    let span = syntax[index]
    if span.end > covered {
      result.push(span.with_range(span.start.max(covered), span.end))
    }
  }
  result
}

///|
fn CodeEditor::push_single(self : CodeEditor, op : @engine.EditOp) -> Unit {
  if self.multi_hooks is Some(hooks) {
    (hooks.push)(self, op)
  } else {
    self.did_edit([op], false)
    self.set_history(self.history.push(op))
  }
}

///|
/// Notify anchors while known still holds the source of these exact edits.
fn CodeEditor::did_edit(
  self : CodeEditor,
  edits : Array[@engine.EditOp],
  undo : Bool,
) -> Unit {
  if self.moved is Some(f) {
    f(edits, undo)
  }
  self.known = self.doc.text()
}
