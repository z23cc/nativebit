///|
let background : @nb.Color = @nb.Color::rgb(20, 24, 31)

///|
let foreground : @nb.Color = @nb.Color::rgb(219, 226, 236)

///|
let muted : @nb.Color = @nb.Color::rgb(160, 174, 194)

///|
let cursor_color : @nb.Color = @nb.Color::rgb(166, 197, 240)

///|
let footer_color : @nb.Color = @nb.Color::rgb(30, 38, 51)

///|
let font_size : Float = 13.0

///|
let line_height : Float = 19.0

///|
let padding : Float = 14.0

///|
let footer_height : Float = 28.0

///|
let ansi_palette : FixedArray[@nb.Color] = [
  @nb.Color::rgb(31, 37, 48),
  @nb.Color::rgb(228, 104, 105),
  @nb.Color::rgb(127, 192, 140),
  @nb.Color::rgb(226, 188, 114),
  @nb.Color::rgb(127, 170, 239),
  @nb.Color::rgb(191, 148, 226),
  @nb.Color::rgb(113, 194, 199),
  @nb.Color::rgb(219, 226, 236),
  @nb.Color::rgb(107, 121, 143),
  @nb.Color::rgb(255, 150, 150),
  @nb.Color::rgb(159, 226, 167),
  @nb.Color::rgb(255, 218, 152),
  @nb.Color::rgb(156, 190, 255),
  @nb.Color::rgb(223, 167, 255),
  @nb.Color::rgb(153, 224, 226),
  @nb.Color::rgb(255, 255, 255),
]

///|
fn channel(level : Int32) -> Int32 {
  if level == 0 {
    0
  } else {
    55 + 40 * level
  }
}

///|
fn resolve_color(
  color : @terminal.Color,
  fallback : @nb.Color,
  bright~ : Bool = false,
) -> @nb.Color {
  match color {
    Default => fallback
    Rgb(r, g, b) => @nb.Color::rgb(r, g, b)
    Indexed(n) =>
      if n < 16 {
        ansi_palette[if n < 8 && bright { n + 8 } else { n }]
      } else if n < 232 {
        let value = n - 16
        @nb.Color::rgb(
          channel(value / 36),
          channel(value / 6 % 6),
          channel(value % 6),
        )
      } else {
        let gray = 8 + 10 * (n - 232)
        @nb.Color::rgb(gray, gray, gray)
      }
  }
}

///|
/// Adjacent cells of one row drawn alike, or the cursor cell on its own.
#derive(Eq)
priv struct Run {
  text : String
  cells : Int32
  fg : @nb.Color
  bg : @nb.Color
  underline : Bool
}

///|
fn row_runs(cells : Array[@terminal.Cell], cursor : Int32) -> Array[Run] {
  let runs = []
  for start = 0; start < cells.length(); {
    let style = cells[start].style
    let is_cursor = start == cursor
    let mut end = start + 1
    while !is_cursor &&
          end < cells.length() &&
          end != cursor &&
          cells[end].style == style {
      end += 1
    }
    let text = StringBuilder()
    for col in start..<end {
      text.write_char(cells[col].character)
    }
    let fg = resolve_color(style.foreground, foreground, bright=style.bold)
    let bg = resolve_color(style.background, background)
    let (fg, bg) = if is_cursor {
      (background, cursor_color)
    } else if style.inverse {
      (bg, fg)
    } else {
      (fg, bg)
    }
    runs.push({
      text: text.to_string(),
      cells: end - start,
      fg,
      bg,
      underline: style.underline,
    })
    continue end
  }
  runs
}

