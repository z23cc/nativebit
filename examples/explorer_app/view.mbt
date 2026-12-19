///|
/// Compares by identity: `update` copies a field's value only when it changes it.
priv struct Same[T](T)

///|
impl[T] Eq for Same[T] with fn equal(a, b) {
  physical_equal(a.0, b.0)
}

///|
fn short(text : String) -> String {
  if text.length() <= 256 {
    text
  } else {
    String::from_iter(text.iter().take(240)) + "…"
  }
}

///|
fn primary_text(p : @widgets.Palette) -> @nb.Color {
  p.text_primary
}

///|
fn muted_text(p : @widgets.Palette) -> @nb.Color {
  p.text_muted
}

///|
fn palette(dark : Bool) -> @widgets.Palette {
  let base = if dark {
    @widgets.Palette::dark()
  } else {
    @widgets.Palette::light()
  }
  let accent = if dark {
    @nb.Color::rgb(114, 208, 188)
  } else {
    @nb.Color::rgb(4, 105, 99)
  }
  {
    ..base,
    accent,
    focus_ring: accent,
    bg_selected: @nb.Color::rgb(23, 92, 105),
  }
}

///|
let explorer_metrics : @widgets.Metrics = {
  ..@widgets.Metrics::regular(),
  font_size_pt: 13.0,
  row_h_pt: line_pitch,
  padding_pt: 8.0,
}

///|
/// The page geometry the window size and sidebar width ask for.
#derive(Eq)
priv struct Frame {
  compact : Bool
  pad : Float
  /// Inner width and height.
  w : Float
  h : Float
  /// Width of the tabbed panel.
  right : Float
  body_h : Float
  /// Height of the table body.
  table_h : Float
}

///|
fn frame_for(vw : Float, vh : Float, sidebar : Float) -> Frame {
  let compact = vw < 800.0 || vh < 470.0
  let pad : Float = if compact { 10.0 } else { 18.0 }
  let w = (vw - pad * 2.0).max(280.0)
  let h = (vh - pad * 2.0).max(336.0)
  let right = if compact { w } else { w - sidebar - 18.0 }
  let body_h = h - 58.0 - 12.0 - 34.0
  let table_h = (body_h - 45.0 - 34.0 - 35.0 - 47.0).max(48.0)
  { compact, pad, w, h, right, body_h, table_h, }
}

///|
priv struct View {
  app : Explorer
  st : Store
  ui : @widgets.Ui
  frame : @signal.Memo[Frame]
  rows : @signal.Memo[Same[Array[Int32]]]
  docs : @signal.Memo[Same[Array[Document]]]
}

///|
fn View::send(self : View, msg : Msg) -> Unit {
  self.app.dispatch(self.st, msg)
}

///|
fn View::state(self : View) -> State {
  self.st.state.get()
}

///|
fn View::label(
  self : View,
  sc : @signal.Scope,
  parent : @signal.NodeHandle,
  text : () -> String,
  size : Float,
  color : (@widgets.Palette) -> @nb.Color,
  grow~ : Bool = false,
) -> @signal.NodeHandle {
  let layout = { ..@engine.LayoutStyle::default(), overflow: Clip, }
  self.ui.text(
    sc,
    parent,
    () => short(text()),
    size~,
    color~,
    layout=if grow {
      { ..layout.with_w(Pt(0.0)), flex_grow: 1.0, }
    } else {
      layout
    },
  )
}

///|
/// A box sized by `layout`, which may read signals.
fn View::boxed(
  self : View,
  sc : @signal.Scope,
  parent : @signal.NodeHandle,
  layout : () -> @engine.LayoutStyle,
  key~ : UInt64 = 0UL,
) -> @signal.NodeHandle {
  let node = self.ui.new_box(sc, key)
  node.bind_layout(layout)
  parent.append(node) |> ignore
  node
}

///|
/// Mounts `build` again, in a fresh scope, whenever `key()` changes: what was
/// held or focused inside the old mount goes with it.
fn View::keyed(
  self : View,
  sc : @signal.Scope,
  parent : @signal.NodeHandle,
  key : () -> UInt64,
  build : (@signal.Scope, @signal.NodeHandle, UInt64) -> Unit,
  layout~ : () -> @engine.LayoutStyle = () => {
    ..@engine.LayoutStyle::default(),
    direction: Column,
  },
) -> Unit {
  @signal.for_each_in(sc, parent, () => [key()], (ksc, k) => {
    let node = self.ui.new_box(ksc, k)
    node.bind_layout(layout)
    build(ksc, node, k)
    node
  })
}

