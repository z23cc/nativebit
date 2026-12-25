///|
/// Find and replace in the document of a `RichEditor`. `Ui::rich_find` shows a bar for it.
///
/// A match is within one block or one cell, whatever styles it has, and never has an atom or half of
/// a character in it. By default matches are literal, case-sensitive and do not overlap. The current
/// match is the one that is selected. Nothing here steps or replaces while text composes.
///
/// `^`, `$` and `\b` are about the block or the cell and not about an atom in it. A regular
/// expression with one of them may miss text beside an atom that `.` could take in as well.
struct RichFind {
  editor : RichEditor
  query : @signal.TextBuffer
  replacement : @signal.TextBuffer
  options : @signal.Signal[Int32]
  /// The committed query.
  needle : @signal.Memo[String]
  /// Bumped when `found` may be another.
  rev : @signal.Signal[Int32]
  results : @signal.Memo[(Int32, String)]
  /// What `found` is for.
  mut asked : (String, Int32)
  /// `None` when the query is empty, wrong or costs too much. It stays so until it is another.
  mut search : TextSearch?
  /// The matches of each text that has some or that cost something, and the cost.
  found : Map[UInt64, (Array[FindHit], Int32)]
  mut count : Int32
  mut cost : Int32
  mut error : String
  open : @signal.Signal[Bool]
  /// The bar and its Find field, while they show.
  mut bar : (@signal.NodeHandle, @signal.NodeHandle)?
  mut has_bar : Bool
}

///|
/// Find and replace for `editor`. It lives in `scope`.
pub fn RichFind::new(editor : RichEditor, scope : @signal.Scope) -> RichFind {
  let (query, replacement, needle) = find_fields(scope)
  let options = scope.signal(0)
  let rev = scope.signal(0)
  let mut self : RichFind? = None
  let results = scope.memo(() => {
    rev.get() |> ignore
    let asked = (needle.get(), options.get())
    guard self is Some(find) else { return (0, "") }
    if asked != find.asked {
      find.asked = asked
      find.start()
    }
    (find.count, find.error)
  })
  let find : RichFind = {
    editor,
    query,
    replacement,
    options,
    needle,
    rev,
    results,
    asked: ("", 0),
    search: None,
    found: Map([]),
    count: 0,
    cost: 0,
    error: "",
    open: scope.signal(false),
    bar: None,
    has_bar: false,
  }
  self = Some(find)
  editor.finders.push(find)
  scope.on_cleanup(() => {
    editor.finders.retain(other => !physical_equal(other, find))
  })
  find
}

///|
/// What is looked for.
pub fn RichFind::query_buffer(self : RichFind) -> @signal.TextBuffer {
  self.query
}

///|
pub fn RichFind::replacement_buffer(self : RichFind) -> @signal.TextBuffer {
  self.replacement
}

///|
/// As `CodeEditor::find_options`. With `regex`, `$1` to `$9` of the replacement are the groups.
pub fn RichFind::find_options(
  self : RichFind,
  ignore_case~ : Bool = false,
  whole_word~ : Bool = false,
  regex~ : Bool = false,
) -> Unit {
  self.options.set(find_flags(ignore_case, whole_word, regex))
}

///|
/// Reactive.
pub fn RichFind::match_count(self : RichFind) -> Int32 {
  self.results.get().0
}

///|
/// What is wrong with the query, or empty. Reactive.
pub fn RichFind::find_error(self : RichFind) -> String {
  self.results.get().1
}

///|
/// Whether the bar shows. Reactive.
pub fn RichFind::is_open(self : RichFind) -> Bool {
  self.open.get()
}

///|
/// Shows the bar with the focus in it.
pub fn RichFind::open(self : RichFind) -> Unit {
  self.open.set_if_changed(true) |> ignore
  if self.bar is Some((_, field)) {
    self.editor.driver.focus_id(field.id()) |> ignore
  }
}

///|
/// Hides the bar. The editor gets the focus when the bar had it.
pub fn RichFind::close(self : RichFind) -> Unit {
  if self.bar is Some((bar, _)) &&
    focus_inside(bar) &&
    self.editor.field is Some(field) {
    self.editor.driver.focus_id(field) |> ignore
  }
  self.open.set_if_changed(false) |> ignore
}

