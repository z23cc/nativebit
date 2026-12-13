///|
pub struct State {
  priv count : Int32
  priv input : @base.TextInputModel
  priv query : String
  priv matches : Array[Int32]
  priv list : @base.VirtualListModel
  priv anchor : Int32
  priv dark : Bool
  priv compact : Bool
  priv list_height : Double
  priv epoch : UInt64
  priv seq : UInt64
  priv pending : Array[@element.AppCommand]
  priv last_command : UInt64
  priv last_copy : UInt64
  priv notice : String
}

///|
pub enum Msg {
  Input(@base.TextInputEvent)
  Search
  Next
  Clear
  List(@base.VirtualListEvent)
  Edge(Bool)
  CopyLine
  ToggleTheme
  Resize(Bool, Double)
  AppendMore
  Lines(@element.AppendBatch)
  Ack(UInt64, @element.CommandResult)
}

///|
let list_key : UInt64 = @element.hash_key_str("logs-list")

///|
let pitch : Double = 36.0

///|
fn dimensions(width : Float, height : Float) -> (Bool, Double) {
  let compact = width < 680.0
  let available = height.to_double() - (if compact { 256.0 } else { 264.0 })
  (compact, if available > pitch { available } else { pitch })
}

///|
pub fn initial_state(width~ : Float = 1060.0, height~ : Float = 720.0) -> State {
  let (compact, list_height) = dimensions(width, height)
  {
    count: 100000,
    input: @base.TextInputModel::new(),
    query: "",
    matches: [],
    list: @base.VirtualListModel::new(active=0, selected=0),
    anchor: 1,
    dark: false,
    compact,
    list_height,
    epoch: 1UL,
    seq: 0UL,
    pending: [],
    last_command: 0UL,
    last_copy: 0UL,
    notice: "",
  }
}

///|
fn viewport(w : Int32, h : Int32, scale : Float) -> Msg {
  let ratio = if scale > 0.0 { scale } else { 1.0 }
  let (compact, height) = dimensions(
    Float::from_int(w) / ratio,
    Float::from_int(h) / ratio,
  )
  Resize(compact, height)
}