///|
fn build_page(app : Explorer, st : Store, root : @signal.NodeHandle) -> Unit {
  let sc = st.owner
  let frame = sc.memo(() => {
    let (vw, vh) = st.viewport.get()
    frame_for(vw, vh, st.state.get().sidebar)
  })
  let v : View = {
    app,
    st,
    ui: st.ui,
    frame,
    rows: sc.memo(() => Same(st.state.get().rows)),
    docs: sc.memo(() => Same(st.state.get().docs)),
  }
  root.bind_layout(() => {
    ..@engine.LayoutStyle::default().with_w(Pct(100.0)).with_h(Pct(100.0)),
    direction: Column,
  })
  let workspace = sc.memo(() => st.state.get().workspace_key)
  v.keyed(
    sc,
    root,
    () => workspace.get(),
    (wsc, page, _) => v.workspace(wsc, page),
    layout=() => {
      let f = frame.get()
      {
        ..@engine.LayoutStyle::default().with_w(Pct(100.0)).with_h(Pct(100.0)),
        direction: Column,
        overflow: Clip,
        pad_l: f.pad,
        pad_r: f.pad,
        pad_t: f.pad,
        pad_b: f.pad,
      }
    },
  )
  // The page shortcuts live on the root: keys bubble there from any focus in
  // the page, and land there when nothing has focus.
  st.ui.driver.on_keys(root, () => {
    let keys : Array[(UInt32, () -> Unit)] = [
      (@engine.chord_key(0U, @engine.vk_f2), () => v.send(Navigate(File))),
      (@engine.chord_key(0U, @engine.vk_f3), () => v.send(Navigate(Matches))),
      (@engine.chord_key(0U, @engine.vk_f4), () => v.send(Navigate(Settings))),
      (@engine.chord_key(0U, @engine.vk_escape), () => v.send(CancelTask)),
    ]
    if st.state.peek().desktop is Some(_) {
      let open = () => v.send(RequestFiles(Choose))
      keys.push((@engine.chord_char(@engine.mod_ctrl, 'O'), open))
      keys.push((@engine.chord_char(@engine.mod_meta, 'O'), open))
    }
    keys
  })
  |> ignore
  v.context_menu(sc, root)
}

///|
fn View::workspace(
  self : View,
  sc : @signal.Scope,
  page : @signal.NodeHandle,
) -> Unit {
  page.bind_paint(() => {
    Some({
      ..@engine.PaintStyle::default(),
      bg: self.ui.palette.get().bg_surface,
    })
  })
  @widgets.focus_scope(page)
  let desktop = self.state().desktop is Some(_)
  self.toolbar(sc, page, desktop)
  self.boxed(sc, page, () => {
    ..@engine.LayoutStyle::default().with_h(Pt(12.0)),
    flex_shrink: 0.0,
  })
  |> ignore
  let compact = sc.memo(() => self.frame.get().compact)
  self.keyed(
    sc,
    page,
    () => if compact.get() { 1UL } else { 0UL },
    (bsc, body, k) => self.body(bsc, body, k == 1UL),
    layout=() => {
      ..@engine.LayoutStyle::default().with_h(Pt(self.frame.get().body_h)),
      direction: Column,
      flex_shrink: 0.0,
    },
  )
  let status = self.boxed(sc, page, () => {
    ..@engine.LayoutStyle::default().with_h(Pt(34.0)),
    direction: Column,
    justify_content: Center,
    flex_shrink: 0.0,
  })
  self.status(sc, status)
}

///|
fn View::toolbar(
  self : View,
  sc : @signal.Scope,
  page : @signal.NodeHandle,
  desktop : Bool,
) -> Unit {
  let bar = self.boxed(sc, page, () => {
    ..@engine.LayoutStyle::default().with_h(Pt(58.0)),
    direction: Row,
    gap: 8.0,
    align_items: End,
    flex_shrink: 0.0,
  })
  let buffer = @signal.TextBuffer::new(sc)
  self.ui.text_input(
    sc,
    bar,
    21UL,
    buffer,
    label="Search files",
    input_h=34.0,
    on_submit=_ => self.search(buffer),
    layout=l => { ..l.with_w(Pt(0.0)), flex_grow: 1.0, },
  )
  |> ignore
  self.ui.button(
    sc,
    bar,
    22UL,
    () => "Search",
    () => self.search(buffer),
    enabled=() => self.state().batch is None,
    primary=true,
  )
  |> ignore
  self.ui.button(sc, bar, 23UL, () => "Clear", () => {
    // A live composition still belongs to the field.
    guard buffer.marked().is_empty() else { return }
    self.ui.driver.reload_text(buffer, "") |> ignore
    self.send(Clear)
  })
  |> ignore
  if desktop {
    self.ui.button(sc, bar, 24UL, () => "Open files", () => {
      self.send(RequestFiles(Choose))
    })
    |> ignore
  }
}

