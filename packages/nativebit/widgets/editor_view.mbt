///|
/// The editor's history and find shortcuts on the document: primary-mod (Cmd or Ctrl) `Z` undo,
/// with Shift redo, `G` find next, with Shift find previous.
fn CodeEditor::shortcuts(self : CodeEditor) -> Array[(UInt32, () -> Unit)] {
  let out : Array[(UInt32, () -> Unit)] = []
  let shift = @engine.mod_shift
  for m in [@engine.mod_meta, @engine.mod_ctrl] {
    out.push(
      (@engine.chord_char(m, '/'), () => self.toggle_comment() |> ignore),
    )
    out.push(
      (
        @engine.chord_char(m | shift, '\\'),
        () => self.match_bracket() |> ignore,
      ),
    )
    out.push((@engine.chord_char(m, 'z'), () => self.undo() |> ignore))
    out.push((@engine.chord_char(m | shift, 'z'), () => self.redo() |> ignore))
    out.push((@engine.chord_char(m, 'g'), () => self.find_next() |> ignore))
    out.push(
      (@engine.chord_char(m | shift, 'g'), () => self.find_previous() |> ignore),
    )
  }
  out
}

///|
fn Ui::find_message(self : Ui, message : String) -> String {
  match message {
    "Invalid regex" => self.word(InvalidRegex, message)
    "Search limit" => self.word(SearchLimit, message)
    _ => message
  }
}

///|
/// The Find bar's count: the matches of a non-empty query, else `idle`.
fn CodeEditor::count_label(self : CodeEditor, ui : Ui, idle : String) -> String {
  if !self.find_error().is_empty() {
    ui.find_message(self.find_error())
  } else if self.query().is_empty() {
    idle
  } else {
    let n = self.match_count()
    ui.word(Matches(n), if n == 1 { "1 match" } else { "\{n} matches" })
  }
}

