///|
/// A window as the native code of macOS and Windows keeps its text: it edits a copy of its own ahead
/// of the driver, numbers these edits, and takes a published text only when that knows all of them.
/// What it sent waits in `queue` until the test hands it on.
///
/// Each character that is typed is a new one. So the window can say which characters an edit is for,
/// and after each step the document has to be what follows from that.
priv struct FakeWindow {
  editor : RichEditor
  rand : @random.Rand
  mut session : UInt32
  mut seq : UInt64
  mut text : String
  mut selection : (Int32, Int32)
  mut marked : (Int32, Int32)?
  /// The characters that the selection of the last published text hides.
  mut hidden : Array[Char]
  /// Whether the window changed a part of a label in that text.
  mut has_cut : Bool
  queue : Array[Packet]
  /// Of sessions that are over.
  late : Array[Packet]
  /// Handed on already.
  sent : Array[Packet]
  /// The number of the last edit that was made, for each session.
  seen : Map[UInt32, UInt64]
  /// What an assistive technology read last, with the characters of it and when that was.
  mut told : (@signal.TextMirror, Array[Char], Int32)?
  /// Steps so far, and the one in which each text was first there to publish.
  mut step : Int32
  since : Map[UInt64, Int32]
  /// The characters of the document and whether they are of a mention. When one went, which undo may
  /// bring back, and when it lost its place, since the mention became plain text.
  mut there : Map[Char, Bool]
  gone : Map[Char, Int32]
  unsure : Map[Char, Int32]
  /// Those of all mentions, and those that are plain text now, since they were in a block of code.
  labels : Array[String]
  mut plain : Array[String]
  /// Whether brackets are left of one of these.
  mut has_brackets : Bool
  /// The characters in the cells of the table.
  mut in_cells : Array[Char]
  /// What the app was told: how often in this step, and what it could see then.
  mut calls : Int32
  mut seen_by_app : String
  /// Whether the document changed since the last `TextEdited`.
  mut document : @richdoc.Document
  mut is_changed : Bool
  mut discards : Array[UInt32]
  mut next : Int32
  mut site : UInt32
  mut at_ms : UInt64
  counts : Map[String, Int32]
  /// What happened, for a failure.
  log : Array[String]?
}

///|
priv struct Packet {
  session : UInt32
  seq : UInt64
  interps : Array[@engine.KeyInterp]
  ime : Bool
  check : Check
}

///|
priv enum Check {
  Free
  /// Text for where the selection or the composition is.
  Typed(String)
  /// Text for a range.
  Ranged(String, Named)
}

///|
/// The characters of a host text: those that an edit is for, and those before and after them. `since`
/// is when the text was published.
priv struct Named {
  range : Array[Char]
  before : Array[Char]
  after : Array[Char]
  since : Int32
  /// Whether the edit puts in what the host text has there already.
  is_there : Bool
}

///|
/// An editor in a window, with the focus. `target` may change what the driver has of it.
fn RichEditor::fixture(
  document : @richdoc.Document,
  target~ : (@signal.TextTarget) -> @signal.TextTarget = target => target,
) -> RichEditor raise {
  let driver = @signal.SceneDriver::new(@signal.Graph::new())
  let root = driver.mount_root(1UL).unwrap()
  let scope = root.scope()
  let editor = RichEditor::new(driver, scope, document)
  let node = @signal.NodeHandle::box(
    scope,
    driver.scene(),
    2UL,
    layout=@engine.LayoutStyle::default().with_w(Pt(200.0)).with_h(Pt(40.0)),
  )
  assert_true(root.append(node))
  assert_true(editor.adopt(node, 2UL))
  assert_true(driver.adopt_text_target(node, 2UL, target(editor.target())))
  assert_true(driver.set_ax_role(node, Some(TextArea)))
  assert_true(driver.set_ax_label(node, "Notes"))
  let out = driver.frame(@engine.DeterministicMetricsShaper::new())
  assert_true(out is Staged(_))
  driver.on_submit_result(Accepted)
  assert_true(driver.focus_id(node.id()))
  editor
}

///|
fn FakeWindow::FakeWindow(
  editor : RichEditor,
  seed : UInt64,
  logs~ : Bool,
) -> FakeWindow {
  let window : FakeWindow = {
    editor,
    rand: @random.Rand::pcg(seed, 11UL),
    session: 0U,
    seq: 0UL,
    text: "",
    selection: (0, 0),
    marked: None,
    hidden: [],
    has_cut: false,
    queue: [],
    late: [],
    sent: [],
    seen: Map([]),
    told: None,
    step: 0,
    since: Map([]),
    there: Map([]),
    gone: Map([]),
    unsure: Map([]),
    labels: [],
    plain: [],
    has_brackets: false,
    in_cells: [],
    calls: 0,
    seen_by_app: "",
    document: editor.doc.document(),
    is_changed: false,
    discards: [],
    next: 0x4E00,
    site: 1U,
    at_ms: 0UL,
    counts: Map([]),
    log: if logs {
      Some([])
    } else {
      None
    },
  }
  editor.on_edits(_ => {
    window.calls += 1
    window.is_changed = true
    window.seen_by_app = editor.draw()
  })
  window.publish()
  window
}

///|
fn FakeWindow::note(self : FakeWindow, what : () -> String) -> Unit {
  if self.log is Some(log) {
    log.push(what())
  }
}