///|
fn View::search(self : View, buffer : @signal.TextBuffer) -> Unit {
  guard buffer.marked().is_empty() else { return }
  self.send(Search(buffer.text()))
}

///|
fn View::body(
  self : View,
  sc : @signal.Scope,
  body : @signal.NodeHandle,
  compact : Bool,
) -> Unit {
  if compact {
    self.tabs(sc, body)
    return
  }
  let split = self.ui.split_pane(
    sc,
    body,
    30UL,
    () => self.state().sidebar,
    w => self.send(Sidebar(w)),
    min_pt=min_sidebar,
    max_pt=max_sidebar,
    label="Resize sidebar",
    handle_pt=18.0,
  )
  split.root.bind_layout(() => {
    ..@engine.LayoutStyle::default().with_h(Pt(self.frame.get().body_h)),
    direction: Row,
  })
  let side = self.ui.surface(sc, split.start, paint=p => {
    ..@engine.PaintStyle::default(),
    bg: p.bg_elevated,
    radius: @nb.Corners::all(8.0),
  })
  side.bind_layout(() => {
    ..@engine.LayoutStyle::default().with_h(Pt(self.frame.get().body_h)),
    direction: Column,
    gap: 12.0,
    pad_l: 8.0,
    pad_r: 8.0,
    pad_t: 12.0,
    pad_b: 12.0,
    overflow: Clip,
  })
  self.label(sc, side, () => "FILES", 12.0, muted_text) |> ignore
  // The tree lays out at the sidebar's width, so the rows it publishes (and
  // their AX bounds) end where the sidebar does: a new width remounts it.
  let tree_key = sc.memo(() => {
    let s = self.state()
    (s.tree_reset << 32) | s.sidebar.reinterpret_as_uint().to_uint64()
  })
  self.keyed(
    sc,
    side,
    () => tree_key.get(),
    (tsc, holder, _) => {
      self.ui.tree(
        tsc,
        holder,
        199UL,
        "Files",
        () => items(self.state()),
        () => file_key(self.state().current),
        on_select=k => self.send(TreeSelect(k)),
        on_expand=_ => self.send(TreeExpanded(true)),
        on_collapse=_ => self.send(TreeExpanded(false)),
        width_pt=self.st.state.peek().sidebar - 16.0,
      )
      |> ignore
    },
    layout=() => {
      ..@engine.LayoutStyle::default(),
      direction: Column,
      overflow: Clip,
    },
  )
  self.tabs(sc, split.end)
}

///|
fn page_key(page : Page) -> UInt64 {
  match page {
    File => 101UL
    Matches => 102UL
    Settings => 103UL
    Recent => 104UL
  }
}

///|
fn View::tabs(
  self : View,
  sc : @signal.Scope,
  parent : @signal.NodeHandle,
) -> Unit {
  let holder = self.boxed(sc, parent, () => {
    let f = self.frame.get()
    {
      ..@engine.LayoutStyle::default().with_w(Pt(f.right)).with_h(Pt(f.body_h)),
      direction: Column,
      flex_shrink: 0.0,
    }
  })
  let choices = [
    @widgets.Choice::new(101UL, "File"),
    @widgets.Choice::new(102UL, "Matches"),
    @widgets.Choice::new(103UL, "Settings"),
  ]
  if self.state().desktop is Some(_) {
    choices.push(@widgets.Choice::new(104UL, "Recent"))
  }
  let panel = self.ui.tabs(
    sc,
    holder,
    100UL,
    "View",
    choices,
    () => page_key(self.state().page),
    k => {
      let page = match k {
        101UL => File
        102UL => Matches
        103UL => Settings
        _ => Recent
      }
      self.send(Navigate(page))
    },
    gap=10.0,
  )
  // Every committed table is a new mount: a press held on the old results
  // cannot act on their replacement.
  let generation = sc.memo(() => self.state().table_generation)
  self.keyed(sc, panel, () => generation.get(), (psc, content, _) => {
    match self.st.state.peek().page {
      Settings => self.settings(psc, content)
      Recent => self.recent(psc, content)
      File | Matches => self.records(psc, content)
    }
  })
}

