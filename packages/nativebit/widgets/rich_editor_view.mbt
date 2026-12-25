///|
/// What a key does in an editor.
#derive(Eq, Debug)
pub(all) enum RichAction {
  Run(@richdoc.Command)
  Undo
  Redo
  /// Opens the link at the caret, as a click does (`on_link` of `Ui::rich_editor`).
  OpenLink
  /// Opens or closes the details that the caret is in.
  TurnDetails
}

///|
/// What shows an editor, and what its keys work on.
priv struct RichView {
  on_link : ((@richdoc.Link) -> Unit)?
  editor : RichEditor
  field : @signal.NodeHandle
  rows : RichRows
  places : @signal.DocView
  keys : Map[UInt32, RichAction]
  /// What stands on the text for layers to go by, see `Ui::rich_spot`.
  spots : @signal.NodeHandle
  /// Asked for what a key does before the editor is, see `RichView::chord`.
  hooks : Array[(@signal.KeyInput) -> (() -> Unit)?]
  /// The characters that open a list, see `Ui::rich_menu`.
  marks : Array[Char]
}

///|
/// The keys that `Ui::rich_editor` has unless it is given others: for each chord of
/// `@engine.chord_char` or `@engine.chord_key` what it does. `primary` is Command on macOS and
/// Control elsewhere (`SceneDriver::primary_mod`).
///
/// The keys that move the caret, select, delete, break lines and use the clipboard are not among
/// them. Every platform has its own for those.
pub fn rich_keys(primary : UInt32) -> Array[(UInt32, RichAction)] {
  let shift = primary | @engine.mod_shift
  let alt = primary | @engine.mod_alt
  let out : Array[(UInt32, RichAction)] = []
  let add = (mods : UInt32, key : Char, action : RichAction) => {
    out.push((@engine.chord_char(mods, key), action))
  }
  add(primary, 'z', Undo)
  add(shift, 'z', Redo)
  if primary == @engine.mod_ctrl {
    add(primary, 'y', Redo)
  }
  add(primary, 'b', Run(Toggle(Bold)))
  add(primary, 'i', Run(Toggle(Italic)))
  add(primary, 'u', Run(Toggle(Underline)))
  add(primary, 'e', Run(Toggle(Code)))
  add(shift, 's', Run(Toggle(Strike)))
  add(alt, '0', Run(SetKind(Paragraph)))
  add(alt, '1', Run(SetKind(Heading(H1))))
  add(alt, '2', Run(SetKind(Heading(H2))))
  add(alt, '3', Run(SetKind(Heading(H3))))
  // A host may say what Shift makes of a digit.
  for
    keys in (
      [('7', '&', Ordered), ('8', '*', Bullet), ('9', '(', Task)] :
      Array[(Char, Char, @richdoc.ListKind)]) {
    add(shift, keys.0, Run(ToggleList(keys.2)))
    add(shift, keys.1, Run(ToggleList(keys.2)))
  }
  let alt_shift = @engine.mod_alt | @engine.mod_shift
  out.push((@engine.chord_key(alt_shift, @engine.vk_up), Run(MoveUp)))
  out.push((@engine.chord_key(alt_shift, @engine.vk_down), Run(MoveDown)))
  out.push((@engine.chord_key(@engine.mod_alt, @engine.vk_return), OpenLink))
  out.push((@engine.chord_key(primary, @engine.vk_return), TurnDetails))
  out
}

///|
/// How high the frame of `Ui::rich_editor` is around that many lines of plain text, for its `height`
/// and `max_height`.
pub fn rich_lines(lines : Int32, padding~ : Float = 16.0) -> Float {
  // With the border.
  Float::from_int(lines) * text_size * 1.7 + 2.0 * padding + 2.0
}

