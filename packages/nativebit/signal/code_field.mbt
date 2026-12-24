///|
/// Code editing on a managed text field: a multiline `TextBuffer` mounted with
/// `SceneDriver::mount_code_field`.
///
/// Everything here is reached through the driver's `code` hook, which the first
/// code field builds. An application that never mounts one links none of it:
/// `edit_field` and `stage_frame` see a `None` hook and behave as before. The
/// rest rides machinery every field already has:
///
/// - `Tab`, `Shift+Tab`, `PageUp` and `PageDown` are native key bindings on the
///   field node (`on_keys`). A plain field leaves them unowned at `L1`, so they
///   reach `L3`; `Ctrl+Tab` matches no binding and goes on to traversal at `L4`,
///   as does any of them while the field composes, which commits first (rule L1);
/// - double and triple clicks are a drag binding on the field node (`on_drag`),
///   which takes the press from the plain field's own pointer path and positions
///   with the same accepted geometry (rule L3);
/// - an edit history hears every committed change as an `EditOp`, read around
///   the one choke point of user edits (`edit_field`);
/// - `reveal_selection` scrolls a field's selection into view once, after the
///   next frame's layout, whether or not the field has focus.

///|
/// One mounted code field.
priv struct CodeField {
  /// The field: the editable text node, which takes focus.
  id : @engine.StableId
  /// The box around it that scrolls, with the gutter.
  box : @engine.StableId
  key : UInt64
  buffer : TextBuffer
  on_op : ((@engine.EditOp) -> Unit)?
  tab_inserts : Bool
  mut commands : CodeCommands?
  mut hover_code : ((Float, Float, Bool) -> Unit)?
  mut definition : ((Int32) -> Unit)?
  mut decorated : Bool
  mut reveal : Bool
  /// What the focused field last revealed: its IME session, buffer version
  /// and caret, as the driver's own `overlay_revision`.
  mut shown : (UInt32, Int32, Int32)
  // The click tracker.
  mut clicks : Int32
  mut click_ns : UInt64
  mut click_x : Float
  mut click_y : Float
  mut click_session : UInt32
  /// The driver's press count at the last click: a press anywhere else in
  /// between, of any button, breaks the run.
  mut press_no : UInt32
  /// `0` caret, `1` word, `2` paragraph, `3` columns: what a drag of this press extends by.
  mut unit : Int32
  mut anchor : (Int32, Int32)
  /// The press while it can be dragged on.
  mut press : TextDragSession?
}

///|
priv struct CodeHook {
  fields : Array[CodeField]
  /// Per composing code buffer, the state its composition started from and
  /// its IME session (rule L): the one `ImeCommit` that ends it spans from
  /// here, and a discard puts it back.
  bases : Array[(TextBuffer, UInt32, @engine.TextEditState)]
  /// Buffers asked to reveal their selection before a code field showed them.
  pending : Array[TextBuffer]
  /// What the next edit is, when its effect does not say: a paste, a cut or
  /// an AX value.
  intent : Ref[@engine.EditOpKind?]
  replacing : Ref[Bool]
  /// The exact UTF-16 bounds of the next edit, when its maker knows them.
  bounds : Ref[(Int32, Int32, Int32)?]
  edit : (FieldRef, (FieldRef) -> Bool) -> Bool
  /// Runs once focus has settled after the frame's layout: the reveals asked
  /// for since the last one.
  stage : (&@engine.TextLayoutPort) -> Unit
  /// Puts back what the last `stage` marked shown, for a pass the font epoch
  /// discarded: the next pass reveals it again.
  rewind : () -> Unit
  /// `Tab` and `Shift+Tab`, as keys or selectors, on a focused code field
  /// that indents. Whether it took the key.
  key : (KeyInput) -> Bool
  /// The owner's composition of `buffer` was discarded.
  cancelled : (TextBuffer) -> Unit
}

///|
/// Names the kind of the edit about to run, for a code field's history.
fn SceneDriver::intend(self : SceneDriver, kind : @engine.EditOpKind) -> Unit {
  if self.code is Some(h) {
    h.intent.val = Some(kind)
  }
}

///|
fn SceneDriver::code_hook(self : SceneDriver) -> CodeHook {
  match self.code {
    Some(h) => h
    None => {
      let h = self.make_code_hook()
      self.code = Some(h)
      h
    }
  }
}

///|
/// The code field an edit of `buffer` through the field ref keyed `key` is
/// on (two fields may share a buffer): the one of that key, and among equals
/// the focused one or the IME owner.
fn SceneDriver::code_field_of(
  self : SceneDriver,
  fields : Array[CodeField],
  buffer : TextBuffer,
  key : UInt64,
) -> CodeField? {
  let focus = self.input_focus()
  let mut best = None
  let mut best_rank = -1
  for cf in fields {
    if physical_equal(cf.buffer, buffer) {
      let rank = (if cf.key == key { 2 } else { 0 }) +
        (if cf.id == focus || pack_id(cf.id) == self.ime_owner { 1 } else { 0 })
      if rank > best_rank {
        best = Some(cf)
        best_rank = rank
      }
    }
  }
  best
}

