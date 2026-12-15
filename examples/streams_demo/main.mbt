///|
priv enum Mode {
  Running
  Paused
  Complete
  Broken(String)
}

///|
priv struct State {
  mode : Mode
  cursor : UInt64
  partial : String
  lines : Array[String]
}

///|
priv enum Msg {
  Toggle
  Append(UInt64, String)
  Ended
  Failed(String)
}

///|
let visible_lines = 12

///|
fn initial_state() -> State {
  { mode: Running, cursor: 0UL, partial: "", lines: [], }
}

///|
fn update(state : State, msg : Msg) -> State {
  match msg {
    Toggle =>
      match state.mode {
        Running => { ..state, mode: Paused, }
        Paused => { ..state, mode: Running, }
        Complete | Broken(_) => initial_state()
      }
    Append(seq, text) => {
      let parts = (state.partial + text).split("\n").collect()
      let partial = parts.pop().unwrap().to_owned()
      let lines = if parts.is_empty() {
        state.lines
      } else {
        let lines = state.lines.copy()
        for part in parts {
          lines.push(part.to_owned())
        }
        lines[(lines.length() - visible_lines).max(0):].to_owned()
      }
      { ..state, cursor: seq, partial, lines, }
    }
    Ended => { ..state, mode: Complete, }
    Failed(message) => { ..state, mode: Broken(message), }
  }
}

///|
fn label(
  text : String,
  size : Float,
  color : @nb.Color,
) -> @element.Element[Msg] {
  @element.text(text, size_pt=size, color~)
}

///|
fn view(state : State, snapshot : Bool) -> @element.Element[Msg] {
  let t = @base.Theme::dark()
  let (status, action) = match state.mode {
    Running => ("Streaming", "Pause")
    Paused => ("Paused", "Resume")
    Complete => ("Complete", "Replay")
    Broken(message) => (message, "Retry")
  }
  let header = @base.row(
    [label("Streaming log viewer", 24.0, t.text_primary)],
    gap=12.0,
  ).align_items(Center)
  let header = if snapshot {
    header
    .child(@base.spacer())
    .child(@base.button(action, Toggle, t, 1UL, primary=true))
  } else {
    header
  }
  let count = state.cursor / 2UL
  let info = @base.row([
    label(status, 13.0, t.accent),
    @base.spacer(),
    label("\{count} / \{chunk_count / 2UL} entries", 13.0, t.text_muted),
  ]).align_items(Center)
  let log = @element.div()
    .w(Pct(100.0))
    .h_pt(326.0)
    .padding(12.0)
    .radius(8.0)
    .bg(t.bg_elevated)
    .overflow(Clip)
    .ax(role=List, label="Recent log entries")
  let log = if state.lines.is_empty() {
    log.child(label("Waiting for entries…", 14.0, t.text_muted))
  } else {
    state.lines.fold(init=log, fn(list, line) {
      let color = if line.contains("WARN") { t.accent } else { t.text_primary }
      list.child(
        @element.div()
        .h_pt(24.0)
        .justify_content(Center)
        .child(label(line, 14.0, color)),
      )
    })
  }
  @base.focus_scope(
    @base.column(
      [
        header,
        info,
        log,
        label(
          "Latest \{visible_lines} entries · generated sample feed",
          12.0,
          t.text_muted,
        ),
      ],
      gap=14.0,
    )
    .w(Pct(100.0))
    .h(Pct(100.0))
    .padding(24.0)
    .bg(t.bg_surface),
  )
}

///|
fn smoke() -> Unit raise {
  let feed = Feed::new(1000)
  defer feed.tasks.dispose()
  let mut state = initial_state()
  let mut paused = false
  for _ in 0..<5000 {
    if feed.poll(state) is Message(msg) {
      state = update(state, msg)
      if state.cursor == 1UL && !paused {
        state = update(state, Toggle)
        assert_true(feed.poll(state) is Waiting)
        assert_false(feed.tasks.active())
        assert_true(state.lines.is_empty())
        state = update(state, Toggle)
        paused = true
      }
      if state.cursor == 2UL {
        assert_eq(state.lines, [
          "001   INFO   indexer   ✓ indexed document batch",
        ])
      }
      if state.mode is (Complete | Broken(_)) {
        break
      }
    } else {
      smoke_wait()
    }
  }
  assert_true(paused)
  assert_true(state.mode is Complete)
  assert_eq(state.cursor, chunk_count)
  assert_eq(state.lines.length(), visible_lines)
  assert_eq(state.lines[0], "061   INFO   indexer   ✓ indexed document batch")
  assert_eq(state.lines[11], "072   WARN   indexer   ✓ retried delayed batch")
  assert_false(feed.tasks.active())
  println("NATIVEBIT_STREAMS_PASS")
}

///|
fn main {
  try {
    if @env.args().contains("--smoke") {
      smoke()
    } else {
      let feed = Feed::new(130_000)
      defer feed.tasks.dispose()
      let snapshot = @env.args().get(1) == Some("--nb-snapshot")
      let app : @element.App[State, Msg] = {
        update,
        view: state => view(state, snapshot),
        on_host: _ => None,
      }
      let initial_poll = Ref(true)
      let source = @element.WindowSource::new(
        state => {
          initial_poll.val = false
          feed.poll(state)
        },
        active=() => initial_poll.val || feed.tasks.active(),
      )
      @host.run(
        app,
        initial_state(),
        source~,
        toolbar=@host.Toolbar::new(
          [
            {
              label: "Pause, resume, replay, or retry stream",
              symbol: "playpause",
              action: _ => Some(Toggle),
            },
          ],
          dark=true,
        ),
        title="Streaming log viewer",
        width=660,
        height=490,
        nbax_v2=true,
      )
    }
  } catch {
    err => {
      println(@debug.to_string(err))
      @env.exit(1)
    }
  }
}
