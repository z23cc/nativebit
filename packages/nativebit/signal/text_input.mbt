///|
/// Managed text input: the editable buffer lives here, in MoonBit, and never
/// crosses into application script one keystroke at a time.
///
/// `TextBuffer` is a thin owner of `@engine.TextEditState`, which already does
/// the UTF-16 caret, selection and marked-text arithmetic. What this file adds
/// is the policy around it:
///
/// - the input policy is a pre-registered `InputFilterSpec` value, applied only
///   on the commit path. Marked text is never filtered: truncating a live
///   composition mid-clause is exactly what breaks a Chinese IME;
/// - only a change to the committed text sets the dirty bit, so moving the
///   caret, selecting or composing leaves a draft clean;
/// - the host is asked to discard a composition only from `cancel_composition`,
///   which no key event reaches.
///
/// `SecretBuffer` is the isolated variant for `writeOnly` fields. It has no
/// plaintext getter; the one way to read it is `with_plaintext`, which
/// `runtime_abi` never exposes to script.

///|
/// Which characters an `InputFilterSpec` admits.
#derive(Eq, Debug)
pub(all) enum CharClass {
  Any
  AsciiDigits
  AsciiDigitsAndDot
  /// Signed integer: ASCII digits plus a leading `-`.
  AsciiInteger
  NoControl
}

///|
/// Pre-registered, purely declarative input policy. The native side evaluates
/// it; there is no callback to call and nothing for a script to hook.
#derive(Eq, Debug)
pub(all) struct InputFilterSpec {
  /// Upper bound of the committed text, in UTF-16 code units.
  max_utf16_len : Int32
  allow : CharClass
  /// `true` drops a rejected character and keeps going; `false` stops the
  /// insertion at the first rejected character.
  drop_rejected : Bool
}

///|
pub fn InputFilterSpec::default() -> InputFilterSpec {
  { max_utf16_len: 1024, allow: NoControl, drop_rejected: true, }
}

///|
fn InputFilterSpec::admits(self : InputFilterSpec, ch : Char) -> Bool {
  let code = ch.to_int()
  match self.allow {
    Any => true
    NoControl => code >= 0x20 && code != 0x7F
    AsciiDigits => code >= 0x30 && code <= 0x39
    AsciiDigitsAndDot => (code >= 0x30 && code <= 0x39) || code == 0x2E
    AsciiInteger => (code >= 0x30 && code <= 0x39) || code == 0x2D
  }
}

///|
/// One pass of the policy over text that arrives in pieces: the budget left and
/// whether the pass has stopped carry from one piece to the next, so the pieces
/// admit exactly what one string of them all would.
priv struct Admission {
  filter : InputFilterSpec
  multiline : Bool
  mut budget : Int32
  mut stopped : Bool
  mut rejected : Int32
}

///|
fn InputFilterSpec::admission(
  self : InputFilterSpec,
  budget : Int32,
  multiline~ : Bool = false,
) -> Admission {
  { filter: self, multiline, budget, stopped: false, rejected: 0, }
}

///|
/// Admits the next piece. Once a refusal or the budget stops the pass, later
/// pieces admit nothing.
fn Admission::take(self : Admission, piece : String) -> String {
  let out = StringBuilder()
  for ch in piece {
    if self.stopped {
      break
    }
    let line_break = self.multiline &&
      self.filter.allow is NoControl &&
      (ch == '\r' || ch == '\n')
    if !line_break && !self.filter.admits(ch) {
      self.rejected = self.rejected + 1
      if self.filter.drop_rejected {
        continue
      }
      self.stopped = true
      break
    }
    let units = if ch.to_int() >= 0x10000 { 2 } else { 1 }
    if units > self.budget {
      self.rejected = self.rejected + 1
      self.stopped = true
      break
    }
    self.budget = self.budget - units
    out.write_char(ch)
  }
  out.to_string()
}

///|
/// Applies the policy to `candidate` with `budget` UTF-16 units of room.
/// Returns the admitted prefix-filtered text and how many characters were
/// refused. Pure: same input, same output.
fn InputFilterSpec::admit(
  self : InputFilterSpec,
  candidate : String,
  budget : Int32,
  multiline~ : Bool = false,
) -> (String, Int32) {
  let pass = self.admission(budget, multiline~)
  let kept = pass.take(candidate)
  (kept, pass.rejected)
}

///|
/// Applies the policy to a whole string, as if typed into an empty field.
pub fn InputFilterSpec::apply(
  self : InputFilterSpec,
  candidate : String,
) -> (String, Int32) {
  self.admit(candidate, self.max_utf16_len)
}

