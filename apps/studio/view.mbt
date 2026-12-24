///|
fn Studio::bounds(self : Studio) -> @nb.Rect {
  @nb.Rect::new(0, 0, Float::from_int(self.width), Float::from_int(self.height))
}

///|
/// Subscribes the calling binding to every change, compositions in any of the Studio's text fields
/// included: those reach the buffers without passing `update`.
fn Studio::watch_input(self : Studio) -> Unit {
  self.watch()
  self.command.display() |> ignore
  self.search.edit.display() |> ignore
  if self.documents.get(self.path) is Some(doc) {
    doc.buffer.buffer().display() |> ignore
    doc.buffer.query_buffer().display() |> ignore
    doc.buffer.replacement_buffer().display() |> ignore
  }
}

///|
fn studio_palette() -> @widgets.Palette {
  {
    ..@widgets.Palette::dark(),
    bg_surface: @nb.Color::rgb(28, 30, 36),
    bg_elevated: @nb.Color::rgb(41, 44, 51),
    bg_input: @nb.Color::rgb(21, 23, 29),
    bg_hover: @nb.Color::rgb(55, 59, 68),
    bg_active: @nb.Color::rgb(68, 73, 84),
    bg_selected: @nb.Color::rgb(24, 92, 178),
    border: @nb.Color::rgb(62, 66, 75),
    accent: @nb.Color::rgb(105, 181, 255),
    text_muted: @nb.Color::rgb(174, 180, 192),
  }
}

///|
fn fixed(w : Float, h : Float) -> @engine.LayoutStyle {
  @engine.LayoutStyle::default().with_w(Pt(w.max(0))).with_h(Pt(h.max(0)))
}

///|
/// One line of 12 pt text, clipped.
fn caption(
  ui : @widgets.Ui,
  sc : @signal.Scope,
  parent : @signal.NodeHandle,
  text : () -> String,
  color : (@widgets.Palette) -> @nb.Color,
  layout~ : @engine.LayoutStyle = @engine.LayoutStyle::default(),
) -> @signal.NodeHandle {
  ui.text(sc, parent, text, size=12.0, color~, layout={
    ..layout,
    overflow: Clip,
  })
}

///|
/// `build` for the current `key()` in its own scope of `sc`, rebuilt when the key changes and
/// gone while it is 0. Disposing that scope retires the layers declared in it.
fn keyed_scope(
  sc : @signal.Scope,
  key : () -> UInt64,
  build : (@signal.Scope, UInt64) -> Unit,
) -> Unit {
  let live : Array[(UInt64, @signal.Scope)] = []
  sc.effect(() => {
    let wanted = key()
    if live is [(current, _)] && current == wanted {
      return
    }
    for entry in live {
      entry.1.dispose()
    }
    live.clear()
    if wanted != 0UL {
      let child = sc.child()
      live.push((wanted, child))
      sc.graph().untrack(() => build(child, wanted))
    }
  })
  sc.on_cleanup(() => {
    for entry in live {
      entry.1.dispose()
    }
    live.clear()
  })
}