///|
fn FakeWindow::below(self : FakeWindow, n : Int32) -> Int32 {
  self.rand.int(limit=n)
}

///|
fn FakeWindow::count(self : FakeWindow, what : String) -> Unit {
  self.counts[what] = self.counts.get(what).unwrap_or(0) + 1
}

///|
/// Characters that the document never had.
fn FakeWindow::fresh(self : FakeWindow, length : Int32) -> String {
  let out = StringBuilder()
  for _ in 0..<length {
    out.write_char(self.next.unsafe_to_char())
    self.next += 1
  }
  out.to_string()
}

///|
/// `nb_host_window_discard_ime` and `nb_host_window_sync_ime_model`, called as `SignalHost` does.
fn FakeWindow::publish(self : FakeWindow) -> Unit {
  let driver = self.editor.driver
  if self.discards.contains(self.session) {
    self.marked = None
  }
  self.discards = []
  guard driver.ime_model() is Some(model) else { return }
  let (acked, confirmed) = driver.confirmed_edit()
  let confirmed = if acked == model.session { confirmed } else { 0UL }
  if model.session < self.session {
    return
  }
  if model.session > self.session {
    self.session = model.session
    self.seq = confirmed
    self.late.append(self.queue)
    self.queue.clear()
  } else if confirmed < self.seq {
    return
  } else {
    self.seq = confirmed
  }
  self.text = model.text
  self.selection = (model.sel_start, model.sel_start + model.sel_len)
  self.marked = if model.marked_start >= 0 {
    Some((model.marked_start, model.marked_start + model.marked_len))
  } else {
    None
  }
  // The same text as before has the same hidden in it.
  if (self.seq & ((1UL << @signal.host_edit_bits) - 1UL)) == 0UL {
    self.hidden = selected_chars(self.editor.doc)
    self.has_cut = false
  }
  self.note(() => {
    "publish \{self.session}/\{self.seq >> 20}/\{self.seq & 0xFFFFFUL} \{self.text} \{Repr((self.selection, self.marked))}"
  })
}

///|
fn is_tracked(c : Char) -> Bool {
  c >= '\u{3400}' && c < '\u{A000}'
}

///|
fn tracked(chars : Array[Char]) -> String {
  String::from_array(chars.filter(is_tracked))
}

///|
/// The names of the texts: a block, or each cell of one that is a table.
fn texts_of(
  doc : @richdoc.Editor,
  is_closed? : (UInt64) -> Bool,
) -> Array[UInt64] {
  let out = []
  for i in 0..<doc.count() {
    let block = doc.block(i).unwrap()
    if is_closed is Some(is_closed) && is_hidden(doc, i, is_closed) {
      continue
    }
    if block.body is Table(table) {
      for r in 0..<table.rows.length() {
        for c in 0..<table.columns.length() {
          out.push(table.cell(r, c))
        }
      }
    } else {
      out.push(block.id)
    }
  }
  out
}

///|
/// Each of them as it is drawn.
fn lines_of(doc : @richdoc.Editor) -> Array[String] {
  texts_of(doc).map(id => doc.shown(id).map_or("\u{FFFC}", shown => shown.text))
}

///|
/// Whether cells are selected as a whole, or an atom.
fn is_one_thing(doc : @richdoc.Editor) -> Bool {
  match doc.selection() {
    Atom(_) => true
    Range(a, b) =>
      a.text != b.text &&
      doc.cell(a.text) is Some(_) &&
      doc.cell(b.text) is Some(_)
  }
}

///|
/// What is selected: its first text with the offset there, and its last, all as drawn. Of cells it is
/// all of them, for which a table here has one column.
fn selected_of(doc : @richdoc.Editor) -> (Int32, Int32, Int32, Int32) {
  let texts = texts_of(doc)
  let at = (pos : @richdoc.Pos) => {
    let block = doc.block(doc.index_of(pos.text).unwrap()).unwrap()
    if block.body is Table(table) && pos.text == block.id {
      let i = texts.search(table.cell(0, 0)).unwrap()
      return if pos.offset == 0 {
        (i, 0)
      } else {
        let last = i + table.rows.length() * table.columns.length() - 1
        (last, doc.shown(texts[last]).unwrap().text.length())
      }
    }
    let offset = match doc.shown(pos.text) {
      Some(shown) => shown.from_source(pos.offset)
      None => pos.offset
    }
    (texts.search(pos.text).unwrap(), offset)
  }
  let (a, b) = match doc.selection() {
    Atom(id) => (at({ text: id, offset: 0, }), at({ text: id, offset: 1, }))
    Range(a, b) => (at(a), at(b))
  }
  let (from, to) = if a <= b { (a, b) } else { (b, a) }
  if from.0 != to.0 && is_one_thing(doc) {
    let text = doc.shown(texts[to.0]).unwrap().text
    (from.0, 0, to.0, text.length())
  } else {
    (from.0, from.1, to.0, to.1)
  }
}

///|
fn selected_chars(doc : @richdoc.Editor) -> Array[Char] {
  let lines = lines_of(doc)
  let (first, from, last, to) = selected_of(doc)
  let out = []
  for i in first..<=last {
    if i > first {
      out.push('\n')
    }
    let start = if i == first { from } else { 0 }
    let end = if i == last { to } else { lines[i].length() }
    for c in lines[i][start:end] {
      out.push(c)
    }
  }
  out
}

