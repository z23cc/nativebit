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
/// An editor of `text` owned by `scope`, with an empty history and empty find fields.
pub fn CodeEditor::new(
  driver : @signal.SceneDriver,
  scope : @signal.Scope,
  text : String,
  language~ : CodeLanguage = PlainText,
) -> CodeEditor {
  let filter : @signal.InputFilterSpec = {
    max_utf16_len: 0x7FFF_FFFF,
    allow: Any,
    drop_rejected: true,
  }
  let doc = @signal.TextBuffer::new(
    scope,
    initial=text,
    filter~,
    multiline=true,
  )
  // Find and Replace keep tabs and long text exactly; a single line still takes no line break.
  let query = @signal.TextBuffer::new(scope, filter~)
  let replacement = @signal.TextBuffer::new(scope, filter~)
  let source = scope.memo(() => {
    doc.display() |> ignore
    driver.committed_source(doc)
  })
  let needle = scope.memo(() => {
    query.display() |> ignore
    query.text()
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
  self.options.set(
    (if ignore_case { 1 } else { 0 }) +
    (if whole_word { 2 } else { 0 }) +
    (if regex { 4 } else { 0 }),
  )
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
/// Single-unit folds in Latin-1, Greek and Cyrillic. Adjacent pairs are
/// source and target, using Unicode 16.0.0 casefold, or lowercase if it expands.
let search_folds : Map[UInt16, UInt16] = {
  let pairs = [
    "µμÀàÁáÂâÃãÄäÅåÆæÇçÈèÉéÊêËëÌìÍíÎî", "ÏïÐðÑñÒòÓóÔôÕõÖöØøÙùÚúÛûÜüÝýÞþŸÿ",
    "ͅιͰͱͲͳͶͷͿϳΆάΈέΉήΊίΌόΎύΏώΑαΒβΓγΔδ", "ΕεΖζΗηΘθΙιΚκΛλΜμΝνΞξΟοΠπΡρΣσΤτΥυ",
    "ΦφΧχΨψΩωΪϊΫϋςσϏϗϐβϑθϕφϖπϘϙϚϛϜϝϞϟ", "ϠϡϢϣϤϥϦϧϨϩϪϫϬϭϮϯϰκϱρϴθϵεϷϸϹϲϺϻϽͻ",
    "ϾͼϿͽЀѐЁёЂђЃѓЄєЅѕІіЇїЈјЉљЊњЋћЌќЍѝ", "ЎўЏџАаБбВвГгДдЕеЖжЗзИиЙйКкЛлМмНн",
    "ОоПпРрСсТтУуФфХхЦцЧчШшЩщЪъЫыЬьЭэ", "ЮюЯяѠѡѢѣѤѥѦѧѨѩѪѫѬѭѮѯѰѱѲѳѴѵѶѷѸѹѺѻ",
    "ѼѽѾѿҀҁҊҋҌҍҎҏҐґҒғҔҕҖҗҘҙҚқҜҝҞҟҠҡҢң", "ҤҥҦҧҨҩҪҫҬҭҮүҰұҲҳҴҵҶҷҸҹҺһҼҽҾҿӀӏӁӂ",
    "ӃӄӅӆӇӈӉӊӋӌӍӎӐӑӒӓӔӕӖӗӘәӚӛӜӝӞӟӠӡӢӣ", "ӤӥӦӧӨөӪӫӬӭӮӯӰӱӲӳӴӵӶӷӸӹӺӻӼӽӾӿԀԁԂԃ",
    "ԄԅԆԇԈԉԊԋԌԍԎԏԐԑԒԓԔԕԖԗԘԙԚԛԜԝԞԟԠԡԢԣ", "ԤԥԦԧԨԩԪԫԬԭԮԯᲀвᲁдᲂоᲃсᲄтᲅтᲆъᲇѣᲈꙋᲉᲊ",
    "ẞßἈἀἉἁἊἂἋἃἌἄἍἅἎἆἏἇἘἐἙἑἚἒἛἓἜἔἝἕἨἠ",
    "ἩἡἪἢἫἣἬἤἭἥἮἦἯἧἸἰἹἱἺἲἻἳἼἴἽἵἾἶἿἷὈὀ",
    "ὉὁὊὂὋὃὌὄὍὅὙὑὛὓὝὕὟὗὨὠὩὡὪὢὫὣὬὤὭὥὮὦ",
    "Ὧὧᾈᾀᾉᾁᾊᾂᾋᾃᾌᾄᾍᾅᾎᾆᾏᾇᾘᾐᾙᾑᾚᾒᾛᾓᾜᾔᾝᾕᾞᾖ",
    "ᾟᾗᾨᾠᾩᾡᾪᾢᾫᾣᾬᾤᾭᾥᾮᾦᾯᾧᾸᾰᾹᾱᾺὰΆάᾼᾳιιῈὲ",
    "ΈέῊὴΉήῌῃῘῐῙῑῚὶΊίῨῠῩῡῪὺΎύῬῥῸὸΌόῺὼ",
    "ΏώῼῳΩωꙀꙁꙂꙃꙄꙅꙆꙇꙈꙉꙊꙋꙌꙍꙎꙏꙐꙑꙒꙓꙔꙕꙖꙗꙘꙙ",
    "ꙚꙛꙜꙝꙞꙟꙠꙡꙢꙣꙤꙥꙦꙧꙨꙩꙪꙫꙬꙭꚀꚁꚂꚃꚄꚅꚆꚇꚈꚉꚊꚋ",
    "ꚌꚍꚎꚏꚐꚑꚒꚓꚔꚕꚖꚗꚘꚙꚚꚛ",
  ]
  let table = Map([])
  for row in pairs {
    for i = 0; i < row.length(); i = i + 2 {
      table[row[i]] = row[i + 1]
    }
  }
  table
}

///|
fn fold_unit(u : UInt16) -> UInt16 {
  if u < 128 {
    if u is (65..<=90) {
      u + 32
    } else {
      u
    }
  } else {
    search_folds.get_or_default(u, u)
  }
}

///|
fn find_all(
  text : String,
  query : String,
  flags : Int32,
) -> (Array[FindHit], String) {
  let hits = []
  guard !query.is_empty() else { return (hits, "") }
  let regex = (flags & 4) != 0
  let word = (i : Int32) => {
    i >= 0 &&
    i < text.length() &&
    (identifier_unit(text[i]) || ascii_digit(text[i]))
  }
  fn add(start : Int32, end : Int32, groups : Array[StringView]) -> Bool {
    if start < end && ((flags & 2) == 0 || (!word(start - 1) && !word(end))) {
      hits.push({ start, end, groups, })
      return true
    }
    false
  }
  if !regex {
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
    let mut j = 0
    for i in 0..<text.length() {
      j = advance(j, unit(text[i]))
      if j == n {
        j = if add(i + 1 - n, i + 1, []) { 0 } else { borders[j - 1] }
      }
    }
    return (hits, "")
  }
  // The DFA has no cancellation hook. Charge each search its entire remaining
  // input before entering core. Disallow nested counted expansion.
  let limit = "Search limit"
  guard query.length() <= 128 && text.length() <= 65536 else {
    return ([], limit)
  }
  let mut pattern = query
  if query.split("{").count() > 2 {
    return ([], limit)
  }
  if (flags & 1) != 0 {
    pattern = "(?i:\{pattern})"
  }
  let re = @string.Regex(pattern[:]) catch { _ => return ([], "Invalid regex") }
  let mut budget = 2000000
  for i = 0; i < text.length(); {
    budget -= text.length() - i
    guard budget >= 0 else { return ([], limit) }
    guard re.execute(text[:], last_index=i) is Some(m) else { break }
    let at = m.before().length()
    let end = at + m.content().length()
    let accepted = add(at, end, Array::makei(10, j => m.group(j).unwrap_or("")))
    if at == text.length() {
      break
    }
    continue if accepted { end } else { @engine.next_code_point(text, at) }
  }
  (hits, "")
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
    hits~,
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
/// and secondary selections above the matches. None while the document composes. Reactive.
pub fn CodeEditor::display_spans(self : CodeEditor) -> Array[@engine.TextRun] {
  self.doc.display() |> ignore
  if self.doc.is_composing() {
    return []
  }
  let syntax = self.highlight().spans
  let matches = self.results().get().0
  let highlights : Array[@engine.TextRun] = []
  let (start, finish) = self.doc.selection()
  for hit in matches {
    let at = hit.start
    let end = hit.end
    let color = if at == start && end == finish {
      @nb.Color::rgb(255, 220, 123)
    } else {
      @nb.Color::rgb(128, 217, 232)
    }
    highlights.push(@engine.TextRun::colored(at, end, color))
  }
  overlay_spans(overlay_spans(syntax, highlights), self.secondary_spans())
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