///|
/// An editor in a frame that is `height` high and scrolls. It builds only the blocks near the
/// screen, so a document may have any number of them. It needs a window with a `SurfaceHost`, as
/// pictures do. An `editor` has one view at a time.
///
/// With `max_height` the frame grows with the document, from `height` up to that.
///
/// `label` names it for assistive technology. `placeholder` shows while the document is empty.
/// `image` gives the picture for one in the document. It is asked once for each `url` that the
/// document has and should only name the source: `ImageSource` does the loading. Where it gives none,
/// the alternative text stands for it. `highlight` colors code: ranges in order, over the text of the
/// block. `keys` says what else the keyboard does, before the platform makes anything of a key.
///
/// While `read_only` holds, the document can be selected and copied, but nothing done here changes
/// it: `can` and `run` of the `editor` refuse too. What was being composed stays as it was typed. The
/// edits of peers still come in.
///
/// `on_link` hears of a link that the user wants to open: with a click on its text, which takes
/// Command or Control as well while the document can be edited, or with `OpenLink`. The editor opens
/// nothing. The address is one that `@richdoc.Link::new` lets in, but whoever wrote the document or
/// the page it was pasted from chose it, and a relative one (`Link::is_absolute`) is for the app to
/// place.
///
/// Returns the node that has the focus. `RichEditor::on_edits` has every change that is made here.
/// `TextEdited(key)` comes for what is typed, pasted or done by a key, as in any field, and not for
/// a call of `run` or a task that is ticked. For text of an input method it comes when that is
/// settled, whatever settles it.
pub fn Ui::rich_editor(
  self : Ui,
  sc : @signal.Scope,
  parent : @signal.NodeHandle,
  key : UInt64,
  editor : RichEditor,
  height~ : () -> Float,
  max_height? : () -> Float,
  padding~ : Float = 16.0,
  label~ : String = "",
  placeholder~ : String = "",
  read_only~ : () -> Bool = () => false,
  image? : (@richdoc.Picture) -> @signal.ImageSource?,
  highlight? : (@markdown.CodeBlock, Palette) -> Array[@engine.TextRun],
  keys? : Array[(UInt32, RichAction)],
  on_link? : (@richdoc.Link) -> Unit,
) -> @signal.NodeHandle {
  let driver = self.driver
  let group = self.add_box(sc, parent, key)
  let content = sc.signal(0.0)
  let height = match max_height {
    Some(most) =>
      () => {
        // With the border above and below.
        let all = Float::from_double(content.get()) + 2.0
        height().max(all.min(most()))
      }
    None => height
  }
  group.bind_layout(() => {
    ..column_layout().with_h(Pt(height())),
    overflow: Clip,
  })
  driver.set_ax_role(group, Some(Group)) |> ignore
  let spots = self.add_box(sc, group, 0UL)
  driver.set_ax_hidden(spots, true) |> ignore
  // The field is behind the rows and not around them: on the Web it is one editable element, whose
  // text the rows in it would be.
  let field = self.surface(
    sc,
    group,
    key=part_key(key, 0x4649454CUL),
    paint=p => {
      ..@engine.PaintStyle::default(),
      bg: p.bg_elevated,
      border_color: p.border,
      radius: @nb.Corners::all(self.metrics.get().radius(Md)),
    },
    deltas=p => {
      [
        {
          mask: @engine.StateMask::focus_visible(),
          patch: @engine.patch().outline(2.0, p.focus_ring, offset_pt=-2.0),
        },
      ]
    },
  )
  field.bind_layout(() => {
    ..column_layout().with_h(Pt(height())),
    border_width: 1.0,
  })
  driver.set_ax_role(field, Some(TextArea)) |> ignore
  if label != "" {
    driver.set_ax_label(field, label) |> ignore
  }
  let focused = driver.watch_focus(field)
  let { layer, .. } = editor
  let has_tables = sc.memo(() => {
    editor.rev.get() |> ignore
    layer.spans.any(span => span.table is Some(_))
  })
  if sc.graph().untrack(read_only) && !layer.may_hide() {
    layer.are_closed = true
    editor.open_ends()
    layer.follow_all() |> ignore
  }
  let rows : RichRows = {
    ui: self,
    scope: sc,
    editor,
    padding,
    placeholder,
    image,
    highlight,
    focused,
    read_only,
    cells: Map([]),
    leaves: Map([]),
    boxes: Map([]),
    grids: Map([]),
    has_tables: () => has_tables.get(),
    sources: Map([]),
    over_link: () => false,
  }
  // The border stays in sight.
  let inside = () => (height() - 2.0).max(0.0)
  let front = self.add_box(sc, group, 0UL)
  front.bind_layout(() => {
    ..column_layout().with_h(Pt(inside())),
    margin_t: 1.0 - height(),
    margin_l: 1.0,
    margin_r: 1.0,
  })
  let list = @signal.mount_var_list(
    driver.surface_ext(),
    sc,
    front,
    part_key(key, 0x524F5753UL),
    viewport_h=sc.graph().untrack(inside).to_double(),
    () => {
      editor.log.get() |> ignore
      layer.row_at(editor.doc.count())
    },
    (sc, row, i) => rows.row(sc, row, i),
    edit_log=() => editor.log.get(),
    initial_est_pt=40.0,
    overscan_pt=400.0,
    row_key=i => layer.key(i),
  )
  list.keep_focus(driver)
  // The field is the one stop of Tab.
  self.scene().set_control_flags(list.node().id(), @engine.ctrl_virtual_list)
  |> ignore
  driver.set_ax_role(list.node(), Some(Group)) |> ignore
  driver.bind_cursor(list.node(), _ => Some(IBeam)) |> ignore
  let scroll = driver.watch_scroll(list.node())
  if max_height is Some(_) {
    sc.effect(() => content.set_if_changed(scroll.content().1) |> ignore)
  }
  self.scrollbar(sc, front, scroll) |> ignore
  let items = rows.items(i => scroll.variable_row(list, i))
  let places = driver.doc_view(
    group,
    field,
    list,
    items=() => items,
    selection=() => {
      let (anchor, focus) = editor.ends()
      (editor.shown_point(anchor), editor.shown_point(focus))
    },
    select=(anchor, focus) => {
      editor.select(editor.source_pos(anchor), editor.source_pos(focus))
      |> ignore
    },
    hold=(from, to) => {
      editor.held = (editor.source_pos(from), editor.source_pos(to))
    },
    held=() => {
      // As long as the selection starts from the place that was pressed, its anchor says where that
      // is: it keeps to the text selected. Over a table it is not in a cell.
      let anchor = editor.ends().0
      if editor.held.0 == editor.held.1 && anchor.text == editor.held.0.text {
        editor.held = (anchor, anchor)
      }
      let (from, to) = editor.held
      (editor.shown_point(from), editor.shown_point(to))
    },
    click_on=(point, mods) => {
      guard on_link is Some(open) &&
        (editor.is_locked() || (mods & driver.primary_mod()) != 0U) &&
        editor.link_at(point) is Some(link) else {
        return None
      }
      Some(() => open(link))
    },
    beside=i => layer.beside(i),
    share=i => rows.share(i),
  )
  sc.effect(() => {
    let height = inside()
    if sc.graph().untrack(focused) {
      places.keep_in_sight()
    }
    list.set_viewport_h(height.to_double()) |> ignore
  })
  rows.over_link = () => {
    on_link is Some(_) &&
    editor.is_locked() &&
    places.hovered().bind(point => editor.link_at(point)) is Some(_)
  }
  let table = Map([])
  for entry in keys.unwrap_or(rich_keys(driver.primary_mod())) {
    table[entry.0] = entry.1
  }
  let view : RichView = {
    on_link,
    editor,
    field,
    rows,
    places,
    keys: table,
    spots,
    hooks: [],
    marks: [],
  }
  sc.effect(() => {
    editor.rev.get() |> ignore
    sc.graph().untrack(() => sc.graph().batch(() => view.rows.refresh()))
  })
  if editor.adopt(field, key) {
    editor.view = Some(view)
    editor.is_read_only = read_only
    // A toolbar may have asked before.
    editor.wake()
    sc.effect(() => {
      if read_only() && editor.doc.is_composing() {
        let at_ms = driver.frame_ms()
        sc
        .graph()
        .untrack(() => editor.change(doc => doc.commit(None, at_ms~)) |> ignore)
      }
    })
    sc.on_cleanup(() => {
      if editor.view is Some(now) && physical_equal(now, view) {
        editor.view = None
        editor.is_read_only = () => false
      }
    })
  }
  field
}

