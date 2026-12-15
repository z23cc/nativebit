///|
fn Studio::bounds(self : Studio) -> @nb.Rect {
  @nb.Rect::new(0, 0, Float::from_int(self.width), Float::from_int(self.height))
}

///|
fn caption(text : String, color : @nb.Color) -> @element.Element[Msg] {
  @element.text(text, color~, size_pt=12.0, wrap=false).overflow(Clip)
}

///|
fn files_panel(
  s : Studio,
  area : @nb.Rect,
  theme : @base.Theme,
) -> @element.Element[Msg] {
  let rows = s.rows
  let warning = s.file_notice != ""
  let controls_h : Float = if s.native_toolbar { 0 } else { 90 }
  let list = @base.virtual_list_view(
    s.list,
    event => {
      let path = match event {
        Activate(i) | SetActive(i) => rows.get(i).map(r => r.path)
        _ => None
      }
      Files(event, path)
    },
    theme,
    600UL,
    rows.length(),
    (area.h - controls_h - (if warning { 20.0 } else { 0.0 }) - 8)
    .max(1.0)
    .to_double(),
    (i, active, selected) => {
      let row = rows[i]
      let name = if row.path == "" { "Project" } else { row.name }
      let tag = match row.folder {
        Some(Loading) => "… "
        Some(Failed(_)) => "! "
        Some(Ready(watch_error=Some(_), ..)) => "! Manual refresh · "
        Some(Ready(truncated=true, ..)) => "⌄  Partial · "
        Some(_) => "⌄  "
        None => if row.kind == Directory { "›  " } else { "   " }
      }
      @element.div()
      .padding_xy(8.0 + Float::from_int(row.depth) * 12.0, 0.0)
      .radius(7)
      .bg(
        if selected {
          theme.bg_selected
        } else if active {
          theme.bg_hover
        } else {
          theme.bg_surface
        },
      )
      .justify_content(Center)
      .child(
        caption(
          tag +
          (if s.documents.get(row.path) is Some(doc) && doc.dirty() {
            "● "
          } else {
            ""
          }) +
          name,
          if row.kind == Directory && !selected {
            theme.accent
          } else {
            theme.text_primary
          },
        ),
      )
    },
    width_pt=(area.w - 12).max(1),
  )
  let panel = @element.div().bg(theme.bg_surface)
  if !s.native_toolbar {
    ignore(
      panel
      .child(
        @element.div()
        .row()
        .gap(4)
        .padding(6)
        .child(@base.button("Refresh", Refresh, theme, 601UL))
        .child(
          @base.button(
            "Buffers (" + s.paths().length().to_string() + ")",
            Picker(Open),
            theme,
            602UL,
            disabled=s.paths().is_empty(),
          ),
        ),
      )
      .child(
        @element.div()
        .padding_xy(6, 3)
        .child(
          @base.button(
            "Search project    ⇧⌘F",
            OpenSearch,
            theme,
            603UL,
            disabled=!s.can_search(),
          ),
        ),
      ),
    )
  }
  panel
  .child_opt(
    if warning {
      Some(caption(s.file_notice, theme.text_error).h_pt(20))
    } else {
      None
    },
  )
  .child(@element.div().padding_xy(6, 4).child(list))
}

///|
fn terminal_panel(
  s : Studio,
  area : @nb.Rect,
  theme : @base.Theme,
) -> @element.Element[Msg] {
  let shell = s.shell
  let rows = shell.screen.transcript()
  let lines : Array[@element.Element[Msg]] = []
  let end = (rows.length() - shell.rows + shell.screen.cursor().0 + 1).clamp(
    min=0,
    max=rows.length(),
  )
  for i in (end - shell.rows).max(0)..<end {
    lines.push(
      @element.text(
        rows[i],
        code=[],
        size_pt=12.0,
        color=theme.text_primary,
        wrap=false,
      )
      .h_pt(16.0)
      .overflow(Clip),
    )
  }
  @element.div()
  .w_pt(area.w)
  .h_pt(area.h)
  .padding_xy(10.0, 4.0)
  .gap(3.0)
  .child(caption(shell.status, theme.text_muted))
  .child(@element.div().flex_grow(1).overflow(Clip).children(lines))
  .child(
    @base.text_input_view(
      s.command,
      e => Input(e),
      theme,
      800UL,
      label="Local shell command",
      show_label=false,
      width_pt=(area.w - 20.0).max(1.0),
      disabled=!shell.writable,
    ),
  )
}

