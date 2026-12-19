///|
let contract_version : String = "logviewer@1"

///|
let templates_json : String =
  #|{"version":1,"contract_version":"logviewer@1","templates":[]}

///|
let list_key : UInt64 = 0x4C4F4753UL

///|
let input_key : UInt64 = 0x51554552UL

///|
let key_theme : UInt64 = 1UL

///|
let key_append : UInt64 = 2UL

///|
let key_search : UInt64 = 3UL

///|
let key_next : UInt64 = 4UL

///|
let key_clear : UInt64 = 5UL

///|
let key_copy : UInt64 = 6UL

///|
/// The stream that delivers appended batches; one token per block of 100 lines.
let append_sid : UInt32 = 1U

///|
let pitch : Double = 36.0

///|
/// The window size picks the arrangement; a change moves layout values, it rebuilds nothing but
/// the title.
#derive(Eq)
priv struct Mode {
  compact : Bool
  list_height : Double
}

///|
fn mode_for(width : Float, height : Float) -> Mode {
  let compact = width < 680.0
  let available = height.to_double() - (if compact { 256.0 } else { 264.0 })
  { compact, list_height: if available > pitch { available } else { pitch }, }
}

///|
let long_message : String = "Batch received " +
  "节点数据 · sample / ".repeat(180) +
  "end-of-record"

///|
let samples : FixedArray[(String, String)] = [
  ("INFO", "Worker connected · eu-west"),
  ("INFO", "Gateway ready · listening on port 8080"),
  ("INFO", "同步完成 · 已更新索引"),
  ("DEBUG", "Cache hit · GET /v1/events"),
  ("INFO", "Snapshot saved 📦"),
  ("WARN", "Queue near capacity · retry scheduled"),
  ("DEBUG", "Heartbeat received · client online"),
  ("INFO", "任务完成 · 处理成功 ✅"),
  ("INFO", "Session started · worker 04"),
  ("WARN", "Upstream response delayed"),
  ("ERROR", "请求超时 🚀"),
  ("DEBUG", long_message),
]

///|
fn sample_index(id : Int32) -> Int32 {
  if id % 100 == 0 {
    10
  } else if id % 1000 == 37 {
    11
  } else {
    id % 10
  }
}

///|
fn source(id : Int32) -> String {
  let (level, message) = samples[sample_index(id)]
  "#" + id.to_string() + " " + level + " " + message
}

///|
/// Only a query containing a line-number character can cross the prefix boundary.
/// For other queries test each distinct payload once, keeping only matching IDs.
fn find(query : String, first : Int32, last : Int32) -> Array[Int32] {
  let hits = []
  if query == "" {
    return hits
  }
  let prefix = query.iter().any(c => c == '#' || (c >= '0' && c <= '9'))
  let mask = samples.map(item => (" " + item.0 + " " + item.1).contains(query))
  for id = first; id <= last; id = id + 1 {
    if mask[sample_index(id)] || (prefix && source(id).contains(query)) {
      hits.push(id)
    }
  }
  hits
}

///|
priv struct State {
  ui : @widgets.Ui
  work : @signal_work.FrameWork
  owner : @signal.Scope
  mode : @signal.Signal[Mode]
  dark : @signal.Signal[Bool]
  /// Lines in the log; line ids run from 1 to `count`.
  count : @signal.Signal[Int32]
  input : @signal.TextBuffer
  /// The submitted query and its matching line ids in ascending order.
  query : @signal.Signal[String]
  matches : @signal.Signal[Array[Int32]]
  /// The list's single cursor record: the keyboard cursor and the selection are the same row.
  cursor : @signal.Signal[Int32]
  notice : @signal.Signal[String]
  /// The line Clear returns to: the last selected line, kept while a search has no matches.
  mut anchor : Int32
  /// Appended batches carry the epoch of the query they were requested under.
  mut epoch : UInt64
  mut seq : UInt64
  /// Only the latest copy may report its outcome.
  mut copy_token : UInt64
  mut stream : @signal_work.AppendStream?
  mut list : @signal.VirtualListHandle?
}

///|
/// The Log viewer on a `RuntimeHost`. The host mounts it on its first step.
pub struct LogViewer {
  priv host : @runtime_abi.RuntimeHost
  priv mut state : State?
}