///|
/// A code editor of `width` by `height` showing `editor`: the document as a code field with
/// syntax colours, line numbers, tab indentation and the history and find shortcuts, above a find
/// and replace bar.
///
/// Without `find_open` the bar is inline and complete, with Undo and Redo. With it, a host that
/// has its own undo and redo shows just the find and replace controls while `find_open()` holds,
/// and focus moves into the Find field each time they appear.
///
/// With `size`, the editor follows `size()` as `(width, height)` instead, so a host that resizes
/// it keeps the same field, its scroll position and a live composition.
/// With `max_height`, height is the minimum. Grow to fit the text and bars,
/// then scroll the code to reveal the caret. A smaller or nonfinite cap
/// leaves the height fixed.
///
/// Pass assistance for this editor to enable the tools bar, secondary cursors,
/// diagnostics and the two navigators. The navigators require a layered root.
/// Returns the document field.
pub fn Ui::code_editor(
  self : Ui,
  sc : @signal.Scope,
  parent : @signal.NodeHandle,
  key : UInt64,
  editor : CodeEditor,
  width~ : Float,
  height~ : Float,
  max_height? : () -> Float,
  find_open? : () -> Bool,
  size? : () -> (Float, Float),
  assist? : EditorAssist,
) -> @signal.NodeHandle {
  let tools = assist
    .filter(a => physical_equal(a.editor, editor))
    .map(a => EditorTools::{
      ui: self,
      assist: a,
      inspect: () => (),
      actions: () => (),
      folds: sc.signal(None),
    })
  let inline_help = tools.bind(t => t.assist.inline_help)
  let guides = tools.bind(t => t.assist.guides)
  let root = self.add_box(sc, parent, key)
  let sc = self.driver.physical_scope(sc, root)
  root.bind_layout(() => {
    let (w, h) = match size {
      Some(size) => size()
      None => (width, height)
    }
    let base = @engine.LayoutStyle::default().with_w(Pt(w))
    let cap = match max_height {
      Some(limit) => limit()
      None => h
    }
    let layout = if cap.is_finite() && cap > h {
      base.with_min_h(Pt(h)).with_max_h(Pt(cap))
    } else {
      base.with_h(Pt(h))
    }
    { ..layout, direction: Column, overflow: Clip, }
  })
  root.bind_paint(() => {
    Some({ ..@engine.PaintStyle::default(), bg: self.palette.get().bg_input, })
  })
  let size = () => guides.map_or(14.0F, _ => self.metrics.get().font_size_pt)
  let mono = @engine.TextStyle::default().with_family(Mono)
  let text_style = () => {
    ..mono,
    font_size_pt: size(),
    color: self.palette.get().text_primary,
  }
  let pad_r : Float = if guides is Some(_) { 23.0 } else { 9.0 }
  let (outer, field) = self.driver
    .mount_code_field(
      sc,
      root,
      part_key(key, 0x434F4445UL),
      editor.buffer(),
      style=self.driver.graph().untrack(text_style),
      layout={
        ..@engine.LayoutStyle::default(),
        flex_grow: 1.0,
        pad_l: 9.0,
        pad_r,
        pad_t: 8.0,
        pad_b: 8.0,
      },
      line_numbers=() => self.palette.get().text_muted,
      tab_inserts=true,
      on_edit_op=op => editor.type_code(op),
      keys=() => {
        let keys = editor.shortcuts()
        if tools is Some(t) {
          t.bindings(keys)
          if inline_help is Some(h) {
            (h.keys)(keys)
          }
        }
        keys
      },
    )
    .unwrap()
  let scene = self.scene()
  let field_id = field.id()
  sc.effect(() => {
    let raw = editor.display_spans(paper=self.palette.get().bg_input)
    let base = text_style().with_runs(guides.map_or(raw, g => g.spacing(raw)))
    let style = if tools is Some(t) {
      base.with_code_gaps(t.assist.gaps())
    } else {
      base
    }
    let style = if inline_help is Some(h) {
      (h.style)(self, style)
    } else {
      style
    }
    if scene.is_valid(field_id) {
      scene.set_text_style(field_id, style) |> ignore
    }
  })
  self.driver.bind_code_commands(
    field,
    handle=selector => {
      (
        tools is Some(t) &&
        t.assist.snippet is Some(_) &&
        t.assist.snippet_tab(selector)
      ) ||
      (inline_help is Some(h) && (h.command)(selector)) ||
      editor.multi_command(selector)
    },
    column?=tools.map(t => (a, b) => t.assist.drag_columns(a, b)),
    copy=() => editor.copy_ranges(),
    same=pair => editor.repeat_selection(pair),
  )
  |> ignore
  if inline_help is Some(h) {
    (h.mount)(self, sc, root)
  }
  self.bind_ax_label(sc, field, () => self.word(CodeEditor, "Code editor"))
  if tools is Some(t) {
    self.editor_marks(sc, key, t, outer, field)
    t.assist.mount_blocks(sc, outer, field)
    if guides is Some(g) {
      g.mount(self, sc, (root, outer, field), key, text_style)
    }
    self.editor_tools(sc, root, key, field, t)
  }
  let inline = find_open is None
  let build = (child : @signal.Scope) => {
    self.code_editor_controls(child, key, editor, inline)
  }
  match find_open {
    None => root.append(build(sc)) |> ignore
    Some(open) => @signal.show_in(sc, root, open, build)
  }
  field
}

