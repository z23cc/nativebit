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
  /// The state a composition started from, and its IME session: the one
  /// `ImeCommit` that ends it spans from here (rule L).
  mut base : (UInt32, @engine.TextEditState)?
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
  /// `0` caret, `1` word, `2` paragraph: what a drag of this press extends by.
  mut unit : Int32
  mut anchor : (Int32, Int32)
  /// The text the press positioned in; a drag extends only while it is shown.
  mut press_text : String?
}

///|
priv struct CodeHook {
  fields : Array[CodeField]
  /// What the next edit is, when its effect does not say: a paste, a cut or
  /// an AX value.
  intent : Ref[@engine.EditOpKind?]
  double_click_ns : Ref[UInt64]
  edit : (FieldRef, (FieldRef) -> Bool) -> Bool
  /// Runs after the frame's layout: the reveals asked for since the last one.
  stage : () -> Unit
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
fn CodeHook::find(self : CodeHook, buffer : TextBuffer) -> CodeField? {
  for cf in self.fields {
    if physical_equal(cf.buffer, buffer) {
      return Some(cf)
    }
  }
  None
}

///|
fn SceneDriver::make_code_hook(self : SceneDriver) -> CodeHook {
  let fields : Array[CodeField] = []
  let intent : Ref[@engine.EditOpKind?] = Ref(None)
  let find = (b : TextBuffer) => {
    for cf in fields {
      if physical_equal(cf.buffer, b) {
        return Some(cf)
      }
    }
    None
  }
  {
    fields,
    intent,
    double_click_ns: Ref(500_000_000UL),
    edit: (field, f) => {
      let kind = intent.val
      intent.val = None
      guard field is Plain(b, _) && find(b) is Some(cf) else {
        return self.apply_edit(field, f)
      }
      let prev = b.state
      let session = self.ime_session
      // The record is of the edit itself: what the app's effects do to the
      // value when the edit settles is its own write, as in Elm's `update`.
      let mut next = prev
      let handled = self.apply_edit(field, fld => {
        let applied = f(fld)
        next = b.state
        applied
      })
      self.code_edited(cf, prev, next, session, kind)
      handled
    },
    stage: () => {
      guard self.input_shaper is Some(shaper) else { return }
      let focus = self.window_text_focus()
      let mut revealed = false
      for cf in fields {
        let b = cf.buffer
        // An edit of the focused field shows its caret once, as a plain field's own scroll does.
        let rev = (self.ime_session, b.version.peek(), b.state.focus)
        let edited = focus == cf.id && rev != cf.shown
        if focus == cf.id {
          cf.shown = rev
        }
        let asked = cf.reveal && !b.is_composing()
        cf.reveal = false
        if (edited || asked) && self.scene.is_valid(cf.box) {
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
          |> ignore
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
/// The history record of one edit of `cf`, from `prev`, as Elm's
/// `commit_text_edit` makes it: nothing while a composition runs, one
/// `ImeCommit` (or `AxSetValue`) from the state the composition started from
/// when it ends, else the change itself. Without a stated kind, an edit is an
/// `Insert`, a `Delete` or a `Replace` by what it did, which is also what a
/// filter that altered the text leaves it.
fn SceneDriver::code_edited(
  self : SceneDriver,
  cf : CodeField,
  prev : @engine.TextEditState,
  next : @engine.TextEditState,
  session : UInt32,
  kind : @engine.EditOpKind?,
) -> Unit {
  let was = prev.has_marked()
  let now = next.has_marked()
  if !was && now {
    cf.base = Some((session, prev))
    return
  }
  let op = if was && !now {
    let base = match cf.base {
      Some((s, st)) if s == session => st
      _ => prev
    }
    cf.base = None
    @engine.EditOp::from_diff(
      if kind is Some(AxSetValue) {
        AxSetValue
      } else {
        ImeCommit
      },
      base.text,
      (base.anchor, base.focus),
      next.text,
      (next.anchor, next.focus),
    )
  } else if !was && !now {
    match
      @engine.EditOp::from_diff(
        Replace,
        prev.text,
        (prev.anchor, prev.focus),
        next.text,
        (next.anchor, next.focus),
      ) {
      Some(op) => {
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
        Some({ ..op, kind: k, })
      }
      None => None
    }
  } else {
    None
  }
  if op is Some(op) && cf.on_op is Some(heard) {
    self.invoke_app(() => heard(op))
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
    self.run_layout(shaper)
    if shaper.font_epoch() != epoch {
      self.scene.mark_dirty(@engine.dirty_layout)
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
  self.edit_field(Plain(b, cf.key), _ => {
    let next = if dedent {
      match b.state.apply_dedent() {
        Some((st, _)) => st
        None => return false
      }
    } else {
      b.state.apply_indent().0
    }
    b.install(next)
  })
  |> ignore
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
      b.install(
        b.state.apply_page_move(dir, vh, expand, shaper, Some(shape), size),
      )
    })
    |> ignore
  })
}

///|
/// The UTF-16 offset of the glyph under viewport `(x, y)` in field `id`, by
/// the accepted frame's geometry and only while it still names the shown text
/// (rule L3); the nearest caret offset when the port cannot tell glyphs apart.
fn SceneDriver::code_glyph_offset(
  self : SceneDriver,
  id : @engine.StableId,
  x : Float,
  y : Float,
) -> Int32? {
  guard self.text_pointer_offset(id, x, y) is Some((off, _)) else {
    return None
  }
  guard self.publish is Some(p) &&
    (p.text_geom)(id) is Some(g) &&
    self.input_shaper is Some(shaper) &&
    self.scene.accepted_text_origin(id) is Some((ox, oy)) else {
    return Some(off)
  }
  match
    @engine.hit_test_glyph_visual_text(
      shaper,
      g.text,
      g.shape,
      g.font_size,
      x - ox,
      y - oy,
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
    @engine.word_range_at(text, offset)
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
  cf.press_text = None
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
  if (mods & @engine.mod_shift) != 0U && !b.is_composing() {
    cf.clicks = 0
    guard self.text_pointer_offset(cf.id, x, y) is Some((off, aff)) else {
      return
    }
    self.edit_field(Plain(b, cf.key), _ => {
      b.apply_pointer_caret(off, aff, extend_selection=true)
    })
    |> ignore
    cf.anchor = (b.state.anchor, b.state.anchor)
    cf.press_text = Some(b.state.text)
    return
  }
  let composing = b.is_composing()
  guard self.press_text_field(cf.id, x, y) is Some(ts) else {
    cf.clicks = 0
    return
  }
  cf.press_text = Some(ts.text)
  if composing || b.is_composing() {
    cf.clicks = 0
    cf.anchor = (b.state.focus, b.state.focus)
    return
  }
  let dx = x - cf.click_x
  let dy = y - cf.click_y
  let again = cf.clicks > 0 &&
    ns > 0UL &&
    cf.click_ns > 0UL &&
    ns >= cf.click_ns &&
    ns - cf.click_ns <= self.code_hook().double_click_ns.val &&
    cf.click_session == self.ime_session &&
    dx.abs() <= 4.0 &&
    dy.abs() <= 4.0
  let count = if again && cf.clicks < 3 { cf.clicks + 1 } else { 1 }
  cf.clicks = count
  cf.click_ns = ns
  cf.click_x = x
  cf.click_y = y
  cf.click_session = self.ime_session
  if count == 1 {
    cf.anchor = (b.state.focus, b.state.focus)
    return
  }
  guard self.code_glyph_offset(cf.id, x, y) is Some(at) else { return }
  let range = code_unit_range(ts.text, count - 1, at)
  cf.unit = count - 1
  cf.anchor = range
  self.edit_field(Plain(b, cf.key), _ => {
    b.install(b.state.apply_pointer_range(range, range))
  })
  |> ignore
  cf.press_text = Some(b.state.text)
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
  guard cf.press_text is Some(text) &&
    b.state.text == text &&
    self.input_focus() == cf.id else {
    cf.press_text = None
    return
  }
  if cf.unit == 0 || b.is_composing() {
    self.extend_text_selection({ id: cf.id, text, }, x, y)
    return
  }
  guard self.code_glyph_offset(cf.id, x, y) is Some(at) else { return }
  let range = code_unit_range(text, cf.unit, at)
  self.edit_field(Plain(b, cf.key), _ => {
    b.install(b.state.apply_pointer_range(cf.anchor, range))
  })
  |> ignore
}

///|
/// The double-click interval of code fields, in nanoseconds of the host's
/// pointer event time (`push_pointer(now_ns~)`). Presses without a time never
/// count as repeated clicks.
pub fn SceneDriver::set_double_click_interval_ns(
  self : SceneDriver,
  interval : UInt64,
) -> Unit {
  self.code_hook().double_click_ns.val = interval
}

///|
/// Mounts a code field under `parent` showing `buffer`, which must be
/// multiline: a scrolling box holding the editable text, and with
/// `line_numbers` a line-number gutter before it whose numbers sit on the
/// first visual line of every hard line, wrapped or not. The text node is the
/// field: it takes focus, the IME, clipboard and AX like `mount_text_field`. A
/// press anywhere in the box focuses it. Returns `(box, field)`.
///
/// - `code` colours the text with UTF-16 spans read reactively; `None` shapes
///   it as plain text;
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
  code? : () -> Array[@engine.TextSpan],
  line_numbers? : @nb.Color,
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
    let gutter = NodeHandle::text(
      sc,
      self.scene,
      0UL,
      self.graph.untrack(numbers),
      style={ font_size_pt: size, color, wrap: false, },
    )
    gutter.bind_text(numbers)
    gutter.bind_code_spans(() => Some([]))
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
  match code {
    Some(spans) => text.bind_code_spans(() => Some(spans()))
    None => ()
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
    base: None,
    reveal: false,
    shown: (0U, -1, -1),
    clicks: 0,
    click_ns: 0UL,
    click_x: 0.0,
    click_y: 0.0,
    click_session: 0U,
    unit: 0,
    anchor: (0, 0),
    press_text: None,
  }
  hook.fields.push(cf)
  sc.on_cleanup(() => {
    match hook.fields.search_by(f => physical_equal(f, cf)) {
      Some(i) => hook.fields.remove(i) |> ignore
      None => ()
    }
  })
  self.set_ax_role(text, Some(TextArea)) |> ignore
  self.on_drag(outer, ev => {
    match ev.phase {
      Down => self.code_press(cf, ev.x, ev.y)
      Move | Up => self.code_drag(cf, ev.x, ev.y)
      Cancel => cf.press_text = None
    }
  })
  |> ignore
  // `chord_key` refuses Tab, which keymaps may not bind; a field's own keys may.
  let tab = @engine.normalize_chord(@engine.vk_tab, 0U, "")
  let backtab = @engine.normalize_chord(@engine.vk_tab, @engine.mod_shift, "")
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
        if tab_inserts {
          out.push((tab, () => self.code_indent(cf, false)))
          out.push((backtab, () => self.code_indent(cf, true)))
        }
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
/// Scrolls the selection of the code field showing `buffer` into view once,
/// after the next frame's layout, whether or not the field has focus; later
/// scrolling is the user's. Refused while it composes, and for a buffer no code
/// field shows.
pub fn SceneDriver::reveal_selection(
  self : SceneDriver,
  buffer : TextBuffer,
) -> Bool {
  guard self.code is Some(h) &&
    h.find(buffer) is Some(cf) &&
    !buffer.is_composing() else {
    return false
  }
  cf.reveal = true
  self.scene.mark_dirty(@engine.dirty_paint)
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