///|
/// The entry of `bases` for `buffer`.
fn code_base(
  bases : Array[(TextBuffer, UInt32, @engine.TextEditState)],
  buffer : TextBuffer,
) -> Int32? {
  bases.search_by(entry => physical_equal(entry.0, buffer))
}

///|
fn SceneDriver::make_code_hook(self : SceneDriver) -> CodeHook {
  let fields : Array[CodeField] = []
  let bases : Array[(TextBuffer, UInt32, @engine.TextEditState)] = []
  let replacing = Ref(false)
  let intent : Ref[@engine.EditOpKind?] = Ref(None)
  let bounds : Ref[(Int32, Int32, Int32)?] = Ref(None)
  let staged : Array[(CodeField, (UInt32, Int32, Int32), Bool)] = []
  {
    fields,
    bases,
    pending: [],
    intent,
    replacing,
    bounds,
    edit: (field, f) => {
      let kind = intent.val
      let insert = replacing.val || kind is Some(Paste)
      replacing.val = false
      let known = bounds.val
      intent.val = None
      bounds.val = None
      guard field is Plain(b, k) && self.code_field_of(fields, b, k) is Some(cf) else {
        return self.apply_edit(field, f)
      }
      let prev = b.state
      let session = self.ime_session
      let rejected = b.rejected
      // The record is of the edit itself, made and heard before the edit
      // settles: what the app's effects then do to the value is their own
      // write, as Elm's `update` is, and a field they dispose of has heard
      // its edit already.
      self.apply_edit(field, fld => {
        let applied = f(fld)
        // Only actual insertions and IME commits may collapse all selections.
        // An arrow or pointer move to the same offset is not a replacement.
        let base = if prev.has_marked() && code_base(bases, b) is Some(i) {
          bases[i].2
        } else {
          prev
        }
        let op = code_edited(
          bases,
          b,
          prev,
          session,
          kind,
          if b.rejected == rejected {
            known
          } else {
            None
          },
          b.rejected != rejected,
        )
        if op is Some(op) &&
          cf.on_op is Some(heard) &&
          fields.search_by(x => physical_equal(x, cf)) is Some(_) {
          self.invoke_app(() => heard(op))
        } else if op is None &&
          cf.commands is Some(cmd) &&
          (insert || prev.has_marked()) &&
          !b.state.has_marked() &&
          b.rejected == rejected &&
          base.text == b.state.text &&
          base.focus != base.anchor &&
          b.state.focus == b.state.anchor &&
          b.state.focus == base.focus.max(base.anchor) {
          self.invoke_app(() => (cmd.same)(base.selection_range()))
        }
        applied
      })
    },
    key: ev => {
      let tab = ev.selector == @engine.sel_insert_tab ||
        ev.selector == @engine.sel_insert_backtab ||
        (ev.selector == 0U && ev.key_code == @engine.vk_tab)
      // `Ctrl+Tab` and `Ctrl+Shift+Tab` leave the field, as a composing one does.
      let del = ev.selector == @engine.sel_delete_word_backward ||
        ev.selector == @engine.sel_delete_word_forward ||
        ev.selector == @engine.sel_delete_backward ||
        ev.selector == @engine.sel_delete_forward ||
        ev.selector == @engine.sel_delete_to_beginning_of_line
      guard del || (tab && (ev.mods & @engine.mod_ctrl) == 0U) else {
        return false
      }
      let focus = self.input_focus()
      guard fields.search_by(cf => cf.id == focus && cf.tab_inserts) is Some(i) &&
        !fields[i].buffer.is_composing() else {
        return false
      }
      let cf = fields[i]
      let dedent = ev.selector == @engine.sel_insert_backtab ||
        (ev.mods & @engine.mod_shift) != 0U
      if cf.commands is Some(cmd) {
        let selector = if del {
          ev.selector
        } else if dedent {
          @engine.sel_insert_backtab
        } else {
          @engine.sel_insert_tab
        }
        if self.apply_edit(Plain(cf.buffer, cf.key), _ => (cmd.handle)(selector)) {
          return true
        }
      }
      if del {
        return false
      }
      self.code_indent(cf, dedent)
      true
    },
    cancelled: b => {
      // A code buffer keeps its source: the discarded composition takes
      // nothing with it, not even the selection it replaced.
      if code_base(bases, b) is Some(i) {
        let (_, _, base) = bases.remove(i)
        b.install(base) |> ignore
      }
    },
    rewind: () => {
      for entry in staged {
        let (cf, shown, reveal) = entry
        cf.shown = shown
        cf.reveal = reveal
      }
      staged.clear()
    },
    stage: shaper => {
      let focus = self.window_text_focus()
      let mut revealed = false
      staged.clear()
      for cf in fields {
        staged.push((cf, cf.shown, cf.reveal))
        let b = cf.buffer
        // An edit of the focused field shows its caret once, as a plain field's own scroll does.
        let rev = (self.ime_session, b.version.peek(), b.state.focus)
        let edited = focus == cf.id && rev != cf.shown
        let asked = cf.reveal && !b.is_composing()
        // A reveal is spent only once the overlay scrolled to it.
        if (edited || asked) &&
          self.scene.is_valid(cf.box) &&
          self.scene.apply_text_edit_overlay(
            cf.box,
            b.state,
            @engine.TextOverlayStyle::default(),
            false,
            true,
            self.vw,
            self.vh,
            shaper,
          )
          is Some(_) {
          if focus == cf.id {
            cf.shown = rev
          }
          cf.reveal = false
          revealed = true
        }
      }
      // The overlay was only the means to the scroll: the focused field draws its own below.
      if revealed {
        self.scene.clear_all_text_overlays()
      }
    },
  }
}