///|
pub fn LogViewer::load(
  platform~ : String,
  width~ : Float = 1060.0,
  height~ : Float = 720.0,
) -> LogViewer raise {
  let host = @runtime_abi.RuntimeHost::new(
    @signal.SceneDriver::new(
      @signal.Graph::new(),
      viewport_w=width,
      viewport_h=height,
    ),
    @runtime_abi.HostConfig::new(contract_version~, platform~),
  )
  let app : LogViewer = { host, state: None, }
  let rc = host.load(app, templates_json)
  guard rc == 0 else { fail("logviewer: load failed with \{rc}") }
  app
}

///|
pub fn LogViewer::host(self : LogViewer) -> @runtime_abi.RuntimeHost {
  self.host
}

///|
fn hit_count(s : State) -> Int32 {
  if s.query.get() == "" {
    s.count.get()
  } else {
    s.matches.get().length()
  }
}

///|
/// The line shown at `row` of the current view, or 0 past its end.
fn line_id(s : State, row : Int32) -> Int32 {
  if row < 0 {
    0
  } else if s.query.get() == "" {
    if row < s.count.get() {
      row + 1
    } else {
      0
    }
  } else {
    let matches = s.matches.get()
    if row < matches.length() {
      matches[row]
    } else {
      0
    }
  }
}

///|
/// The row of line `id` in the current view.
fn row_of(s : State, id : Int32) -> Int32? {
  if s.query.peek() == "" {
    return if id >= 1 && id <= s.count.peek() { Some(id - 1) } else { None }
  }
  let matches = s.matches.peek()
  let mut lo = 0
  let mut hi = matches.length()
  while lo < hi {
    let mid = lo + (hi - lo) / 2
    if matches[mid] < id {
      lo = mid + 1
    } else {
      hi = mid
    }
  }
  if lo < matches.length() && matches[lo] == id {
    Some(lo)
  } else {
    None
  }
}

///|
fn current_row(s : State) -> Int32 {
  @signal.normalize_list_cursor(s.cursor.get(), hit_count(s))
}

///|
fn selected_id(s : State) -> Int32 {
  line_id(s, current_row(s))
}

///|
/// Moves the cursor; the list scrolls the row into view and the notice clears. Every explicit
/// selection goes through the driver's cursor write (rule D2), so the row is revealed even when
/// the cursor already holds it and the user has scrolled it away; `-1` drops a pending reveal.
fn select(s : State, row : Int32) -> Unit {
  s.notice.set("")
  match s.list {
    Some(list) => s.ui.driver.set_list_cursor(list, row)
    None => s.cursor.set(row)
  }
}

///|
fn next(s : State) -> Unit {
  let n = hit_count(s)
  if n > 0 {
    select(s, (current_row(s) + 1) % n)
  }
}

///|
fn edge(s : State, last : Bool) -> Unit {
  let n = hit_count(s)
  if n > 0 {
    select(s, if last { n - 1 } else { 0 })
  }
}

///|
/// PageUp and PageDown move the cursor by the rows the list viewport holds.
fn page_by(s : State, dir : Int32) -> Unit {
  let n = hit_count(s)
  guard n > 0 else { return }
  let rows = (s.mode.peek().list_height / pitch).floor().to_int().max(1)
  select(s, (current_row(s).max(0) + dir * rows).clamp(min=0, max=n - 1))
}

///|
/// Searching the query already shown moves to its next match. A new query cancels batches
/// still queued for the previous one; an empty query returns to the anchor line.
fn search(s : State, query : String) -> Unit {
  if s.query.peek() == query && query != "" {
    next(s)
    return
  }
  let id = selected_id(s)
  if id > 0 {
    s.anchor = id
  }
  let previous = s.epoch
  s.epoch = s.epoch + 1UL
  s.seq = 0UL
  let matches = find(query, 1, s.count.peek())
  s.matches.set(matches)
  s.query.set(query)
  s.work.cancel_through(s.owner, s.stream, previous, _ => ()) |> ignore
  select(
    s,
    if query == "" {
      s.anchor - 1
    } else if matches.is_empty() {
      -1
    } else {
      0
    },
  )
}

///|
fn copy_line(s : State) -> Unit {
  let id = selected_id(s)
  guard id > 0 else { return }
  s.copy_token = s.copy_token + 1UL
  let token = s.copy_token
  s.notice.set("Copying…")
  s.work.copy(s.owner, source(id), result => {
    if token == s.copy_token && s.notice.peek() == "Copying…" {
      s.notice.set(
        match result {
          Done => "Copied"
          Denied => "Copy denied"
          _ => "Clipboard unavailable"
        },
      )
    }
  })
  |> ignore
}