///|
fn files_panel(
  ui : @widgets.Ui,
  s : Studio,
  sc : @signal.Scope,
  body : @signal.NodeHandle,
  area : () -> @nb.Rect,
) -> Unit {
  let panel = ui.surface(sc, body, paint=p => {
    ..@engine.PaintStyle::default(),
    bg: p.bg_surface,
  })
  panel.bind_layout(() => {
    let r = area()
    { ..fixed(r.w, r.h), direction: Column, }
  })
  let controls_h : Float = if s.native_toolbar { 0 } else { 90 }
  if !s.native_toolbar {
    let top = ui.row(sc, panel, gap=4)
    top.write_layout({
      ..@engine.LayoutStyle::default(),
      direction: Row,
      gap: 4,
      pad_l: 6,
      pad_r: 6,
      pad_t: 6,
      pad_b: 6,
      flex_shrink: 0,
    })
    |> ignore
    ui.button(sc, top, 601UL, () => "Refresh", () => s.send(Refresh)) |> ignore
    ui.button(
      sc,
      top,
      602UL,
      () => {
        s.watch()
        "Buffers (" + s.paths().length().to_string() + ")"
      },
      () => s.send(OpenPicker),
      enabled=() => {
        s.watch()
        !s.paths().is_empty()
      },
    )
    |> ignore
    let search = ui.row(sc, panel)
    search.write_layout({
      ..@engine.LayoutStyle::default(),
      direction: Row,
      pad_l: 6,
      pad_r: 6,
      pad_t: 3,
      pad_b: 3,
      flex_shrink: 0,
    })
    |> ignore
    ui.button(
      sc,
      search,
      603UL,
      () => "Search project    ⇧⌘F",
      () => s.send(OpenSearch),
      enabled=() => {
        s.watch_input()
        s.can_search()
      },
    )
    |> ignore
  }
  let warning = () => {
    s.watch()
    s.file_notice != ""
  }
  @signal.show_in(sc, panel, warning, c => {
    let row = ui.new_box(c, 0UL, layout={
      ..@engine.LayoutStyle::default().with_h(Pt(20)),
      flex_shrink: 0,
      pad_l: 6,
    })
    caption(
      ui,
      c,
      row,
      () => {
        s.watch()
        s.file_notice
      },
      p => p.text_error,
    )
    |> ignore
    row
  })
  let wrap = ui.column(sc, panel)
  wrap.write_layout({
    ..@engine.LayoutStyle::default(),
    direction: Column,
    flex_grow: 1,
    pad_l: 6,
    pad_r: 6,
    pad_t: 4,
    pad_b: 4,
  })
  |> ignore
  let list_h = () => {
    let r = area()
    (r.h - controls_h - (if warning() { 20.0 } else { 0.0 }) - 8)
    .max(1.0)
    .to_double()
  }
  let siblings = sc.memo(() => {
    s.watch()
    let n = s.rows.length()
    let parents = Array::make(n + 1, n)
    let counts = Array::make(n + 1, 0)
    let ranks = Array::make(n, 0)
    let owners = Array::make(n, n)
    for i, row in s.rows {
      let d = row.depth.clamp(min=0, max=i)
      let parent = parents[d]
      owners[i] = parent
      counts[parent] += 1
      ranks[i] = counts[parent]
      parents[d + 1] = i
    }
    Array::makei(n, i => @signal.AxPosition::new(ranks[i], counts[owners[i]]))
  })
  let list = ui.list(
    sc,
    wrap,
    600UL,
    () => {
      s.watch()
      s.rows.length()
    },
    viewport_h=sc.graph().untrack(list_h),
    active=s.active,
    selected=s.selected,
    (rs, row_node, i, state) => {
      rs.effect(() => {
        s.watch()
        guard s.rows.get(i) is Some(row) else { return }
        ui.driver.set_ax_role(
          row_node,
          Some(
            TreeItem({
              position: siblings.get()[i],
              level: row.depth + 1,
              selected: (state.selected)(),
              active: (state.active)(),
              expanded: if row.path != "" && row.kind == Directory {
                Some(row.folder is Some(_))
              } else {
                None
              },
            }),
          ),
        )
        |> ignore
        ui.driver.set_ax_label(
          row_node,
          if row.path == "" {
            "Project"
          } else {
            row.name
          },
        )
        |> ignore
      })
      ui.driver.on_ax_expand(row_node, want => {
        let index = match ui.driver.input_record() {
          Some(k) =>
            s.rows
            .search_by(r => s.row_ids.get(r.path) == Some(k))
            .unwrap_or(-1)
          None => i
        }
        if s.rows.get(index) is Some(row) &&
          row.path != "" &&
          row.kind == Directory &&
          (row.folder is Some(_)) != want {
          s.send(Files(Activate(index), Some(row.path)))
        }
      })
      |> ignore
      let item = ui.surface(rs, row_node, paint=p => {
        ..@engine.PaintStyle::default(),
        bg: if (state.selected)() {
          p.bg_selected
        } else if (state.active)() {
          p.bg_hover
        } else {
          p.bg_surface
        },
        radius: @nb.Corners::all(7),
      })
      ui.driver.set_ax_hidden(item, true) |> ignore
      item.bind_layout(() => {
        s.watch()
        let depth = s.rows.get(i).map(r => r.depth).unwrap_or(0)
        {
          ..@engine.LayoutStyle::default().with_w(Pct(100.0)).with_h(Pct(100.0)),
          direction: Row,
          align_items: Center,
          pad_l: 8.0 + Float::from_int(depth) * 12.0,
          pad_r: 8.0,
        }
      })
      caption(
        ui,
        rs,
        item,
        () => {
          s.watch()
          guard s.rows.get(i) is Some(row) else { return "" }
          let name = if row.path == "" { "Project" } else { row.name }
          let tag = match row.folder {
            Some(Loading) => "… "
            Some(Failed(_)) => "! "
            Some(Ready(watch_error=Some(_), ..)) => "! Manual refresh · "
            Some(Ready(truncated=true, ..)) => "⌄  Partial · "
            Some(_) => "⌄  "
            None => if row.kind == Directory { "›  " } else { "   " }
          }
          let dirty = if s.documents.get(row.path) is Some(doc) &&
            doc.text.get() is Some(snapshot) &&
            doc.dirty_text(snapshot.committed) {
            "● "
          } else {
            ""
          }
          tag + dirty + name
        },
        p => {
          s.watch()
          if s.rows.get(i) is Some(row) &&
            row.kind == Directory &&
            !(state.selected)() {
            p.accent
          } else {
            p.text_primary
          }
        },
      )
      |> ignore
    },
    on_activate=i => s.send(Files(Activate(i), s.rows.get(i).map(r => r.path))),
    row_key=i => {
      match s.rows.get(i) {
        Some(row) => s.row_id(row.path)
        None => 0UL
      }
    },
    index_of=k => s.rows.search_by(r => s.row_ids.get(r.path) == Some(k)),
    label="Files",
  )
  ui.driver.set_ax_role(list.node(), Some(Tree)) |> ignore
  sc.effect(() => list.set_viewport_h(list_h()) |> ignore)
}

