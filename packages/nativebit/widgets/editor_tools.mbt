///|
priv struct EditorTools {
  ui : Ui
  assist : EditorAssist
  mut inspect : () -> Unit
  mut actions : () -> Unit
  folds : @signal.Signal[(FoldMap, Int32)?]
}

///|
fn EditorTools::decorations(
  self : EditorTools,
  palette : Palette,
) -> Array[@engine.CodeDecoration] {
  let out : Array[@engine.CodeDecoration] = []
  let editor = self.assist.editor
  if editor.is_composing() {
    return out
  }
  for i, pair in editor.selections() {
    if i > 0 {
      out.push(Secondary(pair.0, pair.1))
    }
  }
  for issue in self.assist.issues() {
    out.push(
      Squiggle(
        issue.start,
        issue.end,
        if issue.severity is Error {
          palette.text_error
        } else {
          palette.accent
        },
      ),
    )
  }
  out
}

///|
fn EditorTools::fold(self : EditorTools) -> Unit {
  let editor = self.assist.editor
  guard !editor.is_composing() else { return }
  let map = self.assist.fold_map()
  let line = map.line_of(editor.doc.state().focus)
  let mut focus = line
  for i = line; i >= 0; i = i - 1 {
    if map.ends.get(i) is Some(end) && line <= end {
      map.toggle(i) |> ignore
      focus = i
      break
    }
  }
  self.assist.cancel_completion() |> ignore
  self.folds.set(Some((map, focus)))
}

///|
fn EditorTools::issue(self : EditorTools, forward : Bool) -> Unit {
  let assist = self.assist
  if assist.issues().is_empty() {
    assist.diagnose(ui=self.ui) |> ignore
  }
  assist.jump_diagnostic(forward) |> ignore
}

///|
fn EditorTools::bindings(
  self : EditorTools,
  keys : Array[(UInt32, () -> Unit)],
) -> Unit {
  let editor = self.assist.editor
  let mods = @engine.mod_alt | @engine.mod_shift
  for
    (key, dx, dy) in [
      (@engine.vk_left, -1, 0),
      (@engine.vk_right, 1, 0),
      (@engine.vk_up, 0, -1),
      (@engine.vk_down, 0, 1),
    ] {
    keys.push(
      (@engine.chord_key(mods, key), () => self.assist.extend_columns(dx, dy)),
    )
  }
  if self.assist.definition is Some(go) {
    keys.push(
      (
        @engine.chord_key(0U, @engine.vk_f12),
        () => go(editor.doc.state().focus),
      ),
    )
  }
  keys.push((@engine.chord_key(0U, @engine.vk_f1), self.inspect))
  for m in [@engine.mod_meta, @engine.mod_ctrl] {
    if self.assist.actions is Some(_) {
      keys.push((@engine.chord_char(m, '.'), self.actions))
    }
    keys.push(
      (
        @engine.chord_char(m, 'd'),
        () => editor.select_next_occurrence() |> ignore,
      ),
    )
    keys.push(
      (@engine.chord_char(m | @engine.mod_shift, 'o'), () => self.fold()),
    )
  }
  keys.push(
    (
      @engine.chord_key(@engine.mod_ctrl, @engine.vk_space),
      () => self.assist.complete() |> ignore,
    ),
  )
  keys.push((@engine.chord_key(0U, @engine.vk_f8), () => self.issue(true)))
  keys.push(
    (
      @engine.chord_key(@engine.mod_shift, @engine.vk_f8),
      () => self.issue(false),
    ),
  )
  if self.assist.current_completion() is Pending(_) {
    keys.push(
      (
        @engine.chord_key(0U, @engine.vk_escape),
        () => self.assist.cancel_completion() |> ignore,
      ),
    )
  } else if self.assist.snippet is Some(_) {
    keys.push(
      (
        @engine.chord_key(0U, @engine.vk_escape),
        () => self.assist.end_snippet(),
      ),
    )
  } else if editor.selections().length() > 1 {
    keys.push(
      (
        @engine.chord_key(0U, @engine.vk_escape),
        () => editor.clear_secondary_selections() |> ignore,
      ),
    )
  }
}