///|
/// Looks through all of the document for what is asked now.
fn RichFind::start(self : RichFind) -> Unit {
  self.stop("")
  let (query, flags) = self.asked
  guard !query.is_empty() else { return }
  match find_in(query, flags) {
    Ok(search) => self.search = Some(search)
    Err(message) => return self.stop(message)
  }
  let { doc, .. } = self.editor
  for i in 0..<doc.count() {
    if doc.block(i) is Some(block) {
      each_text(block, id => self.look_at(id))
    }
  }
}

///|
fn RichFind::stop(self : RichFind, error : String) -> Unit {
  self.search = None
  self.found.clear()
  self.count = 0
  self.cost = 0
  self.error = error
}

///|
fn each_text(block : @richdoc.Block, f : (UInt64) -> Unit) -> Unit {
  if block.body is Table(table) {
    for row in 0..<table.rows.length() {
      for column in 0..<table.columns.length() {
        f(table.cell(row, column))
      }
    }
  } else {
    f(block.id)
  }
}

///|
/// Finds the matches of a text that has none in `found`.
fn RichFind::look_at(self : RichFind, id : UInt64) -> Unit {
  guard self.search is Some(search) && self.editor.doc.text(id) is Some(text) else {
    return
  }
  let text = text.text()
  let all = []
  let was = self.cost
  let (query, flags) = self.asked
  // In a part of the text these would be about its ends, so what has an atom is left out instead.
  let is_whole = (flags & 4) == 0 ||
    ["^", "$", "\\b", "\\B"].any(mark => query.contains(mark))
  let mut at = 0
  let parts = if is_whole { [text[:]].iter() } else { text.split("\u{FFFC}") }
  for part in parts {
    let fits = (start : Int32, end : Int32) => {
      is_boundary(text, at + start) &&
      is_boundary(text, at + end) &&
      !part[start:end].contains("\u{FFFC}")
    }
    guard search(part.to_owned(), find_budget - self.cost, fits)
      is Some((hits, cost)) else {
      return self.stop("Search limit")
    }
    self.cost += cost
    all.append(
      hits.map(hit => { ..hit, start: at + hit.start, end: at + hit.end, }),
    )
    at += part.length() + 1
  }
  self.count += all.length()
  if !all.is_empty() || self.cost > was {
    self.found[id] = (all, self.cost - was)
  }
}

///|
fn is_boundary(text : String, at : Int32) -> Bool {
  at == 0 ||
  @graphemes.next_boundary(text, @graphemes.prev_boundary(text, at)) == at
}

///|
/// Keeps up with the document. Only the texts that `edits` may have changed are looked at again.
fn RichFind::follow(self : RichFind, edits : Array[@richdoc.Edit]) -> Unit {
  guard self.search is Some(_) && !edits.is_empty() else { return }
  let changed = Map([])
  for edit in edits {
    for id in edit.kept().changed() {
      changed[id] = ()
    }
    for block in edit.inserted.blocks {
      each_text(block, id => changed[id] = ())
    }
  }
  // All of them go first, so that text which moved never counts twice.
  for id in changed.keys() {
    if self.found.get(id) is Some((hits, cost)) {
      self.count -= hits.length()
      self.cost -= cost
      self.found.remove(id)
    }
  }
  for id in changed.keys() {
    self.look_at(id)
  }
  self.rev.update(n => n + 1)
}

///|
/// Sorts places as the document has them.
fn RichFind::place(
  self : RichFind,
  pos : @richdoc.Pos,
) -> (Int32, Int32, Int32, Int32) {
  let { doc, .. } = self.editor
  match doc.cell(pos.text) {
    Some((i, row, column)) => (i, row, column, pos.offset)
    None => {
      let i = doc.index_of(pos.text).unwrap_or(0)
      // The end of a table is behind all of its cells.
      let is_end = pos.offset > 0 &&
        doc.block(i) is Some({ body: Table(_), .. })
      (i, if is_end { 2147483647 } else { 0 }, 0, pos.offset)
    }
  }
}

///|
/// The first and the last place of what is selected.
fn RichFind::selected(self : RichFind) -> (@richdoc.Pos, @richdoc.Pos) {
  let { doc, .. } = self.editor
  let (a, b) = self.editor.ends()
  if a.text != b.text &&
    doc.cell(a.text) is Some((i, _, _)) &&
    doc.cells(i) is Some({ top, left, bottom, right, }) &&
    doc.block(i) is Some({ body: Table(table), .. }) {
    let text = table.cell(bottom, right)
    let offset = doc.text(text).map_or(0, text => text.length())
    return ({ text: table.cell(top, left), offset: 0, }, { text, offset, })
  }
  if self.place(a) <= self.place(b) {
    (a, b)
  } else {
    (b, a)
  }
}