///|
fn View::card(
  self : View,
  sc : @signal.Scope,
  parent : @signal.NodeHandle,
) -> @signal.NodeHandle {
  let card = self.ui.surface(sc, parent, paint=p => {
    ..@engine.PaintStyle::default(),
    bg: p.bg_elevated,
    radius: @nb.Corners::all(8.0),
  })
  card.bind_layout(() => {
    ..@engine.LayoutStyle::default(),
    direction: Column,
    gap: 12.0,
    pad_l: 14.0,
    pad_r: 14.0,
    pad_t: 14.0,
    pad_b: 14.0,
  })
  card
}

///|
fn View::settings(
  self : View,
  sc : @signal.Scope,
  content : @signal.NodeHandle,
) -> Unit {
  content.bind_layout(() => {
    ..@engine.LayoutStyle::default().with_w(Pt(self.frame.get().right)),
    direction: Column,
    gap: 14.0,
  })
  let narrow = sc.memo(() => self.frame.get().right < 490.0)
  self.keyed(sc, content, () => if narrow.get() { 1UL } else { 2UL }, (
    gsc,
    holder,
    columns,
  ) => {
    let cells = self.ui.grid(gsc, holder, 2, columns=columns.to_int(), gap=12.0)
    let theme = self.card(gsc, cells[0])
    self.label(gsc, theme, () => "Appearance", 16.0, primary_text) |> ignore
    self.ui.toggle_switch(
      gsc,
      theme,
      801UL,
      "Dark mode",
      () => self.state().dark,
      () => self.send(Theme),
    )
    |> ignore
    let size = self.card(gsc, cells[1])
    self.label(
      gsc,
      size,
      () => "Text size · " + self.state().font.to_int().to_string() + " pt",
      16.0,
      primary_text,
    )
    |> ignore
    self.ui.slider(
      gsc,
      size,
      802UL,
      "Text size",
      () => self.state().font,
      value => self.send(Font(value)),
      min=12.0,
      max=18.0,
      step=1.0,
      width_pt=180.0,
    )
    |> ignore
  })
  self.label(sc, content, () => "Keyboard", 16.0, primary_text) |> ignore
  self.label(
    sc,
    content,
    () => "F2   File      F3   Matches      F4   Settings",
    13.0,
    muted_text,
  )
  |> ignore
  self.label(
    sc,
    content,
    () => "Right-click a cell to copy its line.",
    13.0,
    muted_text,
  )
  |> ignore
}

///|
fn View::recent(
  self : View,
  sc : @signal.Scope,
  content : @signal.NodeHandle,
) -> Unit {
  content.bind_layout(() => {
    ..@engine.LayoutStyle::default().with_w(Pt(self.frame.get().right)),
    direction: Column,
    gap: 8.0,
  })
  let recent = sc.memo(() => Same(recent_files(self.state())))
  let head = self.boxed(sc, content, () => {
    ..@engine.LayoutStyle::default(),
    direction: Row,
    align_items: Center,
  })
  self.label(sc, head, () => "This window", 15.0, primary_text, grow=true)
  |> ignore
  self.ui.button(
    sc,
    head,
    812UL,
    () => "Clear recent",
    () => self.send(RequestFiles(Forget)),
    enabled=() => !recent.get().0.is_empty(),
  )
  |> ignore
  @signal.show_in(sc, content, () => recent.get().0.is_empty(), esc => {
    let holder = self.ui.new_box(esc, 0UL)
    self.label(
      esc,
      holder,
      () => "Open or drop files to see them here.",
      13.0,
      muted_text,
    )
    |> ignore
    holder
  })
  @signal.for_each_in(sc, content, () => recent.get().0.map(e => e.0), (rsc, id) => {
    let text = () => {
      let entries = recent.get().0
      match entries.search_by(e => e.0 == id) {
        Some(i) => (i + 1).to_string() + ".  " + short(entries[i].1)
        None => ""
      }
    }
    let holder = self.ui.new_box(rsc, 0x5245430000000000UL + id)
    self.ui.button(
      rsc,
      holder,
      0x5245430000000000UL + id,
      text,
      () => self.send(RequestFiles(Reopen(id))),
      layout=l => l.with_w(Pt(self.frame.get().right)),
    )
    |> ignore
    holder
  })
}