///|
/// The arbitration tiers of the frozen key chain (`docs/phase2-batch2-spec.md`
/// §2.2), in the order `SceneDriver::push_key` tries them.
#derive(Eq, Debug)
pub(all) enum KeyTier {
  /// No accepted frame to arbitrate against.
  L0
  /// Active-descendant pre-scan: Up/Down on a focused `VirtualList`.
  L1a
  /// The focused text field. Consumes everything while composing.
  L1
  /// Clipboard.
  L2
  /// Activation of the focused control.
  L2_5
  /// `keymap` bubbling against the accepted keymap.
  L3
  /// Tab traversal inside the active focus scope.
  L4
  Unhandled
  /// A frame is in flight; the key was queued for the next open write window.
  Queued
}

///|
/// Per-tier dispatch counters.
struct DispatchLog {
  mut l1a : Int32
  mut l1 : Int32
  mut l2 : Int32
  mut l2_5 : Int32
  mut l3 : Int32
  mut l4 : Int32
  mut edits : Int32
  mut stale_ime : Int32
  mut native_miss : Int32
}

///|
pub fn DispatchLog::new() -> DispatchLog {
  {
    l1a: 0,
    l1: 0,
    l2: 0,
    l2_5: 0,
    l3: 0,
    l4: 0,
    edits: 0,
    stale_ime: 0,
    native_miss: 0,
  }
}

///|
pub fn DispatchLog::reset(self : DispatchLog) -> Unit {
  self.l1a = 0
  self.l1 = 0
  self.l2 = 0
  self.l2_5 = 0
  self.l3 = 0
  self.l4 = 0
  self.edits = 0
  self.stale_ime = 0
  self.native_miss = 0
}

///|
/// IME and key events dropped because they quoted a session other than the
/// current one.
pub fn DispatchLog::stale_ime(self : DispatchLog) -> Int32 {
  self.stale_ime
}

///|
/// Native bindings an input found gone and dropped: an entry of the last accepted frame whose
/// handler has left or whose node is no longer available.
pub fn DispatchLog::native_miss(self : DispatchLog) -> Int32 {
  self.native_miss
}

///|
/// Every dispatch the P2.7 gate requires to stay at zero while a composition
/// is live: `L1a`, `L2.5`, `L3` and `L4`.
pub fn DispatchLog::non_ime_dispatches(self : DispatchLog) -> Int32 {
  self.l1a + self.l2_5 + self.l3 + self.l4
}

///|
pub fn DispatchLog::l1a(self : DispatchLog) -> Int32 {
  self.l1a
}

///|
pub fn DispatchLog::l1(self : DispatchLog) -> Int32 {
  self.l1
}

///|
pub fn DispatchLog::l2(self : DispatchLog) -> Int32 {
  self.l2
}

///|
pub fn DispatchLog::l2_5(self : DispatchLog) -> Int32 {
  self.l2_5
}

///|
pub fn DispatchLog::l3(self : DispatchLog) -> Int32 {
  self.l3
}

///|
pub fn DispatchLog::l4(self : DispatchLog) -> Int32 {
  self.l4
}

///|
/// Text edits the `L1` tier applied to a field.
pub fn DispatchLog::edits(self : DispatchLog) -> Int32 {
  self.edits
}

///|
fn DispatchLog::record(self : DispatchLog, tier : KeyTier) -> Unit {
  match tier {
    L1a => self.l1a = self.l1a + 1
    L1 => self.l1 = self.l1 + 1
    L2 => self.l2 = self.l2 + 1
    L2_5 => self.l2_5 = self.l2_5 + 1
    L3 => self.l3 = self.l3 + 1
    L4 => self.l4 = self.l4 + 1
    L0 | Unhandled | Queued => ()
  }
}

///|
/// One normalized key-down event.
#derive(Eq, Debug)
pub(all) struct KeyInput {
  /// An `@engine.vk_*` virtual key, or `0`.
  key_code : UInt32
  mods : UInt32
  /// Text the key would insert, already resolved by the host keyboard layout.
  chars : String
  /// An `@engine.sel_*` selector, or `0` for none.
  selector : UInt32
  /// The host flagged this as IME-only, so it must never reach a command tier.
  synthetic_ime : Bool
  repeat : Bool
  /// The IME session the host stamped on the event, or `0` when it stamps
  /// none. A stamped key from an earlier session is dropped at `L0`.
  ime_session : UInt32
}

///|
/// A printable chord, e.g. `KeyInput::chord(mod_meta, 'c')`.
pub fn KeyInput::chord(
  mods : UInt32,
  ch : Char,
  key_code~ : UInt32 = 0x100U,
) -> KeyInput {
  {
    key_code,
    mods,
    chars: ch.to_string(),
    selector: 0U,
    synthetic_ime: false,
    repeat: false,
    ime_session: 0U,
  }
}

///|
/// A bare virtual key with no text, e.g. `KeyInput::key(@engine.vk_space)`.
pub fn KeyInput::key(
  code : UInt32,
  mods~ : UInt32 = 0U,
  chars~ : String = "",
) -> KeyInput {
  {
    key_code: code,
    mods,
    chars,
    selector: 0U,
    synthetic_ime: false,
    repeat: false,
    ime_session: 0U,
  }
}