///|
/// The anchor and the focus. A selected atom is all of its block.
fn RichEditor::ends(self : RichEditor) -> (@richdoc.Pos, @richdoc.Pos) {
  match self.doc.selection() {
    Range(anchor, focus) => (anchor, focus)
    Atom(id) => ({ text: id, offset: 0, }, { text: id, offset: 1, })
  }
}

///|
/// The place in the first or the last cell for the start or the end of a table.
fn RichEditor::in_cell(self : RichEditor, pos : @richdoc.Pos) -> @richdoc.Pos {
  let doc = self.doc
  guard doc.cell(pos.text) is None &&
    doc.index_of(pos.text) is Some(i) &&
    doc.block(i) is Some({ body: Table({ rows, columns, .. } as table), .. }) else {
    return pos
  }
  if pos.offset == 0 {
    { text: table.cell(0, 0), offset: 0, }
  } else {
    let text = table.cell(rows.length() - 1, columns.length() - 1)
    { text, offset: doc.text(text).map_or(0, text => text.length()), }
  }
}

///|
/// Whether all of the selection is in one text. Else cells are selected as a whole.
fn RichEditor::is_in_text(self : RichEditor) -> Bool {
  self.doc.selection() is Range(a, b) && a.text == b.text
}

///|
/// What of a text is selected.
fn RichRows::share(self : RichRows, i : Int32) -> @signal.TextShare {
  let { doc, layer, .. } = self.editor
  guard layer.text(i) is (at, Some((table, k))) && !self.editor.is_in_text() else {
    return Glyphs
  }
  let width = table.columns.length()
  let (row, column) = (k / width, k % width)
  if doc.cells(at) is Some(area) &&
    row >= area.top &&
    row <= area.bottom &&
    column >= area.left &&
    column <= area.right &&
    self.boxes.get(layer.id(i)) is Some(box) {
    Whole(box)
  } else {
    Apart
  }
}