///|
/// What the window has to show, from the blocks.
fn shown_now(
  doc : @richdoc.Editor,
) -> (String, (Int32, Int32), (Int32, Int32)?) {
  let lines = lines_of(doc)
  let (first, from, last, to) = selected_of(doc)
  if is_one_thing(doc) {
    return ("\u{FFFC}", (0, 1), None)
  }
  if first != last {
    // A table that the selection only comes up to is there as an atom.
    let texts = texts_of(doc)
    let part = (line : Int32, at : Int32, is_start : Bool) => {
      if doc.cell(texts[line]) is Some((i, _, _)) {
        let id = doc.block(i).unwrap().id
        if doc.selected_in(id) is Some((0, 1)) {
          ""
        } else {
          "\u{FFFC}"
        }
      } else if is_start {
        lines[line][:at].to_owned()
      } else {
        lines[line][at:].to_owned()
      }
    }
    let before = part(first, from, true)
    let text = "\{before}\u{2029}\{part(last, to, false)}"
    let at = before.length()
    return (text, (at, at + 1), None)
  }
  let marked = doc
    .composition()
    .map(range => {
      let shown = doc.shown(range.0.text).unwrap()
      (shown.from_source(range.0.offset), shown.from_source(range.1.offset))
    })
  (lines[first], (from, to), marked)
}

///|
fn FakeWindow::push(
  self : FakeWindow,
  interps : Array[@engine.KeyInterp],
  check : Check,
  counts~ : Bool = true,
  ime~ : Bool = true,
) -> Unit {
  if counts {
    self.seq += 1UL
  }
  self.queue.push({
    session: self.session,
    seq: if counts {
      self.seq
    } else {
      0UL
    },
    interps,
    ime,
    check,
  })
}

///|
fn FakeWindow::target(self : FakeWindow) -> (Int32, Int32) {
  self.marked.unwrap_or(self.selection)
}

///|
fn FakeWindow::replace(
  self : FakeWindow,
  range : (Int32, Int32),
  text : String,
) -> Unit {
  let (from, to) = range
  for label in self.labels {
    if !self.plain.contains(label) && self.text.find(label) is Some(at) {
      let end = at + label.length()
      let is_whole = from <= at && to >= end
      if from < end && to > at && !is_whole {
        self.has_cut = true
      }
    }
  }
  self.text = "\{self.text[:range.0]}\{text}\{self.text[range.1:]}"
  let end = range.0 + text.length()
  self.selection = (end, end)
  self.marked = None
}

///|
/// A character typed, or a composition that ends with a text.
fn FakeWindow::insert(self : FakeWindow, text : String) -> Unit {
  let target = self.target()
  let was = self.text
  let composes = self.marked is Some(_)
  if was[target.0:target.1] == text {
    return
  }
  let check = Check::Typed(text)
  self.replace(target, text)
  // Windows compares its text before and after, macOS says that it is for the selection.
  let (start, len, text) = if self.below(2) == 0 {
    (-1, 0, text)
  } else {
    let now = self.text
    let most = was.length().min(now.length())
    let mut p = 0
    while p < most && was.code_unit_at(p) == now.code_unit_at(p) {
      p += 1
    }
    let mut s = 0
    while s < most - p &&
          was.code_unit_at(was.length() - 1 - s) ==
          now.code_unit_at(now.length() - 1 - s) {
      s += 1
    }
    (p, was.length() - s - p, now[p:now.length() - s].to_owned())
  }
  self.push([InsertText(start, len, text)], check, ime=composes || start >= 0)
}

///|
/// The characters of a part of a text of the host, with those that its selection hides.
fn spelled(text : StringView, hidden : Array[Char]) -> Array[Char] {
  let out = []
  for c in text {
    if c == '\u{2029}' {
      out.append(hidden)
    } else {
      out.push(c)
    }
  }
  out
}

///|
/// Text for a place that is not where the caret is, as a correction.
fn FakeWindow::correct(
  self : FakeWindow,
  range : (Int32, Int32),
  text : String,
  composes~ : Bool = false,
) -> Unit {
  let was = self.text
  let (s, e) = self.target()
  let is_there = !composes && was[range.0:range.1] == text
  if is_there {
    guard self.marked is None || range != (s, e) else { return }
  } else {
    // What gives the same as typing is read as that.
    let now = "\{was[:range.0]}\{text}\{was[range.1:]}"
    let kept = was.length() - e
    if now.length() >= s + kept &&
      now[:s] == was[:s] &&
      now[now.length() - kept:] == was[e:] {
      return
    }
  }
  // A block that is an atom has no place for text, and text goes in for all of it.
  if was == "\u{FFFC}" {
    return
  }
  // What is left of a label that the window cut has no place.
  if self.has_cut {
    return
  }
  // An edit is for all of a label, and what only comes into one comes behind it.
  let mut from = range.0
  let mut to = range.1
  for label in self.labels {
    guard !self.plain.contains(label) && was.find(label) is Some(at) else {
      continue
    }
    let end = at + label.length()
    if range.0 < range.1 && at < range.1 && range.0 < end {
      from = from.min(at)
      to = to.max(end)
    } else if at < range.0 && range.0 < end {
      from = end
      to = end
    }
  }
  let named : Named = {
    range: spelled(was[from:to], self.hidden),
    before: spelled(was[:from], self.hidden),
    after: spelled(was[to:], self.hidden),
    since: self.since.get(self.seq >> @signal.host_edit_bits).unwrap_or(0),
    is_there,
  }
  let check = Check::Ranged(text, named)
  self.replace(range, text)
  if is_there {
    self.has_cut = false
  }
  if composes {
    self.marked = Some((range.0, range.0 + text.length()))
    self.push(
      [SetMarkedText(range.0, range.1 - range.0, text.length(), 0, text, [])],
      check,
    )
  } else {
    self.push([InsertText(range.0, range.1 - range.0, text)], check)
  }
}