///|
/// An editing or navigation selector, e.g. `@engine.sel_move_left`.
pub fn KeyInput::selector(sel : UInt32, mods~ : UInt32 = 0U) -> KeyInput {
  {
    key_code: 0x100U,
    mods,
    chars: "",
    selector: sel,
    synthetic_ime: false,
    repeat: false,
    ime_session: 0U,
  }
}

///|
/// Plain typed text with no modifiers.
pub fn KeyInput::text(s : String) -> KeyInput {
  {
    key_code: 0x100U,
    mods: 0U,
    chars: s,
    selector: 0U,
    synthetic_ime: false,
    repeat: false,
    ime_session: 0U,
  }
}

///|
fn is_vertical_navigation_selector(sel : UInt32) -> Bool {
  sel == @engine.sel_move_up ||
  sel == @engine.sel_move_down ||
  sel == @engine.sel_move_up_and_modify_selection ||
  sel == @engine.sel_move_down_and_modify_selection
}

///|
/// Selectors that only move the caret or the selection. They never dirty a
/// draft.
fn is_navigation_selector(sel : UInt32) -> Bool {
  sel == @engine.sel_move_left ||
  sel == @engine.sel_move_right ||
  sel == @engine.sel_move_left_and_modify_selection ||
  sel == @engine.sel_move_right_and_modify_selection ||
  sel == @engine.sel_move_word_left ||
  sel == @engine.sel_move_word_right ||
  is_vertical_navigation_selector(sel) ||
  sel == @engine.sel_move_to_beginning_of_line ||
  sel == @engine.sel_move_to_beginning_of_line_and_modify_selection ||
  sel == @engine.sel_move_to_end_of_line ||
  sel == @engine.sel_move_to_end_of_line_and_modify_selection
}

///|
fn is_delete_selector(sel : UInt32) -> Bool {
  sel == @engine.sel_delete_backward ||
  sel == @engine.sel_delete_forward ||
  sel == @engine.sel_delete_word_backward ||
  sel == @engine.sel_delete_word_forward ||
  sel == @engine.sel_delete_to_beginning_of_line
}

///|
/// Selectors a text field owns. Tab, backtab and Escape are deliberately not
/// here: they belong to traversal and dismissal.
fn is_field_selector(sel : UInt32, multiline : Bool) -> Bool {
  is_navigation_selector(sel) ||
  is_delete_selector(sel) ||
  (multiline && sel == @engine.sel_insert_newline)
}

///|
/// The UTF-16 length of `s`.
fn utf16_len(s : String) -> Int32 {
  s.length()
}

///|
/// A managed, filter-guarded text draft.
struct TextBuffer {
  mut shortcut : ((TextBuffer, Int32, String) -> (Int32, EditPlan)?)?
  mut smart : SmartQuotes?
  mut history : FieldHistory?
  mut select_on_entry : Bool
  submit_composition : Bool
  mut state : @engine.TextEditState
  filter : InputFilterSpec
  multiline : Bool
  /// Bumped on every visible change; `display` reads it tracked, so only the
  /// mounted text node's binding wakes, and only on a real change.
  version : Signal[Int32]
  mut dirty : Bool
  mut rejected : Int32
  mut discard_requests : Int32
  mut commits : Int32
  mut replaced : (Int32, Int32)?
}

///|
/// A buffer owned by `scope`, seeded verbatim with a clean draft.
pub fn TextBuffer::new(
  scope : Scope,
  initial~ : String = "",
  filter~ : InputFilterSpec = InputFilterSpec::default(),
  multiline~ : Bool = false,
  submit_composition~ : Bool = false,
) -> TextBuffer {
  {
    state: @engine.TextEditState::new(text=initial),
    select_on_entry: false,
    history: None,
    shortcut: None,
    smart: None,
    filter,
    multiline,
    submit_composition,
    version: scope.signal(0),
    dirty: false,
    rejected: 0,
    discard_requests: 0,
    commits: 0,
    replaced: None,
  }
}

///|
/// Installs `next`, bumping the version only on a visible change and the dirty
/// bit only on a committed-text change. Returns whether anything changed.
fn TextBuffer::install(self : TextBuffer, next : @engine.TextEditState) -> Bool {
  let prev = self.state
  if prev == next {
    return false
  }
  if prev.committed_text() != next.committed_text() {
    self.dirty = true
  }
  self.state = next
  if self.history is Some(h) {
    h.record(prev, next)
  }
  self.replaced = None
  self.version.set_if_changed(self.version.peek() + 1) |> ignore
  true
}