///|
fn terminal_panel(
  ui : @widgets.Ui,
  s : Studio,
  sc : @signal.Scope,
  body : @signal.NodeHandle,
  area : () -> @nb.Rect,
) -> Unit {
  let shell = s.shell
  let panel = ui.column(sc, body, gap=3)
  panel.bind_layout(() => {
    let r = area()
    {
      ..fixed(r.w, r.h),
      direction: Column,
      gap: 3,
      pad_l: 10,
      pad_r: 10,
      pad_t: 4,
      pad_b: 4,
    }
  })
  caption(
    ui,
    sc,
    panel,
    () => {
      s.watch()
      shell.status
    },
    p => p.text_muted,
    layout={ ..@engine.LayoutStyle::default(), flex_shrink: 0, },
  )
  |> ignore
  let screen = ui.new_box(sc, 0UL, layout={
    ..@engine.LayoutStyle::default(),
    flex_grow: 1,
    overflow: Clip,
  })
  panel.append(screen) |> ignore
  let lines = @signal.NodeHandle::text(
    sc,
    ui.driver.scene(),
    ui.next_key(),
    "",
    style={
      ..@engine.TextStyle::default(),
      font_size_pt: 12.0,
      color: ui.palette.peek().text_primary,
      wrap: false,
    }.with_format(family=Mono),
  )
  screen.append(lines) |> ignore
  lines.bind_text(() => {
    s.watch()
    let rows = shell.screen.transcript()
    let end = (rows.length() - shell.rows + shell.screen.cursor().0 + 1).clamp(
      min=0,
      max=rows.length(),
    )
    let out = StringBuilder()
    for i in (end - shell.rows).max(0)..<end {
      if i > (end - shell.rows).max(0) {
        out.write_char('\n')
      }
      out.write_string(rows[i])
    }
    out.to_string()
  })
  ui.text_input(
    sc,
    panel,
    800UL,
    s.command,
    label="Local shell command",
    show_label=false,
    enabled=() => {
      s.watch()
      shell.writable
    },
    on_submit=line => s.send(Submit(line)),
    layout=l => { ..l.with_w(Pct(100.0)), flex_shrink: 0, },
  )
  |> ignore
}