///|
fn FakeWindow::compose(self : FakeWindow, text : String) -> Unit {
  let target = self.target()
  self.replace(target, text)
  let caret = self.below(text.length() + 1)
  self.selection = (target.0 + caret, target.0 + caret)
  if !text.is_empty() {
    self.marked = Some((target.0, target.0 + text.length()))
  }
  let (start, len) = if self.below(2) == 0 {
    (-1, 0)
  } else {
    (target.0, target.1 - target.0)
  }
  self.push([SetMarkedText(start, len, caret, 0, text, [])], Typed(text))
}

///|
fn FakeWindow::unmark(self : FakeWindow) -> Unit {
  if self.marked is Some((_, end)) {
    self.selection = (end, end)
  }
  self.marked = None
  self.push([UnmarkText], Free)
}

///|
/// Something that the person at the window does.
fn FakeWindow::act(self : FakeWindow) -> Unit {
  let length = self.text.length()
  let part = () => {
    let a = self.below(length + 1)
    (a, (a + self.below(4)).min(length))
  }
  match self.below(22) {
    0 | 1 | 2 | 3 => self.insert(self.fresh(1 + self.below(2)))
    4 =>
      if self.marked is None {
        self.insert(["**", "# ", "- ", "\n", "`"][self.below(5)])
      }
    5 | 6 | 7 | 8 => self.compose(self.fresh(1 + self.below(3)))
    9 => if self.marked is Some(_) { self.insert(self.fresh(1)) }
    10 => if self.marked is Some(_) { self.unmark() }
    11 => if self.marked is Some(_) { self.compose("") }
    12 | 13 => self.correct(part(), self.fresh(self.below(3)))
    14 =>
      if self.marked is None {
        self.correct(part(), self.fresh(1), composes=true)
      }
    15 =>
      if self.marked is Some(_) {
        // Hangul: the syllable is settled and the next one starts with one key.
        self.insert(self.fresh(1))
        self.compose(self.fresh(1))
        guard self.queue.pop() is Some(second) &&
          self.queue.pop() is Some(first) &&
          second.check is Typed(next) &&
          first.check is Typed(syllable) else {
          return
        }
        self.queue.push({
          ..second,
          interps: [..first.interps, ..second.interps],
          check: Typed(syllable + next),
        })
      }
    16 => {
      let range = part()
      self.correct(range, self.text[range.0:range.1].to_owned())
    }
    17 => {
      // The document has no such characters.
      let odd = ["\r\n", "\u{FFFC}", "\r"][self.below(3)]
      let text = "\{self.fresh(1)}\{odd}\{self.fresh(1)}"
      if self.below(2) == 0 {
        self.insert(text)
      } else {
        self.correct(part(), text)
      }
    }
    _ =>
      if self.marked is None {
        let selector = [
            @engine.sel_delete_backward, @engine.sel_delete_backward, @engine.sel_delete_forward,
            @engine.sel_insert_newline,
          ][self.below(4)]
        self.push([Selector(selector)], Free, counts=false, ime=false)
      }
  }
}