///|
/// A place in what is drawn of its block.
fn RichEditor::shown_point(
  self : RichEditor,
  pos : @richdoc.Pos,
) -> @signal.TextPoint {
  let pos = self.in_cell(pos)
  {
    key: pos.text,
    offset: match self.doc.shown(pos.text) {
      Some(shown) => shown.from_source(pos.offset)
      None => pos.offset
    },
  }
}

///|
fn RichEditor::source_pos(
  self : RichEditor,
  point : @signal.TextPoint,
) -> @richdoc.Pos {
  {
    text: point.key,
    offset: match self.doc.shown(point.key) {
      Some(shown) => shown.to_source(point.offset)
      None => point.offset
    },
  }
}

///|
/// Scrolls to the caret, when it is shown.
fn RichEditor::reveal(self : RichEditor) -> Unit {
  if self.view is Some(view) {
    view.places.reveal()
  }
}

///|
/// Where the caret is drawn.
fn RichView::caret(self : RichView) -> @signal.TextCaret? {
  let editor = self.editor
  let focus = editor.shown_point(editor.ends().1).key
  guard editor.layer.index_of(focus) is Some(i) && self.rows.share(i) is Glyphs else {
    return None
  }
  let marked = editor.doc
    .composition()
    .map(range => {
      (editor.shown_point(range.0).offset, editor.shown_point(range.1).offset)
    })
  self.places
  .caret(marked)
  .map(caret => {
    let (text, edit) = caret
    let offset = editor.host.current().caret()
    { text, edit, offset, revision: editor.rev.peek(), }
  })
}