///|
fn activity_panel(
  ui : @widgets.Ui,
  s : Studio,
  sc : @signal.Scope,
  body : @signal.NodeHandle,
) -> Unit {
  let panel = ui.column(sc, body, gap=8)
  panel.write_layout({
    ..@engine.LayoutStyle::default(),
    direction: Column,
    gap: 8,
    pad_l: 12,
    pad_r: 12,
    pad_t: 12,
    pad_b: 12,
  })
  |> ignore
  caption(ui, sc, panel, () => "PROJECT   " + s.root, p => p.text_primary)
  |> ignore
  caption(
    ui,
    sc,
    panel,
    () => {
      s.watch()
      (s.documents.length() - 1).to_string() +
      " project buffers   ·   " +
      s.shell.seq.to_string() +
      " terminal chunks"
    },
    p => p.accent,
  )
  |> ignore
  caption(
    ui,
    sc,
    panel,
    () => {
      s.watch()
      if s.recovery.store is Some(_) {
        "Draft recovery enabled"
      } else {
        "Draft recovery off"
      }
    },
    p => p.text_muted,
  )
  |> ignore
}

///|
/// The document bar's height: the native toolbar leaves only the status line.
fn Studio::header_h(self : Studio) -> Float {
  if self.native_toolbar &&
    !(self.documents.get(self.path) is Some(doc) && doc.confirm_reload) {
    32.0
  } else {
    48.0
  }
}

///|
/// Keys of the Editor page; a key names the document it was bound for, so a key aimed at a buffer
/// that has since been replaced does nothing.
fn Studio::editor_keys(self : Studio) -> Array[(UInt32, () -> Unit)] {
  guard self.documents.get(self.path) is Some(doc) else { return [] }
  let path = self.path
  let key = doc.key
  let send = (msg : Msg) => self.send(FromEditor(key, msg))
  let primary = (key : Char, msg : Msg) => {
    @widgets.Shortcut::primary(@engine.mod_meta, key, msg).unwrap().bind(send)
  }
  let keys = [
    primary('s', Save(path)),
    primary('w', CloseBuffer(path)),
    primary('p', OpenPicker),
    (@engine.chord_key(0U, @engine.vk_f6), () => send(NextBuffer)),
  ]
  if self.language_server is Some(_) && path.has_suffix(".mbt") {
    keys.push(
      (@engine.chord_key(0U, @engine.vk_f2), () => send(Navigate(Rename))),
    )
    keys.push(primary('t', Navigate(ProjectSymbols)))
    keys.push(
      (
        @engine.chord_char(@engine.mod_shift | @engine.mod_meta, 'm'),
        () => send(Navigate(Problems)),
      ),
    )
    keys.push(
      (@engine.chord_char(@engine.mod_ctrl, '.'), () => send(Navigate(Fix))),
    )
    keys.push(
      (@engine.chord_key(0U, @engine.vk_f12), () => send(Navigate(Definition))),
    )
    keys.push(
      (
        @engine.chord_key(@engine.mod_ctrl, @engine.vk_f12),
        () => send(Navigate(References)),
      ),
    )
    keys.push(
      (
        @engine.chord_key(@engine.mod_shift, @engine.vk_f12),
        () => send(Navigate(Signature)),
      ),
    )
    keys.push(
      (
        @engine.chord_char(@engine.mod_ctrl, '-'),
        () => send(Navigate(History(false))),
      ),
    )
    for c in ['-', '_'] {
      keys.push(
        (
          @engine.chord_char(@engine.mod_ctrl | @engine.mod_shift, c),
          () => send(Navigate(History(true))),
        ),
      )
    }
    self.watch()
  }
  if self.native_toolbar {
    keys.push(primary('f', ToggleFind))
  }
  let notice = self.language is Some(session) && session.message() is Some(_)
  if self.find_open || notice {
    keys.push(
      (
        @engine.chord_key(0U, @engine.vk_escape),
        () => {
          if notice && self.owns_editor(key) {
            send(Navigate(Dismiss))
          } else if self.find_open {
            send(ToggleFind)
          }
        },
      ),
    )
  }
  keys
}

