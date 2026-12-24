///|
/// A window as the native code of macOS and Windows keeps its text: it edits a copy of its own ahead
/// of the driver, numbers these edits, and takes a published text only when that knows all of them.
/// What it sent waits in `queue` until the test hands it on.
priv struct FakeWindow {
  editor : RichEditor
  rand : @random.Rand
  mut session : UInt32
  mut seq : UInt64
  mut text : String
  mut selection : (Int32, Int32)
  mut marked : (Int32, Int32)?
  /// The characters of the last text that was published, and those that its selection hides.
  mut published : Map[Char, Unit]
  mut hidden : Array[Char]
  queue : Array[Packet]
  /// Of sessions that are over.
  late : Array[Packet]
  /// Handed on already.
  sent : Array[Packet]
  /// The texts in which the window put something elsewhere than the editor did, since the selection
  /// had moved. The next text says so.
  skewed : Map[UInt64, Unit]
  /// The number of the last edit that was made, for each session.
  seen : Map[UInt32, UInt64]
  /// The blocks of the document, its characters with the block of each, and those that lost their
  /// place. Undo may bring one back, and many blocks that are made one of code are a new one.
  mut blocks : Array[UInt64]
  mut there : Map[Char, UInt64]
  lost : Map[Char, Unit]
  mut next : Int32
  mut site : UInt32
  mut at_ms : UInt64
  counts : Map[String, Int32]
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
  /// Text that went in without a place, and what was before and after that in the window.
  Typed(String, (Char?, Char?))
  /// Text for a range: what goes, and what the window had before and after.
  Ranged(
    String,
    gone~ : Array[Char],
    before~ : Array[Char],
    after~ : Array[Char],
  )
}

///|
fn RichEditor::fixture(document : @richdoc.Document) -> RichEditor raise {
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
  editor.adopt(node, 2UL)
  let out = driver.frame(@engine.DeterministicMetricsShaper::new())
  assert_true(out is Staged(_))
  driver.on_submit_result(Accepted)
  assert_true(driver.focus_id(node.id()))
  editor
}

///|
fn FakeWindow::FakeWindow(editor : RichEditor, seed : UInt64) -> FakeWindow {
  let window : FakeWindow = {
    editor,
    rand: @random.Rand::pcg(seed, 11UL),
    session: 0U,
    seq: 0UL,
    text: "",
    selection: (0, 0),
    marked: None,
    published: Map([]),
    hidden: [],
    queue: [],
    late: [],
    sent: [],
    skewed: Map([]),
    seen: Map([]),
    blocks: [],
    there: Map([]),
    lost: Map([]),
    next: 0x4E00,
    site: 1U,
    at_ms: 0UL,
    counts: Map([]),
  }
  window.publish()
  window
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
  for action in driver.take_actions() {
    if action is DiscardIme(session) && session == self.session {
      self.marked = None
    }
  }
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
  self.published = Map([])
  for c in model.text {
    self.published[c] = ()
  }
  self.hidden = selected_chars(self.editor.doc)
}

///|
fn is_tracked(c : Char) -> Bool {
  c >= '\u{3400}' && c < '\u{A000}'
}

///|
/// The text of each block as it is drawn.
fn lines_of(doc : @richdoc.Editor) -> Array[String] {
  Array::makei(doc.count(), i => {
    match doc.shown(doc.block(i).unwrap().id) {
      Some(shown) => shown.text
      None => "\u{FFFC}"
    }
  })
}

///|
/// What is selected: its first block with the offset there, and its last, all as drawn.
fn selected_of(doc : @richdoc.Editor) -> (Int32, Int32, Int32, Int32) {
  let at = (pos : @richdoc.Pos) => {
    let offset = match doc.shown(pos.text) {
      Some(shown) => shown.from_source(pos.offset)
      None => pos.offset
    }
    (doc.index_of(pos.text).unwrap(), offset)
  }
  match doc.selection() {
    Atom(id) => {
      let i = doc.index_of(id).unwrap()
      (i, 0, i, 1)
    }
    Range(a, b) => {
      let (a, b) = (at(a), at(b))
      let (from, to) = if a <= b { (a, b) } else { (b, a) }
      (from.0, from.1, to.0, to.1)
    }
  }
}

