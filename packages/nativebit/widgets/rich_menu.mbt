///|
/// What picking an entry of `Ui::rich_menu` does. The text that asked for the list goes in either
/// case.
pub(all) enum RichPick {
  /// One step of the history, together with the text that goes.
  Run(@richdoc.Command)
  /// For what the editor does not know, as opening a dialog. It is called once the text is gone.
  Call(() -> Unit)
}

///|
/// An entry of `Ui::rich_menu`. No other one in the list has its `key`.
pub(all) struct RichEntry {
  key : UInt64
  label : String
  pick : RichPick
}

///|
/// The blocks that a list for `/` offers.
pub fn rich_entries(ui? : Ui) -> Array[RichEntry] {
  let tr : (WidgetText, String) -> String = ui
    .map(u => u.words)
    .unwrap_or((_, en) => en)
  let blank = @richdoc.Inlines::new("")
  let table = @richdoc.Table::new(Array::make(3, [blank, blank, blank]))
  let commands : Array[(String, @richdoc.Command)] = [
    (tr(Text, "Text"), SetKind(Paragraph)),
    (tr(Heading1, "Heading 1"), SetKind(Heading(H1))),
    (tr(Heading2, "Heading 2"), SetKind(Heading(H2))),
    (tr(Heading3, "Heading 3"), SetKind(Heading(H3))),
    (tr(BulletedList, "Bulleted list"), ToggleList(Bullet)),
    (tr(NumberedList, "Numbered list"), ToggleList(Ordered)),
    (tr(ToDoList, "To-do list"), ToggleList(Task)),
    (tr(Quote, "Quote"), ToggleQuote),
    (tr(CodeBlock, "Code block"), SetKind(Code(""))),
    (tr(Divider, "Divider"), InsertBlock(Divider)),
    (tr(Table, "Table"), InsertBlock(Table(table))),
    (tr(Details, "Details"), ToggleDetails),
  ]
  commands.mapi((i, one) => {
    key: i.to_uint64() + 1UL,
    label: one.0,
    pick: Run(one.1),
  })
}

///|
/// The entries whose label matches `query`, ranked as the command palette ranks titles. A blank
/// query keeps all of them in order.
pub fn match_entries(
  entries : Array[RichEntry],
  query : String,
) -> Array[RichEntry] {
  let items = entries.map(entry => CommandItem::new(0U, entry.label))
  filter_commands(items, query).map(one => entries[one.index])
}

///|
/// Whether a mark at this place of a text asks for a list. In "and/or" and in an address it does not.
/// Chinese and Japanese have no space before it.
fn opens_question(text : @richdoc.Inlines, at : Int32) -> Bool {
  let text = text.text()
  match text.get_char(@graphemes.prev_boundary(text, at)) {
    // An atom, Han with its radicals, punctuation and kana, and the wide forms without digits and
    // Latin letters.
    Some(' ' | '\t' | '\n' | '(' | '[' | '{' | '\u{FFFC}')
    | Some('\u{2E80}'..<='\u{2FDF}' | '\u{3400}'..<='\u{4DBF}')
    | Some('\u{4E00}'..<='\u{9FFF}' | '\u{F900}'..<='\u{FAFF}')
    | Some('\u{20000}'..<='\u{3FFFD}')
    | Some('\u{3000}'..<='\u{30FF}' | '\u{31F0}'..<='\u{31FF}')
    | Some('\u{FE30}'..<='\u{FE4F}' | '\u{1B000}'..<='\u{1B16F}')
    | Some('\u{FF01}'..<='\u{FF0F}' | '\u{FF1A}'..<='\u{FF20}')
    | Some('\u{FF3B}'..<='\u{FF40}' | '\u{FF5B}'..<='\u{FF9F}') => true
    _ => false
  }
}

///|
/// A mark that was typed for a list, with what was typed after it.
#derive(Eq)
priv struct RichQuestion {
  mark : Char
  /// Before the mark, and behind all of it. Every edit takes them along as the ends of a selection.
  from : @richdoc.Pos
  to : @richdoc.Pos
  /// The mark and the query. Text of an input method is not in it before it is settled.
  text : @richdoc.Inlines
}