///|
fn Ui::editor_tools(
  self : Ui,
  sc : @signal.Scope,
  root : @signal.NodeHandle,
  key : UInt64,
  field : @signal.NodeHandle,
  t : EditorTools,
) -> Unit {
  let assist = t.assist
  let editor = assist.editor
  sc.effect(() => {
    editor.doc.display() |> ignore
    if assist.columns is Some(c) &&
      (c.map.source != editor.text() || c.ranges != editor.selections()) {
      assist.columns = None
    }
    if assist.snippet is Some(s) && !editor.is_composing() {
      let (a, b) = editor.selection_range()
      if !editor.in_sync() ||
        !s.stops.any(t => t.id == s.order[s.index] && t.a <= a && b <= t.b) {
        assist.snippet = None
      }
    }
  })
  self.driver.on_blur(field, () => {
    if assist.snippet is Some(_) {
      assist.end_snippet()
    }
    if assist.current_completion() is Pending(_) {
      assist.cancel_completion() |> ignore
    }
  })
  |> ignore
  let bar = self.add_box(sc, root, 0UL, layout={
    ..@engine.LayoutStyle::default().with_h(Pt(30.0)),
    direction: Row,
    align_items: Center,
    gap: 4.0,
    pad_l: 4.0,
    pad_r: 4.0,
    flex_shrink: 0.0,
    overflow: Clip,
  })
  fn tool(
    tag : UInt64,
    label : () -> String,
    help : () -> String,
    run : () -> Unit,
  ) -> Unit {
    let action = self.button(
      sc,
      bar,
      part_key(key, tag),
      label,
      () => {
        self.driver.focus_id(field.id()) |> ignore
        run()
      },
      focusable=false,
      enabled=() => !editor.is_composing(),
      layout=l => {
        ..l.with_h(Pt(24.0)),
        pad_l: 6.0,
        pad_r: 6.0,
        pad_t: 0.0,
        pad_b: 0.0,
      },
    )
    self.tooltip(sc, part_key(key, tag + 16UL), action, help)
  }
  tool(
    0x454401UL,
    () => self.word(SelectNext, "Select next"),
    () => self.word(SelectNextHint, "Add next occurrence · Cmd/Ctrl+D"),
    () => editor.select_next_occurrence() |> ignore,
  )
  tool(
    0x454402UL,
    () => self.word(Fold, "Fold"),
    () => self.word(FoldHint, "Folded source · Cmd/Ctrl+Shift+O"),
    () => t.fold(),
  )
  if editor.language() is MoonBit {
    tool(
      0x454403UL,
      () => self.word(Complete, "Complete"),
      () => self.word(CompleteHint, "Completions · Ctrl+Space"),
      () => assist.complete() |> ignore,
    )
    tool(
      0x454404UL,
      () => self.word(Issues, "Issues"),
      () => self.word(IssuesHint, "Next issue · F8   Previous · Shift+F8"),
      () => t.issue(true),
    )
  }
  let status = () => {
    if assist.current_completion() is Pending(_) && assist.provider is Some(_) {
      return self.word(Completing, "Completing…")
    }
    if assist.diagnostic_at_caret() is Some(issue) {
      return issue.message
    }
    let n = editor.selections().length()
    if n > 1 {
      return self.word(Cursors(n), "\{n} cursors")
    }
    let count = assist.issues().length()
    if count == 0 {
      if assist.provider_status is Some(status) {
        status()
      } else {
        ""
      }
    } else if count == 1 {
      self.word(IssueCount(count), "1 issue")
    } else {
      self.word(IssueCount(count), "\{count} issues")
    }
  }
  let message = self.text(
    sc,
    bar,
    status,
    key=part_key(key, 0x454405UL),
    size=12.0,
    color=p => p.text_muted,
    wrap=false,
    layout={ ..@engine.LayoutStyle::default(), flex_grow: 1.0, overflow: Clip, },
  )
  self.tooltip(sc, part_key(key, 0x454410UL), message, status, when=() => {
    status() != ""
  })
  self.live_dialog(
    sc,
    part_key(key, 0x454420UL),
    () => assist.completion_index() >= 0,
    () => self.word(Completions, "Completions"),
    (s, panel) => {
      let active = s.signal(assist.completion_index())
      let list = self.list(
        s,
        panel,
        part_key(key, 0x454421UL),
        () => {
          if assist.current_completion() is Open(_, items, _, _) {
            items.length()
          } else {
            0
          }
        },
        viewport_h=self.metrics.peek().row_h_pt * 6.0,
        active~,
        selected=s.signal(-1),
        (rs, row, i, state) => {
          self.editor_option(rs, row, state, () => {
            if assist.current_completion() is Open(_, items, _, _) {
              items.get(i).unwrap_or("")
            } else {
              ""
            }
          })
        },
        on_activate=i => {
          if assist.current_completion() is Open(req, items, _, accept) &&
            i >= 0 &&
            i < items.length() {
            assist.completion.set(Open(req, items, i, accept))
            assist.accept_completion() |> ignore
          }
        },
      )
      self.bind_ax_label(s, list.node(), () => {
        self.word(Suggestions, "Suggestions")
      })
    },
    _ => assist.cancel_completion() |> ignore,
    width=() => 320.0,
    dismiss_on_outside=true,
  )
  |> ignore
  self.live_dialog(
    sc,
    part_key(key, 0x454430UL),
    () => t.folds.get() is Some(_),
    () => self.word(FoldedSource, "Folded source"),
    (s, panel) => {
      guard t.folds.peek() is Some((map, initial)) else { return }
      self.fold_list(s, panel, key, t, map, initial)
    },
    _ => t.folds.set(None),
    width=() => 510.0,
    dismiss_on_outside=true,
  )
  |> ignore
}

