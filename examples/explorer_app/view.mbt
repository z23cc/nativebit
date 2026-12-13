///|
fn short(text : String) -> String {
  if text.length() <= 256 {
    text
  } else {
    String::from_iter(text.iter().take(240)) + "…"
  }
}

///|
fn label(
  text : String,
  size : Float,
  color : @nb.Color,
) -> @element.Element[Msg] {
  @element.text(short(text), size_pt=size, color~, wrap=false).overflow(Clip)
}

///|
fn palette(dark : Bool) -> @base.Theme {
  let theme = if dark { @base.Theme::dark() } else { @base.Theme::light() }
  let accent = if dark {
    @nb.Color::rgb(114, 208, 188)
  } else {
    @nb.Color::rgb(4, 105, 99)
  }
  {
    ..theme,
    accent,
    focus_ring: accent,
    bg_selected: @nb.Color::rgb(23, 92, 105),
    font_size_pt: 13.0,
    row_h_pt: line_pitch,
    padding_pt: 8.0,
  }
}

///|
fn settings(s : State, t : @base.Theme, width : Float) -> @element.Element[Msg] {
  let theme = @base.column(
      [
        label("Appearance", 16.0, t.text_primary),
        @base.toggle_switch("Dark mode", s.dark, Theme, t, 801UL),
      ],
      gap=12.0,
    )
    .padding(14.0)
    .bg(t.bg_elevated)
    .radius(8.0)
  let size = @base.column(
      [
        label(
          "Text size · " + s.font.value.to_int().to_string() + " pt",
          16.0,
          t.text_primary,
        ),
        @base.slider_view(
          s.font,
          ev => Font(ev),
          "Text size",
          t,
          802UL,
          min=12.0,
          max=18.0,
          step=1.0,
          width_pt=180.0,
        ),
      ],
      gap=12.0,
    )
    .padding(14.0)
    .bg(t.bg_elevated)
    .radius(8.0)
  @base.column(
    [
      @base.grid(
        [theme, size],
        columns=if width < 490.0 { 1 } else { 2 },
        gap=12.0,
      ),
      label("Keyboard", 16.0, t.text_primary),
      label(
        "F2   File      F3   Matches      F4   Settings",
        13.0,
        t.text_muted,
      ),
      label("Right-click a cell to copy its line.", 13.0, t.text_muted),
    ],
    gap=14.0,
  ).w_pt(width)
}