///|
/// Something else than the window that changes the document or the selection.
fn FakeWindow::meanwhile(self : FakeWindow) -> Unit raise {
  let { editor, .. } = self
  let doc = editor.doc
  let pos = (of : @richdoc.Editor) => {
    let texts = texts_of(of)
    let text = texts[self.below(texts.length())]
    let extent = of.text(text).map_or(1, text => text.length())
    ({ text, offset: self.below(extent + 1), } : @richdoc.Pos)
  }
  let id = () => doc.block(self.below(doc.count())).unwrap().id
  let moves = () => {
    @richdoc.Command::MoveTo(
      id(),
      if self.below(4) == 0 {
        End
      } else {
        Before(id())
      },
    )
  }
  let sets = () => {
    let body : @richdoc.Body = match self.below(4) {
      0 => Divider
      1 => Code("", self.fresh(2))
      _ => Paragraph(@richdoc.Inlines::new(self.fresh(2)))
    }
    @richdoc.Command::SetBody(id(), body)
  }
  match self.below(15) {
    0 | 1 | 2 | 3 | 4 | 5 => {
      self.site += 1U
      let peer = @richdoc.Editor::new(doc.document(), site=self.site)
      peer.select(pos(peer), pos(peer))
      let edits = []
      let change = (update : @richdoc.Update?) => {
        if update is Some(update) {
          edits.append(update.edits)
        }
      }
      if self.below(3) > 0 {
        // Mostly a caret, or a document would not last long.
        let at = pos(peer)
        peer.select(at, at)
      }
      match self.below(10) {
        0 | 1 | 2 | 3 => change(peer.insert(self.fresh(1), at_ms=0UL))
        4 => change(peer.run(Backspace, at_ms=0UL))
        5 => change(peer.run(Enter, at_ms=0UL))
        6 => change(peer.run(ToggleList(Bullet), at_ms=0UL))
        7 => change(peer.run(moves(), at_ms=0UL))
        8 => change(peer.run(sets(), at_ms=0UL))
        _ => change(peer.run(Toggle(Bold), at_ms=0UL))
      }
      ignore(editor.apply_remote(edits))
      assert_eq(self.calls, 0)
    }
    6 => ignore(editor.undo())
    7 => ignore(editor.redo())
    8 | 9 => {
      let in_cell = doc.selection() is Range(a, _) &&
        doc.cell(a.text) is Some(_)
      let command : @richdoc.Command = match
        self.below(if in_cell { 12 } else { 8 }) {
        8 => Table(AddRow(after=self.below(2) == 0))
        9 => Table(DeleteRows)
        10 => Table(NextCell)
        11 => Table(PreviousCell)
        0 => Enter
        1 => SetKind(Code(""))
        2 => SetKind(Paragraph)
        3 => {
          let label = "〈\{self.fresh(2)}〉"
          self.labels.push(label)
          InsertAtom(Mention({ kind: "user", id: "1", label, }))
        }
        4 => InsertBlock(Picture(@richdoc.Picture::new("https://a.b/c.png")))
        5 => moves()
        6 => sets()
        _ => if self.below(2) == 0 { ToggleDetails } else { Toggle(Italic) }
      }
      ignore(editor.run(command))
    }
    10 | 11 => {
      let at = pos(doc)
      ignore(editor.select(at, at))
    }
    12 | 13 => self.ask()
    _ => {
      ignore(editor.select(pos(doc), pos(doc)))
      let block = doc.block(self.below(doc.count())).unwrap()
      for level in block.levels {
        if level is Fold(id) {
          editor.turn(id)
          self.count("turned")
        }
      }
    }
  }
}

///|
/// An assistive technology reads the text, or puts one in for all that it read.
fn FakeWindow::ask(self : FakeWindow) -> Unit raise {
  let target = self.editor.target()
  let read = (target.read)()
  guard self.told is Some((mirror, chars, since)) && self.below(2) == 0 else {
    self.told = Some(
      (read, spelled(read.text, selected_chars(self.editor.doc)), self.step),
    )
    return
  }
  self.told = None
  guard mirror.text != "\u{FFFC}" else { return }
  let text = self.fresh(1)
  let named : Named = {
    range: chars,
    before: [],
    after: [],
    since,
    is_there: false,
  }
  let was = lines_of(self.editor.doc)
  let done = (target.replace)(text, mirror.number)
  self.note(() => "written \{done} \{mirror.text} \{mirror.number >> 20}")
  if done {
    self.check_ranged(was, lines_of(self.editor.doc), text, named)
    self.count("written")
  } else {
    assert_eq(lines_of(self.editor.doc), was)
  }
}

///|
/// Follows what became of the characters, and checks what holds after every step.
fn FakeWindow::look(self : FakeWindow) -> Unit raise {
  let doc = self.editor.doc
  self.step += 1
  for action in self.editor.driver.take_actions() {
    match action {
      DiscardIme(session) => self.discards.push(session)
      TextEdited(_) => {
        assert_true(
          self.is_changed || self.document != doc.document(),
          msg="told of an edit that did nothing",
        )
        // What is composed now is told when it is settled.
        self.is_changed = doc.is_composing()
        self.document = doc.document()
      }
      _ => ()
    }
  }
  if self.document != doc.document() {
    self.is_changed = true
    self.document = doc.document()
  }
  let there : Map[Char, Bool] = Map([])
  let plain = []
  let mut has_brackets = false
  let texts = texts_of(doc)
  self.in_cells = []
  for i, line in lines_of(doc) {
    let id = texts[i]
    if doc.cell(id) is Some(_) {
      self.in_cells.append(line.iter().filter(is_tracked).collect())
    }
    let mentions = []
    if doc.shown(id) is Some(shown) {
      for run in shown.runs {
        if run.atom is Some(_) {
          mentions.push(shown.text[run.start:run.end].to_owned())
        }
      }
    }
    for c in line {
      if is_tracked(c) {
        assert_true(!there.contains(c), msg="\{c} is there twice")
        let in_mention = mentions.iter().any(label => label.contains_char(c))
        there[c] = in_mention
        if self.there.get(c) is Some(was) && was != in_mention {
          self.unsure[c] = self.step
        }
      }
    }
    let brackets = line.iter().filter(c => c == '〈' || c == '〉').count()
    if brackets > mentions.length() * 2 {
      has_brackets = true
    }
    for label in self.labels {
      if !mentions.contains(label) &&
        label.iter().any(c => is_tracked(c) && line.contains_char(c)) {
        plain.push(label)
      }
    }
  }
  self.plain = plain
  self.has_brackets = has_brackets
  for c, _ in self.there {
    if !there.contains(c) {
      self.gone[c] = self.step
    }
  }
  self.there = there
  let { views, told, log, .. } = self.editor.host
  let generation = self.editor.host.current().generation
  if !self.since.contains(generation) {
    self.since[generation] = self.step
  }
  // Each run that says so has the characters of the document.
  for views in [views, told] {
    for view in views {
      let mut start = 0
      let runs = log.carry(view.runs, view.at)
      let all = log.carry_all(view.runs, view.at)
      assert_true(there_of(runs) == there_of(all))
      for run in runs {
        let end = start + run.length
        let shows = view.text[start:end]
        if run.length > 0 && run.is_exact() && shows != selected_blocks {
          let text = doc.text(run.text).map_or("\u{FFFC}", text => text.text())
          let has = text[run.from:run.to]
          for i in 0..<run.length {
            // One character may be what is left of a label.
            if has.code_unit_at(i) != '\u{FFFC}' {
              let unit = shows.code_unit_at(i)
              let unit : UInt16 = if unit == '\r' { '\n' } else { unit }
              assert_eq(unit, has.code_unit_at(i))
            }
          }
        }
        start = end
      }
      assert_eq(start, view.text.length())
    }
  }
  // Nothing that is selected is outside of the document.
  let check = (pos : @richdoc.Pos) => {
    guard doc.index_of(pos.text) is Some(_) else { fail("no such block") }
    let extent = doc.text(pos.text).map_or(1, text => text.length())
    assert_true(pos.offset >= 0 && pos.offset <= extent)
  }
  match doc.selection() {
    Atom(id) => assert_true(doc.index_of(id) is Some(_))
    Range(a, b) => {
      check(a)
      check(b)
    }
  }
  if doc.composition() is Some((a, b)) {
    check(a)
    check(b)
  }
}

