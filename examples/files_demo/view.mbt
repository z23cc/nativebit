///|
let list_key : UInt64 = @element.hash_key_str("files-tree")

///|
fn label(
  text : String,
  size : Float,
  color : @nb.Color,
) -> @element.Element[Msg] {
  @element.text(@engine.sanitize_single_line(text), size_pt=size, color~).overflow(
    Clip,
  )
}

///|
fn folder_status(folder : @filetree.FolderStatus?) -> String {
  match folder {
    Some(Loading) => "Loading…"
    Some(Failed(reason)) => reason
    Some(Ready(truncated=true, watch_error=Some(_))) =>
      "Partial listing · Live updates unavailable"
    Some(Ready(truncated=true, ..)) => "Partial listing"
    Some(Ready(watch_error=Some(_), ..)) => "Live updates unavailable"
    _ => ""
  }
}

///|
fn tree_row(
  row : @filetree.Row,
  selected : Bool,
  theme : @base.Theme,
) -> @element.Element[Msg] {
  let name = if row.path == "" { "Root folder" } else { row.name }
  let ink = if selected { theme.accent } else { theme.text_primary }
  let disclosure = if row.kind == Directory && row.path != "" {
    let open = row.folder is Some(_)
    let action = if open { "Collapse " } else { "Expand " }
    @element.div()
    .w_pt(26.0)
    .h(Pct(100.0))
    .align_items(Center)
    .justify_content(Center)
    .child(label(if open { "▾" } else { "▸" }, 14.0, ink))
    .on_click(Toggle(row.path))
    .ax(role=Button, label=action + name)
  } else {
    @element.div().w_pt(26.0)
  }
  let icon = match row.kind {
    Directory => if row.folder is Some(_) { "folder.fill" } else { "folder" }
    File => "doc"
    Symlink => "arrow.turn.up.right"
    Other => "questionmark.square"
  }
  @base.row(
    [
      @element.div().w_pt(Float::from_int(row.depth) * 15.0),
      disclosure,
      @element.icon(SfSymbol(icon, 14.0, 0), size_pt=14.0, color=ink),
      label(name, 14.0, ink).flex_grow(1.0).flex_shrink(1.0),
      label(folder_status(row.folder), 12.0, theme.text_muted).flex_shrink(1.0),
    ],
    gap=7.0,
  )
  .padding_xy(10.0, 0.0)
  .w(Pct(100.0))
  .align_items(Center)
  .overflow(Clip)
  .bg(if selected { theme.bg_selected } else { theme.bg_elevated })
  .hover_bg(if selected { theme.bg_selected } else { theme.bg_hover })
  .on_click(Pick(row.path))
  .ax(role=ListOption(selected, false), label=name)
}

///|
fn view(state : State, snapshot : Bool) -> @element.Element[Msg] {
  let theme = @base.Theme::light()
  let selected = state.tree.selected()
  let active = state.rows
    .search_by(row => selected == Some(row.path))
    .unwrap_or(-1)
  let details = match state.rows.get(active) {
    Some(row) => {
      let kind = match row.kind {
        Directory => "Folder"
        File => "File"
        Symlink => "Symbolic link"
        Other => "Other"
      }
      if row.path == "" {
        kind
      } else {
        kind + " · " + row.path
      }
    }
    None => "Select a file or folder"
  }
  let title = @base.column(
      [
        label("Files", 24.0, theme.text_primary),
        label(state.root, 13.0, theme.text_muted),
      ],
      gap=4.0,
    )
    .flex_grow(1.0)
    .flex_shrink(1.0)
    .overflow(Clip)
  let header = @base.row([title], gap=12.0).h_pt(60.0).align_items(Center)
  let header = if snapshot {
    header.child(@base.button("Refresh", Refresh, theme, 1UL))
  } else {
    header
  }
  let list = @element.virtual_list(
      list_key,
      state.rows.length(),
      30.0,
      (state.height - 168.0).max(0.0),
      state.bucket,
      bucket => Scroll(bucket),
      index => {
        let row = state.rows[index]
        tree_row(row, selected == Some(row.path), theme)
      },
      active_row=active,
      on_active=index => MoveTo(index),
      on_activate=index => Activate(index),
    )
    .w(Pct(100.0))
    .ax(role=List, label="Files and folders")
    .focus_outline(2.0, theme.focus_ring, offset_pt=2.0)
    .radius(8.0)
    .bg(theme.bg_elevated)
  let footer = @base.column(
      [
        label(details, 13.0, theme.text_primary),
        label(
          if state.notice == "" {
            "Use the arrow keys to select a row. Press Return to expand or collapse a folder."
          } else {
            state.notice
          },
          12.0,
          theme.text_muted,
        ),
      ],
      gap=4.0,
    )
    .h_pt(44.0)
    .justify_content(Center)
  @base.column([header, list, footer], gap=12.0)
  .padding(20.0)
  .w(Pct(100.0))
  .h(Pct(100.0))
  .overflow(Clip)
  .bg(theme.bg_surface)
}