///|
fn editor_panel(
  ui : @widgets.Ui,
  s : Studio,
  sc : @signal.Scope,
  body : @signal.NodeHandle,
  area : () -> @nb.Rect,
) -> Unit {
  let panel = ui.column(sc, body)
  panel.bind_layout(() => {
    let r = area()
    { ..fixed(r.w, r.h), direction: Column, overflow: Clip, }
  })
  ui.driver.on_keys(panel, () => s.editor_keys()) |> ignore
  let bar = ui.column(sc, panel)
  bar.bind_layout(() => {
    s.watch()
    {
      ..@engine.LayoutStyle::default().with_h(Pt(s.header_h())),
      direction: Column,
      flex_shrink: 0,
    }
  })
  @signal.for_each_in(
    sc,
    bar,
    () => {
      s.watch()
      guard s.documents.get(s.path) is Some(doc) else { return [] }
      let mode = if s.path == "" {
        0UL
      } else if doc.confirm_reload {
        2UL
      } else {
        1UL
      }
      [doc.key * 4UL + mode]
    },
    (c, _) => document_bar(ui, s, c, s.path),
  )
  @signal.show_in(
    sc,
    panel,
    () => {
      s.watch()
      s.recovery.warning != ""
    },
    c => {
      let row = ui.new_box(c, 0UL, layout={
        ..@engine.LayoutStyle::default().with_h(Pt(20)),
        flex_shrink: 0,
        pad_l: 8,
      })
      caption(
        ui,
        c,
        row,
        () => {
          s.watch()
          s.recovery.warning
        },
        p => p.text_error,
      )
      |> ignore
      row
    },
  )
  let holder = ui.column(sc, panel)
  holder.write_layout({
    ..@engine.LayoutStyle::default(),
    direction: Column,
    flex_grow: 1,
  })
  |> ignore
  // The editor is mounted once per document and follows the panel's size, so a resize keeps its
  // field, scroll position, composition and focus.
  let size = () => {
    s.watch()
    let r = area()
    let warning : Float = if s.recovery.warning == "" { 0 } else { 20 }
    (r.w, (r.h - s.header_h() - warning).max(1))
  }
  @signal.for_each_in(
    sc,
    holder,
    () => {
      s.watch()
      guard s.documents.get(s.path) is Some(doc) else { return [] }
      [doc.key]
    },
    (c, _) => {
      let doc = s.documents[s.path]
      let (w, h) = ui.driver.graph().untrack(size)
      let frame = ui.new_box(c, 0UL)
      frame.bind_layout(() => {
        let (w, h) = size()
        fixed(w, h)
      })
      doc.text.retain_until(c) |> ignore
      let assist = ui.driver.graph().untrack(() => s.editor_assist(c, doc))
      if s.language is Some(session) &&
        physical_equal(session.editor, doc.buffer) {
        // for_each_in mounts a replacement before retiring the old document.
        // Each session needs distinct layer keys during that overlap.
        s.problem_views(ui, c, session)
        s.rename_dialog(ui, c, session)
        s.symbol_picker(ui, c, session)
        ui.command_palette(
          c,
          ui.next_key(),
          session.references,
          () => {
            match session.results {
              Some(results) => results.items
              None => []
            }
          },
          id => s.pick_reference(session, id),
          title=() => {
            if s.language_drafts {
              "Project references · disk index"
            } else {
              "Project references"
            }
          },
          placeholder="Filter by file or line",
          width=(s.bounds().w - 24).clamp(min=180, max=560),
        )
        |> ignore
      }
      let field = ui.code_editor(
        c,
        frame,
        doc.key,
        doc.buffer,
        assist~,
        width=w,
        height=h,
        size~,
        find_open?=if s.native_toolbar {
          Some(() => {
            s.watch()
            s.find_open
          })
        } else {
          None
        },
      )
      s.mounted = Some((doc.key, field))
      c.on_cleanup(() => s.unmounted(field))
      // A new field has no layout yet, so `focus_id` would refuse it; an autofocus scope
      // settles after layout, and the field is the first control under `frame`.
      if s.focus_editor {
        s.focus_editor = false
        @widgets.focus_scope(frame, autofocus=true)
      }
      frame
    },
  )
}