///|
/// The history record of one edit of `buffer`, from `prev` to what it shows
/// now, as Elm's `commit_text_edit` makes it: nothing while a composition
/// runs, one `ImeCommit` (or `AxSetValue`) from the state the composition
/// started from when it ends, else the change itself, over the range it
/// really edited. Only an edit the filter altered falls back to a diff.
/// Without a stated kind, an edit is an `Insert`, a `Delete` or a `Replace`
/// by what it did.
fn code_edited(
  bases : Array[(TextBuffer, UInt32, @engine.TextEditState)],
  buffer : TextBuffer,
  prev : @engine.TextEditState,
  session : UInt32,
  kind : @engine.EditOpKind?,
  known : (Int32, Int32, Int32)?,
  altered : Bool,
) -> @engine.EditOp? {
  let next = buffer.state
  let was = prev.has_marked()
  let now = next.has_marked()
  let entry = code_base(bases, buffer)
  if !was && now {
    match entry {
      Some(i) => bases[i] = (buffer, session, prev)
      None => bases.push((buffer, session, prev))
    }
    return None
  }
  let pre = (prev.anchor, prev.focus)
  let post = (next.anchor, next.focus)
  if was && !now {
    let base = match entry {
      Some(i) => {
        let (_, s, st) = bases.remove(i)
        if s == session {
          st
        } else {
          prev
        }
      }
      None => prev
    }
    return @engine.EditOp::from_diff(
      if kind is Some(AxSetValue) {
        AxSetValue
      } else {
        ImeCommit
      },
      base.text,
      (base.anchor, base.focus),
      next.text,
      post,
    )
  }
  guard !was && prev.text != next.text else { return None }
  let range = match known {
    Some(r) => Some(r)
    None => if altered { None } else { edit_bounds(prev, next) }
  }
  let op = match range {
    Some((s, oe, ne)) =>
      @engine.EditOp::from_bounds(
        Replace,
        prev.text,
        pre,
        next.text,
        post,
        s,
        oe,
        ne,
      )
    None => @engine.EditOp::from_diff(Replace, prev.text, pre, next.text, post)
  }
  op.map(op => {
    let k : @engine.EditOpKind = match kind {
      Some(k) => k
      None =>
        if op.removed.is_empty() {
          Insert
        } else if op.inserted.is_empty() {
          Delete
        } else {
          Replace
        }
    }
    { ..op, kind: k, }
  })
}

///|
/// Whether `a[ai:ai + n)` and `b[bi:bi + n)` hold the same code units.
fn same_units(
  a : String,
  ai : Int32,
  b : String,
  bi : Int32,
  n : Int32,
) -> Bool {
  for i in 0..<n {
    if a.code_unit_at(ai + i) != b.code_unit_at(bi + i) {
      return false
    }
  }
  true
}

///|
/// The UTF-16 range `(start, old_end, new_end)` an unfiltered edit from
/// `prev` to `next` replaced, as Elm's edit primitives report it: the
/// selection replaced by new text (typing, paste, cut, a deletion of the
/// selection), or a deletion that leaves the caret where it starts. `None`
/// when the change is neither.
fn edit_bounds(
  prev : @engine.TextEditState,
  next : @engine.TextEditState,
) -> (Int32, Int32, Int32)? {
  let p = prev.text
  let n = next.text
  let (s, e) = prev.selection_range()
  let delta = n.length() - p.length()
  let ne = e + delta
  if ne >= s &&
    ne <= n.length() &&
    same_units(p, 0, n, 0, s) &&
    same_units(p, e, n, ne, p.length() - e) {
    return Some((s, e, ne))
  }
  let d = next.focus
  if s == e && delta < 0 && d >= 0 && d - delta <= p.length() {
    let oe = d - delta
    if same_units(p, 0, n, 0, d) && same_units(p, oe, n, d, p.length() - oe) {
      return Some((d, oe, d))
    }
  }
  None
}

