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
    (area.h - (if warning { 70.0 } else { 50.0 })).max(1.0).to_double(),
    (i, active, selected) => {
      let row = rows[i]
      let name = if row.path == "" { "Project" } else { row.name }
      let tag = match row.folder {
        Some(Loading) => "… "
        Some(Failed(_)) => "! "
        Some(Ready(watch_error=Some(_), ..)) => "! Manual refresh · "
        Some(Ready(truncated=true, ..)) => "−  Partial · "
        Some(_) => "−  "
        None => if row.kind == Directory { "+  " } else { "   " }
      }
      @element.div()
      .padding_xy(10.0 + Float::from_int(row.depth) * 12.0, 0.0)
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
          if row.kind == Directory {
            theme.accent
          } else {
            theme.text_primary
          },
        ),
      )
    },
    width_pt=area.w,
  )
  @element.div()
  .child(
    @element.div()
    .row()
    .gap(4)
    .padding(6)
    .child(@base.button("Refresh", Refresh, theme, 601UL))
    .child(
      @base.button(
        "Next buffer",
        NextBuffer,
        theme,
        602UL,
        disabled=s.documents.length() <= 2,
      ),
    ),
  )
  .child_opt(
    if warning {
      Some(caption(s.file_notice, theme.text_error).h_pt(20))
    } else {
      None
    },
  )
  .child(list)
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
  let theme = @base.Theme::dark()
  let bounds = s.bounds()
  @dock.dock_view(s.dock, e => Dock(e), bounds, theme, 100UL, id => id, id => {
    guard s.dock.content_bounds(id, bounds) is Some(area) else {
      return @element.div()
    }
    let path = s.path
    match id {
      "Files" => files_panel(s, area, theme)
      "Terminal" => terminal_panel(s, area, theme)
      "Editor" => {
        let doc = s.documents[path]
        @element.div()
        .w_pt(area.w)
        .h_pt(area.h)
        .overflow(Clip)
        .keymap([(@engine.chord_char(@engine.mod_meta, 's'), 1U)], _ => {
          Save(path)
        })
        .child(document_bar(s, doc, theme))
        .child(
          @editor.view(
            doc.buffer,
            doc.key,
            event => Edit(path, event),
            width_pt=area.w,
            height_pt=(area.h - 48.0).max(1),
          ),
        )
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
            "Save each edited file before closing Studio.",
            theme.text_muted,
          ),
        )
    }
  })
}

///|
fn document_bar(
  s : Studio,
  doc : Document,
  theme : @base.Theme,
) -> @element.Element[Msg] {
  let path = s.path
  let bar = @element.div()
    .row()
    .align_items(Center)
    .h_pt(48)
    .padding_xy(8, 0)
    .gap(8)
  if doc.file is None {
    return bar.child(
      caption("Welcome.mbt   ·   " + s.notice, theme.text_muted),
    )
  }
  let busy = doc.buffer.is_composing()
  let buttons = bar.child(
    @base.button(
      "Save",
      Save(path),
      theme,
      701UL,
      disabled=busy || !doc.dirty() || doc.confirm_reload,
    ).flex_shrink(0),
  )
  if doc.confirm_reload {
    // A second click at the previous Reload position must be harmless.
    return buttons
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
    "Unsaved"
  } else {
    "Saved"
  }
  buttons
  .child(@base.button("Reload", Reload(path), theme, 702UL, disabled=busy))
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
  .child(caption(path, theme.text_primary).flex_grow(1))
}