///|
pub fn resize(
  state : State,
  width_px : Int32,
  height_px : Int32,
  scale : Float,
) -> Msg? {
  let event = viewport(width_px, height_px, scale)
  if event is Resize(compact, height) &&
    compact == state.compact &&
    height == state.list_height {
    None
  } else {
    Some(event)
  }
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
fn hit_count(s : State) -> Int32 {
  if s.query == "" {
    s.count
  } else {
    s.matches.length()
  }
}

///|
fn line_id(s : State, row : Int32) -> Int32 {
  if s.query == "" {
    row + 1
  } else {
    s.matches[row]
  }
}

///|
fn selected_id(s : State) -> Int32 {
  if s.list.selected < 0 {
    0
  } else {
    line_id(s, s.list.selected)
  }
}

///|
fn enqueue(s : State, effect : @element.AppEffect) -> State {
  let pending = s.pending.copy()
  let id = s.last_command + 1UL
  pending.push({ id, effect, })
  { ..s, pending, last_command: id, }
}

///|
fn select(s : State, row : Int32) -> State {
  let list = @base.VirtualListModel::new(
    active=row,
    selected=row,
    bucket=s.list.bucket,
  )
  if row < 0 {
    return { ..s, list, notice: "", }
  }
  let next = { ..s, list, anchor: line_id(s, row), notice: "", }
  enqueue(next, ScrollTo(list_key, row.to_double() * pitch))
}

///|
fn search(s : State, query : String) -> State {
  if s.query == query && query != "" {
    return update(s, Next)
  }
  let next = enqueue(
    {
      ..s,
      query,
      matches: find(query, 1, s.count),
      epoch: s.epoch + 1UL,
      seq: 0UL,
    },
    CancelThrough(s.epoch),
  )
  select(
    next,
    if query == "" {
      s.anchor - 1
    } else if next.matches.is_empty() {
      -1
    } else {
      0
    },
  )
}

///|
fn update(s : State, msg : Msg) -> State {
  match msg {
    Edge(last) =>
      if hit_count(s) == 0 {
        s
      } else {
        select(s, if last { hit_count(s) - 1 } else { 0 })
      }
    ToggleTheme => { ..s, dark: !s.dark, }
    Resize(compact, list_height) => { ..s, compact, list_height, }
    Input(ev) => {
      let (input, outcome) = @base.text_input_update(s.input, ev)
      let next = { ..s, input, }
      if outcome is Submitted(text) && !input.edit.has_marked() {
        search(next, text)
      } else {
        next
      }
    }
    Search =>
      if s.input.edit.has_marked() {
        s
      } else {
        search(s, s.input.edit.committed_text())
      }
    Clear =>
      if s.input.edit.has_marked() {
        s
      } else {
        search({ ..s, input: @base.TextInputModel::new(), }, "")
      }
    Next =>
      if hit_count(s) == 0 {
        s
      } else {
        select(s, (s.list.selected + 1) % hit_count(s))
      }
    List(ev) => {
      let (list, _) = @base.virtual_list_update(s.list, ev, hit_count(s))
      if ev is SetBucket(_) || list.active < 0 {
        { ..s, list, }
      } else {
        {
          ..s,
          list: { ..list, selected: list.active, },
          // The list already requested reveal of its new active row. A preceding
          // jump in this batch would otherwise run after it and hide that row.
          pending: s.pending.filter(command => {
            !(command.effect is ScrollTo(_, _))
          }),
          anchor: line_id(s, list.active),
          notice: "",
        }
      }
    }
    CopyLine =>
      if selected_id(s) == 0 {
        s
      } else {
        let next = enqueue(s, Copy(source(selected_id(s))))
        { ..next, last_copy: next.last_command, notice: "Copying…", }
      }
    AppendMore => {
      let seq = s.seq + 1UL
      // One token identifies the next deterministic block of 100 source rows.
      enqueue({ ..s, seq, }, Append(s.epoch, seq, "+"))
    }
    Lines(batch) => {
      guard batch.epoch == s.epoch && !batch.text.is_empty() else { return s }
      let count = s.count + 100 * batch.text.length()
      if s.query == "" {
        return { ..s, count, }
      }
      let more = find(s.query, s.count + 1, count)
      if more.is_empty() {
        return { ..s, count, }
      }
      let matches = s.matches.copy()
      for id in more {
        matches.push(id)
      }
      let next = { ..s, count, matches, }
      if s.matches.is_empty() {
        select(next, 0)
      } else {
        next
      }
    }
    Ack(id, result) => {
      let pending = s.pending.filter(c => c.id != id)
      if pending.length() == s.pending.length() {
        return s
      }
      let notice = if id == s.last_copy && s.notice == "Copying…" {
        match result {
          Done => "Copied"
          Denied => "Copy denied"
          _ => "Clipboard unavailable"
        }
      } else if result is Backpressured {
        "Append queue full"
      } else if result is MissingTarget {
        "Scroll unavailable"
      } else {
        s.notice
      }
      { ..s, pending, notice, }
    }
  }
}

///|
pub fn commands() -> @element.CommandBindings[State, Msg] {
  {
    pending: s => s.pending,
    on_result: (id, result) => Ack(id, result),
    append: Some((1U, batch => Lines(batch))),
  }
}

///|
pub fn logviewer_app() -> @element.App[State, Msg] {
  {
    update,
    view,
    on_host: signal => {
      match signal {
        ViewportChanged(w, h, scale) => Some(viewport(w, h, scale))
        _ => None
      }
    },
  }
}

///|
fn label(
  text : String,
  size : Float,
  color : @nb.Color,
) -> @element.Element[Msg] {
  @element.text(text, size_pt=size, color~, wrap=false).overflow(Clip)
}

///|
fn toolbar(s : State, t : @base.Theme) -> @element.Element[Msg] {
  let mark = @base.column(
    [(18.0 : Float), 12.0, 16.0].map(w => {
      @element.div().w_pt(w).h_pt(3.0).bg(t.accent).radius(1.5)
    }),
    gap=3.0,
  ).ax_hidden()
  let title = label(
    "Logbook",
    if s.compact {
      17.0
    } else {
      26.0
    },
    t.text_primary,
  )
  let name = if s.compact {
    title
  } else {
    @base.row(
      [mark, title, label("Sample stream", 14.0, t.text_muted)],
      gap=12.0,
    ).align_items(Center)
  }
  @base.row(
    [
      name,
      @base.spacer(),
      @base.button(
        if s.dark {
          "Light theme"
        } else {
          "Dark theme"
        },
        ToggleTheme,
        t,
        1UL,
      ),
      @base.button("Append 100", AppendMore, t, 2UL),
    ],
    gap=if s.compact { 5.0 } else { 10.0 },
  )
  .align_items(Center)
  .h_pt(40.0)
}

///|
fn filters(s : State, t : @base.Theme) -> @element.Element[Msg] {
  let input = @base.text_input_view(
    s.input,
    ev => Input(ev),
    t,
    @element.hash_key_str("logs-input"),
    label="Search logs",
    input_h_pt=36.0,
  )
  let actions = @base.row(
      [
        @base.button("Search", Search, t, 3UL, primary=true),
        @base.button(
          "Next",
          Next,
          t,
          4UL,
          disabled=s.query == "" || hit_count(s) == 0,
        ),
        @base.button(
          "Clear",
          Clear,
          t,
          5UL,
          disabled=s.query == "" && s.input.edit.committed_text() == "",
        ),
      ],
      gap=8.0,
    )
    .align_items(Center)
    .h_pt(36.0)
  if s.compact {
    @base.column([input.w(Auto), actions], gap=6.0).h_pt(100.0)
  } else {
    @base.row([input.w_pt(0.0).flex_grow(1.0), actions], gap=12.0)
    .align_items(End)
    .h_pt(60.0)
  }
}

///|
fn entry(
  s : State,
  t : @base.Theme,
  id : Int32,
  selected : Bool,
) -> @element.Element[Msg] {
  let kind = sample_index(id)
  let (level, body) = samples[kind]
  let ink = match level {
    "ERROR" => t.text_error
    "WARN" =>
      if s.dark {
        @nb.Color::rgb(252, 191, 95)
      } else {
        @nb.Color::rgb(145, 76, 0)
      }
    "DEBUG" => t.text_muted
    _ => t.accent
  }
  let bg = if selected { t.bg_selected } else { t.bg_elevated }
  let preview = if kind == 11 {
    "Batch received 节点数据 · sample / …"
  } else {
    body
  }
  @base.row(
    [
      @element.div()
      .w_pt(3.0)
      .h_pt(20.0)
      .radius(1.5)
      .bg(if selected { t.accent } else { bg }),
      label("#" + id.to_string(), 12.0, t.text_muted).w_pt(64.0),
      label(level, 12.0, ink).w_pt(46.0),
      label(preview, 14.0, t.text_primary).w_pt(0.0).flex_grow(1.0),
    ],
    gap=if s.compact { 5.0 } else { 14.0 },
  )
  .align_items(Center)
  .padding_xy(8.0, 0.0)
  .bg(bg)
  .hover_bg(if selected { bg } else { t.bg_hover })
  .ax(role=Row, label=source(id))
}

///|
fn view(s : State) -> @element.Element[Msg] {
  let theme = if s.dark { @base.Theme::dark() } else { @base.Theme::light() }
  let accent = if s.dark {
    @nb.Color::rgb(94, 226, 203)
  } else {
    @nb.Color::rgb(0, 105, 93)
  }
  let t : @base.Theme = {
    ..theme,
    accent,
    focus_ring: accent,
    bg_selected: if s.dark {
      @nb.Color::rgb(18, 59, 66)
    } else {
      @nb.Color::rgb(215, 245, 237)
    },
    row_h_pt: pitch,
    padding_pt: if s.compact {
      4.0
    } else {
      8.0
    },
    font_size_pt: if s.compact {
      12.0
    } else {
      14.0
    },
  }
  let n = hit_count(s)
  let summary = @base.row([
      label(
        n.to_string() + (if n == 1 { " result" } else { " results" }),
        14.0,
        t.text_primary,
      ),
      @base.spacer(),
      label(
        if s.query == "" {
          "All entries"
        } else {
          "Filtered"
        },
        13.0,
        t.text_muted,
      ),
    ])
    .align_items(Center)
    .h_pt(24.0)
  let list = @base.virtual_list_view(
      s.list,
      ev => List(ev),
      t,
      list_key,
      n,
      s.list_height,
      fn(row, _, selected) { entry(s, t, line_id(s, row), selected) },
    )
    .w(Auto)
    .ax(role=List, label="Log entries")
    .keymap(
      [
        (@engine.chord_key(0U, @engine.vk_home), 1U),
        (@engine.chord_key(0U, @engine.vk_end), 2U),
      ],
      id => Edge(id == 2U),
    )
    .bg(t.bg_elevated)
    .radius(8.0)
    .disabled(enabled=n == 0)
  let footer = @base.row(
      [
        label(
          if n == 0 {
            "No matches"
          } else {
            "Line " + selected_id(s).to_string()
          },
          14.0,
          t.text_primary,
        ),
        @base.spacer(),
        label(s.notice, 12.0, t.accent),
        @base.button("Copy line", CopyLine, t, 6UL, disabled=n == 0),
      ],
      gap=8.0,
    )
    .h_pt(40.0)
    .align_items(Center)
  let page = @base.column(
      [toolbar(s, t), filters(s, t), summary, list, footer],
      gap=if s.compact { 8.0 } else { 12.0 },
    )
    .padding(if s.compact { 10.0 } else { 26.0 })
    .w(Pct(100.0))
    .h(Pct(100.0))
    .overflow(Clip)
    .bg(t.bg_surface)
  @base.focus_scope(page)
}