///|
/// Selects the first match from `at` on, or the last one that starts before it, going round at the
/// end of the document.
fn RichFind::go(self : RichFind, at : @richdoc.Pos, forward : Bool) -> Bool {
  let at = self.place(at)
  let mut near : ((Int32, Int32, Int32, Int32), UInt64, FindHit)? = None
  let mut far = near
  for id, found in self.found {
    let (hits, _) = found
    guard !hits.is_empty() else { continue }
    let start = self.place({ text: id, offset: 0, })
    let is_here = (start.0, start.1, start.2) == (at.0, at.1, at.2)
    let next = if is_here { match_index(hits, at.3) } else { 0 }
    let edge = if forward { 0 } else { hits.length() - 1 }
    // The best on this side of `at`, and the best of all to go round to.
    let mine = if !is_here {
      if (start > at) == forward {
        Some(hits[edge])
      } else {
        None
      }
    } else {
      hits.get(if forward { next } else { next - 1 })
    }
    let better = (
      hit : FindHit,
      than : ((Int32, Int32, Int32, Int32), UInt64, FindHit)?,
    ) => {
      let place = (start.0, start.1, start.2, hit.start)
      match than {
        Some((other, _, _)) if (place < other) != forward => than
        _ => Some((place, id, hit))
      }
    }
    if mine is Some(hit) {
      near = better(hit, near)
    }
    far = better(hits[edge], far)
  }
  guard (if near is None { far } else { near }) is Some((_, text, hit)) else {
    return false
  }
  self.editor.select({ text, offset: hit.start, }, { text, offset: hit.end, })
  |> ignore
  self.editor.reveal()
  true
}

///|
fn RichFind::step(self : RichFind, forward : Bool) -> Bool {
  let graph = self.editor.driver.graph()
  guard self.results.peek().0 > 0 &&
    !self.editor.is_held() &&
    graph.untrack(() => self.is_settled()) else {
    return false
  }
  let (from, to) = self.selected()
  self.go(if forward { to } else { from }, forward)
}

///|
/// Selects the next match after the selection, going round at the end. Details that it is in open.
pub fn RichFind::find_next(self : RichFind) -> Bool {
  self.step(true)
}

///|
/// Selects the match before the selection, going round at the start.
pub fn RichFind::find_previous(self : RichFind) -> Bool {
  self.step(false)
}

///|
/// Reactive.
fn RichFind::can_write(self : RichFind) -> Bool {
  let is_settled = self.is_settled()
  !(self.editor.is_read_only)() && is_settled
}

///|
/// Whether text composes neither in the document nor in a field of the bar. Reactive.
fn RichFind::is_settled(self : RichFind) -> Bool {
  self.query.display() |> ignore
  self.replacement.display() |> ignore
  !self.editor.is_composing() &&
  !self.query.is_composing() &&
  !self.replacement.is_composing()
}

///|
/// The match that is selected.
fn RichFind::current(self : RichFind) -> FindHit? {
  let (from, to) = self.selected()
  guard from.text == to.text && self.found.get(from.text) is Some((hits, _)) else {
    return None
  }
  hits
  .get(match_index(hits, from.offset))
  .filter(hit => hit.start == from.offset && hit.end == to.offset)
}

///|
/// Replaces the match that is selected and selects the next one. When none is, it only selects.
pub fn RichFind::replace_current(self : RichFind) -> Bool {
  let graph = self.editor.driver.graph()
  guard self.results.peek().0 > 0 && graph.untrack(() => self.can_write()) else {
    return false
  }
  guard self.current() is Some(hit) else { return self.step(true) }
  let text = self.selected().0.text
  let now = () => self.editor.doc.text(text).map_or("", text => text.text())
  let was = now()
  // The same text would be no edit.
  let is_same = was[hit.start:hit.end] == hit.expand(self.replacement.text())[:]
  guard is_same || self.replace([(text, hit)]) else { return false }
  let offset = hit.end + now().length() - was.length()
  self.go({ text, offset, }, true) |> ignore
  true
}