///|
/// Every edit of the shown text, from the state before it: replaces `[start,
/// start + len)` (`start < 0`: the composition, else the selection) with
/// `text`, as the new composition when `mark`, else committed.
///
/// What becomes committed text passes the policy in one pass, in shown order:
/// the old composition before the range, the new text, the old composition
/// after it. Committed text outside the range stays as it is and takes its
/// share of the budget first; a composition is never filtered.
///
/// When the policy refuses every character of non-empty new text, only the
/// composition's part of the range is replaced and committed text in the range
/// stays, as a numeric field keeps its selection when a refused key is typed.
/// The exception is a pass that stopped before reaching the new text (the
/// policy breaks on refusal, or the budget ran out, in the composition before
/// the range): the new text was never offered to the policy, so the empty
/// result is not a refusal and the one-pass result stands ("1a" + "9" with
/// digits only and no dropping gives "1"). An explicit range with no text
/// deletes it.
fn TextBuffer::edit(
  self : TextBuffer,
  start : Int32,
  len : Int32,
  text : String,
  mark : Bool,
  sel_start : Int32,
  sel_len : Int32,
  clauses : Array[@engine.MarkedClause],
) -> Bool {
  let st = self.state
  let (s, e) = st.replacement_range(start, len)
  let typed = if mark || self.multiline {
    text
  } else {
    @engine.sanitize_single_line(text)
  }
  let mut start_of_edit = s
  let mut plan = self.plan(s, e, typed, mark)
  if self.shortcut is Some(expand) &&
    !mark &&
    !st.has_marked() &&
    start < 0 &&
    s == e &&
    self.history is Some({ paste: false, .. }) &&
    expand(self, s, typed) is Some((from, replacement)) {
    start_of_edit = from
    plan = replacement
  }
  if self.smart is Some(quotes) &&
    !mark &&
    !st.has_marked() &&
    start < 0 &&
    s == e &&
    typed.length() == 1 &&
    plan.kept == typed &&
    self.history is Some({ paste: false, .. }) {
    let before = st.text.unsafe_substring(start=0, end=s)
    if smart_punctuate(before, typed, quotes) is Some((back, replacement)) {
      // Install the character as typed first, then the replacement, with a
      // checkpoint between: the first undo shows the character as typed.
      let literal = @engine.TextEditState::new(text=plan.text).apply_insert_text(
        plan.at,
        0,
        plan.kept,
        multiline=self.multiline,
      )
      let changed = self.install(literal)
      if self.history is Some(h) {
        h.stack = h.stack.checkpoint()
      }
      let lit = literal.text
      let from = plan.at - back
      let new_text = lit.unsafe_substring(start=0, end=from) +
        replacement +
        lit.unsafe_substring(start=plan.at + 1, end=lit.length())
      let caret = from + replacement.length()
      let next : @engine.TextEditState = {
        text: new_text,
        anchor: caret,
        focus: caret,
        goal_x_pt: -1.0,
        affinity: Downstream,
        marked_start: -1,
        marked_len: 0,
        marked_clauses: [],
      }
      let changed2 = self.install(next)
      self.replaced = Some((from, plan.at))
      return changed || changed2
    }
  }
  if !mark && !typed.is_empty() && plan.kept.is_empty() && !plan.cut {
    let (lo, hi) = if st.has_marked() {
      (s.max(st.marked_start), e.min(st.marked_start + st.marked_len))
    } else {
      (s, s)
    }
    plan = if lo < hi {
      self.plan(lo, hi, typed, mark)
    } else {
      self.plan(s, s, typed, mark)
    }
  }
  self.rejected = self.rejected + plan.rejected
  if !mark &&
    plan.kept.is_empty() &&
    !st.has_marked() &&
    (start < 0 || !text.is_empty()) {
    return false
  }
  let base = @engine.TextEditState::new(text=plan.text)
  // The range is in the shown text. A composition has already taken the place of the committed text
  // it began over, so what it ends with replaces that.
  let replaced = if st.has_marked() {
    self.replaced
  } else {
    Some((start_of_edit, e))
  }
  let changed = self.install(
    if mark {
      base.apply_set_marked_text(
        plan.at,
        0,
        sel_start,
        sel_len,
        plan.kept,
        clauses,
        multiline=self.multiline,
      )
    } else {
      base.apply_insert_text(plan.at, 0, plan.kept, multiline=self.multiline)
    },
  )
  self.replaced = replaced
  changed
}

///|
/// The outcome of one policy pass over an edit.
priv struct EditPlan {
  /// The new committed text, without the new text.
  text : String
  /// Where the new text goes in `text`.
  at : Int32
  /// The new text as admitted, or the new composition verbatim.
  kept : String
  /// The pass stopped before it reached the new text.
  cut : Bool
  rejected : Int32
}