///|
/// What an edit can find in runs: those that are still there with the offset of each, and where the
/// first one is. What went may be in more or fewer pieces.
fn there_of(runs : Array[HostRun]) -> (HostRun, Array[(Int32, HostRun)]) {
  let out = []
  let mut start = 0
  for run in runs {
    if run.from < run.to {
      out.push((start, run))
    }
    start += run.length
  }
  ({ ..runs[0], length: 0, to: runs[0].from, }, out)
}

///|
/// What `carry` gives, by taking every run through every step.
fn HostLog::carry_all(
  self : HostLog,
  runs : Array[HostRun],
  at : Int32,
) -> Array[HostRun] {
  let mut runs = runs
  for i in (at - self.start)..<self.steps.length() {
    let (edit, kept) = self.steps[i]
    let out = []
    for run in runs {
      for part in carried(run, edit, kept) {
        add_run(out, part)
      }
    }
    runs = out
  }
  runs
}

///|
/// The document after text was put in at `at` for the characters of `out`.
fn put_in(
  chars : Array[Char],
  out : (Int32) -> Bool,
  at : Int32,
  text : String,
) -> Array[Char] {
  let now = []
  for i in 0..<=chars.length() {
    if i == at {
      now.append(text.iter().collect())
    }
    if i < chars.length() && !out(i) {
      now.push(chars[i])
    }
  }
  now
}

///|
/// Where the line breaks between the texts are, once they are joined, counted in characters.
fn ends_of(lines : Array[String]) -> Array[Int32] {
  let mut at = -1
  lines.map(line => {
    at += line.iter().count() + 1
    at
  })
}