///|
/// Whether it took a selector, or a key without one.
fn RichView::key(self : RichView, ev : @signal.KeyInput) -> Bool {
  let shift = (ev.mods & @engine.mod_shift) != 0U
  let places = self.places
  match ev.selector {
    s if s == @engine.sel_move_up => self.line(false, extends=false)
    s if s == @engine.sel_move_down => self.line(true, extends=false)
    s if s == @engine.sel_move_up_and_modify_selection =>
      self.line(false, extends=true)
    s if s == @engine.sel_move_down_and_modify_selection =>
      self.line(true, extends=true)
    0U => if !self.arrow(ev) { return false }
    s if s == @engine.sel_move_left => self.step(false, extends=false)
    s if s == @engine.sel_move_right => self.step(true, extends=false)
    s if s == @engine.sel_move_left_and_modify_selection =>
      self.step(false, extends=true)
    s if s == @engine.sel_move_right_and_modify_selection =>
      self.step(true, extends=true)
    s if s == @engine.sel_move_word_left =>
      self.step(false, extends=shift, word=true)
    s if s == @engine.sel_move_word_right =>
      self.step(true, extends=shift, word=true)
    s if s == @engine.sel_move_to_beginning_of_line =>
      places.line_end(false, extends=shift)
    s if s == @engine.sel_move_to_end_of_line =>
      places.line_end(true, extends=shift)
    s if s == @engine.sel_move_to_beginning_of_line_and_modify_selection =>
      places.line_end(false, extends=true)
    s if s == @engine.sel_move_to_end_of_line_and_modify_selection =>
      places.line_end(true, extends=true)
    s if s == @engine.sel_delete_word_backward => self.delete_word(false)
    s if s == @engine.sel_delete_word_forward => self.delete_word(true)
    s if s == @engine.sel_delete_to_beginning_of_line =>
      self.delete_to(
        places.line_edge(false).map(p => self.editor.source_pos(p)),
      )
    s if s == @engine.sel_insert_tab => return self.tab(false)
    s if s == @engine.sel_insert_backtab => return self.tab(true)
    _ => return false
  }
  self.editor.reveal()
  true
}

///|
/// Tab goes to the next cell in a table, changes the level in a list and types itself in code. Else
/// it is for the window.
fn RichView::tab(self : RichView, back : Bool) -> Bool {
  let { doc, .. } = self.editor
  let (anchor, focus) = self.editor.ends()
  if doc.cell(focus.text) is Some(_) {
    let moved = self.editor.run(
      Table(if back { PreviousCell } else { NextCell }),
    )
    if moved {
      self.editor.reveal()
    }
    return moved
  }
  guard !self.editor.is_locked() &&
    doc.index_of(anchor.text) is Some(i) &&
    doc.block(i) is Some(block) else {
    return false
  }
  if anchor.text == focus.text && block.body is Code(_, _) {
    if !back {
      self.editor.change(doc => {
        doc.insert("\t", at_ms=self.editor.driver.frame_ms())
      })
      |> ignore
    }
  } else if block.levels.iter().any(level => level is Item(_, _)) {
    self.editor.run(if back { Outdent } else { Indent }) |> ignore
  } else {
    return false
  }
  self.editor.reveal()
  true
}

///|
/// An arrow without a selector. macOS has one only where text can be typed.
fn RichView::arrow(self : RichView, ev : @signal.KeyInput) -> Bool {
  let extends = (ev.mods & @engine.mod_shift) != 0U
  let mods = plain_mods(ev)
  let primary = self.editor.driver.primary_mod()
  let is_word = mods == @engine.mod_alt ||
    (mods == primary && primary == @engine.mod_ctrl)
  let forward = ev.key_code == @engine.vk_right ||
    ev.key_code == @engine.vk_down
  match ev.key_code {
    k if k == @engine.vk_left || k == @engine.vk_right =>
      if mods == @engine.mod_meta {
        self.places.line_end(forward, extends~)
      } else if mods == 0U || is_word {
        self.step(forward, extends~, word=is_word)
      } else {
        return false
      }
    k if (k == @engine.vk_up || k == @engine.vk_down) &&
      (mods == 0U || mods == @engine.mod_ctrl) => self.line(forward, extends~)
    _ => return false
  }
  true
}

///|
fn plain_mods(ev : @signal.KeyInput) -> UInt32 {
  ev.mods & 0xFU & (@engine.mod_shift ^ 0xFFFFFFFFU)
}