///|
/// The rows on screen now: the live grid with its cursor, or a page of scrollback as plain lines.
fn Demo::screen_rows(self : Demo) -> Array[Array[Run]] {
  if self.scroll > 0 {
    let lines = self.terminal.transcript()
    let end = (lines.length() - self.scroll).clamp(
      min=self.rows,
      max=lines.length(),
    )
    let out = []
    for row in (end - self.rows).max(0)..<end {
      let line = lines[row]
      // A scrollback line keeps its natural width.
      out.push([
        {
          text: line,
          cells: 0,
          fg: foreground,
          bg: background,
          underline: false,
        },
      ])
    }
    out
  } else {
    let (cursor_row, cursor_col) = self.terminal.cursor()
    self.terminal
    .screen()
    .mapi((row, cells) => {
      let cursor = if row == cursor_row &&
        self.terminal.cursor_visible() &&
        self.status == Running {
        cursor_col
      } else {
        -1
      }
      row_runs(cells, cursor)
    })
  }
}

///|
fn Demo::footer_label(self : Demo) -> String {
  match self.status {
    Draining => "Finishing shell output"
    Exited(code) => "Shell exited with status \{code}"
    Closed => "Session closed"
    Running if self.input_full => "Input queue full"
    Running if self.scroll > 0 => "Scrollback · Scroll down to return"
    Running => "Local shell  ·  \{self.columns} × \{self.rows}"
  }
}

///|
/// The terminal as a Signal scene. `revision` moves whenever the demo changed; each screen row is
/// one keyed node that is rebuilt only when what it draws changed.
priv struct TerminalView {
  host : @runtime_abi.RuntimeHost
  demo : Demo
  mut revision : @signal.Signal[Int32]?
  /// What each screen row drew last and the key it was mounted under.
  rows : Array[(Array[Run], UInt64)]
  /// Node keys, never reused.
  mut next_key : UInt64
}

///|
fn TerminalView::load(
  demo : Demo,
  width : Float,
  height : Float,
) -> TerminalView raise {
  let host = @runtime_abi.RuntimeHost::new(
    @signal.SceneDriver::new(
      @signal.Graph::new(),
      viewport_w=width,
      viewport_h=height,
    ),
    @runtime_abi.HostConfig::new(
      contract_version="terminal-demo@1",
      platform="macos",
    ),
  )
  let view : TerminalView = {
    host,
    demo,
    revision: None,
    rows: [],
    next_key: 0x5445_0000_0000UL,
  }
  let rc = host.load_static(view)
  guard rc == 0 else { fail("terminal_demo: load failed with \{rc}") }
  view
}

///|
fn TerminalView::key(self : TerminalView) -> UInt64 {
  self.next_key = self.next_key + 1UL
  self.next_key
}

///|
/// Tells the scene the demo changed.
fn TerminalView::refresh(self : TerminalView) -> Unit {
  if self.revision is Some(rev) {
    self.host.driver().invoke_app(() => rev.update(n => n + 1))
  }
}

///|
/// The keys of the screen rows, reusing a row's key while it draws the same runs.
fn TerminalView::row_keys(self : TerminalView) -> Array[UInt64] {
  let screen = self.demo.screen_rows()
  self.rows.truncate(screen.length())
  for i, runs in screen {
    if i >= self.rows.length() {
      self.rows.push((runs, self.key()))
    } else if self.rows[i].0 != runs {
      self.rows[i] = (runs, self.key())
    }
  }
  self.rows.map(entry => entry.1)
}