///|
fn records(
  s : State,
  t : @base.Theme,
  width : Float,
  height : Float,
) -> @element.Element[Msg] {
  let matches = s.page == Matches
  let n = s.rows.length()
  let columns = [
    @base.DataGridColumn::new(
      1UL,
      "Line",
      width_pt=74.0,
      sortable=s.batch is None,
    ),
  ]
  if matches {
    columns.push(
      @base.DataGridColumn::new(
        2UL,
        "File",
        width_pt=if width < 440.0 { 96.0 } else { 164.0 },
        sortable=s.batch is None,
      ),
    )
  }
  columns.push(@base.DataGridColumn::new(3UL, "Text", sortable=s.batch is None))
  let title = if matches {
    if s.query == "" {
      "Search across all files"
    } else {
      "“" + short(s.query) + "”"
    }
  } else {
    s.docs[s.current].name
  }
  let heading = @base.row(
      [
        label(title, 15.0, t.text_primary).w_pt(0.0).flex_grow(1.0),
        label(
          n.to_string() +
          (match (matches, n) {
            (true, 1) => " match"
            (true, _) => " matches"
            (false, 1) => " line"
            (false, _) => " lines"
          }),
          13.0,
          t.text_muted,
        ),
      ],
      gap=6.0,
    )
    .align_items(Center)
    .h_pt(34.0)
  let table = if n == 0 {
    @base.column([
      label(
        if s.query == "" {
          "Type a search and press Enter."
        } else {
          "No matches"
        },
        14.0,
        t.text_muted,
      ),
    ])
    .align_items(Center)
    .justify_content(Center)
    .h_pt(height + 35.0)
    .bg(t.bg_elevated)
  } else {
    @base.data_grid_view(
      s.grid,
      ev => Table(ev),
      t,
      table_key,
      columns,
      n,
      height.to_double(),
      row => row_key(s, row),
      k => if row_key(s, s.cursor) == k { Some(s.cursor) } else { None },
      fn(row, col, selected) {
        let id = s.rows[row]
        let text = match columns[col].id {
          1UL => (id % stride + 1).to_string()
          2UL => s.docs[id / stride].name
          _ => short(source(s, id))
        }
        let cell_theme = if columns[col].id == 3UL {
          { ..t, font_size_pt: Float::from_double(s.font.value), }
        } else {
          t
        }
        @base.data_grid_text_cell(text, cell_theme, selected~, muted=col == 0)
      },
      on_row_context=(row, x, y) => Context(row, x, y),
      row_label=row => {
        let id = s.rows[row]
        let prefix = if s.grid.selected_key == Some(row_key(s, row)) {
          "Selected · "
        } else {
          ""
        }
        prefix +
        s.docs[id / stride].name +
        " · " +
        (id % stride + 1).to_string() +
        " · " +
        short(source(s, id))
      },
      width_pt=width,
    ).keymap(
      [
        (@engine.chord_key(0U, @engine.vk_home), 1U),
        (@engine.chord_key(0U, @engine.vk_end), 2U),
      ],
      id => Edge(id == 2U),
    )
  }
  let position = match s.grid.selected_key {
    Some(key) => {
      let id = key.to_int() - 1
      s.docs[id / stride].name + " · Line " + (id % stride + 1).to_string()
    }
    None => "No selection"
  }
  let footer_items = [
    label(position, 13.0, t.text_primary).w_pt(0.0).flex_grow(1.0),
  ]
  let feedback = match s.copy_status {
    Idle => None
    Writing(_) => Some("Copying…")
    Finished(Done) => Some("Copied")
    Finished(Denied) => Some("Copy denied")
    Finished(_) => Some("Copy unavailable")
  }
  if feedback is Some(text) {
    footer_items.push(label(text, 12.0, t.text_primary))
  }
  footer_items.push(@base.button("Copy line", Copy, t, 303UL, disabled=n == 0))
  let footer = @base.row(footer_items, gap=8.0).align_items(Center).h_pt(46.0)
  // A held Copy press belongs to the visible results, even if the final
  // search slice replaces the table before pointer-up.
  @base.column([heading, table, @base.divider(t), footer])
  .key(s.table_generation)
  .w_pt(width)
}