///|
fn RichQuestion::query(self : RichQuestion) -> String {
  self.text.text()[self.mark.utf16_len():].to_owned()
}

///|
/// Hears of text that was typed, and takes it for the start of a question when a list has its mark.
fn RichEditor::ask(self : RichEditor, typed : String) -> Unit {
  guard self.view is Some(view) &&
    typed.get_char(0) is Some(mark) &&
    view.marks.contains(mark) &&
    self.doc.selection() is Range(_, to) else {
    return
  }
  let from = { ..to, offset: to.offset - typed.length(), }
  if self.question(mark, from, to) is Some(asked) &&
    (from.offset == 0 || opens_question(self.line(to.text), from.offset)) {
    self.asked.set(Some(asked))
  }
}

///|
/// The text of a paragraph, a heading or a cell. Code has none here.
fn RichEditor::line(self : RichEditor, id : UInt64) -> @richdoc.Inlines {
  let holder = self.doc.index_of(id).bind(i => self.doc.block(i))
  if !(holder is Some({ body: Code(_, _), .. })) &&
    self.doc.text(id) is Some(text) {
    text
  } else {
    @richdoc.Inlines::new("")
  }
}

///|
/// The question between two places. `None` when it cannot be one there, or the caret is not at its
/// end.
fn RichEditor::question(
  self : RichEditor,
  mark : Char,
  from : @richdoc.Pos,
  to : @richdoc.Pos,
) -> RichQuestion? {
  let (settled, end) = match (self.doc.composition(), self.doc.selection()) {
    (Some(range), _) => range
    (None, Range(anchor, focus)) if anchor == focus => (focus, focus)
    _ => return None
  }
  guard end == to && from.text == to.text && settled.text == to.text else {
    return None
  }
  let text = self.line(to.text).slice(from.offset, settled.offset)
  guard text.text().get_char(0) == Some(mark) &&
    text
    .runs()
    .all(run => run.atom is None && run.style.link is None && !run.style.code) else {
    return None
  }
  let asked = { mark, from, to, text, }
  let query = asked.query()
  if query.has_prefix(" ") || query.contains("\n") {
    None
  } else {
    Some(asked)
  }
}

///|
/// The question that is open after `edits`. It is over for good once more is done with it than
/// typing and deleting at its end, which only those who asked can do.
fn RichEditor::still_asked(
  self : RichEditor,
  was : RichQuestion,
  edits : Array[@richdoc.Edit],
  own~ : Bool,
) -> RichQuestion? {
  let from = edits.fold(init=was.from, (at, edit) => edit.map(at, after=true))
  let to = edits.fold(init=was.to, (at, edit) => edit.map(at, after=own))
  guard !edits.any(edit => edit.inserted.blocks.any(b => b.id == to.text)) &&
    self.question(was.mark, from, to) is Some(now) else {
    return None
  }
  let both = now.text.length().min(was.text.length())
  if now.text == was.text ||
    (own && now.text.slice(0, both) == was.text.slice(0, both)) {
    Some(now)
  } else {
    None
  }
}

///|
/// A box on the text of `range` that a layer can go by, and whether any of that is in sight.
fn Ui::rich_spot(
  self : Ui,
  sc : @signal.Scope,
  key : UInt64,
  view : RichView,
  range : () -> (@richdoc.Pos, @richdoc.Pos)?,
) -> (@signal.NodeHandle, () -> Bool) {
  // Each starts from the same corner.
  let base = self.add_box(
    sc,
    view.spots,
    0UL,
    layout=column_layout().with_h(Pt(0.0)),
  )
  let node = self.add_box(sc, base, key)
  let rect = view.places.watch_range(node, () => {
    range().map(range => {
      (view.editor.shown_point(range.0), view.editor.shown_point(range.1))
    })
  })
  node.bind_layout(() => {
    let { x, y, w, h, } = rect().unwrap_or(@nb.Rect::zero())
    {
      ..@engine.LayoutStyle::default().with_w(Pt(w)).with_h(Pt(h)),
      flex_shrink: 0.0,
      margin_l: x,
      margin_t: y,
    }
  })
  (node, () => rect() is Some(_))
}