///|
fn append_more(s : State) -> Unit {
  s.seq = s.seq + 1UL
  s.work.append(s.owner, s.stream, s.epoch, s.seq, "+", result => {
    if result is Backpressured {
      s.notice.set("Append queue full")
    }
  })
  |> ignore
}

///|
/// Each token is the next deterministic block of 100 lines. New lines that match the query join
/// its results; the first ones to arrive for a query that had none are selected.
fn receive(s : State, batch : @signal_work.AppendBatch) -> Unit {
  guard batch.epoch == s.epoch && !batch.text.is_empty() else { return }
  let before = s.count.peek()
  let count = before + 100 * batch.text.length()
  s.count.set(count)
  let query = s.query.peek()
  guard query != "" else { return }
  let more = find(query, before + 1, count)
  guard !more.is_empty() else { return }
  let was_empty = s.matches.peek().is_empty()
  let matches = s.matches.peek().copy()
  for id in more {
    matches.push(id)
  }
  s.matches.set(matches)
  if was_empty {
    select(s, 0)
  }
}

///|
fn palette_for(dark : Bool) -> @widgets.Palette {
  let base = if dark {
    @widgets.Palette::dark()
  } else {
    @widgets.Palette::light()
  }
  let accent = if dark {
    @nb.Color::rgb(94, 226, 203)
  } else {
    @nb.Color::rgb(0, 105, 93)
  }
  {
    ..base,
    accent,
    focus_ring: accent,
    bg_selected: if dark {
      @nb.Color::rgb(18, 59, 66)
    } else {
      @nb.Color::rgb(215, 245, 237)
    },
  }
}