///|
/// The committed source of `buffer`: while a code field's composition runs,
/// the text it started from, else the committed text. Read it with
/// `buffer.display()` to track it.
pub fn SceneDriver::committed_source(
  self : SceneDriver,
  buffer : TextBuffer,
) -> String {
  if buffer.is_composing() &&
    self.code is Some(h) &&
    code_base(h.bases, buffer) is Some(i) {
    h.bases[i].2.text
  } else {
    buffer.text()
  }
}

///|
/// The laid-out paragraph of the focused field `id` showing `buffer`, for an
/// edit that moves by visual lines: `f` runs with it and says whether anything
/// changed. Input runs with the write gate open, so a stale layout is redone
/// here for the live nodes only; the next frame still owns overlays, encoding
/// and publishing. A font epoch that moves meanwhile consumes the key without
/// an edit, as a line selector does.
fn SceneDriver::with_code_shape(
  self : SceneDriver,
  id : @engine.StableId,
  buffer : TextBuffer,
  f : (&@engine.TextLayoutPort, @engine.ShapedParagraph, Float) -> Unit,
) -> Unit {
  guard self.input_shaper is Some(shaper) else { return }
  if self.graph.pending_effects() > 0 {
    self.graph.flush() |> ignore
  }
  guard self.scene.is_valid(id) && self.input_focus() == id else { return }
  let text = buffer.state.text
  let epoch = shaper.font_epoch()
  let mut laid_out = self.scene.laid_out_text_shape(id, text, epoch)
  if self.scene.needs_layout() || laid_out is None {
    if !self.scene.needs_layout() {
      self.scene.mark_dirty(@engine.dirty_layout)
    }
    self.scene.mark_dirty(@engine.dirty_paint)
    if !self.layout_for_input(shaper) {
      return
    }
    laid_out = self.scene.laid_out_text_shape(id, text, epoch)
  }
  if laid_out is Some((shape, size)) {
    f(shaper, shape, size)
  }
}

///|
/// `Tab` (`dedent` false) or `Shift+Tab` on the focused code field.
fn SceneDriver::code_indent(
  self : SceneDriver,
  cf : CodeField,
  dedent : Bool,
) -> Unit {
  let b = cf.buffer
  let st = b.state
  let (s, e) = st.selection_range()
  let edit = if dedent { st.apply_dedent() } else { Some(st.apply_indent()) }
  guard edit is Some((next, range)) else { return }
  // Indentation is typed text: the field's policy admits the tab and the
  // length, as it would for the key itself, or nothing changes.
  if !dedent {
    let limit = b.filter.max_utf16_len.max(utf16_len(st.text))
    guard b.filter.admits('\t') && utf16_len(next.text) <= limit else { return }
  }
  let h = self.code_hook()
  h.intent.val = Some(
    if s != e {
      Replace
    } else if dedent {
      Delete
    } else {
      Insert
    },
  )
  h.bounds.val = Some(range)
  self.edit_field(Plain(b, cf.key), _ => b.install(next)) |> ignore
}

///|
/// `PageUp` (`dir < 0`) or `PageDown` on the focused code field, by the
/// field's own height, extending the selection when `expand`.
fn SceneDriver::code_page(
  self : SceneDriver,
  cf : CodeField,
  dir : Int32,
  expand : Bool,
) -> Unit {
  let b = cf.buffer
  self.with_code_shape(cf.id, b, (shaper, shape, size) => {
    let vh = match self.scene.abs_rect(cf.box) {
      Some(r) if r.h > 0.0 => if r.h > self.vh { self.vh } else { r.h }
      _ => self.vh
    }
    self.edit_field(Plain(b, cf.key), _ => {
      b.install_step(
        b.state.apply_page_move(dir, vh, expand, shaper, Some(shape), size),
        true,
      )
      true
    })
    |> ignore
  })
}

///|
/// The UTF-16 offset of the glyph under viewport `(x, y)` in field `id`, drawn at `at`, by
/// the accepted frame's geometry and only while it still names the shown text
/// (rule L3); the nearest caret offset when the port cannot tell glyphs apart.
fn SceneDriver::code_glyph_offset(
  self : SceneDriver,
  id : @engine.StableId,
  at : @engine.NodeMap,
  x : Float,
  y : Float,
) -> Int32? {
  guard self.text_pointer_offset(id, at, x, y) is Some((off, _)) else {
    return None
  }
  guard self.publish is Some(p) &&
    (p.text_geom)(id) is Some(g) &&
    self.input_shaper is Some(shaper) else {
    return Some(off)
  }
  let (x, y) = at.unmap_point(x, y)
  match
    @engine.hit_test_glyph_visual_text(
      shaper,
      g.text,
      g.shape,
      g.font_size,
      x,
      y,
    ) {
    Some(glyph) => Some(glyph)
    None => Some(off)
  }
}