///|
/// The find and replace bar, and with `inline` the history buttons.
fn Ui::code_editor_controls(
  self : Ui,
  sc : @signal.Scope,
  key : UInt64,
  editor : CodeEditor,
  inline : Bool,
) -> @signal.NodeHandle {
  let controls = self.new_box(sc, part_key(key, 0x4354524CUL), layout={
    ..@engine.LayoutStyle::default(),
    direction: Column,
    gap: 6.0,
    pad_l: 8.0,
    pad_r: 8.0,
    pad_t: 8.0,
    pad_b: 8.0,
    flex_shrink: 0.0,
  })
  controls.bind_paint(() => {
    Some({ ..@engine.PaintStyle::default(), bg: self.palette.get().bg_surface, })
  })
  let bar = (salt : UInt64) => {
    self.add_box(sc, controls, part_key(key, salt), layout={
      ..@engine.LayoutStyle::default(),
      direction: Row,
      align_items: Center,
      gap: 6.0,
    })
  }
  let has_matches = () => {
    editor.buffer().display() |> ignore
    editor.match_count() > 0 && !editor.buffer().is_composing()
  }
  // Replacing reads the replacement too, so a composition in any field holds it.
  let can_replace = () => {
    editor.query_buffer().display() |> ignore
    editor.replacement_buffer().display() |> ignore
    has_matches() && !editor.is_composing()
  }
  let caption = (row : @signal.NodeHandle, salt : UInt64, text : () -> String) => {
    self.add_text(
      sc,
      row,
      part_key(key, salt),
      text,
      size=m => m.label_size_pt,
      color=p => p.text_muted,
      layout={
        ..@engine.LayoutStyle::default().with_w(Pt(50.0)),
        flex_shrink: 0.0,
      },
    )
    |> ignore
  }
  let grow = (l : @engine.LayoutStyle) => { ..l, flex_grow: 1.0, }
  fn title(token : WidgetText, english : String) -> () -> String {
    () => self.word(token, english)
  }
  let edit_bar = bar(0x45444954UL)
  fn action(
    row : @signal.NodeHandle,
    salt : UInt64,
    label : () -> String,
    run : () -> Bool,
    enabled : () -> Bool,
  ) -> Unit {
    self.button(
      sc,
      row,
      part_key(key, salt),
      label,
      () => run() |> ignore,
      enabled~,
    )
    |> ignore
  }
  if inline {
    action(edit_bar, 0x554E444FUL, title(Undo, "Undo"), () => editor.undo(), () => {
      editor.can_undo()
    })
    action(edit_bar, 0x5245444FUL, title(Redo, "Redo"), () => editor.redo(), () => {
      editor.can_redo()
    })
  }
  self.add_text(
    sc,
    edit_bar,
    part_key(key, 0x434E5420UL),
    () => {
      editor.count_label(
        self,
        if inline {
          ""
        } else {
          self.word(FindAndReplace, "Find and replace")
        },
      )
    },
    size=m => m.label_size_pt,
    color=p => p.text_muted,
  )
  |> ignore
  fn entry(
    row : @signal.NodeHandle,
    salt : UInt64,
    buffer : @signal.TextBuffer,
    label : () -> String,
    submit : () -> Bool,
  ) -> Unit {
    let box = self.text_input(
      sc,
      row,
      part_key(key, salt),
      buffer,
      show_label=false,
      on_submit=_ => submit() |> ignore,
      width=120.0,
      layout=grow,
    )
    self.bind_ax_label(sc, box, label)
  }
  let find = bar(0x46494E44UL)
  let search = title(Find, "Find")
  caption(find, 0x46434150UL, search)
  let next = () => editor.find_next()
  entry(find, 0x46494C44UL, editor.query_buffer(), search, next)
  let prev = () => editor.find_previous()
  action(find, 0x50524556UL, title(Previous, "Previous"), prev, has_matches)
  action(find, 0x4E455854UL, title(Next, "Next"), next, has_matches)
  let replace = bar(0x5245504CUL)
  let change = title(Replace, "Replace")
  let one = () => editor.replace_current()
  caption(replace, 0x52434150UL, change)
  entry(
    replace,
    0x52464C44UL,
    editor.replacement_buffer(),
    title(ReplaceWith, "Replace with"),
    one,
  )
  action(replace, 0x52504C31UL, change, one, can_replace)
  let all = () => editor.replace_all()
  action(
    replace,
    0x52504C41UL,
    title(ReplaceAll, "Replace all"),
    all,
    can_replace,
  )
  let flags = bar(0x464c4147UL)
  for
    i, (token, en) in [
      (WidgetText::IgnoreCase, "Ignore case"),
      (WholeWord, "Whole word"),
      (Regex, "Regex"),
    ] {
    let mask = 1 << i
    self.live_checkbox(
      sc,
      flags,
      part_key(key, 0x464c4100UL + i.to_uint64()),
      title(token, en),
      () => (editor.options.get() & mask) != 0,
      () => editor.options.update(f => f ^ mask),
    )
    |> ignore
  }
  if !inline {
    focus_scope(controls, autofocus=true)
  }
  controls
}