///|
fn metrics_for(compact : Bool) -> @widgets.Metrics {
  {
    ..@widgets.Metrics::regular(),
    row_h_pt: pitch,
    padding_pt: if compact {
      4.0
    } else {
      8.0
    },
    font_size_pt: if compact {
      12.0
    } else {
      14.0
    },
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
fn clipped(width~ : Float? = None) -> @engine.LayoutStyle {
  match width {
    Some(w) =>
      {
        ..@engine.LayoutStyle::default().with_w(Pt(w)),
        flex_shrink: 0.0,
        overflow: Clip,
      }
    None => { ..@engine.LayoutStyle::default(), overflow: Clip, }
  }
}

///|
fn label(
  s : State,
  sc : @signal.Scope,
  parent : @signal.NodeHandle,
  text : () -> String,
  size : Float,
  color : (@widgets.Palette) -> @nb.Color,
  layout~ : @engine.LayoutStyle = clipped(),
) -> @signal.NodeHandle {
  s.ui.text(sc, parent, text, size~, color~, layout~)
}

///|
fn toolbar(s : State, sc : @signal.Scope, page : @signal.NodeHandle) -> Unit {
  let bar = s.ui.row(sc, page)
  bar.bind_layout(() => {
    ..@engine.LayoutStyle::default().with_h(Pt(40.0)),
    direction: Row,
    align_items: Center,
    gap: if s.mode.get().compact {
      5.0
    } else {
      10.0
    },
    flex_shrink: 0.0,
  })
  let name = s.ui.row(sc, bar)
  // The compact title drops the mark and the subtitle and uses a smaller face.
  @signal.for_each_in(
    sc,
    name,
    () => [if s.mode.get().compact { 1UL } else { 0UL }],
    (nsc, key) => {
      let w = s.ui.new_box(nsc, 0UL, layout={
        ..@engine.LayoutStyle::default(),
        direction: Row,
        align_items: Center,
        gap: 12.0,
      })
      if key == 1UL {
        label(s, nsc, w, () => "Logbook", 17.0, primary_text) |> ignore
      } else {
        let mark = s.ui.column(nsc, w, gap=3.0)
        s.ui.driver.set_ax_hidden(mark, true) |> ignore
        for width in [(18.0 : Float), 12.0, 16.0] {
          s.ui.surface(
            nsc,
            mark,
            layout=@engine.LayoutStyle::default()
              .with_w(Pt(width))
              .with_h(Pt(3.0)),
            paint=p => {
              ..@engine.PaintStyle::default(),
              bg: p.accent,
              radius: @nb.Corners::all(1.5),
            },
          )
          |> ignore
        }
        label(s, nsc, w, () => "Logbook", 26.0, primary_text) |> ignore
        label(s, nsc, w, () => "Sample stream", 14.0, muted_text) |> ignore
      }
      w
    },
  )
  s.ui.spacer(sc, bar) |> ignore
  s.ui.button(
    sc,
    bar,
    key_theme,
    () => if s.dark.get() { "Light theme" } else { "Dark theme" },
    () => s.dark.update(v => !v),
  )
  |> ignore
  s.ui.button(sc, bar, key_append, () => "Append 100", () => append_more(s))
  |> ignore
}

///|
fn filters(s : State, sc : @signal.Scope, page : @signal.NodeHandle) -> Unit {
  let compact = () => s.mode.get().compact
  let box = s.ui.row(sc, page)
  box.bind_layout(() => {
    if compact() {
      {
        ..@engine.LayoutStyle::default().with_h(Pt(100.0)),
        direction: Column,
        gap: 6.0,
        flex_shrink: 0.0,
      }
    } else {
      {
        ..@engine.LayoutStyle::default().with_h(Pt(60.0)),
        direction: Row,
        gap: 12.0,
        align_items: End,
        flex_shrink: 0.0,
      }
    }
  })
  let cell = s.ui.column(sc, box)
  cell.bind_layout(() => {
    if compact() {
      { ..@engine.LayoutStyle::default().with_w(Auto), direction: Column, }
    } else {
      {
        ..@engine.LayoutStyle::default().with_w(Pt(0.0)),
        direction: Column,
        flex_grow: 1.0,
      }
    }
  })
  // Return after a committed composition searches; Return that only commits it does not.
  s.ui.text_input(
    sc,
    cell,
    input_key,
    s.input,
    label="Search logs",
    input_h=36.0,
    on_submit=text => if !s.input.is_composing() { search(s, text) },
    layout=l => l.with_w(Pct(100.0)),
  )
  |> ignore
  let actions = s.ui.row(sc, box, gap=8.0)
  actions.bind_layout(() => {
    ..@engine.LayoutStyle::default().with_h(Pt(36.0)),
    direction: Row,
    align_items: Center,
    gap: 8.0,
    flex_shrink: 0.0,
  })
  s.ui.button(
    sc,
    actions,
    key_search,
    () => "Search",
    () => if !s.input.is_composing() { search(s, s.input.text()) },
    primary=true,
  )
  |> ignore
  s.ui.button(sc, actions, key_next, () => "Next", () => next(s), enabled=() => {
    s.query.get() != "" && hit_count(s) > 0
  })
  |> ignore
  s.ui.button(
    sc,
    actions,
    key_clear,
    () => "Clear",
    () => {
      if !s.input.is_composing() {
        s.input.set_text("") |> ignore
        search(s, "")
      }
    },
    enabled=() => {
      s.input.display() |> ignore
      s.query.get() != "" || s.input.text() != ""
    },
  )
  |> ignore
}

///|
fn summary(s : State, sc : @signal.Scope, page : @signal.NodeHandle) -> Unit {
  let row = s.ui.row(sc, page)
  row.bind_layout(() => {
    ..@engine.LayoutStyle::default().with_h(Pt(24.0)),
    direction: Row,
    align_items: Center,
    flex_shrink: 0.0,
  })
  label(
    s,
    sc,
    row,
    () => {
      let n = hit_count(s)
      n.to_string() + (if n == 1 { " result" } else { " results" })
    },
    14.0,
    primary_text,
  )
  |> ignore
  s.ui.spacer(sc, row) |> ignore
  label(
    s,
    sc,
    row,
    () => if s.query.get() == "" { "All entries" } else { "Filtered" },
    13.0,
    muted_text,
  )
  |> ignore
}

///|
fn level_ink(s : State, level : String, p : @widgets.Palette) -> @nb.Color {
  match level {
    "ERROR" => p.text_error
    "WARN" =>
      if s.dark.get() {
        @nb.Color::rgb(252, 191, 95)
      } else {
        @nb.Color::rgb(145, 76, 0)
      }
    "DEBUG" => p.text_muted
    _ => p.accent
  }
}

///|
/// One log row. The row at an index shows whatever line the current view puts there, so every
/// part reads the line id reactively; the row's AX label is the full source line.
fn entry(
  s : State,
  rsc : @signal.Scope,
  row : @signal.NodeHandle,
  index : Int32,
  state : @widgets.RowState,
) -> Unit {
  let id = () => line_id(s, index)
  let part = (n : Int32) => {
    let id = id()
    if id <= 0 {
      ""
    } else {
      let (level, body) = samples[sample_index(id)]
      match n {
        0 => "#" + id.to_string()
        1 => level
        _ =>
          if sample_index(id) == 11 {
            "Batch received 节点数据 · sample / …"
          } else {
            body
          }
      }
    }
  }
  let bg = (p : @widgets.Palette) => {
    if (state.selected)() {
      p.bg_selected
    } else {
      p.bg_elevated
    }
  }
  row.bind_layout(() => {
    ..@engine.LayoutStyle::default().with_h(Pt(Float::from_double(pitch))),
    direction: Row,
    align_items: Center,
    gap: if s.mode.get().compact {
      5.0
    } else {
      14.0
    },
    pad_l: 8.0,
    pad_r: 8.0,
    flex_shrink: 0.0,
  })
  row.bind_paint(() => {
    Some({ ..@engine.PaintStyle::default(), bg: bg(s.ui.palette.get()), })
  })
  row.bind_style_deltas(() => {
    let p = s.ui.palette.get()
    [
      {
        mask: @engine.StateMask::hover(),
        patch: @engine.patch().bg(
          if (state.selected)() {
            bg(p)
          } else {
            p.bg_hover
          },
        ),
      },
    ]
  })
  s.ui.surface(
    rsc,
    row,
    layout={
      ..@engine.LayoutStyle::default().with_w(Pt(3.0)).with_h(Pt(20.0)),
      flex_shrink: 0.0,
    },
    paint=p => {
      ..@engine.PaintStyle::default(),
      bg: if (state.selected)() {
        p.accent
      } else {
        bg(p)
      },
      radius: @nb.Corners::all(1.5),
    },
  )
  |> ignore
  let texts = [
    label(
      s,
      rsc,
      row,
      () => part(0),
      12.0,
      muted_text,
      layout=clipped(width=Some(64.0)),
    ),
    label(
      s,
      rsc,
      row,
      () => part(1),
      12.0,
      p => level_ink(s, part(1), p),
      layout=clipped(width=Some(46.0)),
    ),
    label(s, rsc, row, () => part(2), 14.0, primary_text, layout={
      ..@engine.LayoutStyle::default().with_w(Pt(0.0)),
      flex_grow: 1.0,
      overflow: Clip,
    }),
  ]
  for text in texts {
    s.ui.driver.set_ax_hidden(text, true) |> ignore
  }
  rsc.effect(() => {
    let id = id()
    s.ui.driver.set_ax_label(row, if id > 0 { source(id) } else { "" })
    |> ignore
  })
}

///|
fn log_list(s : State, sc : @signal.Scope, page : @signal.NodeHandle) -> Unit {
  let list = s.ui.list(
    sc,
    page,
    list_key,
    () => hit_count(s),
    viewport_h=s.mode.peek().list_height,
    active=s.cursor,
    selected=s.cursor,
    (rsc, row, index, state) => entry(s, rsc, row, index, state),
    on_activate=_ => s.notice.set(""),
    row_key=index => line_id(s, index).to_uint64(),
    index_of=key => row_of(s, key.to_int()),
    enabled=() => hit_count(s) > 0,
    label="Log entries",
  )
  s.list = Some(list)
  sc.on_cleanup(() => s.list = None)
  list
  .node()
  .bind_paint(() => {
    Some({
      ..@engine.PaintStyle::default(),
      bg: s.ui.palette.get().bg_elevated,
      radius: @nb.Corners::all(8.0),
    })
  })
  // A new viewport height keeps the selected line in view. The reveal is requested from a frame
  // task: it runs inside the frame, so the list scrolls against its new height after layout
  // rather than against the old one in the settle that follows the app's flush.
  let resized : Ref[Bool] = { val: false, }
  sc.effect(() => {
    if list.set_viewport_h(s.mode.get().list_height) {
      resized.val = true
    }
  })
  s.work.on_frame(sc, () => resized.val, () => {
    resized.val = false
    s.ui.driver.set_list_cursor(list, s.cursor.peek())
  })
  |> ignore
  s.ui.driver.on_keys(
    list.node(),
    () => {
      [
        (@engine.chord_key(0U, @engine.vk_home), () => edge(s, false)),
        (@engine.chord_key(0U, @engine.vk_end), () => edge(s, true)),
        (@engine.chord_key(0U, @engine.vk_page_up), () => page_by(s, -1)),
        (@engine.chord_key(0U, @engine.vk_page_down), () => page_by(s, 1)),
      ]
    },
    repeat=_ => true,
  )
  |> ignore
}

///|
fn footer(s : State, sc : @signal.Scope, page : @signal.NodeHandle) -> Unit {
  let row = s.ui.row(sc, page, gap=8.0)
  row.bind_layout(() => {
    ..@engine.LayoutStyle::default().with_h(Pt(40.0)),
    direction: Row,
    align_items: Center,
    gap: 8.0,
    flex_shrink: 0.0,
  })
  label(
    s,
    sc,
    row,
    () => {
      if hit_count(s) == 0 {
        "No matches"
      } else {
        "Line " + selected_id(s).to_string()
      }
    },
    14.0,
    primary_text,
  )
  |> ignore
  s.ui.spacer(sc, row) |> ignore
  label(s, sc, row, () => s.notice.get(), 12.0, p => p.accent) |> ignore
  s.ui.button(sc, row, key_copy, () => "Copy line", () => copy_line(s), enabled=() => {
    hit_count(s) > 0
  })
  |> ignore
}

///|
fn build_page(s : State, sc : @signal.Scope) -> @signal.NodeHandle {
  let page = s.ui.new_box(sc, 0UL)
  page.bind_layout(() => {
    let compact = s.mode.get().compact
    let pad : Float = if compact { 10.0 } else { 26.0 }
    {
      ..@engine.LayoutStyle::default().with_w(Pct(100.0)).with_h(Pct(100.0)),
      direction: Column,
      gap: if compact {
        8.0
      } else {
        12.0
      },
      pad_l: pad,
      pad_r: pad,
      pad_t: pad,
      pad_b: pad,
      overflow: Clip,
    }
  })
  page.bind_paint(() => {
    Some({ ..@engine.PaintStyle::default(), bg: s.ui.palette.get().bg_surface, })
  })
  toolbar(s, sc, page)
  filters(s, sc, page)
  summary(s, sc, page)
  log_list(s, sc, page)
  footer(s, sc, page)
  @widgets.focus_scope(page)
  page
}

///|
fn LogViewer::build(
  self : LogViewer,
  owner : @signal.Scope,
  root : @signal.NodeHandle,
) -> Bool {
  let d = self.host.driver()
  guard @signal_work.FrameWork::install(d) is Some(work) else { return false }
  let (w, h) = d.viewport()
  let mode = mode_for(w, h)
  let ui = @widgets.Ui::new(
    d,
    owner,
    palette=palette_for(false),
    metrics=metrics_for(mode.compact),
  )
  let s : State = {
    ui,
    work,
    owner,
    mode: owner.signal(mode),
    dark: owner.signal(false),
    count: owner.signal(100000),
    input: @signal.TextBuffer::new(owner),
    query: owner.signal(""),
    matches: owner.signal([]),
    cursor: owner.signal(0),
    notice: owner.signal(""),
    anchor: 1,
    epoch: 1UL,
    seq: 0UL,
    copy_token: 0UL,
    stream: None,
    list: None,
  }
  s.stream = work.bind_append(owner, append_sid, batch => receive(s, batch))
  self.state = Some(s)
  owner.effect(() => {
    let dark = s.dark.get()
    let compact = s.mode.get().compact
    ui.set_palette(palette_for(dark))
    ui.set_metrics(metrics_for(compact))
  })
  // The keyboard moves the cursor without the app; a move to another row clears the notice.
  let seen : Ref[Int32] = { val: s.cursor.peek(), }
  owner.effect(() => {
    let row = s.cursor.get()
    if row != seen.val {
      seen.val = row
      s.notice.set("")
    }
  })
  root.append(build_page(s, owner)) |> ignore
  true
}

///|
impl @runtime_abi.BundlePort for LogViewer with fn load(_, _) {
  0
}

///|
impl @runtime_abi.BundlePort for LogViewer with fn mount(self, _, _) {
  guard self.host.driver().root() is Some(root) else { return -1 }
  if self.build(root.scope(), root) {
    0
  } else {
    -1
  }
}

///|
impl @runtime_abi.BundlePort for LogViewer with fn dispatch(_, _, _, _) {
  0
}

///|
/// Each frame the window size picks the arrangement.
impl @runtime_abi.BundlePort for LogViewer with fn flush(self) {
  if self.state is Some(s) {
    let (w, h) = self.host.driver().viewport()
    s.mode.set_if_changed(mode_for(w, h)) |> ignore
  }
  0
}

///|
impl @runtime_abi.BundlePort for LogViewer with fn drain(_, _) {
  0
}

///|
impl @runtime_abi.BundlePort for LogViewer with fn dispose(_, _) {
  0
}

///|
impl @runtime_abi.BundlePort for LogViewer with fn close(_) {
  0
}