///|
/// The word (`unit` 1) or hard paragraph (`unit` 2) at `offset`.
fn code_unit_range(
  text : String,
  unit : Int32,
  offset : Int32,
) -> (Int32, Int32) {
  if unit == 1 {
    let (a, b) = @engine.word_range_at(text, offset)
    (character_start(text, a), character_end(text, b))
  } else {
    @engine.paragraph_range_at(text, offset)
  }
}

///|
/// A primary press on code field `cf` at `(x, y)`, after focus settled. One
/// click places the caret as a plain field does (committing a composition the
/// press is outside of first); a second and a third within the double-click
/// interval, 4 pt of the last and the same IME session select the word and
/// the hard paragraph under the pointer. Shift extends the selection. A
/// composition, a change of session (focus, window blur) or a press that
/// positions nothing resets the count.
fn SceneDriver::code_press(
  self : SceneDriver,
  cf : CodeField,
  x : Float,
  y : Float,
) -> Unit {
  cf.press = None
  cf.unit = 0
  let (ns, mods) = match self.pointer {
    Some({ drag: Some(ds), .. }) => (ds.down_ns, ds.down_mods)
    _ => (0UL, 0U)
  }
  let b = cf.buffer
  // A press in the gutter or the padding focuses the field too.
  if self.input_focus() != cf.id && self.layer_ok(cf.id) {
    self.focus_node(cf.id) |> ignore
  }
  guard self.input_focus() == cf.id else {
    cf.clicks = 0
    return
  }
  if cf.definition is Some(go) &&
    (mods & (@engine.mod_ctrl | @engine.mod_meta)) != 0U &&
    !b.is_composing() &&
    self.scene.accepted_text(cf.id) is Some(at) &&
    self.code_glyph_offset(cf.id, at, x, y) is Some(offset) {
    go(offset)
    return
  }
  let columns = (mods & @engine.mod_alt) != 0U &&
    cf.commands is Some({ column: Some(_), .. })
  if !columns && (mods & @engine.mod_shift) != 0U && !b.is_composing() {
    cf.clicks = 0
    guard self.text_drag(cf.id, b.state.text) is Some(ts) &&
      self.text_pointer_offset(cf.id, ts.at, x, y) is Some((off, aff)) else {
      return
    }
    self.edit_field(Plain(b, cf.key), _ => {
      b.apply_pointer_caret(off, aff, extend_selection=true)
    })
    |> ignore
    cf.anchor = (b.state.anchor, b.state.anchor)
    cf.press = Some(ts)
    return
  }
  let composing = b.is_composing()
  guard self.press_text_field(cf.id, x, y) is Some(ts) else {
    cf.clicks = 0
    return
  }
  cf.press = Some(ts)
  if composing || b.is_composing() {
    cf.clicks = 0
    cf.anchor = (b.state.focus, b.state.focus)
    return
  }
  if columns {
    cf.clicks = 0
    cf.unit = 3
    cf.anchor = (b.state.focus, b.state.focus)
    return
  }
  let dx = x - cf.click_x
  let dy = y - cf.click_y
  let again = cf.clicks > 0 &&
    self.presses == cf.press_no + 1U &&
    ns > 0UL &&
    cf.click_ns > 0UL &&
    ns >= cf.click_ns &&
    ns - cf.click_ns <= self.double_click_ns &&
    cf.click_session == self.ime_session &&
    dx.abs() <= 4.0 &&
    dy.abs() <= 4.0
  let count = if again && cf.clicks < 3 { cf.clicks + 1 } else { 1 }
  cf.clicks = count
  cf.press_no = self.presses
  cf.click_ns = ns
  cf.click_x = x
  cf.click_y = y
  cf.click_session = self.ime_session
  if count == 1 {
    cf.anchor = (b.state.focus, b.state.focus)
    return
  }
  guard self.code_glyph_offset(cf.id, ts.at, x, y) is Some(at) else { return }
  let range = code_unit_range(ts.text, count - 1, at)
  cf.unit = count - 1
  cf.anchor = range
  self.edit_field(Plain(b, cf.key), _ => {
    b.install(b.state.apply_pointer_range(range, range))
  })
  |> ignore
}