///|
fn view(s : State) -> @element.Element[Msg] {
  let t = palette(s.dark)
  let compact = s.width < 800.0 || s.height < 470.0
  let pad : Float = if compact { 10.0 } else { 18.0 }
  let w = (s.width - pad * 2.0).max(280.0)
  let h = (s.height - pad * 2.0).max(336.0)
  let right = if compact { w } else { w - s.split.size_pt - 18.0 }
  let actions : Array[@element.Element[Msg]] = [
    @base.text_input_view(
      s.input,
      ev => Input(ev),
      t,
      21UL,
      label="Search files",
      input_h_pt=34.0,
    )
    .w_pt(0.0)
    .flex_grow(1.0),
    @base.button(
      "Search",
      Search,
      t,
      22UL,
      primary=true,
      disabled=s.batch is Some(_),
    ),
    @base.button("Clear", Clear, t, 23UL),
  ]
  let bindings = [
    (@engine.chord_key(0U, @engine.vk_f2), 1U),
    (@engine.chord_key(0U, @engine.vk_f3), 2U),
    (@engine.chord_key(0U, @engine.vk_f4), 3U),
    (@engine.chord_key(0U, @engine.vk_escape), 4U),
  ]
  if s.desktop is Some(_) {
    actions.push(@base.button("Open files", RequestFiles(Choose), t, 24UL))
    bindings.push((@engine.chord_char(@engine.mod_ctrl, 'O'), 5U))
    bindings.push((@engine.chord_char(@engine.mod_meta, 'O'), 5U))
  }
  let toolbar = @base.row(actions, gap=8.0)
    .align_items(End)
    .h_pt(58.0)
    .flex_shrink(0.0)
  let active = match s.page {
    File => 101UL
    Matches => 102UL
    Settings => 103UL
    Recent => 104UL
  }
  let body_h = h - 58.0 - 12.0 - 34.0
  let height = (body_h - 45.0 - 34.0 - 35.0 - 47.0).max(48.0)
  let panel = if s.page == Settings {
    settings(s, t, right)
  } else if s.page == Recent {
    recent_panel(s, t, right)
  } else {
    records(s, t, right, height)
  }
  let pages = [
    @base.TabItem::new(101UL, "File", Navigate(File)),
    @base.TabItem::new(102UL, "Matches", Navigate(Matches)),
    @base.TabItem::new(103UL, "Settings", Navigate(Settings)),
  ]
  if s.desktop is Some(_) {
    pages.push(@base.TabItem::new(104UL, "Recent", Navigate(Recent)))
  }
  let tabs = @base.tabs("View", pages, active, panel, t, 100UL, gap=10.0)
    .w_pt(right)
    .h_pt(body_h)
  let body = if compact {
    tabs
  } else {
    let sidebar = @base.column(
        [
          label("FILES", 12.0, t.text_muted),
          @base.tree_view(
            s.tree,
            ev => Tree(ev),
            "Files",
            items(s),
            file_key(s.current),
            t,
            199UL,
            width_pt=s.split.size_pt - 16.0,
          ),
        ],
        gap=12.0,
      )
      .padding_xy(8.0, 12.0)
      .bg(t.bg_elevated)
      .radius(8.0)
      .h_pt(body_h)
    @base.split_pane_view(
      s.split,
      ev => Split(ev),
      sidebar,
      tabs,
      t,
      30UL,
      min_pt=164.0,
      max_pt=360.0,
      label="Resize sidebar",
      handle_pt=18.0,
    ).h_pt(body_h)
  }
  let status = match (s.batch, s.search, s.sort) {
    (Some(batch), _, _) => {
      let progress = @base.progress(
        "Opening files",
        import_progress(batch),
        t,
        500UL,
      )
      if batch.can_cancel() {
        // A held press must not cancel a replacement batch on release.
        let cancel_key = 0x494D500000000000UL + s.ticket.to_uint64()
        @base.row(
          [
            progress.w_pt(0.0).flex_grow(1.0),
            @base.button("Cancel import", CancelImport, t, cancel_key),
          ],
          gap=12.0,
        ).align_items(Center)
      } else {
        progress.w_pt(w)
      }
    }
    (_, Some(job), _) =>
      task_status(
        "Searching",
        search_progress(s, job),
        "Cancel search",
        CancelSearch,
        t,
        502UL,
      )
    (_, _, Some(job)) =>
      task_status(
        "Sorting",
        sort_progress(job, s.rows.length()),
        "Cancel sort",
        CancelSort,
        t,
        504UL,
      )
    (None, None, None) => {
      let info = if s.notice == "" {
        if s.docs.length() == 1 {
          "1 file  /  UTF-8"
        } else {
          s.docs.length().to_string() + " files  /  UTF-8"
        }
      } else {
        s.notice
      }
      let children = [
        @element.text(info, size_pt=12.0, color=t.text_muted, wrap=true)
        .w_pt(0.0)
        .flex_grow(1.0)
        .overflow(Clip),
      ]
      if compact {
        children.push(
          @base.button(
            "Next file",
            NextFile,
            t,
            501UL,
            disabled=s.docs.length() < 2,
          ),
        )
      } else {
        children.push(
          label(
            if s.desktop is Some(_) {
              "Drop up to 8 files  ·  8 MiB total"
            } else {
              "F2  File     F3  Matches     F4  Settings"
            },
            12.0,
            t.text_muted,
          ),
        )
      }
      @base.row(children).align_items(Center)
    }
  }
  let root = @base.column([
      toolbar,
      @element.div().h_pt(12.0),
      body,
      @base.column([status]).justify_content(Center).h_pt(34.0),
    ])
    .key(s.workspace_key)
    .padding(pad)
    .bg(t.bg_surface)
    .w(Pct(100.0))
    .h(Pct(100.0))
    .overflow(Clip)
    .keymap(bindings, id => {
      match id {
        1U => Navigate(File)
        2U => Navigate(Matches)
        3U => Navigate(Settings)
        5U => RequestFiles(Choose)
        _ => CancelTask
      }
    })
  @element.layer_stack(
    @base.focus_scope(root),
    @base.menu_view(
      s.menu,
      ev => Menu(ev),
      t,
      0UL,
      menu_items,
      root_placement=ViewportOffset(s.at.0, s.at.1),
    ),
  )
}

///|
fn task_status(
  label_text : String,
  progress : Float,
  cancel_text : String,
  cancel : Msg,
  t : @base.Theme,
  key : UInt64,
) -> @element.Element[Msg] {
  @base.row(
    [
      label(label_text + "…", 12.0, t.text_muted),
      @base.progress(label_text, progress, t, key).w_pt(0.0).flex_grow(1.0),
      @base.button(cancel_text, cancel, t, key + 1UL),
    ],
    gap=12.0,
  ).align_items(Center)
}
