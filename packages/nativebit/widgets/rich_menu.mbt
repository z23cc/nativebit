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
pub fn rich_entries() -> Array[RichEntry] {
  let commands : Array[(String, @richdoc.Command)] = [
    ("Text", SetKind(Paragraph)),
    ("Heading 1", SetKind(Heading(H1))),
    ("Heading 2", SetKind(Heading(H2))),
    ("Heading 3", SetKind(Heading(H3))),
    ("Bulleted list", ToggleList(Bullet)),
    ("Numbered list", ToggleList(Ordered)),
    ("To-do list", ToggleList(Task)),
    ("Quote", ToggleQuote),
    ("Code block", SetKind(Code(""))),
    ("Divider", InsertBlock(Divider)),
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
/// Whether a mark after this character asks for a list. In "and/or" and in an address it does not.
/// Chinese and Japanese have no space before it.
fn opens_question(before : UInt16) -> Bool {
  before is (' ' | '\t' | '\n' | '(' | '[' | '{') || before.to_int() >= 0x2E80
}

///|
/// Hears of text that was typed, and takes it for the start of a question when a list has its mark.
fn RichEditor::ask(self : RichEditor, typed : String) -> Unit {
  guard self.view is Some(view) &&
    typed.get_char(0) is Some(mark) &&
    view.marks.contains(mark) &&
    !self.doc.style().code &&
    self.doc.selection() is Range(_, focus) else {
    return
  }
  let at = { ..focus, offset: focus.offset - typed.length(), }
  if self.question((mark, at)) is Some(_) &&
    (at.offset == 0 || opens_question(self.line(at.text)[at.offset - 1])) {
    self.asked.set(Some((mark, at)))
  }
}

///|
/// The text of a paragraph or a heading, "" for any other block.
fn RichEditor::line(self : RichEditor, id : UInt64) -> String {
  match self.doc.index_of(id).bind(i => self.doc.block(i)) {
    Some({ body: Paragraph(text) | Heading(_, text), .. }) => text.text()
    _ => ""
  }
}

///|
/// What is typed after a mark, up to the caret, and where that ends. Text of an input method is not
/// in it before it is settled. `None` when the mark or the caret is gone from there.
fn RichEditor::question(
  self : RichEditor,
  asked : (Char, @richdoc.Pos),
) -> (String, @richdoc.Pos)? {
  let (mark, at) = asked
  let composed = self.doc.composition()
  guard self.doc.selection() is Range(anchor, focus) &&
    (anchor == focus || composed is Some(_)) else {
    return None
  }
  let end = composed.map_or(focus, range => range.0)
  let from = at.offset + mark.utf16_len()
  let text = self.line(at.text)
  guard end.text == at.text &&
    at.offset >= 0 &&
    end.offset >= from &&
    end.offset <= text.length() &&
    text.get_char(at.offset) == Some(mark) else {
    return None
  }
  let query = text[from:end.offset].to_owned()
  if query.has_prefix(" ") || query.contains("\n") {
    None
  } else {
    Some((query, end))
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
/// Chinese or Japanese character, and not in code. Text of an input method opens nothing, and does
/// not count before it is settled. The focus stays in the editor. Up, Down, Page Up and Page Down
/// move the active entry, and Return, Tab or a click picks it. Escape, a press elsewhere and moving
/// the caret away close the list, and what was typed stays.
///
/// AX: the field owns the list, which is named `label`.
///
/// `false` when the editor is not shown.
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
  let question = () => {
    editor.rev.get() |> ignore
    guard editor.asked.get() is Some((c, at) as asked) && c == mark else {
      return None
    }
    editor.question(asked).map(one => (one.0, at, one.1))
  }
  let query = sc.memo(() => question().map(one => one.0))
  let mut found : Array[RichEntry] = []
  let options = sc.memo(() => {
    found = query.get().map_or([], entries)
    found.map(entry => SelectOption::new(entry.key, entry.label))
  })
  let model = sc.signal(SelectModel::closed())
  let mut seen : (String?, UInt64) = (None, 0UL)
  // Asked before a key as well, which may come before the effect.
  let settle = () => {
    let shown = options.peek()
    let now = query.peek()
    let m = model.peek()
    let kept = if seen.0 == now {
      shown.search_by(one => one.key == seen.1)
    } else {
      None
    }
    let active = kept.unwrap_or(select_edge(shown, false))
    let top = if kept is None { 0 } else { m.top }
    let top = select_window_top(top, active, shown.length(), rows)
    seen = (now, shown.get(active).map_or(0UL, one => one.key))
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
    guard sc.graph().untrack(question) is Some((_, from, to)) &&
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
        seen = (
          seen.0,
          options.peek().get(next.active).map_or(0UL, one => one.key),
        )
        model.set_if_changed(next) |> ignore
      }
    }
  }
  let (spot, in_sight) = self.rich_spot(sc, part_key(key, 0x524D5350UL), view, () => {
    question().map(one => {
      (one.1, { ..one.1, offset: one.1.offset + mark.utf16_len(), })
    })
  })
  let is_open = () => {
    (view.rows.focused)() &&
    !(editor.is_read_only)() &&
    !options.get().is_empty() &&
    in_sight()
  }
  sc.effect(() => if !(view.rows.focused)() { close() })
  view.marks.push(mark)
  sc.on_cleanup(() => {
    if view.marks.search(mark) is Some(i) {
      view.marks.remove(i) |> ignore
    }
  })
  view.add_hook(sc, ev => {
    // The input method has the keys while it composes.
    guard !editor.doc.is_composing() &&
      menu_event(ev) is Some(event) &&
      sc.graph().untrack(is_open) else {
      return None
    }
    Some(() => dispatch(event))
  })
  self.popover(
    sc,
    key,
    spot,
    is_open,
    (sc, panel) => {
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
}