///|
/// Runs the pass for replacing `[s, e)` of the shown text with `typed`.
fn TextBuffer::plan(
  self : TextBuffer,
  s : Int32,
  e : Int32,
  typed : String,
  mark : Bool,
) -> EditPlan {
  let st = self.state
  let shown = st.text
  let n = utf16_len(shown)
  let (ms, me) = if st.has_marked() {
    (st.marked_start, st.marked_start + st.marked_len)
  } else {
    (n, n)
  }
  // The old composition's parts outside the range, [a0, a1) and [b0, b1).
  let a0 = ms.min(s)
  let a1 = me.max(a0).min(s)
  let b0 = ms.max(e).min(n)
  let b1 = me.max(b0).min(n)
  // An oversized source value can be edited without growing it.
  let limit = self.filter.max_utf16_len.max(utf16_len(st.committed_text()))
  let pass = self.filter.admission(
    limit - (a0 + s - a1 + b0 - e + n - b1),
    multiline=self.multiline,
  )
  let before = pass.take(shown.unsafe_substring(start=a0, end=a1))
  let cut = pass.stopped
  let kept = if mark { typed } else { pass.take(typed) }
  let after = pass.take(shown.unsafe_substring(start=b0, end=b1))
  let head = shown.unsafe_substring(start=0, end=a0) +
    before +
    shown.unsafe_substring(start=a1, end=s)
  {
    text: head +
    shown.unsafe_substring(start=e, end=b0) +
    after +
    shown.unsafe_substring(start=b1, end=n),
    at: utf16_len(head),
    kept,
    cut,
    rejected: pass.rejected,
  }
}

///|
fn TextBuffer::insert_filtered(self : TextBuffer, text : String) -> Bool {
  self.edit(-1, 0, text, false, -1, 0, [])
}

///|
/// Committed text, without any live composition.
pub fn TextBuffer::text(self : TextBuffer) -> String {
  self.state.committed_text()
}

///|
/// Reactive read of what the field shows: the committed text with the live
/// composition in place.
pub fn TextBuffer::display(self : TextBuffer) -> String {
  self.version.get() |> ignore
  self.state.text
}

///|
/// The full edit state, including the caret, selection and marked range.
pub fn TextBuffer::state(self : TextBuffer) -> @engine.TextEditState {
  self.state
}

///|
/// `(start, end)` of the selection in UTF-16 units.
pub fn TextBuffer::selection(self : TextBuffer) -> (Int32, Int32) {
  self.state.selection_range()
}

///|
pub fn TextBuffer::is_composing(self : TextBuffer) -> Bool {
  self.state.has_marked()
}

///|
/// Whether the buffer takes line breaks.
pub fn TextBuffer::is_multiline(self : TextBuffer) -> Bool {
  self.multiline
}

///|
/// The live composition text, or `""`.
pub fn TextBuffer::marked(self : TextBuffer) -> String {
  let st = self.state
  if !st.has_marked() {
    return ""
  }
  st.text[st.marked_start:st.marked_start + st.marked_len].to_owned()
}

///|
/// Whether the committed text changed since the last `mark_clean`.
pub fn TextBuffer::is_dirty(self : TextBuffer) -> Bool {
  self.dirty
}

///|
pub fn TextBuffer::mark_clean(self : TextBuffer) -> Unit {
  self.dirty = false
}

///|
/// Characters the filter refused so far.
pub fn TextBuffer::rejected(self : TextBuffer) -> Int32 {
  self.rejected
}

///|
/// How many times this buffer asked the host to discard a composition.
pub fn TextBuffer::discard_requests(self : TextBuffer) -> Int32 {
  self.discard_requests
}

///|
/// Compositions committed so far.
pub fn TextBuffer::commits(self : TextBuffer) -> Int32 {
  self.commits
}

///|
/// The `(start, end)` the last insertion took the place of, in the committed text before it: the
/// selection for typing and pasting, the one it began over for a composition, and everything when
/// assistive technology set the value. `None` when the last change was something else.
pub fn TextBuffer::replaced(self : TextBuffer) -> (Int32, Int32)? {
  self.replaced
}

///|
pub fn TextBuffer::filter(self : TextBuffer) -> InputFilterSpec {
  self.filter
}

///|
/// Inserts typed or pasted text through the policy.
pub fn TextBuffer::insert_text(self : TextBuffer, text : String) -> Bool {
  self.insert_filtered(text)
}

///|
/// Replaces the source value verbatim. The optional dirty flag lets callers
/// mark programmatic changes as edits; the default resets the draft to clean.
pub fn TextBuffer::set_text(
  self : TextBuffer,
  text : String,
  dirty~ : Bool = false,
) -> Bool {
  let tracking = self.history is Some(_)
  self.history = None
  let changed = self.install(@engine.TextEditState::new(text~))
  if tracking {
    self.keep_history()
  }
  if !dirty {
    self.dirty = false
  }
  changed
}