///|
fn Ui::editor_option(
  self : Ui,
  sc : @signal.Scope,
  row : @signal.NodeHandle,
  state : RowState,
  label : () -> String,
) -> Unit {
  row.bind_paint(() => {
    if (state.active)() {
      Some({
        ..@engine.PaintStyle::default(),
        bg: self.palette.get().bg_selected,
      })
    } else {
      None
    }
  })
  let text = self.text(
    sc,
    row,
    label,
    size=13.0,
    color=p => {
      if (state.active)() {
        p.text_selected(under=p.bg_elevated)
      } else {
        p.text_primary
      }
    },
    wrap=false,
    layout={
      ..@engine.LayoutStyle::default(),
      pad_l: 6.0,
      pad_t: 4.0,
      overflow: Clip,
      flex_grow: 1.0,
    },
  )
  self.driver.set_ax_hidden(text, true) |> ignore
  sc.effect(() => {
    self.driver.set_ax_label(row, label()) |> ignore
    self.driver.set_ax_role(row, Some(ListOption(false, (state.active)())))
    |> ignore
  })
}

///|
fn Ui::fold_list(
  self : Ui,
  sc : @signal.Scope,
  panel : @signal.NodeHandle,
  key : UInt64,
  t : EditorTools,
  map : FoldMap,
  initial : Int32,
) -> Unit {
  let active = sc.signal(initial)
  let revision = sc.signal(0)
  let source = (i : Int32) => {
    revision.get() |> ignore
    map.source_line(i)
  }
  let fold_g = t.assist.guides.map(g => g.bind_fold((self, sc, map, revision)))
  let toggle = (collapse : Bool) => {
    if source(active.peek()) is Some(line) &&
      map.is_folded(line) != collapse &&
      map.toggle(line) {
      revision.update(n => n + 1)
    }
  }
  self.text(
    sc,
    panel,
    () => self.word(FoldKeys, "← Fold    → Expand    Enter to edit line"),
    size=12.0,
    color=p => p.text_muted,
  )
  |> ignore
  let list = self.list(
    sc,
    panel,
    part_key(key, 0x454431UL),
    () => {
      revision.get() |> ignore
      map.rows.length()
    },
    viewport_h=self.metrics.peek().row_h_pt * 9.0,
    active~,
    selected=sc.signal(-1),
    (rs, row, i, state) => {
      if fold_g is Some(fg) {
        fg(row, i)
      }
      self.editor_option(rs, row, state, () => {
        guard source(i) is Some(line) else { return "" }
        let mark = if map.is_folded(line) {
          "▸"
        } else if map.ends.contains(line) {
          "▾"
        } else {
          "  "
        }
        "\{line + 1}  \{mark}  \{map.line_text(line)}"
      })
    },
    row_key=i => (source(i).unwrap_or(-1) + 1).to_uint64(),
    index_of=id => map.visible_line(id.to_int() - 1),
    on_activate=i => {
      t.folds.set(None)
      let editor = t.assist.editor
      guard editor.text() == map.source &&
        !editor.is_composing() &&
        source(i) is Some(line) else {
        return
      }
      let start = map.starts[line]
      editor.select_range(start, start + map.line_text(line).length()) |> ignore
    },
  )
  self.bind_ax_label(sc, list.node(), () => {
    self.word(SourceLines, "Source lines")
  })
  self.driver.on_keys(list.node(), () => {
    [
      (@engine.chord_key(0U, @engine.vk_left), () => toggle(true)),
      (@engine.chord_key(0U, @engine.vk_right), () => toggle(false)),
    ]
  })
  |> ignore
}