///|
fn View::records(
  self : View,
  sc : @signal.Scope,
  content : @signal.NodeHandle,
) -> Unit {
  let s0 = self.st.state.peek()
  let matches = s0.page == Matches
  let n = s0.rows.length()
  content.bind_layout(() => {
    ..@engine.LayoutStyle::default().with_w(Pt(self.frame.get().right)),
    direction: Column,
  })
  let heading = self.boxed(sc, content, () => {
    ..@engine.LayoutStyle::default().with_h(Pt(34.0)),
    direction: Row,
    gap: 6.0,
    align_items: Center,
    flex_shrink: 0.0,
  })
  self.label(
    sc,
    heading,
    () => {
      let s = self.state()
      if !matches {
        s.docs[s.current].name
      } else if s.query == "" {
        "Search across all files"
      } else {
        "“" + short(s.query) + "”"
      }
    },
    15.0,
    primary_text,
    grow=true,
  )
  |> ignore
  self.label(
    sc,
    heading,
    () => {
      n.to_string() +
      (match (matches, n) {
        (true, 1) => " match"
        (true, _) => " matches"
        (false, 1) => " line"
        (false, _) => " lines"
      })
    },
    13.0,
    muted_text,
  )
  |> ignore
  if n == 0 {
    let empty = self.ui.surface(sc, content, paint=p => {
      ..@engine.PaintStyle::default(),
      bg: p.bg_elevated,
    })
    empty.bind_layout(() => {
      ..@engine.LayoutStyle::default().with_h(
        Pt(self.frame.get().table_h + 35.0),
      ),
      direction: Column,
      align_items: Center,
      justify_content: Center,
      flex_shrink: 0.0,
    })
    self.label(
      sc,
      empty,
      () => {
        if s0.query == "" {
          "Type a search and press Enter."
        } else {
          "No matches"
        }
      },
      14.0,
      muted_text,
    )
    |> ignore
  } else {
    self.table(sc, content, matches)
  }
  self.ui.divider(sc, content) |> ignore
  let footer = self.boxed(sc, content, () => {
    ..@engine.LayoutStyle::default().with_h(Pt(46.0)),
    direction: Row,
    gap: 8.0,
    align_items: Center,
    flex_shrink: 0.0,
  })
  self.label(
    sc,
    footer,
    () => {
      let s = self.state()
      let row = @signal.normalize_list_cursor(
        self.st.cursor.get(),
        s.rows.length(),
      )
      if row < 0 {
        "No selection"
      } else {
        let id = s.rows[row]
        s.docs[id / stride].name + " · Line " + (id % stride + 1).to_string()
      }
    },
    13.0,
    primary_text,
    grow=true,
  )
  |> ignore
  let feedback = sc.memo(() => {
    match self.state().copy_status {
      Idle => ""
      Writing(_) => "Copying…"
      Finished(Done) => "Copied"
      Finished(Denied) => "Copy denied"
      Finished(_) => "Copy unavailable"
    }
  })
  @signal.show_in(sc, footer, () => feedback.get() != "", fsc => {
    let holder = self.ui.new_box(fsc, 0UL)
    self.ui.text(
      fsc,
      holder,
      () => feedback.get(),
      size=12.0,
      color=primary_text,
    )
    |> ignore
    holder
  })
  // A held Copy press belongs to the visible results, even if the final
  // search slice replaces the table before pointer-up.
  self.ui.button(sc, footer, 303UL, () => "Copy line", () => self.send(Copy), enabled=() => {
    n > 0
  })
  |> ignore
}

///|
let table_key : UInt64 = 301UL

///|
/// Node key of the table body.
pub fn table_list_key() -> UInt64 {
  @widgets.data_grid_list_key(table_key)
}