///|
fn document_bar(
  ui : @widgets.Ui,
  s : Studio,
  sc : @signal.Scope,
  path : String,
) -> @signal.NodeHandle {
  let doc = s.documents[path]
  let send = (msg : Msg) => s.send(FromEditor(doc.key, msg))
  let bar = ui.new_box(sc, 0UL)
  bar.bind_layout(() => {
    s.watch()
    {
      ..@engine.LayoutStyle::default().with_h(Pt(s.header_h())),
      direction: Row,
      align_items: Center,
      gap: 8,
      pad_l: 8,
      pad_r: 8,
    }
  })
  if path == "" {
    caption(
      ui,
      sc,
      bar,
      () => {
        s.watch_input()
        "Welcome.mbt   ·   " +
        (if doc.error != "" {
          doc.error
        } else if doc.recovered {
          "Recovered scratch buffer"
        } else if doc.dirty() {
          "Unsaved scratch buffer"
        } else {
          s.notice
        })
      },
      p => p.text_muted,
    )
    |> ignore
    return bar
  }
  let busy = () => {
    s.watch_input()
    doc.buffer.is_composing()
  }
  let keep = (l : @engine.LayoutStyle) => { ..l, flex_shrink: 0, }
  if !s.native_toolbar {
    ui.button(
      sc,
      bar,
      701UL,
      () => "Save",
      () => send(Save(path)),
      enabled=() => {
        !busy() && doc.file is Some(_) && doc.dirty() && !doc.confirm_reload
      },
      layout=keep,
    )
    |> ignore
  }
  fn message() -> String? {
    s.watch()
    if s.language is Some(session) && physical_equal(session.editor, doc.buffer) {
      session.message()
    } else {
      None
    }
  }
  if doc.confirm_reload {
    // A second click at the previous Reload position must be harmless.
    ui.button(
      sc,
      bar,
      706UL,
      () => "Keep editing",
      () => send(CancelReload(path)),
      layout=keep,
    )
    |> ignore
    ui.button(
      sc,
      bar,
      705UL,
      () => "Discard & reload",
      () => send(ConfirmReload(path)),
      layout=keep,
    )
    |> ignore
    let status = ui.column(sc, bar)
    caption(ui, sc, status, () => "Discard edits to " + path + "?", p => {
      p.text_error
    })
    |> ignore
    @signal.show_in(sc, status, () => message() is Some(_), c => {
      caption(ui, c, status, () => message().unwrap_or(""), p => p.text_primary)
    })
    return bar
  }
  if !s.native_toolbar {
    ui.button(
      sc,
      bar,
      702UL,
      () => "Reload",
      () => send(Reload(path)),
      enabled=() => !busy(),
      layout=keep,
    )
    |> ignore
  }
  caption(
    ui,
    sc,
    bar,
    () => {
      s.watch_input()
      if doc.error != "" {
        doc.error
      } else if doc.dirty() {
        if doc.recovered {
          "Recovered · Unsaved"
        } else {
          "Unsaved"
        }
      } else {
        "Saved"
      }
    },
    p => {
      s.watch()
      if doc.error != "" {
        p.text_error
      } else {
        @nb.Color::rgb(141, 194, 255)
      }
    },
    layout={ ..@engine.LayoutStyle::default(), flex_shrink: 0, },
  )
  |> ignore
  caption(ui, sc, bar, () => message().unwrap_or(path), p => p.text_primary, layout={
    ..@engine.LayoutStyle::default(),
    flex_grow: 1,
    flex_shrink: 1,
  })
  |> ignore
  if !s.native_toolbar {
    ui.button(
      sc,
      bar,
      703UL,
      () => "Close",
      () => send(CloseBuffer(path)),
      enabled=() => !busy(),
      layout=keep,
    )
    |> ignore
  }
  bar
}