///|
/// Asks `hook` what a key does before the editor is asked, as long as `sc` lives.
fn RichView::add_hook(
  self : RichView,
  sc : @signal.Scope,
  hook : (@signal.KeyInput) -> (() -> Unit)?,
) -> Unit {
  self.hooks.push(hook)
  sc.on_cleanup(() => {
    if self.hooks.search_by(one => physical_equal(one, hook)) is Some(i) {
      self.hooks.remove(i) |> ignore
    }
  })
}

///|
/// What a key does in an open list. A platform may have a selector for it in place of the key.
fn menu_event(ev : @signal.KeyInput) -> SelectEvent? {
  guard (ev.mods & 0xFU) == 0U else { return None }
  match ev.selector {
    0U => ()
    s if s == @engine.sel_insert_newline || s == @engine.sel_insert_tab =>
      return Some(Confirm)
    s if s == @engine.sel_move_up => return Some(Step(-1))
    s if s == @engine.sel_move_down => return Some(Step(1))
    s if s == @engine.sel_cancel_operation => return Some(Close)
    _ => return None
  }
  match ev.key_code {
    k if k == @engine.vk_tab => Some(Confirm)
    k if k == @engine.vk_escape => Some(Close)
    k => {
      let chord = @engine.chord_key(0U, k)
      combo_chords().iter().find_first(one => one.0 == chord).map(one => one.1)
    }
  }
}