///|
fn View::table(
  self : View,
  sc : @signal.Scope,
  content : @signal.NodeHandle,
  matches : Bool,
) -> Unit {
  let ui = self.ui
  let d = ui.driver
  let columns = [@widgets.DataGridColumn::new(1UL, "Line", width_pt=74.0)]
  if matches {
    columns.push(@widgets.DataGridColumn::new(2UL, "File", width_pt=164.0))
  }
  columns.push(@widgets.DataGridColumn::new(3UL, "Text"))
  let widths = sc.memo(() => {
    let right = self.frame.get().right
    let cols = columns.map(c => {
      if c.id == 2UL && right < 440.0 {
        { ..c, width_pt: 96.0, }
      } else {
        c
      }
    })
    @widgets.data_grid_column_widths(cols, right)
  })
  let grid = self.boxed(
    sc,
    content,
    () => {
      ..@engine.LayoutStyle::default().with_w(Pt(self.frame.get().right)),
      direction: Column,
      flex_shrink: 0.0,
    },
    key=table_key,
  )
  let header = self.boxed(sc, grid, () => {
    ..@engine.LayoutStyle::default().with_w(Pt(self.frame.get().right)),
    direction: Row,
    flex_shrink: 0.0,
    overflow: Clip,
  })
  header.bind_paint(() => {
    Some({ ..@engine.PaintStyle::default(), bg: ui.palette.get().bg_elevated, })
  })
  let sortable = () => self.state().batch is None
  for i, col in columns {
    let cell = self.boxed(
      sc,
      header,
      () => {
        ..@engine.LayoutStyle::default()
        .with_w(Pt(widths.get()[i]))
        .with_h(Pt(Float::from_double(line_pitch))),
        direction: Row,
        align_items: Center,
        flex_shrink: 0.0,
        overflow: Clip,
        pad_l: 8.0,
        pad_r: 8.0,
      },
      key=@widgets.data_grid_header_key(table_key, col.id),
    )
    let dir = () => {
      match self.state().grid.sort {
        Some(s) if s.column == col.id => Some(s.dir)
        _ => None
      }
    }
    let text = ui.text(
      sc,
      cell,
      () => {
        match dir() {
          Some(Ascending) => col.title + " ↑"
          Some(Descending) => col.title + " ↓"
          None => col.title
        }
      },
      size=12.0,
      color=p => if dir() is Some(_) { p.text_primary } else { p.text_muted },
      layout={ ..@engine.LayoutStyle::default(), overflow: Clip, },
    )
    let toggle = () => if sortable() { self.send(Table(ToggleSort(col.id))) }
    cell.bind_control_flags(() => {
      if sortable() {
        @engine.ctrl_focusable
      } else {
        @engine.ctrl_disabled
      }
    })
    cell.bind_style_deltas(() => {
      let p = ui.palette.get()
      [
        {
          mask: @engine.StateMask::focus_visible(),
          patch: @engine.patch().outline(2.0, p.focus_ring, offset_pt=0.0),
        },
        {
          mask: @engine.StateMask::active(),
          patch: @engine.patch().bg(p.bg_active),
        },
        {
          mask: @engine.StateMask::hover(),
          patch: @engine.patch().bg(p.bg_hover),
        },
      ]
    })
    d.on_action(cell, toggle, keys=() => {
      [(@engine.chord_key(0U, @engine.vk_return), toggle)]
    })
    |> ignore
    d.set_ax_role(cell, Some(Button)) |> ignore
    d.set_ax_hidden(text, true) |> ignore
    sc.effect(() => {
      d.set_ax_label(
        cell,
        match dir() {
          Some(Ascending) => col.title + ", sorted ascending"
          Some(Descending) => col.title + ", sorted descending"
          None => col.title
        },
      )
      |> ignore
    })
  }
  ui.divider(sc, grid) |> ignore
  let rows = self.rows
  let total = () => rows.get().0.length()
  let list = ui.list(
    sc,
    grid,
    @widgets.data_grid_list_key(table_key),
    total,
    viewport_h=self.frame.peek().table_h.to_double(),
    active=self.st.cursor,
    selected=self.st.cursor,
    (rsc, row, index, state) => {
      self.table_row(rsc, row, index, state, columns, widths)
    },
    on_activate=i => self.send(Table(Activate(i))),
    row_key=i => (rows.peek().0[i] + 1).to_uint64(),
    index_of=k => {
      let all = rows.peek().0
      let id = k.to_int() - 1
      let at = @signal.normalize_list_cursor(
        self.st.cursor.peek(),
        all.length(),
      )
      if at >= 0 && all[at] == id {
        Some(at)
      } else {
        all.search(id)
      }
    },
  )
  sc.effect(() => {
    list.set_viewport_h(self.frame.get().table_h.to_double()) |> ignore
  })
  self.st.table = Some(list)
  sc.on_cleanup(() => {
    if self.st.table is Some(t) && physical_equal(t, list) {
      self.st.table = None
    }
  })
  // PageUp and PageDown move by the rows the body shows; Home and End select
  // the first and last row.
  let page_by = (dir : Int32) => {
    let n = total()
    guard n > 0 else { return }
    let page = (self.frame.peek().table_h.to_double() / line_pitch)
      .floor()
      .to_int()
      .max(1)
    let cur = d.list_cursor(list).max(0)
    d.set_list_cursor(list, (cur + dir * page).clamp(min=0, max=n - 1))
  }
  d.on_keys(
    list.node(),
    () => {
      [
        (@engine.chord_key(0U, @engine.vk_page_down), () => page_by(1)),
        (@engine.chord_key(0U, @engine.vk_page_up), () => page_by(-1)),
        (@engine.chord_key(0U, @engine.vk_home), () => self.send(Edge(false))),
        (@engine.chord_key(0U, @engine.vk_end), () => self.send(Edge(true))),
      ]
    },
    repeat=_ => true,
  )
  |> ignore
}