///|
/// A drag of the press on `cf` at `(x, y)`: extends from the press by its
/// unit, while the field keeps focus and shows the text the press saw (rule
/// L3).
fn SceneDriver::code_drag(
  self : SceneDriver,
  cf : CodeField,
  x : Float,
  y : Float,
) -> Unit {
  let b = cf.buffer
  guard cf.press is Some(ts) &&
    b.state.text == ts.text &&
    self.input_focus() == cf.id else {
    cf.press = None
    return
  }
  if cf.unit == 3 && !b.is_composing() {
    if cf.commands is Some({ column: Some(select), .. }) &&
      self.text_pointer_offset(cf.id, self.text_drag_at(ts), x, y)
      is Some((off, _)) {
      self.invoke_app(() => select(cf.anchor.0, off))
    }
    return
  }
  if cf.unit == 0 || b.is_composing() {
    self.extend_text_selection(ts, x, y)
    return
  }
  guard self.code_glyph_offset(cf.id, self.text_drag_at(ts), x, y) is Some(at) else {
    return
  }
  let range = code_unit_range(ts.text, cf.unit, at)
  self.edit_field(Plain(b, cf.key), _ => {
    b.install(b.state.apply_pointer_range(cf.anchor, range))
  })
  |> ignore
}

///|
/// The double-click interval of code fields and selectable text, in
/// nanoseconds of the host's pointer event time (`push_pointer(now_ns~)`).
/// Presses without a time never count as repeated clicks.
pub fn SceneDriver::set_double_click_interval_ns(
  self : SceneDriver,
  interval : UInt64,
) -> Unit {
  self.double_click_ns = interval
}