///|
/// An accessibility SetValue is a user edit, even though it replaces the draft
/// in one call. An empty value explicitly clears it.
fn TextBuffer::replace_from_input(self : TextBuffer, text : String) -> Bool {
  let limit = self.filter.max_utf16_len.max(utf16_len(self.text()))
  let (kept, rejected) = self.filter.admit(
    if self.multiline {
      text
    } else {
      @engine.sanitize_single_line(text)
    },
    limit,
    multiline=self.multiline,
  )
  self.rejected += rejected
  if kept.is_empty() && !text.is_empty() {
    return false
  }
  let all = (0, utf16_len(self.text()))
  self.install(@engine.TextEditState::new(text=kept)) |> ignore
  self.replaced = Some(all)
  true
}

///|
/// The host started or changed a composition. The marked string replaces the
/// previous one verbatim: no policy, no truncation.
pub fn TextBuffer::set_marked(
  self : TextBuffer,
  marked : String,
  sel_start~ : Int32 = -1,
  sel_len~ : Int32 = 0,
  clauses~ : Array[@engine.MarkedClause] = [],
) -> Bool {
  self.edit(-1, 0, marked, true, sel_start, sel_len, clauses)
}

///|
/// The host committed the composition: only now does the policy see the text.
pub fn TextBuffer::commit(self : TextBuffer, text : String) -> Bool {
  self.commit_range(text, -1, 0)
}

///|
/// A commit over `[start, start + len)` of the shown text; `start < 0` is the
/// composition, else the selection.
fn TextBuffer::commit_range(
  self : TextBuffer,
  text : String,
  start : Int32,
  len : Int32,
) -> Bool {
  let was_marked = self.state.has_marked()
  let changed = self.edit(start, len, text, false, -1, 0, [])
  if was_marked {
    self.commits = self.commits + 1
  }
  changed
}

///|
/// The host ended the composition in place (`unmarkText`): the marked run is
/// committed as typed, through the policy.
pub fn TextBuffer::unmark(self : TextBuffer) -> Bool {
  if !self.state.has_marked() {
    return false
  }
  let run = self.marked()
  self.commit(run)
}

///|
/// Drops a live composition the platform must discard: focus left the field,
/// or the text was replaced under it. Nothing in the key chain reaches it.
/// The IME session belongs to the `SceneDriver`, which quotes it to the host.
/// Returns whether anything was composing.
pub fn TextBuffer::cancel_composition(self : TextBuffer) -> Bool {
  if !self.state.has_marked() {
    return false
  }
  self.install(self.state.apply_discard_marked()) |> ignore
  self.discard_requests = self.discard_requests + 1
  true
}

///|
/// Applies an editing or navigation selector. Returns whether the field owns
/// it; a navigation selector never dirties the draft. With no layout to ask,
/// a visual-line selector moves by hard lines.
pub fn TextBuffer::apply_selector(self : TextBuffer, sel : UInt32) -> Bool {
  guard @engine.is_visual_line_selector(sel) &&
    is_field_selector(sel, self.multiline) else {
    return self.apply_unshaped_selector(sel)
  }
  // An unbounded deterministic paragraph splits only on LF, including
  // trailing empty lines via the engine's editable-line helpers. Built here
  // so a buffer only ever edited by a driver links no shaper of its own.
  let shaper = @engine.DeterministicMetricsShaper::plain()
  let hard_lines = shaper.shape_paragraph(self.state.text, 14.0, -1.0)
  self.apply_shaped_selector(
    sel,
    shaper as &@engine.TextLayoutPort,
    Some(hard_lines),
    14.0,
  )
}

///|
/// `apply_selector` without a layout: a visual-line selector treats the whole
/// text as one line.
fn TextBuffer::apply_unshaped_selector(
  self : TextBuffer,
  sel : UInt32,
  shift~ : Bool = false,
) -> Bool {
  if !is_field_selector(sel, self.multiline) {
    return false
  }
  if sel == @engine.sel_insert_newline {
    self.insert_filtered("\n") |> ignore
    return true
  }
  let mut st = self.state
  if is_delete_selector(sel) && !st.has_marked() {
    let (a, b) = st.selection_range()
    let mut lo = a
    let mut hi = b
    if a != b {
      lo = character_start(st.text, a)
      hi = character_end(st.text, b)
    } else if sel == @engine.sel_delete_backward {
      lo = @graphemes.prev_boundary(st.text, a)
    } else if sel == @engine.sel_delete_forward {
      hi = @graphemes.next_boundary(st.text, b)
    } else if sel == @engine.sel_delete_word_backward {
      lo = character_start(st.text, @engine.prev_word_boundary(st.text, a))
    } else if sel == @engine.sel_delete_word_forward {
      hi = character_end(st.text, @engine.next_word_boundary(st.text, b))
    }
    st = { ..st, anchor: lo, focus: hi, }
  }
  let (next, _) = st.apply_unshaped_selector(sel, multiline=self.multiline)
  let next = if shift &&
    (sel == @engine.sel_move_word_left || sel == @engine.sel_move_word_right) {
    { ..next, anchor: st.anchor, }
  } else {
    next
  }
  self.install_step(next, @engine.is_visual_line_selector(sel))
  true
}