///|
/// A list at the caret of an editor that opens when `mark` is typed, as `/` for blocks or `@` for
/// people, and that the text typed after it narrows down. Call it after `Ui::rich_editor`, once for
/// each mark.
///
/// `entries` gives what the list has for that text, the best first. It is a reactive read, so it may
/// say more once the app has loaded more. Without any there is no list. `match_entries` picks from a
/// list that is there already.
///
/// The mark opens the list at the start of a block or after a space, a bracket, a mention or a
/// Chinese or Japanese character, and not in code or a link. Text of an input method opens nothing,
/// and nothing is picked before it is settled. The focus stays in the editor. Up, Down, Page Up and
/// Page Down move the active entry, and Return, Tab or a click picks it. Escape, a press elsewhere,
/// moving the caret away and a change that others make to the query close the list, and what was
/// typed stays. The list is not shown while the mark is out of sight.
///
/// AX: the field owns the list, which is named `label`.
///
/// `false` when the editor is not shown or `Ui::popover` refuses the list. The mark is a character
/// like any other then.
pub fn Ui::rich_menu(
  self : Ui,
  sc : @signal.Scope,
  key : UInt64,
  editor : RichEditor,
  mark : Char,
  label : String,
  entries : (String) -> Array[RichEntry],
  visible_rows~ : Int32 = 8,
  width~ : Float = 240.0,
) -> Bool {
  guard editor.view is Some(view) else { return false }
  let rows = visible_rows.max(1)
  let question = () => editor.asked.get().filter(asked => asked.mark == mark)
  let query = sc.memo(() => question().map(asked => asked.query()))
  let mut found : Array[RichEntry] = []
  let options = sc.memo(() => {
    found = query.get().map_or([], entries)
    // A cell has no blocks, so most of the entries would only take the text away.
    if question() is Some(asked) && editor.doc.cell(asked.from.text) is Some(_) {
      found = found.filter(entry => {
        match entry.pick {
          Run(command) => editor.can(command)
          Call(_) => true
        }
      })
    }
    found.map(entry => SelectOption::new(entry.key, entry.label))
  })
  let model = sc.signal(SelectModel::closed())
  let mut seen : (String?, UInt64?) = (None, None)
  // Asked before a key as well, which may come before the effect.
  let settle = () => {
    let shown = options.peek()
    let now = query.peek()
    let m = model.peek()
    let kept = if seen.0 == now {
      shown.search_by(one => Some(one.key) == seen.1)
    } else {
      None
    }
    let active = kept.unwrap_or(select_edge(shown, false))
    let top = if kept is None { 0 } else { m.top }
    let top = select_window_top(top, active, shown.length(), rows)
    seen = (now, shown.get(active).map(one => one.key))
    model.set_if_changed({ open: true, active, top, }) |> ignore
  }
  sc.effect(() => {
    query.get() |> ignore
    options.get() |> ignore
    sc.graph().untrack(settle)
  })
  let close = () => editor.asked.set(None)
  let choose = (picked : UInt64) => {
    options.peek() |> ignore
    // The input method has the text at the end of it while it composes.
    guard !editor.doc.is_composing() &&
      sc.graph().untrack(question) is Some({ from, to, .. }) &&
      found.iter().find_first(entry => entry.key == picked) is Some(entry) else {
      return
    }
    close()
    let range = (from, to)
    let done = entry.pick is Run(command) && editor.run(command, range~)
    if !done {
      let at_ms = self.driver.frame_ms()
      editor.change(doc => doc.insert("", range~, at_ms~)) |> ignore
    }
    if entry.pick is Call(f) {
      f()
    }
    editor.reveal()
  }
  let dispatch = (ev : SelectEvent) => {
    settle()
    let (next, outcome) = select_update(
      model.peek(),
      ev,
      options.peek(),
      0UL,
      visible_rows=rows,
    )
    match outcome {
      Picked(picked) => choose(picked)
      Closed => close()
      Idle => {
        seen = (seen.0, options.peek().get(next.active).map(one => one.key))
        model.set_if_changed(next) |> ignore
      }
    }
  }
  let (spot, in_sight) = self.rich_spot(sc, part_key(key, 0x524D5350UL), view, () => {
    question().map(asked => {
      let from = asked.from
      (from, { ..from, offset: from.offset + mark.utf16_len(), })
    })
  })
  let is_open = () => {
    (view.rows.focused)() &&
    !(editor.is_read_only)() &&
    !options.get().is_empty() &&
    in_sight()
  }
  sc.effect(() => if !(view.rows.focused)() { close() })
  let declared = self.popover(
    sc,
    key,
    spot,
    is_open,
    (sc, panel) => {
      view.add_hook(sc, ev => {
        // The input method has the keys while it composes. What changed since the last frame may
        // have closed the list.
        guard !editor.doc.is_composing() &&
          menu_event(ev) is Some(event) &&
          sc.graph().untrack(is_open) else {
          return None
        }
        Some(() => dispatch(event))
      })
      self.driver.on_press_outside(panel, () => {
        close()
        false
      })
      |> ignore
      let list = self.add_box(sc, panel, part_key(key, 0x524D4C53UL))
      list.write_layout(column_layout()) |> ignore
      self.driver.set_ax_role(list, Some(ListBox)) |> ignore
      self.driver.set_ax_label(list, label) |> ignore
      self.driver.set_ax_owner(list, Some(view.field)) |> ignore
      for slot in 0..<rows {
        let row = () => model.get().top + slot
        @signal.show_in(sc, list, () => row() < options.get().length(), sc => {
          self.combo_row(
            sc,
            part_key(key, 0x524D524F5700UL + slot.to_uint64()),
            () => options.get().get(row()),
            () => @signal.AxPosition::new(row() + 1, options.get().length()),
            () => model.get().active == row(),
            _ => false,
            choose,
          )
        })
      }
    },
    _ => close(),
    width=() => width,
    dismiss_on_outside=false,
    autofocus=false,
    restore_focus=false,
    topmost=true,
    label~,
  )
  if declared {
    view.marks.push(mark)
    sc.on_cleanup(() => {
      if view.marks.search(mark) is Some(i) {
        view.marks.remove(i) |> ignore
      }
    })
  }
  declared
}