///|
/// Mounts a code field under `parent` showing `buffer`, which must be
/// multiline: a scrolling box holding the editable text, and with
/// `line_numbers` a line-number gutter before it, in the colour it reads
/// reactively, whose numbers sit on the first visual line of every hard line,
/// wrapped or not. The text node is the
/// field: it takes focus, the IME, clipboard and AX like `mount_text_field`. A
/// press anywhere in the box focuses it. Returns `(box, field)`.
///
/// - `code` styles ranges of the text, read reactively, such as syntax colours.
///   The face is `style`'s: give it the `Mono` family for code;
/// - `tab_inserts` makes `Tab` indent and `Shift+Tab` dedent the touched lines;
///   `Ctrl+Tab` and `Ctrl+Shift+Tab` still leave the field;
/// - `PageUp` and `PageDown` move by the field's height, with Shift extending;
/// - two and three clicks select a word and a line, and a drag extends by it;
/// - `on_edit_op` hears every committed change as one `EditOp`, a whole
///   composition as one `ImeCommit` (rule L), after the edit is in the buffer;
/// - `keys` adds chord bindings on the field, such as undo.
///
/// Refused while a frame is in flight, for a single-line buffer, a dead parent
/// or one of another scene.
pub fn SceneDriver::mount_code_field(
  self : SceneDriver,
  scope : Scope,
  parent : NodeHandle,
  key : UInt64,
  buffer : TextBuffer,
  style~ : @engine.TextStyle = @engine.TextStyle::default(),
  layout~ : @engine.LayoutStyle = @engine.LayoutStyle::default(),
  paint? : @engine.PaintStyle,
  code? : () -> Array[@engine.TextRun],
  line_numbers? : () -> @nb.Color,
  tab_inserts~ : Bool = false,
  on_edit_op? : (@engine.EditOp) -> Unit,
  keys? : () -> Array[(UInt32, () -> Unit)],
) -> (NodeHandle, NodeHandle)? {
  guard !self.graph.is_write_gate_closed() && buffer.is_multiline() else {
    return None
  }
  guard physical_equal(parent.scene(), self.scene) && parent.is_alive() else {
    return None
  }
  let sc = scope.child()
  let outer = NodeHandle::box(
    sc,
    self.scene,
    key,
    layout={
      ..layout,
      direction: Column,
      align_items: Stretch,
      overflow: Clip,
    },
    paint?,
  )
  let size = style.font_size_pt
  let numbers = () => {
    let shown = buffer.display()
    let mut line = 1
    let out = StringBuilder()
    out.write_char('1')
    for i in 0..<shown.length() {
      if shown[i] == 0x0A {
        line += 1
        out.write_char('\n')
        out.write_string(line.to_string())
      }
    }
    out.to_string()
  }
  let gutter_w = (n : String) => {
    let mut digits = 1
    let mut i = n.length() - 1
    while i > 0 && n[i - 1] != 0x0A {
      digits += 1
      i -= 1
    }
    size * Float::from_int(digits) + 12.0
  }
  let text_layout : @engine.LayoutStyle = {
    ..@engine.LayoutStyle::default(),
    flex_shrink: 0.0,
  }
  if line_numbers is Some(color) {
    let mono = @engine.TextStyle::default().with_family(Mono)
    let gutter_style = () => {
      ..mono,
      font_size_pt: size,
      color: color(),
      wrap: false,
    }
    let gutter = NodeHandle::text(
      sc,
      self.scene,
      0UL,
      self.graph.untrack(numbers),
      style=self.graph.untrack(gutter_style),
    )
    let gutter_id = gutter.id()
    sc.effect(() => {
      let style = gutter_style()
      if self.scene.is_valid(gutter_id) {
        self.scene.set_text_style(gutter_id, style) |> ignore
      }
    })
    gutter.bind_text(numbers)
    gutter.bind_layout(() => {
      ..@engine.LayoutStyle::default()
      .with_w(Pt(gutter_w(numbers())))
      .with_h(Pt(0.0)),
      flex_shrink: 0.0,
    })
    self.scene.set_control_flags(gutter.id(), @engine.ctrl_text_line_numbers)
    |> ignore
    outer.append(gutter) |> ignore
    self.set_ax_hidden(gutter, true) |> ignore
  }
  let text = NodeHandle::text(
    sc,
    self.scene,
    0UL,
    self.graph.untrack(() => buffer.display()),
    style={ ..style, wrap: true, },
    layout=text_layout,
  )
  text.bind_text(() => buffer.display())
  if line_numbers is Some(_) {
    text.bind_layout(() => { ..text_layout, pad_l: gutter_w(numbers()), })
  }
  if code is Some(runs) {
    text.bind_text_runs(runs)
  }
  guard self.adopt_field(outer, text, Plain(buffer, key)) is Some(_) &&
    parent.append(outer) else {
    sc.dispose()
    return None
  }
  // The box scrolls and reveals the caret; the text inside it grows instead,
  // so it keeps no clip of its own for the wheel to stop at.
  text.clip_locked = false
  self.scene.set_text_target(outer.id(), text.id()) |> ignore
  let hook = self.code_hook()
  let cf : CodeField = {
    id: text.id(),
    box: outer.id(),
    key,
    buffer,
    on_op: on_edit_op,
    tab_inserts,
    commands: None,
    hover_code: None,
    definition: None,
    decorated: false,
    reveal: false,
    shown: (0U, -1, -1),
    clicks: 0,
    click_ns: 0UL,
    click_x: 0.0,
    click_y: 0.0,
    click_session: 0U,
    press_no: 0U,
    unit: 0,
    anchor: (0, 0),
    press: None,
  }
  hook.fields.push(cf)
  // A reveal asked for before the buffer was shown happens in the first frame.
  match hook.pending.search_by(b => physical_equal(b, buffer)) {
    Some(i) => {
      hook.pending.remove(i) |> ignore
      cf.reveal = true
    }
    None => ()
  }
  sc.on_cleanup(() => {
    match hook.fields.search_by(f => physical_equal(f, cf)) {
      Some(i) => hook.fields.remove(i) |> ignore
      None => ()
    }
  })
  self.set_ax_role(text, Some(TextArea)) |> ignore
  self.on_drag(outer, ev => {
    // Text is hit in window points, like a press in any field.
    match ev.phase {
      Down => self.code_press(cf, ev.window_x, ev.window_y)
      Move | Up => self.code_drag(cf, ev.window_x, ev.window_y)
      Cancel => {
        cf.press = None
        cf.clicks = 0
      }
    }
  })
  |> ignore
  // A selection drag lives only while the field keeps the focus and may take
  // text (rule L3): the settle that takes either away ends it.
  self.guard_drag(outer, () => {
    cf.press is None ||
    (self.window_text_focus() == cf.id && self.pointer_ok(cf.id))
  })
  let pg_up = @engine.chord_key(0U, @engine.vk_page_up)
  let pg_down = @engine.chord_key(0U, @engine.vk_page_down)
  let shift = @engine.mod_shift
  let sel_up = @engine.chord_key(shift, @engine.vk_page_up)
  let sel_down = @engine.chord_key(shift, @engine.vk_page_down)
  self.on_keys(
    text,
    () => {
      let out : Array[(UInt32, () -> Unit)] = []
      // A composing field leaves every one of these to traversal, which commits first.
      if !buffer.is_composing() {
        out.push((pg_up, () => self.code_page(cf, -1, false)))
        out.push((pg_down, () => self.code_page(cf, 1, false)))
        out.push((sel_up, () => self.code_page(cf, -1, true)))
        out.push((sel_down, () => self.code_page(cf, 1, true)))
      }
      if keys is Some(more) {
        out.append(more())
      }
      out
    },
    repeat=_ => true,
  )
  |> ignore
  Some((outer, text))
}

///|
/// Scrolls the selection of every code field showing `buffer` into view once,
/// in the next frame, after its layout and once focus settled, whether or not
/// the field has focus; later scrolling is the user's. A buffer no code field
/// shows yet keeps the request for the first one that mounts it. Refused while
/// it composes.
pub fn SceneDriver::reveal_selection(
  self : SceneDriver,
  buffer : TextBuffer,
) -> Bool {
  guard !buffer.is_composing() else { return false }
  let h = self.code_hook()
  let mut shown = false
  for cf in h.fields {
    if physical_equal(cf.buffer, buffer) {
      cf.reveal = true
      shown = true
    }
  }
  if shown {
    self.scene.mark_dirty(@engine.dirty_paint)
  } else if h.pending.search_by(b => physical_equal(b, buffer)) is None {
    h.pending.push(buffer)
  }
  true
}