///|
fn View::table_row(
  self : View,
  sc : @signal.Scope,
  row : @signal.NodeHandle,
  index : Int32,
  state : @widgets.RowState,
  columns : Array[@widgets.DataGridColumn],
  widths : @signal.Memo[Array[Float]],
) -> Unit {
  let ui = self.ui
  let d = ui.driver
  row.bind_layout(() => {
    ..@engine.LayoutStyle::default().with_h(Pt(Float::from_double(line_pitch))),
    direction: Row,
    flex_shrink: 0.0,
  })
  row.bind_paint(() => {
    let p = ui.palette.get()
    Some({
      ..@engine.PaintStyle::default(),
      bg: if (state.selected)() {
        p.bg_selected
      } else if (state.active)() {
        p.bg_hover
      } else {
        p.bg_surface
      },
    })
  })
  let id = () => {
    let all = self.rows.get().0
    if index < all.length() {
      all[index]
    } else {
      -1
    }
  }
  let docs = self.docs
  for c, col in columns {
    let cell = self.boxed(sc, row, () => {
      ..@engine.LayoutStyle::default().with_w(Pt(widths.get()[c])),
      direction: Row,
      align_items: Center,
      flex_shrink: 0.0,
      overflow: Clip,
      pad_l: 8.0,
      pad_r: 8.0,
    })
    let content = () => {
      let i = id()
      guard i >= 0 else { return "" }
      match col.id {
        1UL => (i % stride + 1).to_string()
        2UL => docs.get().0[i / stride].name
        _ => short(docs.get().0[i / stride].lines[i % stride])
      }
    }
    // Only Settings changes the text size, and returning remounts the table.
    let size : Float = if col.id == 3UL {
      Float::from_double(self.st.state.peek().font)
    } else {
      13.0
    }
    ui.text(
      sc,
      cell,
      content,
      size~,
      color=p => {
        if (state.selected)() {
          @nb.Color::rgb(255, 255, 255)
        } else if c == 0 {
          p.text_muted
        } else {
          p.text_primary
        }
      },
      layout={ ..@engine.LayoutStyle::default(), overflow: Clip, },
    )
    |> ignore
  }
  sc.effect(() => {
    let i = id()
    guard i >= 0 else { return }
    let all = docs.get().0
    let prefix = if (state.selected)() { "Selected · " } else { "" }
    d.set_ax_label(
      row,
      prefix +
      all[i / stride].name +
      " · " +
      (i % stride + 1).to_string() +
      " · " +
      short(all[i / stride].lines[i % stride]),
    )
    |> ignore
  })
  d.on_context_menu(row, (x, y) => self.send(Context(index, x, y))) |> ignore
}

///|
/// The table's context menu opens where the right click landed: each open is
/// a new declaration placed at that point.
fn View::context_menu(
  self : View,
  sc : @signal.Scope,
  root : @signal.NodeHandle,
) -> Unit {
  let opened = sc.memo(() => self.state().menu_open)
  self.keyed(
    sc,
    root,
    () => opened.get(),
    (msc, _, _) => {
      let (x, y) = self.st.state.peek().at
      self.ui.menu(
        msc,
        self.st.menu,
        menu_items,
        id => self.send(MenuPick(id)),
        placement=ViewportOffset(x, y),
      )
    },
    layout=() => {
      ..@engine.LayoutStyle::default().with_w(Pt(0.0)).with_h(Pt(0.0)),
      flex_shrink: 0.0,
    },
  )
}