///|
/// Checks an edit for a range: all characters went that it was for and that still had their place,
/// no other one did, and the text is where they were.
fn FakeWindow::check_ranged(
  self : FakeWindow,
  was : Array[String],
  now : Array[String],
  text : String,
  named : Named,
) -> Unit raise {
  let all : Array[Char] = was.join("\n").iter().collect()
  let after : Array[Char] = now.join("\n").iter().collect()
  if named.is_there {
    assert_eq(now, was)
    self.count("same")
    return
  }
  let place = (c : Char) => {
    if is_tracked(c) && self.gone.get(c).unwrap_or(0) <= named.since {
      all.search(c)
    } else {
      None
    }
  }
  // A label goes as a whole, and text goes beside it.
  let whole = (i : Int32) => {
    for label in self.labels {
      if !self.plain.contains(label) &&
        label.find(all[i].to_string()) is Some(at) {
        return (i - at, i - at + label.length())
      }
    }
    (i, i + 1)
  }
  let out : Map[Int32, Unit] = Map([])
  let mut at : Int32? = None
  // Characters that are no longer the only ones of their kind may have a place too.
  let mut is_loose = false
  let mark = (c : Char) => {
    let is_label = !self.has_brackets && (c == '〈' || c == '〉')
    if !is_tracked(c) && !is_label {
      is_loose = true
    }
    if self.unsure.get(c).unwrap_or(0) > named.since {
      is_loose = true
    }
  }
  let mut is_unsure = false
  for c in named.range {
    if at is None {
      mark(c)
    }
    if self.unsure.get(c).unwrap_or(0) > named.since {
      is_unsure = true
    }
    guard place(c) is Some(i) else { continue }
    let (from, to) = whole(i)
    for i in from..<to {
      out[i] = ()
    }
    if at is None {
      at = Some(from)
    }
  }
  if at is None {
    for c in named.before.rev_iter() {
      mark(c)
      if place(c) is Some(i) {
        at = Some(whole(i).1)
        break
      }
    }
  }
  if at is None {
    for c in named.after {
      mark(c)
      if place(c) is Some(i) {
        at = Some(whole(i).0)
        break
      }
    }
  }
  // A table goes as a whole, with what was written in it since.
  if !texts_of(self.editor.doc).any(id => self.editor.doc.cell(id) is Some(_)) &&
    named.range.any(c => c == '\u{FFFC}' || self.in_cells.contains(c)) {
    for i, c in all {
      if self.in_cells.contains(c) {
        out[i] = ()
      }
    }
  }
  if is_unsure {
    for i, c in all {
      if is_tracked(c) && !out.contains(i) && !named.range.contains(c) {
        assert_true(after.contains(c), msg="took \{c} away as well")
      }
    }
    self.count("unsure")
    return
  }
  // A cell is not edited together with a text outside of it.
  let doc = self.editor.doc
  if now == was && !out.is_empty() {
    let names = texts_of(doc)
    let is_cell = (line : Int32) => doc.cell(names[line]) is Some(_)
    // It is not known where the others are.
    let is_open = names.iter().any(id => doc.cell(id) is Some(_)) &&
      named.range.iter().any(c => !is_tracked(c))
    let mut line = 0
    let hit : Map[Int32, Unit] = Map([])
    for i, c in all {
      if out.contains(i) {
        hit[line] = ()
      }
      // A line break in a text counts as well, so the lines are counted by their lengths.
      if c == '\n' && i == ends_of(was)[line] {
        line += 1
      }
    }
    if is_open || (hit.length() > 1 && hit.keys().any(is_cell)) {
      self.count("refused")
      return
    }
  }
  // Without a place for the text, the others have to be as they were.
  let is_loose = is_loose || at is None
  let expected = put_in(all, i => out.contains(i), at.unwrap_or(0), text)
  if is_loose {
    let is_new = (c : Char) => !text.contains_char(c)
    assert_eq(tracked(after.filter(is_new)), tracked(expected.filter(is_new)))
    assert_true(tracked(after).contains(tracked(text.iter().collect())))
    self.count("loose")
    return
  }
  assert_eq(tracked(after), tracked(expected))
  self.count(if text.is_empty() { "deleted" } else { "ranged" })
  if out.length() > 0 && named.range.length() > out.length() {
    self.count("placed")
  }
}

///|
/// Checks text for where the selection or the composition is.
fn FakeWindow::check_typed(
  self : FakeWindow,
  was : Array[String],
  now : Array[String],
  text : String,
  range : (Int32, Int32),
) -> Unit raise {
  let all : Array[Char] = was.join("\n").iter().collect()
  let after : Array[Char] = now.join("\n").iter().collect()
  let expected = put_in(all, i => i >= range.0 && i < range.1, range.0, text)
  assert_eq(tracked(after), tracked(expected))
  if text.iter().all(is_tracked) && !text.is_empty() {
    self.count("typed")
  }
}

///|
/// What typed text goes in for, as a part of all lines.
fn open_range(doc : @richdoc.Editor) -> (Int32, Int32) {
  let lines = lines_of(doc)
  let start = (line : Int32) => {
    let mut sum = 0
    for i in 0..<line {
      sum += lines[i].length() + 1
    }
    sum
  }
  let (first, from, last, to) = selected_of(doc)
  if shown_now(doc).2 is Some((a, b)) {
    (start(first) + a, start(first) + b)
  } else {
    (start(first) + from, start(last) + to)
  }
}

///|
/// Hands a packet on and checks what came of it.
fn FakeWindow::deliver(self : FakeWindow, packet : Packet) -> Unit raise {
  let { editor, .. } = self
  let { driver, doc, .. } = editor
  let was = lines_of(doc)
  let open = open_range(doc)
  let place = match doc.selection() {
    Range(a, b) if doc.cell(a.text) is Some(_) =>
      if a.text == b.text {
        "in a cell"
      } else {
        "over cells"
      }
    _ => "elsewhere"
  }
  let repeated = packet.seq > 0UL &&
    packet.seq <= self.seen.get(packet.session).unwrap_or(0UL)
  let valid = packet.session == driver.ime_session() && !repeated
  if valid && packet.seq > 0UL {
    self.seen[packet.session] = packet.seq
  }
  self.calls = 0
  driver.push_host_key(
    Window,
    0U,
    0U,
    ime=packet.ime,
    session=packet.session,
    seq=packet.seq,
    interps=packet.interps,
  )
  self.note(() => {
    "deliver \{valid} \{packet.session}/\{packet.seq >> 20}/\{packet.seq & 0xFFFFFUL} \{Repr(packet.interps)}"
  })
  let now = lines_of(doc)
  // The app hears of each edit once, when it is done.
  assert_true(
    self.calls <= packet.interps.length(),
    msg="told \{self.calls} times",
  )
  if self.calls > 0 {
    assert_eq(self.seen_by_app, editor.draw())
  }
  if !valid {
    // A selector is a key, and a key that was typed right before a Tab goes to the next field.
    if packet.seq > 0UL && !(packet.interps[0] is InsertText(-1, _, _)) {
      assert_eq(now, was)
      self.count("dropped")
    }
    return
  }
  match packet.check {
    Free => ()
    Typed(text) => {
      self.check_typed(was, now, text, open)
      self.count(place)
    }
    Ranged(text, named) => self.check_ranged(was, now, text, named)
  }
}