///|
/// Replaces the whole edit state of `buffer`, selection included — an undo,
/// a redo, a found match — as an edit of the program, not of the user: no
/// `EditOp` and no `TextEdited` follow. A composition over the old text is
/// discarded on the host first. The draft turns dirty when the committed text
/// changes. Refused while a frame is in flight.
pub fn SceneDriver::set_edit_state(
  self : SceneDriver,
  buffer : TextBuffer,
  state : @engine.TextEditState,
) -> Bool {
  guard !self.graph.is_write_gate_closed() else { return false }
  self.invalidate_composition(buffer)
  let next = state.normalized()
  buffer.install(
    if next.has_marked() {
      next.apply_discard_marked()
    } else {
      next
    },
  )
}

///|
/// Bind one reactive annotation source to the inner field returned by
/// `mount_code_field`. Keeping this opt-in lets plain code fields link without
/// the decoration renderer. At most 1024 visible entries are drawn, none during IME.
/// The optional hover callback receives a glyph offset from the accepted
/// text geometry or None on exit or press.
pub fn SceneDriver::bind_code_decorations(
  self : SceneDriver,
  field : NodeHandle,
  read : () -> Array[@engine.CodeDecoration],
  on_hover? : (Int32?) -> Unit,
  definition? : (Int32) -> Unit,
) -> Bool {
  guard !self.graph.is_write_gate_closed() &&
    field.is_alive() &&
    physical_equal(field.scene(), self.scene) &&
    self.code is Some(hook) &&
    hook.fields.search_by(item => item.id == field.id()) is Some(index) else {
    return false
  }
  let cf = hook.fields[index]
  guard !cf.decorated else { return false }
  cf.decorated = true
  cf.definition = definition
  let buffer = cf.buffer
  let sc = field.scope()
  let items : Ref[Array[@engine.CodeDecoration]] = Ref([])
  if on_hover is Some(notify) {
    cf.hover_code = Some((x, y, moving) => {
      let offset = if moving &&
        !buffer.is_composing() &&
        self.focus_target(self.hit_accepted(x, y, false)) == cf.id &&
        self.layer_ok(cf.id) &&
        self.scene.accepted_text(cf.id) is Some(at) {
        self.code_glyph_offset(cf.id, at, x, y)
      } else {
        None
      }
      notify(offset)
    })
  }
  sc.effect(() => {
    let _ = buffer.display()
    if buffer.is_composing() {
      items.val = []
    } else {
      items.val = read()
    }
    self.scene.mark_dirty(@engine.dirty_paint)
  })
  let paint = (shaper : &@engine.TextLayoutPort) => {
    if !items.val.is_empty() && !buffer.is_composing() {
      self.scene.apply_code_decorations(
        cf.id,
        items.val,
        self.vw,
        self.vh,
        shaper,
      )
    }
  }
  self.add_painter(sc, paint)
  sc.on_cleanup(() => cf.hover_code = None)
  true
}

///|
/// Runs `paint` in every staged frame until `sc` goes.
fn SceneDriver::add_painter(
  self : SceneDriver,
  sc : Scope,
  paint : (&@engine.TextLayoutPort) -> Unit,
) -> Unit {
  let painters = match self.painters {
    Some(painters) => painters
    None => {
      let painters = []
      self.painters = Some(painters)
      painters
    }
  }
  painters.push(paint)
  sc.on_cleanup(() => {
    if painters.search_by(p => physical_equal(p, paint)) is Some(i) {
      painters.remove(i) |> ignore
    }
    if painters.is_empty() {
      self.painters = None
    }
  })
}

///|
priv struct CodeCommands {
  column : ((Int32, Int32) -> Unit)?
  handle : (UInt32) -> Bool
  copy : () -> String?
  same : ((Int32, Int32)) -> Unit
}

///|
/// A multi-selection editor needs the selector before the field transforms
/// its primary selection. Return false to use the field's single-caret path.
/// `same` reports a successful replacement with identical text (no EditOp).
pub fn SceneDriver::bind_code_commands(
  self : SceneDriver,
  field : NodeHandle,
  handle~ : (UInt32) -> Bool,
  copy~ : () -> String?,
  same~ : ((Int32, Int32)) -> Unit,
  column? : (Int32, Int32) -> Unit,
) -> Bool {
  guard field.is_alive() &&
    physical_equal(field.scene(), self.scene) &&
    self.code is Some(hook) &&
    hook.fields.search_by(cf => cf.id == field.id()) is Some(i) else {
    return false
  }
  hook.fields[i].commands = Some({ handle, copy, same, column, })
  true
}