///|
fn dialog_width(s : Studio, widest : Float) -> () -> Float {
  () => {
    s.watch()
    (s.bounds().w - 24).clamp(min=180, max=widest)
  }
}

///|
fn close_dialog(
  ui : @widgets.Ui,
  s : Studio,
  sc : @signal.Scope,
  path : String,
) -> Unit {
  let doc = s.documents[path]
  let send = (msg : Msg) => s.send(FromEditor(doc.key, msg))
  let title = if s.closing_window {
    "Unsaved changes before quitting"
  } else {
    "Save before closing?"
  }
  let name = if path == "" { "Welcome (scratch)" } else { path }
  let key = doc.key + 1000UL
  ui.dialog(
    sc,
    key,
    () => true,
    title,
    (c, panel) => {
      ui.text(c, panel, () => name, size=14, color=p => p.text_primary)
      |> ignore
      ui.text(
        c,
        panel,
        () => {
          s.watch()
          if doc.error != "" {
            doc.error
          } else if doc.file is None {
            "Copy your edits before discarding this draft."
          } else {
            "Discarding removes your unsaved edits."
          }
        },
        size=13,
        color=p => {
          s.watch()
          if doc.error != "" {
            p.text_error
          } else {
            p.text_muted
          }
        },
        wrap=true,
      )
      |> ignore
      let actions = ui.row(c, panel, gap=8)
      ui.button(c, actions, @widgets.part_key(key, 1), () => "Cancel", () => {
        send(CancelClose(path))
      })
      |> ignore
      // Review sits on a separate row. Neither click of a double-click can reach Discard.
      @signal.show_in(
        c,
        actions,
        () => {
          s.watch()
          s.review_next
        },
        rc => {
          let slot = ui.new_box(rc, 0UL)
          ui.button(
            rc,
            slot,
            @widgets.part_key(key, 4),
            () => "Review next",
            () => send(ReviewNext(path)),
            primary=true,
          )
          |> ignore
          slot
        },
      )
      let decisions = ui.row(c, panel, gap=8)
      let open = () => {
        s.watch()
        !s.review_next
      }
      ui.button(
        c,
        decisions,
        @widgets.part_key(key, 2),
        () => "Discard",
        () => send(DiscardAndClose(path)),
        enabled=open,
      )
      |> ignore
      if doc.file is Some(_) {
        ui.button(
          c,
          decisions,
          @widgets.part_key(key, 3),
          () => "Save & close",
          () => send(SaveAndClose(path)),
          primary=true,
          enabled=open,
        )
        |> ignore
      }
    },
    _ => send(CancelClose(path)),
    width=dialog_width(s, 420),
    dismiss_on_outside=false,
  )
  |> ignore
}