///|
fn TerminalView::build_row(
  self : TerminalView,
  sc : @signal.Scope,
  key : UInt64,
) -> @signal.NodeHandle {
  let scene = self.host.driver().scene()
  let row = @signal.NodeHandle::box(sc, scene, key, layout={
    ..@engine.LayoutStyle::default().with_h(Pt(line_height)),
    direction: Row,
    flex_shrink: 0.0,
  })
  let runs = match self.rows.search_by(entry => entry.1 == key) {
    Some(i) => self.rows[i].0
    None => []
  }
  for run in runs {
    let size = @engine.LayoutStyle::default().with_h(Pt(line_height))
    let size = if run.cells > 0 {
      size.with_w(Pt(self.demo.cell_width * Float::from_int(run.cells)))
    } else {
      size
    }
    let cell = @signal.NodeHandle::box(
      sc,
      scene,
      self.key(),
      layout={ ..size, direction: Column, flex_shrink: 0.0, overflow: Clip, },
      paint={ ..@engine.PaintStyle::default(), bg: run.bg, },
    )
    let text = @signal.NodeHandle::text(sc, scene, self.key(), run.text, style={
      ..cell_style(),
      color: run.fg,
    })
    cell.append(text) |> ignore
    if run.underline {
      let line = @signal.NodeHandle::box(
        sc,
        scene,
        self.key(),
        layout=@engine.LayoutStyle::default().with_h(Pt(1.0)).with_w(Pct(100.0)),
        paint={ ..@engine.PaintStyle::default(), bg: run.fg, },
      )
      cell.append(line) |> ignore
    }
    row.append(cell) |> ignore
  }
  row
}

///|
fn cell_style() -> @engine.TextStyle {
  { ..@engine.TextStyle::default(), font_size_pt: font_size, wrap: false, }.with_format(
    family=Mono,
  )
}

///|
fn TerminalView::build(
  self : TerminalView,
  sc : @signal.Scope,
  root : @signal.NodeHandle,
) -> Unit {
  let scene = self.host.driver().scene()
  let revision = sc.signal(0)
  self.revision = Some(revision)
  root.write_layout({
    ..@engine.LayoutStyle::default().with_w(Pct(100.0)).with_h(Pct(100.0)),
    direction: Column,
  })
  |> ignore
  root.bind_paint(() => {
    Some({ ..@engine.PaintStyle::default(), bg: background, })
  })
  let screen = @signal.NodeHandle::box(sc, scene, self.key(), layout={
    ..@engine.LayoutStyle::default(),
    direction: Column,
    flex_grow: 1.0,
    overflow: Clip,
    pad_l: padding,
    pad_r: padding,
    pad_t: padding,
    pad_b: padding,
  })
  root.append(screen) |> ignore
  @signal.for_each_in(
    sc,
    screen,
    () => {
      revision.get() |> ignore
      self.row_keys()
    },
    (row_scope, key) => self.build_row(row_scope, key),
  )
  let footer = @signal.NodeHandle::box(
    sc,
    scene,
    self.key(),
    layout={
      ..@engine.LayoutStyle::default().with_h(Pt(footer_height)),
      direction: Row,
      flex_shrink: 0.0,
      align_items: Center,
      pad_l: padding,
      pad_r: padding,
    },
    paint={ ..@engine.PaintStyle::default(), bg: footer_color, },
  )
  root.append(footer) |> ignore
  let label = @signal.NodeHandle::text(sc, scene, self.key(), "", style={
    ..@engine.TextStyle::default(),
    font_size_pt: 11.0,
    color: muted,
    wrap: false,
  })
  label.bind_text(() => {
    revision.get() |> ignore
    self.demo.footer_label()
  })
  footer.append(label) |> ignore
}

///|
impl @runtime_abi.BundlePort for TerminalView with fn load(_, _) {
  0
}

///|
impl @runtime_abi.BundlePort for TerminalView with fn mount(self, _, _) {
  guard self.host.driver().root() is Some(root) else { return -1 }
  self.build(root.scope(), root)
  0
}

///|
impl @runtime_abi.BundlePort for TerminalView with fn dispatch(_, _, _, _) {
  0
}

///|
impl @runtime_abi.BundlePort for TerminalView with fn flush(_) {
  0
}

///|
impl @runtime_abi.BundlePort for TerminalView with fn drain(_, _) {
  0
}

///|
impl @runtime_abi.BundlePort for TerminalView with fn dispose(_, _) {
  0
}

///|
impl @runtime_abi.BundlePort for TerminalView with fn close(_) {
  0
}