///|
fn view(s : Studio) -> @element.Element[Msg] {
  let theme : @base.Theme = {
    ..@base.Theme::dark(),
    bg_surface: @nb.Color::rgb(28, 30, 36),
    bg_elevated: @nb.Color::rgb(41, 44, 51),
    bg_input: @nb.Color::rgb(21, 23, 29),
    bg_hover: @nb.Color::rgb(55, 59, 68),
    bg_active: @nb.Color::rgb(68, 73, 84),
    bg_selected: @nb.Color::rgb(24, 92, 178),
    border: @nb.Color::rgb(62, 66, 75),
    accent: @nb.Color::rgb(105, 181, 255),
    text_muted: @nb.Color::rgb(174, 180, 192),
    radius_pt: 16,
  }
  let bounds = s.bounds()
  let page = @dock.dock_view(
    s.dock,
    e => Dock(e),
    bounds,
    theme,
    100UL,
    id => id,
    id => {
      guard s.dock.content_bounds(id, bounds) is Some(area) else {
        return @element.div()
      }
      let path = s.path
      match id {
        "Files" => files_panel(s, area, theme)
        "Terminal" => terminal_panel(s, area, theme)
        "Editor" => {
          let doc = s.documents[path]
          let warning = s.recovery.warning
          let shortcuts = [
            (@engine.chord_char(@engine.mod_meta, 's'), 1U),
            (@engine.chord_char(@engine.mod_meta, 'w'), 2U),
            (@engine.chord_char(@engine.mod_meta, 'p'), 3U),
            (@engine.chord_key(0U, @engine.vk_f6), 4U),
          ]
          if s.native_toolbar {
            shortcuts.push((@engine.chord_char(@engine.mod_meta, 'f'), 5U))
          }
          let header = if s.native_toolbar && !doc.confirm_reload {
            32.0F
          } else {
            48.0F
          }
          let editor = @editor.view(
            doc.buffer,
            doc.key,
            event => Edit(path, event),
            controls_theme=theme,
            find_open?=if s.native_toolbar { Some(s.find_open) } else { None },
            width_pt=area.w,
            height_pt=(area.h -
            header -
            (if warning == "" { 0.0 } else { 20.0 })).max(1),
          ).focus_scope(autofocus=s.focus_editor)
          if s.find_open {
            ignore(editor.on_dismiss(ToggleFind))
          }
          @element.div()
          .w_pt(area.w)
          .h_pt(area.h)
          .overflow(Clip)
          .keymap(shortcuts, command => {
            match command {
              1U => Save(path)
              2U => CloseBuffer(path)
              3U => Picker(Open)
              4U => NextBuffer
              _ => ToggleFind
            }
          })
          .child(document_bar(s, doc, theme, header))
          .child_opt(
            if warning != "" {
              Some(caption(warning, theme.text_error).h_pt(20))
            } else {
              None
            },
          )
          .child(editor)
          .map(event => FromEditor(doc.key, event))
        }
        _ =>
          @element.div()
          .padding(12)
          .gap(8)
          .child(caption("PROJECT   " + s.root, theme.text_primary))
          .child(
            caption(
              (s.documents.length() - 1).to_string() +
              " project buffers   ·   " +
              s.shell.seq.to_string() +
              " terminal chunks",
              theme.accent,
            ),
          )
          .child(
            caption(
              if s.recovery.store is Some(_) {
                "Draft recovery enabled"
              } else {
                "Draft recovery off"
              },
              theme.text_muted,
            ),
          )
      }
    },
    pill_tabs=true,
  )
  ignore(
    page.keymap(
      [(@engine.chord_char(@engine.mod_meta | @engine.mod_shift, 'f'), 1U)],
      _ => OpenSearch,
    ),
  )
  let overlays = []
  if s.recovery.exit_warning {
    overlays.push(recovery_dialog(s, theme))
  } else if s.pending_close is Some(path) {
    overlays.push(close_dialog(s, path, theme))
  } else if s.search.open {
    overlays.push(search_dialog(s, theme))
  } else if s.picker.open {
    if @base.command_palette_view(
        s.picker,
        event => Picker(event),
        theme,
        900UL,
        s.buffer_items(),
        width_pt=(bounds.w - 24).clamp(min=180, max=480),
        list_h_pt=(bounds.h - 156).clamp(min=60, max=320).to_double(),
        placeholder_header="Open buffers",
      )
      is Some(picker) {
      overlays.push(picker)
    }
  }
  if !overlays.is_empty() {
    ignore(page.opacity(0.45))
  }
  @element.layer_stack(@base.focus_scope(page), overlays)
}