///|
fn recovery_dialog(ui : @widgets.Ui, s : Studio, sc : @signal.Scope) -> Unit {
  ui.dialog(
    sc,
    930UL,
    () => {
      s.watch()
      s.recovery.exit_warning
    },
    "Could not clear recovery data",
    (c, panel) => {
      caption(
        ui,
        c,
        panel,
        () => "The last recovery file may still contain old drafts.",
        p => p.text_primary,
      )
      |> ignore
      let row = ui.row(c, panel, gap=8)
      ui.button(c, row, @widgets.part_key(930, 1), () => "Cancel", () => {
        s.send(CancelExit)
      })
      |> ignore
      ui.button(
        c,
        row,
        @widgets.part_key(930, 2),
        () => "Retry",
        () => s.send(RetryRecovery),
        primary=true,
      )
      |> ignore
      ui.button(c, row, @widgets.part_key(930, 3), () => "Quit anyway", () => {
        s.send(LeaveRecovery)
      })
      |> ignore
    },
    _ => s.send(CancelExit),
    width=dialog_width(s, 420),
    dismiss_on_outside=false,
  )
  |> ignore
}

///|
fn Studio::overlay_open(self : Studio) -> Bool {
  self.recovery.exit_warning ||
  self.pending_close is Some(_) ||
  self.search.open ||
  (self.language is Some(session) && session.location_picker_open()) ||
  self.commands.get().open ||
  self.picker.get().open
}

///|
/// The Studio window: the dock with its four pages and, above it, at most one of the quit warning,
/// the close confirmation, project search and the two palettes.
fn view(
  ui : @widgets.Ui,
  s : Studio,
  sc : @signal.Scope,
  root : @signal.NodeHandle,
) -> Bool {
  guard studio_extensions(ui, s, sc) is Some(host) else { return false }
  let page = ui.surface(sc, root, paint=p => {
    s.watch()
    {
      ..@engine.PaintStyle::default(),
      bg: p.bg_surface,
      opacity: if s.overlay_open() {
        0.45
      } else {
        1.0
      },
    }
  })
  page.bind_layout(() => {
    s.watch()
    let r = s.bounds()
    fixed(r.w, r.h)
  })
  // On the root: with nothing focused, as at launch, only the root's bindings answer.
  ui.driver.on_keys(root, () => {
    let keys = host.bindings()
    keys.push(
      (
        @engine.chord_char(@engine.mod_meta | @engine.mod_shift, 'p'),
        () => s.send(OpenCommands(host.items())),
      ),
    )
    keys
  })
  |> ignore
  let bounds = () => {
    s.watch()
    s.bounds()
  }
  @graphics.install_svg(ui.driver) |> ignore
  @dock.dock_view(
    ui,
    sc,
    page,
    100UL,
    s.dock,
    bounds,
    id => host.panel_title(id),
    (c, body, id) => host.mount_panel(c, body, id) |> ignore,
  )
  |> ignore
  recovery_dialog(ui, s, sc)
  keyed_scope(
    sc,
    () => {
      s.watch()
      guard !s.recovery.exit_warning &&
        s.pending_close is Some(path) &&
        s.documents.get(path) is Some(doc) else {
        return 0UL
      }
      doc.key
    },
    (c, _) => {
      guard s.pending_close is Some(path) else { return }
      close_dialog(ui, s, c, path)
    },
  )
  search_dialog(ui, s, sc)
  ui.command_palette(
    sc,
    900UL,
    s.picker,
    () => {
      s.watch()
      s.buffer_items()
    },
    id => s.send(PickBuffer(id)),
    title=() => "Open buffers",
    placeholder="Open buffers",
    width=(s.bounds().w - 24).clamp(min=180, max=480),
  )
  |> ignore
  ui.command_palette(
    sc,
    901UL,
    s.commands,
    () => host.items(),
    id => host.run(id) |> ignore,
    title=() => "Commands",
    width=(s.bounds().w - 24).clamp(min=180, max=480),
  )
}