///|
fn selected_chars(doc : @richdoc.Editor) -> Array[Char] {
  let lines = lines_of(doc)
  let (first, from, last, to) = selected_of(doc)
  let out = []
  for i in first..<=last {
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
  if first != last {
    let text = "\{lines[first][:from]}\u{2029}\{lines[last][to:]}"
    return (text, (from, from + 1), None)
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
  self.text = "\{self.text[:range.0]}\{text}\{self.text[range.1:]}"
  let end = range.0 + text.length()
  self.selection = (end, end)
  self.marked = None
}

///|
fn char_before(text : String, offset : Int32) -> Char? {
  guard offset > 0 else { return None }
  Some(text.code_unit_at(offset - 1).to_int().unsafe_to_char())
}

///|
fn around(text : String, range : (Int32, Int32)) -> (Char?, Char?) {
  let after = if range.1 < text.length() {
    char_before(text, range.1 + 1)
  } else {
    None
  }
  (char_before(text, range.0), after)
}

///|
/// A character typed, or a composition that ends with a text.
fn FakeWindow::insert(self : FakeWindow, text : String) -> Unit {
  let target = self.target()
  let was = self.text
  let composes = self.marked is Some(_)
  let check = Check::Typed(text, around(was, target))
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
    if p == was.length() && p == now.length() {
      return
    }
    (p, was.length() - s - p, now[p:now.length() - s].to_owned())
  }
  self.push([InsertText(start, len, text)], check, ime=composes || start >= 0)
}

///|
/// Text for a place that is not where the caret is, as a correction. `None` when it would give the
/// same as typing.
fn FakeWindow::correct(
  self : FakeWindow,
  range : (Int32, Int32),
  text : String,
  composes~ : Bool = false,
) -> Unit {
  let was = self.text
  let (s, e) = self.target()
  let now = "\{was[:range.0]}\{text}\{was[range.1:]}"
  let kept = was.length() - e
  if now.length() >= s + kept &&
    now[:s] == was[:s] &&
    now[now.length() - kept:] == was[e:] {
    return
  }
  let gone = []
  for c in was[range.0:range.1] {
    if c == '\u{2029}' {
      gone.append(self.hidden)
    } else {
      gone.push(c)
    }
  }
  // There is no place for text in a block that is an atom.
  if gone.contains('\u{FFFC}') ||
    (
      was[range.0:range.1].contains_char('\u{2029}') &&
      was.contains_char('\u{FFFC}')
    ) {
    return
  }
  // What is left of a label that the window cut does not say which one it was.
  let cut = labels_in(was).fold(init=was, (rest, part) => {
    rest.replace(old=part, new="")
  })
  if cut.contains_char('〈') || cut.contains_char('〉') {
    return
  }
  // A label goes as a whole.
  let labels = []
  let doc = self.editor.doc
  for i in 0..<doc.count() {
    guard doc.shown(doc.block(i).unwrap().id) is Some(shown) else { continue }
    for run in shown.runs {
      guard run.atom is Some(_) else { continue }
      let part = shown.text[run.start:run.end].iter().collect()
      labels.append(part)
      if part.iter().any(c => is_tracked(c) && gone.contains(c)) {
        gone.append(part)
      }
    }
  }
  // And there is no place in one, so what is put there comes behind it.
  let around = []
  for part in labels_in(was) {
    if part.iter().any(c => is_tracked(c) && labels.contains(c)) &&
      was.find(part) is Some(at) &&
      at < range.1 &&
      range.0 < at + part.length() {
      if range.0 < range.1 {
        gone.append(part.iter().filter(c => labels.contains(c)).collect())
      }
      if range.0 < range.1 || at < range.0 {
        around.append(part.iter().collect())
      }
    }
  }
  let known = (text : StringView) => {
    text
    .iter()
    .filter(c => {
      is_tracked(c) &&
      self.published.contains(c) &&
      !gone.contains(c) &&
      !around.contains(c)
    })
    .collect()
  }
  let check = Check::Ranged(
    text,
    gone~,
    before=known(was[:range.0]),
    after=known(was[range.1:]),
  )
  self.replace(range, text)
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
/// The labels of this test are what is between two brackets.
fn labels_in(line : String) -> Array[String] {
  let out = []
  let mut from = -1
  for i in 0..<line.length() {
    let unit = line.code_unit_at(i)
    if unit == '〈' {
      from = i
    } else if unit == '〉' && from >= 0 {
      out.push(line[from:i + 1].to_owned())
      from = -1
    }
  }
  out
}

///|
fn FakeWindow::compose(self : FakeWindow, text : String) -> Unit {
  let target = self.target()
  let check = Check::Typed(text, around(self.text, target))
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
  self.push([SetMarkedText(start, len, caret, 0, text, [])], check)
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
  match self.below(20) {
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
          self.queue.pop() is Some(first) else {
          return
        }
        self.queue.push({
          ..second,
          interps: [..first.interps, ..second.interps],
          check: first.check,
        })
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
fn FakeWindow::meanwhile(self : FakeWindow) -> Unit {
  let { editor, .. } = self
  let doc = editor.doc
  let pos = (of : @richdoc.Editor) => {
    let block = of.block(self.below(of.count())).unwrap()
    let length = block.body.inlines().map_or(1, text => text.length())
    ({ text: block.id, offset: self.below(length + 1), } : @richdoc.Pos)
  }
  match self.below(12) {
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
      match self.below(8) {
        0 | 1 | 2 | 3 => change(peer.insert(self.fresh(1), at_ms=0UL))
        4 => change(peer.run(Backspace, at_ms=0UL))
        5 => change(peer.run(Enter, at_ms=0UL))
        6 => change(peer.run(ToggleList(Bullet), at_ms=0UL))
        _ => change(peer.run(Toggle(Bold), at_ms=0UL))
      }
      ignore(editor.apply_remote(edits))
    }
    6 => ignore(editor.undo())
    7 => ignore(editor.redo())
    8 => {
      let command : @richdoc.Command = match self.below(6) {
        0 => Enter
        1 => SetKind(Code(""))
        2 => SetKind(Paragraph)
        3 =>
          InsertAtom(
            Mention({ kind: "user", id: "1", label: "〈\{self.fresh(2)}〉", }),
          )
        4 => InsertBlock(Picture(@richdoc.Picture::new("https://a.b/c.png")))
        _ => Toggle(Italic)
      }
      ignore(editor.run(command))
    }
    9 | 10 => {
      let at = pos(doc)
      ignore(editor.select(at, at))
    }
    _ => ignore(editor.select(pos(doc), pos(doc)))
  }
}

///|
fn FakeWindow::look(self : FakeWindow) -> Unit {
  let doc = self.editor.doc
  let there : Map[Char, UInt64] = Map([])
  let blocks = []
  for i, line in lines_of(doc) {
    let { id, body, .. } = doc.block(i).unwrap()
    blocks.push(id)
    if body is Code(_, _) && line.contains_char('〈') {
      // A label became plain text, and only what is behind it is sure to keep its place then.
      for c in line {
        self.lost[c] = ()
      }
    }
    for c in line {
      if is_tracked(c) {
        there[c] = id
      }
    }
  }
  for c, was in self.there {
    guard there.get(c) is Some(now) &&
      (blocks.contains(was) || self.blocks.contains(now)) else {
      self.lost[c] = ()
      continue
    }
  }
  self.there = there
  self.blocks = blocks
}

///|
/// Hands a packet on and checks what came of it.
fn FakeWindow::deliver(self : FakeWindow, packet : Packet) -> Unit raise {
  let driver = self.editor.driver
  let doc = self.editor.doc
  let was = lines_of(doc)
  let open = selected_chars(doc)
  let (text, selection, marked) = shown_now(doc)
  if marked is Some((from, to)) {
    open.append(text[from:to].iter().collect())
  }
  let place = around(text, marked.unwrap_or(selection))
  let generation = packet.seq >> @signal.host_edit_bits
  let scattered = self.editor.host.views
    .iter()
    .any(view => view.generation == generation && view.scattered)
  let repeated = packet.seq > 0UL &&
    packet.seq <= self.seen.get(packet.session).unwrap_or(0UL)
  let valid = packet.session == driver.ime_session() && !repeated
  if valid && packet.seq > 0UL {
    self.seen[packet.session] = packet.seq
  }
  driver.push_host_key(
    Window,
    0U,
    0U,
    ime=packet.ime,
    session=packet.session,
    seq=packet.seq,
    interps=packet.interps,
  )
  let now = lines_of(doc)
  if !valid {
    // A selector is a key, and a key that was typed right before a Tab goes to the next field.
    if packet.seq > 0UL && !(packet.interps[0] is InsertText(-1, _, _)) {
      assert_eq(now, was)
      self.count("dropped")
    }
    return
  }
  let all_was = was.join("\n")
  let all_now = now.join("\n")
  let gone = all_was
    .iter()
    .filter(c => is_tracked(c) && !all_now.contains_char(c))
    .collect()
  match packet.check {
    Free => ()
    Typed(text, meant) => {
      if meant != place {
        self.skewed[generation] = ()
      }
      if !text.iter().all(is_tracked) {
        return
      }
      for c in gone {
        assert_true(open.contains(c), msg="typing took \{c} away")
      }
      assert_true(all_now.contains(text), msg="\{text} got lost")
      self.count("typed")
    }
    Ranged(text, gone=named, before~, after~) => {
      // The editor may find that a place is lost where all looks the same from here, but not often.
      if scattered && !self.skewed.contains(generation) {
        self.skewed[generation] = ()
        self.count("careful")
      }
      let skewed = self.skewed.contains(generation)
      let kept = (chars : Array[Char]) => {
        chars.filter(c => !self.lost.contains(c))
      }
      let (named, before, after) = (kept(named), kept(before), kept(after))
      for c in named {
        assert_true(
          !is_tracked(c) || !all_now.contains_char(c) || skewed,
          msg="\{c} is still there",
        )
      }
      // What others put into the range goes with it, but nothing from its neighbours on.
      let place = (c : Char) => all_was.find(c.to_string())
      let first = before.fold(init=-1, (at, c) => place(c).unwrap_or(at))
      let last = after
        .rev()
        .fold(init=all_was.length(), (at, c) => place(c).unwrap_or(at))
      for c in gone {
        let at = place(c).unwrap()
        assert_true(
          (first < at && at < last) ||
          (
            skewed &&
            (open.contains(c) || !(before.contains(c) || after.contains(c)))
          ),
          msg="took \{c} away as well",
        )
        if !named.contains(c) {
          self.count("went with it")
        }
      }
      if text.is_empty() {
        self.count("deleted")
        return
      }
      guard all_now.find(text) is Some(at) else { fail("\{text} got lost") }
      if self.skewed.contains(generation) {
        return
      }
      for c in before {
        if all_now.find(c.to_string()) is Some(i) {
          assert_true(i < at, msg="\{text} is before \{c}")
        }
      }
      for c in after {
        if all_now.find(c.to_string()) is Some(i) {
          assert_true(i > at, msg="\{text} is after \{c}")
        }
      }
      self.count("ranged")
      if self.text != all_now {
        self.count("placed")
      }
    }
  }
}

///|
/// Once all has arrived, the window shows what the document has.
fn FakeWindow::rest(self : FakeWindow) -> Unit raise {
  while !self.queue.is_empty() {
    self.look()
    self.deliver(self.queue.remove(0))
  }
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
  match self.below(20) {
    0 | 1 | 2 | 3 | 4 | 5 => self.act()
    6 | 7 | 8 => self.meanwhile()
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
}

///|
/// `runs` documents, each with `turns` things that happen.
fn play_window(
  first : UInt64,
  runs : Int32,
  turns : Int32,
) -> Map[String, Int32] raise {
  let counts : Map[String, Int32] = Map([])
  for i in 0..<runs {
    let seed = first + i.to_uint64()
    let editor = RichEditor::fixture(
      @richdoc.read_markdown("㐀㐁㐂\n\n- 㐃㐄\n\n```\n㐅㐆\n```\n\n㐇").document,
    )
    let window = FakeWindow(editor, seed)
    for turn in 0..<turns {
      window.turn() catch {
        e => fail("seed \{seed}, turn \{turn}: \{e}")
      }
    }
    window.rest() catch {
      e => fail("seed \{seed}, end: \{e}")
    }
    for what, n in window.counts {
      counts[what] = counts.get(what).unwrap_or(0) + n
    }
  }
  counts
}

///|
test "a window whose edits come late, twice or from an old session" {
  let counts = play_window(1UL, 400, 120)
  for what in ["typed", "ranged", "placed", "deleted", "dropped", "at rest"] {
    assert_true(counts.get(what).unwrap_or(0) > 100, msg="too few \{what}")
  }
  assert_true(counts.get("careful").unwrap_or(0) * 50 < counts["ranged"])
}