///|
fn document_bar(
  s : Studio,
  doc : Document,
  theme : @base.Theme,
  height : Float,
) -> @element.Element[Msg] {
  let path = s.path
  let bar = @element.div()
    .row()
    .align_items(Center)
    .h_pt(height)
    .padding_xy(8, 0)
    .gap(8)
  if path == "" {
    return bar.child(
      caption(
        "Welcome.mbt   ·   " +
        (if doc.error != "" {
          doc.error
        } else if doc.recovered {
          "Recovered scratch buffer"
        } else if doc.dirty() {
          "Unsaved scratch buffer"
        } else {
          s.notice
        }),
        theme.text_muted,
      ),
    )
  }
  let busy = doc.buffer.is_composing()
  if !s.native_toolbar {
    ignore(
      bar.child(
        @base.button(
          "Save",
          Save(path),
          theme,
          701UL,
          disabled=doc.file is None ||
            busy ||
            !doc.dirty() ||
            doc.confirm_reload,
        ).flex_shrink(0),
      ),
    )
  }
  if doc.confirm_reload {
    // A second click at the previous Reload position must be harmless.
    return bar
      .child(
        @base.button("Keep editing", CancelReload(path), theme, 706UL).flex_shrink(
          0,
        ),
      )
      .child(
        @base.button("Discard & reload", ConfirmReload(path), theme, 705UL),
      )
      .child(caption("Discard edits to " + path + "?", theme.text_error))
  }
  let status = if doc.error != "" {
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
  if !s.native_toolbar {
    ignore(
      bar.child(
        @base.button("Reload", Reload(path), theme, 702UL, disabled=busy),
      ),
    )
  }
  ignore(
    bar
    .child(
      caption(
        status,
        if doc.error != "" {
          theme.text_error
        } else {
          @nb.Color::rgb(141, 194, 255)
        },
      ),
    )
    .child(caption(path, theme.text_primary).flex_grow(1)),
  )
  if !s.native_toolbar {
    ignore(
      bar.child(
        @base.button("Close", CloseBuffer(path), theme, 703UL, disabled=busy),
      ),
    )
  }
  bar
}

///|
fn close_dialog(
  s : Studio,
  path : String,
  theme : @base.Theme,
) -> @element.OverlayEntry[Msg] {
  let doc = s.documents[path]
  let title = if s.closing_window {
    "Unsaved changes before quitting"
  } else {
    "Save before closing?"
  }
  let name = if path == "" { "Welcome (scratch)" } else { path }
  let actions = @element.div()
    .row()
    .gap(8)
    .child(@base.button("Cancel", CancelClose(path), theme, 1UL))
  // Review sits on a separate row. Neither click of a double-click can reach Discard.
  if s.review_next {
    ignore(
      actions.child(
        @base.button("Review next", ReviewNext(path), theme, 4UL, primary=true),
      ),
    )
  }
  let decisions = @element.div()
    .row()
    .gap(8)
    .child(
      @base.button(
        "Discard",
        DiscardAndClose(path),
        theme,
        2UL,
        disabled=s.review_next,
      ),
    )
  if doc.file is Some(_) {
    ignore(
      decisions.child(
        @base.button(
          "Save & close",
          SaveAndClose(path),
          theme,
          3UL,
          primary=true,
          disabled=s.review_next,
        ),
      ),
    )
  }
  let body = @element.div()
    .gap(14)
    .child(@element.text(name, color=theme.text_primary, size_pt=14))
    .child(
      @element.text(
        if doc.error != "" {
          doc.error
        } else if doc.file is None {
          "Copy your edits before discarding this draft."
        } else {
          "Discarding removes your unsaved edits."
        },
        color=if doc.error != "" { theme.text_error } else { theme.text_muted },
        size_pt=13,
      ),
    )
    .child(actions)
    .child(decisions)
  @base.dialog(
    title,
    body,
    _ => CancelClose(path),
    theme,
    doc.key + 1000UL,
    width_pt=(s.bounds().w - 24).clamp(min=180, max=420),
    dismiss_on_outside=false,
  )
}

///|
fn recovery_dialog(
  s : Studio,
  theme : @base.Theme,
) -> @element.OverlayEntry[Msg] {
  let body = @element.div()
    .gap(14)
    .child(
      caption(
        "The last recovery file may still contain old drafts.",
        theme.text_primary,
      ),
    )
    .child(
      @element.div()
      .row()
      .gap(8)
      .child(@base.button("Cancel", CancelExit, theme, 1UL))
      .child(@base.button("Retry", RetryRecovery, theme, 2UL, primary=true))
      .child(@base.button("Quit anyway", LeaveRecovery, theme, 3UL)),
    )
  @base.dialog(
    "Could not clear recovery data",
    body,
    _ => CancelExit,
    theme,
    930UL,
    width_pt=(s.bounds().w - 24).clamp(min=180, max=420),
    dismiss_on_outside=false,
  )
}