///|
fn TextBuffer::install_step(
  self : TextBuffer,
  next : @engine.TextEditState,
  visual : Bool,
) -> Unit {
  let focus = if next.has_marked() {
    next.focus
  } else if !visual &&
    next.focus > self.state.focus &&
    next.text == self.state.text {
    character_end(next.text, next.focus)
  } else {
    character_start(next.text, next.focus)
  }
  self.install({
    ..next,
    focus,
    anchor: if next.anchor == next.focus {
      focus
    } else if next.has_marked() {
      next.anchor
    } else if next.anchor < focus {
      character_start(next.text, next.anchor)
    } else {
      character_end(next.text, next.anchor)
    },
  })
  |> ignore
}

///|
fn TextBuffer::apply_shaped_selector(
  self : TextBuffer,
  sel : UInt32,
  shaper : &@engine.TextLayoutPort,
  shape : @engine.ShapedParagraph?,
  size : Float,
) -> Bool {
  let (next, _) = self.state.apply_selector(
    sel,
    shaper,
    shape,
    size,
    multiline=self.multiline,
  )
  self.install_step(next, true)
  true
}

///|
/// Select the whole draft on keyboard or programmatic focus. A click still places the caret.
pub fn TextBuffer::select_all_on_focus(self : TextBuffer) -> Unit {
  self.select_on_entry = true
}

///|
pub fn TextBuffer::select_all(self : TextBuffer) -> Bool {
  self.install(self.state.apply_select_all())
}

///|
/// Places the caret at a pointer offset, folding the old selection unless
/// `extend` grows it from the anchor a press left. A live composition in
/// the state is kept: committing it first is the caller's call (rule L3).
fn TextBuffer::apply_pointer_caret(
  self : TextBuffer,
  offset : Int32,
  affinity : @engine.CaretAffinity,
  extend_selection~ : Bool = false,
) -> Bool {
  self.install(
    self.state.apply_pointer_caret(
      character_start(self.state.text, offset),
      affinity,
      extend_selection~,
    ),
  )
}

///|
/// The selected committed text, for copy.
pub fn TextBuffer::selected_text(self : TextBuffer) -> String {
  self.state.selected_text()
}

///|
/// Deletes the selection, for cut. Returns whether anything was removed.
pub fn TextBuffer::delete_selection(self : TextBuffer) -> Bool {
  let (s, e) = self.state.selection_range()
  if s >= e {
    return false
  }
  self.apply_unshaped_selector(@engine.sel_delete_backward)
}

///|
/// The masking glyph a secret field shows for each UTF-16 unit it holds.
pub let secret_mask_char : Char = '•'

///|
/// An isolated buffer for `writeOnly` fields.
///
/// It derives neither `Debug` nor `Show`, has no plaintext getter, refuses
/// composition and copy, and renders only a mask. `with_plaintext` is the one
/// read, meant for the request builder that sends the value; `runtime_abi`
/// never routes it to script.
struct SecretBuffer {
  mut selected : Bool
  mut chars : Array[Char]
  mut caret : Int32
  filter : InputFilterSpec
  end_only : Bool
  version : Signal[Int32]
  mut dirty : Bool
  mut rejected : Int32
  mut replaced : (Int32, Int32)?
}

///|
/// With `end_only` the caret stays behind the last character: keys that move it do nothing.
pub fn SecretBuffer::new(
  scope : Scope,
  filter~ : InputFilterSpec = InputFilterSpec::default(),
  end_only~ : Bool = false,
) -> SecretBuffer {
  {
    chars: [],
    selected: false,
    caret: 0,
    filter,
    end_only,
    version: scope.signal(0),
    dirty: false,
    rejected: 0,
    replaced: None,
  }
}

///|
/// The `(start, end)`, in characters, the last insertion took the place of in the value before it:
/// the caret, or everything when assistive technology set the value. `None` when the last change
/// was something else.
pub fn SecretBuffer::replaced(self : SecretBuffer) -> (Int32, Int32)? {
  self.replaced
}

///|
/// An accessibility SetValue: the whole value in one call.
fn SecretBuffer::replace_from_input(self : SecretBuffer, text : String) -> Unit {
  let all = (0, self.chars.length())
  self.clear()
  self.insert_text(text) |> ignore
  self.replaced = Some(all)
}

///|
fn SecretBuffer::bump(self : SecretBuffer) -> Unit {
  self.dirty = true
  self.replaced = None
  self.version.set_if_changed(self.version.peek() + 1) |> ignore
}

///|
fn SecretBuffer::units(self : SecretBuffer) -> Int32 {
  let mut n = 0
  for ch in self.chars {
    n = n + (if ch.to_int() >= 0x10000 { 2 } else { 1 })
  }
  n
}