///|
/// Once all has arrived, the window shows what the document has.
fn FakeWindow::rest(self : FakeWindow) -> Unit raise {
  while !self.queue.is_empty() {
    self.look()
    self.deliver(self.queue.remove(0))
  }
  self.look()
  self.publish()
  let doc = self.editor.doc
  let (text, selection, marked) = shown_now(doc)
  assert_eq(self.session, self.editor.driver.ime_session())
  if marked is Some((a, a_end)) {
    // What a peer changes around a composition waits until that is over.
    guard self.marked is Some((b, b_end)) else { fail("no composition") }
    assert_eq(self.text[b:b_end], text[a:a_end])
    assert_eq(self.selection.0 - b, selection.0 - a)
    self.count("composing at rest")
  } else {
    assert_eq(self.text, text)
    assert_eq(self.selection, selection)
    assert_eq(self.marked, None)
    self.count("at rest")
  }
}

///|
fn FakeWindow::turn(self : FakeWindow) -> Unit raise {
  self.at_ms += 100UL
  self.editor.driver.set_frame_time(self.at_ms)
  self.look()
  self.calls = 0
  match self.below(20) {
    0 | 1 | 2 | 3 | 4 | 5 => self.act()
    6 | 7 | 8 => {
      self.meanwhile()
      assert_true(self.calls <= 1)
      self.note(() => "meanwhile \{self.editor.draw()}")
    }
    9 | 10 | 11 => self.publish()
    12 =>
      if !self.sent.is_empty() {
        let packet = self.sent[self.below(self.sent.length())]
        // A key typed ahead is one each time.
        if packet.session == self.editor.driver.ime_session() || packet.ime {
          self.deliver(packet)
        }
      }
    13 =>
      if !self.late.is_empty() {
        self.deliver(self.late.remove(self.below(self.late.length())))
      }
    14 => self.rest()
    _ =>
      if !self.queue.is_empty() {
        let packet = self.queue.remove(0)
        self.deliver(packet)
        if packet.seq > 0UL {
          self.sent.push(packet)
          if self.sent.length() > 8 {
            ignore(self.sent.remove(0))
          }
        }
      }
  }
  self.note(() => "  \{self.editor.draw()}")
}

///|
/// One document with `turns` things that happen to it.
fn play_seed(
  seed : UInt64,
  turns : Int32,
  logs~ : Bool,
) -> Map[String, Int32] raise {
  let text = "㐀㐁㐂\n\n- 㐃㐄\n\n```\n㐅㐆\n```\n\n㐇"
  // Every other document has a table too.
  let table = if seed % 2UL == 0UL {
    "\n\n| 㐈㐉 |\n| --- |\n| 㐊 |\n| 㐋㐌 |\n\n㐍"
  } else {
    ""
  }
  let editor = RichEditor::fixture(
    @richdoc.read_markdown("\{text}\{table}").document,
  )
  let window = FakeWindow(editor, seed, logs~)
  try {
    for _ in 0..<turns {
      window.turn()
    }
    window.rest()
  } catch {
    e =>
      if window.log is Some(log) {
        let from = (log.length() - 40).max(0)
        fail("seed \{seed}: \{e}\n\{log[from:].join("\n")}")
      } else {
        raise e
      }
  }
  window.counts
}

///|
fn play_window(
  first : UInt64,
  runs : Int32,
  turns : Int32,
) -> Map[String, Int32] raise {
  let counts : Map[String, Int32] = Map([])
  for i in 0..<runs {
    let seed = first + i.to_uint64()
    let some = play_seed(seed, turns, logs=false) catch {
      // Once more, to say how it came to that.
      _ => play_seed(seed, turns, logs=true)
    }
    for what, n in some {
      counts[what] = counts.get(what).unwrap_or(0) + n
    }
  }
  counts
}

///|
test "a window whose edits come late, twice or from an old session" {
  let (runs, least) = host_sessions
  let counts = play_window(1UL, runs, 120)
  for
    what in [
      "typed", "in a cell", "ranged", "placed", "deleted", "same", "written", "dropped",
      "at rest",
    ] {
    assert_true(counts.get(what).unwrap_or(0) > least, msg="too few \{what}")
  }
  assert_true(counts["turned"] > least / 10)
  assert_true(counts["loose"] < counts["ranged"])
  let unsure = counts.get("unsure").unwrap_or(0)
  assert_true(unsure * 100 < counts["ranged"])
}

///|
test "reverse replacements carry one paragraph" {
  let (e, f) = found_in("cat ".repeat(2000), "cat")
  assert_true(f.replacement.set_text("z"))
  e.host.log.work.val = 0
  assert_true(f.replace_all())
  assert_true(e.host.log.work.val < 10000)
}

///|
test "shifting the suffix preserves the original view for late edits" {
  for value in ["", "longer", "x"] {
    let e = rich("catcat cat cat!")
    let before = e.host.current()
    let runs = before.runs
    let at = before.at
    let text = runs[0].text
    let places : Array[(@richdoc.Pos, @richdoc.Pos, String)] = [0, 3, 7, 11].map(i => {
        ({ text, offset: i, }, { text, offset: i + 3, }, value)
      },
    )
    let update = e.doc.replace_each(places, at_ms=0UL).unwrap()
    let log = e.host.log
    log.add(update.edits)
    assert_true(log.carry(runs, at) == log.carry_all(runs, at))
  }
}