///|
/// Replaces all matches in one step of the history, but not those that have the new text already.
/// Each has the style of its first character. The selection stays.
pub fn RichFind::replace_all(self : RichFind) -> Bool {
  let graph = self.editor.driver.graph()
  guard self.results.peek().0 > 0 && graph.untrack(() => self.can_write()) else {
    return false
  }
  let all = []
  for text, found in self.found {
    for hit in found.0 {
      all.push((text, hit))
    }
  }
  self.replace(all)
}

///|
fn RichFind::replace(self : RichFind, hits : Array[(UInt64, FindHit)]) -> Bool {
  let value = self.replacement.text()
  let places = hits.filter_map(item => {
    let (text, hit) = item
    let from : @richdoc.Pos = { text, offset: hit.start, }
    let to : @richdoc.Pos = { text, offset: hit.end, }
    let now = hit.expand(value)
    guard self.editor.doc.text(text) is Some(was) &&
      was.text()[hit.start:hit.end] != now[:] else {
      return None
    }
    Some((from, to, now))
  })
  let at_ms = self.editor.driver.frame_ms()
  self.editor.change(doc => doc.replace_each(places, at_ms~))
}

///|
/// The matches on the texts that have nodes, for `SceneDriver::bind_text_marks`.
fn RichFind::marks(
  self : RichFind,
  view : RichView,
  color : @nb.Color,
) -> Array[(@engine.StableId, Int32, Int32, @nb.Color)] {
  let marks = []
  guard self.results.peek().0 > 0 else { return marks }
  let (from, to) = self.selected()
  for id, node in view.rows.leaves {
    guard self.found.get(id) is Some((hits, _)) &&
      !hits.is_empty() &&
      self.editor.doc.shown(id) is Some(shown) else {
      continue
    }
    for hit in hits {
      let is_current = from.text == id &&
        to.text == id &&
        from.offset == hit.start &&
        to.offset == hit.end
      marks.push(
        (
          node,
          shown.from_source(hit.start),
          shown.from_source(hit.end),
          color.with_opacity(if is_current { 0.68 } else { 0.32 }),
        ),
      )
    }
  }
  marks
}

///|
/// What a key does that is for the bar, whether the focus is there or in the editor.
fn RichFind::chord(self : RichFind, ev : @signal.KeyInput) -> (() -> Unit)? {
  let find = @engine.chord_char(self.editor.driver.primary_mod(), 'f')
  if !self.has_bar {
    None
  } else if @engine.normalize_chord(ev.key_code, ev.mods, ev.chars) == find {
    Some(() => self.open())
  } else if menu_event(ev) is Some(Close) && self.open.peek() {
    Some(() => self.close())
  } else {
    None
  }
}

///|
/// The bar for `find`, a child of `parent` that is there while it is open. Command or Control and F
/// in the editor open it.
///
/// Return in the Find field goes to the next match and leaves the focus there. Escape there or in
/// the editor closes the bar, and the editor has the focus then, with the match selected. All
/// matches are marked in the document as long as the bar shows.
pub fn Ui::rich_find(
  self : Ui,
  sc : @signal.Scope,
  parent : @signal.NodeHandle,
  key : UInt64,
  find : RichFind,
) -> Unit {
  let { editor, .. } = find
  find.has_bar = true
  sc.on_cleanup(() => find.has_bar = false)
  @signal.show_in(sc, parent, () => find.open.get(), sc => {
    let bar = self.find_controls(sc, key, {
      query: find.query,
      replacement: find.replacement,
      needle: () => find.needle.get(),
      options: find.options,
      found: () => find.results.get(),
      is_free: replaces => {
        if replaces {
          find.can_write()
        } else {
          !editor.is_composing()
        }
      },
      step: forward => find.step(forward),
      replace: all => {
        if all {
          find.replace_all()
        } else {
          find.replace_current()
        }
      },
      history: None,
    })
    find.bar = Some(bar)
    sc.on_cleanup(() => find.bar = None)
    self.driver.on_keys(bar.0, () => {
      [
        (@engine.chord_key(0U, @engine.vk_escape), () => find.close()),
        (@engine.chord_char(self.driver.primary_mod(), 'f'), () => find.open()),
      ]
    })
    |> ignore
    sc.effect(() => {
      find.results.get() |> ignore
      find.rev.get() |> ignore
      editor.rev.get() |> ignore
      self.scene().mark_dirty(@engine.dirty_paint)
    })
    self.driver.bind_text_marks(sc, () => {
      match editor.view {
        Some(view) => find.marks(view, self.palette.peek().warning)
        None => []
      }
    })
    bar.0
  })
}