///|
/// What a key does for which the app or the editor has a meaning of its own, whatever the platform
/// makes of it.
fn RichView::chord(self : RichView, ev : @signal.KeyInput) -> (() -> Unit)? {
  for hook in self.hooks {
    if hook(ev) is Some(act) {
      return Some(act)
    }
  }
  let editor = self.editor
  for find in editor.finders.rev_iter() {
    if find.chord(ev) is Some(act) {
      return Some(act)
    }
  }
  let chord = @engine.normalize_chord(ev.key_code, ev.mods, ev.chars)
  let extends = (ev.mods & @engine.mod_shift) != 0U
  let mods = plain_mods(ev)
  let primary = mods == editor.driver.primary_mod()
  let is_mac = editor.driver.primary_mod() == @engine.mod_meta
  // On macOS Home and End are for the whole document, and elsewhere for the line.
  let whole = primary || is_mac
  let act : () -> Unit = match (self.keys.get(chord), ev.key_code) {
    (Some(Run(command)), _) => () => editor.run(command) |> ignore
    (Some(Undo), _) => () => editor.undo() |> ignore
    (Some(Redo), _) => () => editor.redo() |> ignore
    (Some(TurnDetails), _) => {
      guard editor.details_here() is Some(id) else { return None }
      () => editor.turn(id)
    }
    (Some(OpenLink), _) => {
      guard self.on_link is Some(open) && editor.doc.style().link is Some(link) else {
        return None
      }
      return Some(() => open(link))
    }
    (_, k) if k == @engine.vk_page_up && mods == 0U =>
      () => self.places.page(false, extends~)
    (_, k) if k == @engine.vk_page_down && mods == 0U =>
      () => self.places.page(true, extends~)
    (_, k) if (k == @engine.vk_up && primary && is_mac) ||
      (k == @engine.vk_home && whole) =>
      () => self.go(self.edge(false), extends~)
    (_, k) if (k == @engine.vk_down && primary && is_mac) ||
      (k == @engine.vk_end && whole) => () => self.go(self.edge(true), extends~)
    _ => return None
  }
  Some(() => {
    act()
    editor.reveal()
  })
}

///|
/// The first or the last place of the document.
fn RichView::edge(self : RichView, last : Bool) -> @richdoc.Pos {
  let doc = self.editor.doc
  // A document has a block.
  let block = doc.block(if last { doc.count() - 1 } else { 0 }).unwrap()
  self.editor.in_cell({
    text: block.id,
    offset: if last {
      block.extent()
    } else {
      0
    },
  })
}

///|
/// Puts the caret at a place, or only the end of the selection that moves. A block that is an atom
/// is selected.
fn RichView::go(self : RichView, pos : @richdoc.Pos, extends~ : Bool) -> Unit {
  let doc = self.editor.doc
  let is_atom = doc.shown(pos.text) is None
  let (anchor, focus) = if extends {
    (self.editor.ends().0, pos)
  } else if is_atom {
    ({ ..pos, offset: 0, }, { ..pos, offset: 1, })
  } else {
    (pos, pos)
  }
  self.editor.select(anchor, focus) |> ignore
}

///|
/// Moves the end of a selection of cells by as many rows and columns, within the table. Back at its
/// first cell the text of that is selected. `false` when no cells are selected.
fn RichView::move_corner(
  self : RichView,
  rows : Int32,
  columns : Int32,
) -> Bool {
  let doc = self.editor.doc
  guard doc.selection() is Range(anchor, focus) &&
    anchor.text != focus.text &&
    doc.cell(anchor.text) is Some(_) &&
    doc.cell(focus.text) is Some((i, row, column)) &&
    doc.block(i) is Some({ body: Table(table), .. }) else {
    return false
  }
  let text = table.cell(
    (row + rows).clamp(min=0, max=table.rows.length() - 1),
    (column + columns).clamp(min=0, max=table.columns.length() - 1),
  )
  let from : @richdoc.Pos = { text, offset: 0, }
  let (anchor, focus) = if text == anchor.text {
    let offset = doc.text(text).map_or(0, text => text.length())
    (from, { ..from, offset, })
  } else {
    (anchor, from)
  }
  self.editor.select(anchor, focus) |> ignore
  true
}

///|
/// Moves the caret with `f`. In a table that is the first or the last block it has nowhere to go from
/// the edge, and the table is selected. Enter adds a paragraph then.
fn RichView::leave(self : RichView, f : () -> Unit) -> Unit {
  let { doc, .. } = self.editor
  let was = doc.selection()
  f()
  if was == doc.selection() &&
    was is Range(anchor, focus) &&
    anchor == focus &&
    doc.cell(focus.text) is Some((i, _, _)) &&
    doc.block(i) is Some({ id, .. }) {
    self.go({ text: id, offset: 0, }, extends=false)
  }
}