///|
fn View::status(
  self : View,
  sc : @signal.Scope,
  parent : @signal.NodeHandle,
) -> Unit {
  // Which bar shows: a new import batch or the moment it can be cancelled
  // remounts it, so a held Cancel press never lands on a replacement. The
  // idle bar differs across the compact breakpoint.
  let kind = sc.memo(() => {
    let s = self.state()
    match (s.batch, s.search, s.sort) {
      (Some(b), _, _) =>
        0x494D500000000000UL +
        s.ticket.to_uint64() * 2UL +
        (if b.can_cancel() { 1UL } else { 0UL })
      (_, Some(_), _) => 2UL
      (_, _, Some(_)) => 3UL
      _ => if self.frame.get().compact { 4UL } else { 1UL }
    }
  })
  self.keyed(sc, parent, () => kind.get(), (ksc, bar, k) => {
    match k {
      1UL | 4UL => self.idle_status(ksc, bar, k == 4UL)
      2UL =>
        self.task_status(
          ksc,
          bar,
          "Searching",
          () => {
            let s = self.state()
            match s.search {
              Some(job) => search_progress(s, job)
              None => 1.0
            }
          },
          "Cancel search",
          CancelSearch,
          502UL,
        )
      3UL =>
        self.task_status(
          ksc,
          bar,
          "Sorting",
          () => {
            let s = self.state()
            match s.sort {
              Some(job) => sort_progress(job, s.rows.length())
              None => 1.0
            }
          },
          "Cancel sort",
          CancelSort,
          504UL,
        )
      _ => {
        let cancellable = k % 2UL == 1UL
        bar.bind_layout(() => {
          ..@engine.LayoutStyle::default(),
          direction: Row,
          gap: 12.0,
          align_items: Center,
        })
        let progress = self.ui.progress(ksc, bar, 500UL, "Opening files", () => {
          match self.state().batch {
            Some(batch) => import_progress(batch)
            None => 1.0
          }
        })
        progress.bind_layout(() => {
          ..@engine.LayoutStyle::default().with_w(
            Pt(if cancellable { 0.0 } else { self.frame.get().w }),
          ),
          flex_grow: if cancellable {
            1.0
          } else {
            0.0
          },
        })
        if cancellable {
          // A held press must not cancel a replacement batch on release.
          self.ui.button(
            ksc,
            bar,
            0x494D500000000000UL + self.st.state.peek().ticket.to_uint64(),
            () => "Cancel import",
            () => self.send(CancelImport),
          )
          |> ignore
        }
      }
    }
  })
}

///|
fn View::idle_status(
  self : View,
  sc : @signal.Scope,
  bar : @signal.NodeHandle,
  compact : Bool,
) -> Unit {
  bar.bind_layout(() => {
    ..@engine.LayoutStyle::default(),
    direction: Row,
    align_items: Center,
  })
  self.ui.text(
    sc,
    bar,
    () => {
      let s = self.state()
      if s.notice != "" {
        s.notice
      } else if s.docs.length() == 1 {
        "1 file  /  UTF-8"
      } else {
        s.docs.length().to_string() + " files  /  UTF-8"
      }
    },
    size=12.0,
    color=muted_text,
    wrap=true,
    layout={
      ..@engine.LayoutStyle::default().with_w(Pt(0.0)),
      flex_grow: 1.0,
      overflow: Clip,
    },
  )
  |> ignore
  if compact {
    self.ui.button(
      sc,
      bar,
      501UL,
      () => "Next file",
      () => self.send(NextFile),
      enabled=() => self.state().docs.length() >= 2,
    )
    |> ignore
  } else {
    let desktop = self.state().desktop is Some(_)
    self.label(
      sc,
      bar,
      () => {
        if desktop {
          "Drop up to 8 files  ·  8 MiB total"
        } else {
          "F2  File     F3  Matches     F4  Settings"
        }
      },
      12.0,
      muted_text,
    )
    |> ignore
  }
}

///|
fn View::task_status(
  self : View,
  sc : @signal.Scope,
  bar : @signal.NodeHandle,
  label_text : String,
  progress : () -> Float,
  cancel_text : String,
  cancel : Msg,
  key : UInt64,
) -> Unit {
  bar.bind_layout(() => {
    ..@engine.LayoutStyle::default(),
    direction: Row,
    gap: 12.0,
    align_items: Center,
  })
  self.label(sc, bar, () => label_text + "…", 12.0, muted_text) |> ignore
  let p = self.ui.progress(sc, bar, key, label_text, progress)
  p.bind_layout(() => {
    ..@engine.LayoutStyle::default().with_w(Pt(0.0)),
    flex_grow: 1.0,
  })
  self.ui.button(sc, bar, key + 1UL, () => cancel_text, () => self.send(cancel))
  |> ignore
}
