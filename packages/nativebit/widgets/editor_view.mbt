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
/// The Find bar's count: the matches of a non-empty query, else `idle`.
fn CodeEditor::count_label(self : CodeEditor, ui : Ui, idle : String) -> String {
  let error = self.find_error()
  if !error.is_empty() {
    ui.word(
      if error == "Search limit" {
        SearchLimit
      } else {
        InvalidRegex
      },
      error,
    )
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
  find_open? : () -> Bool,
  size? : () -> (Float, Float),
  assist? : EditorAssist,
) -> @signal.NodeHandle {
  let tools = assist
    .filter(a => physical_equal(a.editor, editor))
    .map(a => EditorTools::{ ui: self, assist: a, folds: sc.signal(None), })
  let root = self.add_box(sc, parent, key)
  root.bind_layout(() => {
    let (w, h) = match size {
      Some(size) => size()
      None => (width, height)
    }
    {
      ..@engine.LayoutStyle::default().with_w(Pt(w)).with_h(Pt(h)),
      direction: Column,
      overflow: Clip,
    }
  })
  root.bind_paint(() => {
    Some({ ..@engine.PaintStyle::default(), bg: self.palette.get().bg_input, })
  })
  let size : Float = 14.0
  let mono = @engine.TextStyle::default().with_family(Mono)
  let text_style = () => {
    ..mono,
    font_size_pt: size,
    color: self.palette.get().text_primary,
  }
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
        pad_r: 9.0,
        pad_t: 8.0,
        pad_b: 8.0,
      },
      code=() => editor.display_spans(),
      line_numbers=() => self.palette.get().text_muted,
      tab_inserts=true,
      on_edit_op=op => editor.type_code(op),
      keys=() => {
        let keys = editor.shortcuts()
        if tools is Some(t) {
          t.bindings(keys)
        }
        keys
      },
    )
    .unwrap()
  let scene = self.scene()
  let field_id = field.id()
  sc.effect(() => {
    let style = text_style()
    if scene.is_valid(field_id) {
      scene.set_text_style(field_id, style) |> ignore
    }
  })
  self.driver.bind_code_commands(
    field,
    handle=selector => editor.multi_command(selector),
    copy=() => editor.copy_ranges(),
    same=pair => editor.repeat_selection(pair),
  )
  |> ignore
  self.bind_ax_label(sc, field, () => self.word(CodeEditor, "Code editor"))
  if tools is Some(t) {
    let hover : @signal.Signal[EditorDiagnostic?] = sc.signal(None)
    self.driver.bind_code_decorations(
      field,
      () => t.decorations(self.palette.get()),
      on_hover=offset => {
        let issue = match offset {
          Some(at) => {
            let issues = t.assist.issues()
            issues
            .search_by(d => d.start <= at && at < d.end)
            .map(i => issues[i])
          }
          None => None
        }
        hover.set_if_changed(issue) |> ignore
      },
    )
    |> ignore
    self.tooltip(
      sc,
      part_key(key, 0x454440UL),
      outer,
      () => if hover.get() is Some(d) { d.message } else { "" },
      when=() => hover.get() is Some(d) && t.assist.issues().contains(d),
    )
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
  let edit_bar = bar(0x45444954UL)
  if inline {
    self.button(
      sc,
      edit_bar,
      part_key(key, 0x554E444FUL),
      () => self.word(Undo, "Undo"),
      () => editor.undo() |> ignore,
      enabled=() => editor.can_undo(),
    )
    |> ignore
    self.button(
      sc,
      edit_bar,
      part_key(key, 0x5245444FUL),
      () => self.word(Redo, "Redo"),
      () => editor.redo() |> ignore,
      enabled=() => editor.can_redo(),
    )
    |> ignore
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
  let find_bar = bar(0x46494E44UL)
  caption(find_bar, 0x46434150UL, () => self.word(Find, "Find"))
  let find_box = self.text_input(
    sc,
    find_bar,
    part_key(key, 0x46494C44UL),
    editor.query_buffer(),
    show_label=false,
    on_submit=_ => editor.find_next() |> ignore,
    width=120.0,
    layout=grow,
  )
  self.bind_ax_label(sc, find_box, () => self.word(Find, "Find"))
  self.button(
    sc,
    find_bar,
    part_key(key, 0x50524556UL),
    () => self.word(Previous, "Previous"),
    () => editor.find_previous() |> ignore,
    enabled=has_matches,
  )
  |> ignore
  self.button(
    sc,
    find_bar,
    part_key(key, 0x4E455854UL),
    () => self.word(Next, "Next"),
    () => editor.find_next() |> ignore,
    enabled=has_matches,
  )
  |> ignore
  let replace_bar = bar(0x5245504CUL)
  caption(replace_bar, 0x52434150UL, () => self.word(Replace, "Replace"))
  let replace_box = self.text_input(
    sc,
    replace_bar,
    part_key(key, 0x52464C44UL),
    editor.replacement_buffer(),
    show_label=false,
    on_submit=_ => editor.replace_current() |> ignore,
    width=120.0,
    layout=grow,
  )
  self.bind_ax_label(sc, replace_box, () => {
    self.word(ReplaceWith, "Replace with")
  })
  self.button(
    sc,
    replace_bar,
    part_key(key, 0x52504C31UL),
    () => self.word(Replace, "Replace"),
    () => editor.replace_current() |> ignore,
    enabled=can_replace,
  )
  |> ignore
  self.button(
    sc,
    replace_bar,
    part_key(key, 0x52504C41UL),
    () => self.word(ReplaceAll, "Replace all"),
    () => editor.replace_all() |> ignore,
    enabled=can_replace,
  )
  |> ignore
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
      () => self.word(token, en),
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