///|
fn RichView::line(self : RichView, forward : Bool, extends~ : Bool) -> Unit {
  if !extends {
    self.leave(() => self.places.line(forward, extends~))
  } else if !self.move_corner(if forward { 1 } else { -1 }, 0) {
    self.places.line(forward, extends~)
  }
}

///|
/// Moves the caret by a character or a word. A selection ends on the side that it moves to.
fn RichView::step(
  self : RichView,
  forward : Bool,
  extends~ : Bool,
  word~ : Bool = false,
) -> Unit {
  if !extends {
    self.leave(() => self.step_by(forward, extends~, word~))
    return
  }
  // The columns are in the direction of the view.
  let is_rtl = self.editor.driver.direction(self.field.scope()) is Rtl
  if !self.move_corner(0, if forward != is_rtl { 1 } else { -1 }) {
    self.step_by(forward, extends~, word~)
  }
}

///|
fn RichView::step_by(
  self : RichView,
  forward : Bool,
  extends~ : Bool,
  word~ : Bool,
) -> Unit {
  if self.places.visual_step(forward, extends~, word~) {
    return
  }
  let doc = self.editor.doc
  let (anchor, focus) = self.editor.ends()
  let order = (pos : @richdoc.Pos) => {
    let { text, offset, } = self.editor.in_cell(pos)
    (self.editor.layer.index_of(text).unwrap_or(0), offset)
  }
  let from = if extends || (order(focus) > order(anchor)) == forward {
    focus
  } else {
    anchor
  }
  let is_text = doc.selection() is Range(_, _)
  let to = if !extends && !word && is_text && anchor != focus {
    from
  } else {
    self.beside(from, forward, word)
  }
  self.go(to, extends~)
}

///|
/// The place after or before another one. It is in the text of the document, where a mention is one
/// character.
fn RichView::beside(
  self : RichView,
  pos : @richdoc.Pos,
  forward : Bool,
  word : Bool,
) -> @richdoc.Pos {
  let { doc, layer, .. } = self.editor
  let at = self.editor.in_cell(pos)
  guard layer.index_of(at.text) is Some(i) else { return pos }
  let text = doc.text(at.text).map_or("\u{FFFC}", text => text.text())
  if at.offset != (if forward { text.length() } else { 0 }) {
    let next = match (forward, word) {
      (true, true) => @engine.next_word_boundary
      (true, false) => @graphemes.next_boundary
      (false, true) => @engine.prev_word_boundary
      (false, false) => @graphemes.prev_boundary
    }
    return { ..at, offset: next(text, at.offset), }
  }
  let next = if forward { i + 1 } else { i - 1 }
  guard next >= 0 && next < layer.text_at(doc.count()) else { return pos }
  let id = layer.id(next)
  match doc.text(id) {
    Some(text) => { text: id, offset: if forward { 0 } else { text.length() }, }
    // All of an atom.
    None => { text: id, offset: if forward { 1 } else { 0 }, }
  }
}

///|
fn RichView::delete_word(self : RichView, forward : Bool) -> Unit {
  let { doc, .. } = self.editor
  let (anchor, focus) = self.editor.ends()
  let to = self.beside(focus, forward, true)
  // Two cells do not join, and nothing joins a cell.
  if anchor == focus &&
    to.text != focus.text &&
    [to.text, focus.text].iter().any(id => doc.cell(id) is Some(_)) {
    self.editor.run(if forward { Delete } else { Backspace }) |> ignore
  } else {
    self.delete_to(Some(to))
  }
}

///|
/// Deletes what is selected or, without a selection, the text from the caret to a place.
fn RichView::delete_to(self : RichView, pos : @richdoc.Pos?) -> Unit {
  let (anchor, focus) = self.editor.ends()
  if anchor != focus {
    self.editor.run(Delete) |> ignore
  } else if pos is Some(pos) && pos != focus {
    let at_ms = self.editor.driver.frame_ms()
    self.editor.change(doc => doc.insert("", range=(focus, pos), at_ms~))
    |> ignore
  }
}