///|
pub fn SecretBuffer::has_value(self : SecretBuffer) -> Bool {
  !self.chars.is_empty()
}

///|
/// Length in UTF-16 units, which is all a mask needs.
pub fn SecretBuffer::utf16_len(self : SecretBuffer) -> Int32 {
  self.units()
}

///|
pub fn SecretBuffer::is_dirty(self : SecretBuffer) -> Bool {
  self.dirty
}

///|
pub fn SecretBuffer::mark_clean(self : SecretBuffer) -> Unit {
  self.dirty = false
}

///|
pub fn SecretBuffer::rejected(self : SecretBuffer) -> Int32 {
  self.rejected
}

///|
/// Reactive mask: one `secret_mask_char` per character held.
pub fn SecretBuffer::masked_display(self : SecretBuffer) -> String {
  self.version.get() |> ignore
  let sb = StringBuilder()
  for _ in self.chars {
    sb.write_char(secret_mask_char)
  }
  sb.to_string()
}

///|
/// Caret position in characters, for the mask.
pub fn SecretBuffer::caret(self : SecretBuffer) -> Int32 {
  self.caret
}

///|
pub fn SecretBuffer::insert_text(self : SecretBuffer, text : String) -> Bool {
  let budget = self.filter.max_utf16_len -
    (if self.selected { 0 } else { self.units() })
  let (kept, rejected) = self.filter.admit(
    @engine.sanitize_single_line(text),
    if budget > 0 {
      budget
    } else {
      0
    },
  )
  self.rejected = self.rejected + rejected
  if kept.is_empty() {
    return false
  }
  let replaced = if self.selected {
    let n = self.caret
    self.clear()
    (0, n)
  } else {
    (self.caret, self.caret)
  }
  for ch in kept {
    self.chars.insert(self.caret, ch)
    self.caret = self.caret + 1
  }
  self.bump()
  self.replaced = Some(replaced)
  true
}

///|
/// Deletion and caret movement. Word and line selectors act on the whole
/// value: a mask has no words to find.
pub fn SecretBuffer::apply_selector(self : SecretBuffer, sel : UInt32) -> Bool {
  let n = self.chars.length()
  if self.selected {
    if is_delete_selector(sel) {
      self.clear()
      return true
    }
    if is_navigation_selector(sel) {
      self.selected = false
      if !self.end_only && sel == @engine.sel_move_left {
        self.caret = 0
        return true
      }
      if sel == @engine.sel_move_right {
        return true
      }
    }
  }
  if sel == @engine.sel_delete_backward {
    if self.caret > 0 {
      self.chars.remove(self.caret - 1) |> ignore
      self.caret = self.caret - 1
      self.bump()
    }
    true
  } else if sel == @engine.sel_delete_forward {
    if self.caret < n {
      self.chars.remove(self.caret) |> ignore
      self.bump()
    }
    true
  } else if sel == @engine.sel_delete_word_backward ||
    sel == @engine.sel_delete_to_beginning_of_line {
    if self.caret > 0 {
      for _ in 0..<self.caret {
        self.chars.remove(0) |> ignore
      }
      self.caret = 0
      self.bump()
    }
    true
  } else if sel == @engine.sel_delete_word_forward {
    if self.caret < n {
      while self.chars.length() > self.caret {
        self.chars.pop() |> ignore
      }
      self.bump()
    }
    true
  } else if self.end_only && is_navigation_selector(sel) {
    true
  } else if sel == @engine.sel_move_left {
    if self.caret > 0 {
      self.caret = self.caret - 1
    }
    true
  } else if sel == @engine.sel_move_right {
    if self.caret < n {
      self.caret = self.caret + 1
    }
    true
  } else if is_navigation_selector(sel) {
    self.caret = if sel == @engine.sel_move_word_left ||
      sel == @engine.sel_move_to_beginning_of_line ||
      sel == @engine.sel_move_up ||
      sel == @engine.sel_move_left_and_modify_selection ||
      sel == @engine.sel_move_up_and_modify_selection ||
      sel == @engine.sel_move_to_beginning_of_line_and_modify_selection {
      0
    } else {
      n
    }
    true
  } else {
    false
  }
}

///|
/// Overwrites and empties the value.
pub fn SecretBuffer::clear(self : SecretBuffer) -> Unit {
  self.selected = false
  if self.chars.is_empty() {
    return
  }
  for i in 0..<self.chars.length() {
    self.chars[i] = '\u{0}'
  }
  self.chars = []
  self.caret = 0
  self.bump()
}

///|
/// The single plaintext read. Meant for the request builder that sends the
/// value; the string never escapes `f` through this package.
pub fn[T] SecretBuffer::with_plaintext(
  self : SecretBuffer,
  f : (String) -> T,
) -> T {
  let sb = StringBuilder()
  for ch in self.chars {
    sb.write_char(ch)
  }
  f(sb.to_string())
}
