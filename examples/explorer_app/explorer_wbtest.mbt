///|
test "import batches replace all files together and ignore superseded tickets" {
  let original = with_files(initial_state(), [("old.log", "keep me")])
  let first = update(original, begin_import(1, 2))
  let first = update(first, import_file(1, "stale.log", "discard me"))
  assert_eq(first.docs.map(doc => doc.name), ["old.log"])
  assert_eq(source(first, first.rows[0]), "keep me")
  assert_true(first.batch is Some(batch) && batch.docs.length() == 1)

  let second = update(first, begin_import(2, 2))
  let second = update(second, begin_import(1, 1))
  let second = update(second, import_file(1, "late.log", "discard me"))
  let second = update(second, import_error(1, "late failure"))
  assert_eq(second.notice, "")
  assert_true(second.batch is Some(batch) && batch.docs.is_empty())
  let partial = update(second, import_file(2, "new.log", "replacement"))
  assert_eq(partial.docs.map(doc => doc.name), ["old.log"])
  assert_eq(source(partial, partial.rows[0]), "keep me")
  let complete = update(partial, import_file(2, "other.log", "second"))
  assert_eq(complete.docs.map(doc => doc.name), ["new.log", "other.log"])
  assert_eq(source(complete, complete.rows[0]), "replacement")
  assert_true(complete.batch is None)
  let late = update(complete, import_error(2, "late failure"))
  let late = update(late, import_file(2, "late.log", "discard me"))
  assert_eq(late.docs.map(doc => doc.name), ["new.log", "other.log"])
  assert_eq(late.notice, "")
}

///|
test "a cancelled or failed import retains the current file and drops partial files" {
  let original = with_files(initial_state(), [
    ("old.log", "previous"),
    ("current.log", "line one\nline two"),
  ])
  let original = update(original, NextFile)
  let original = update(original, Table(Activate(1)))
  let mut state = original
  for i, reason in ["Cancelled", "Read failed"] {
    let ticket = i + 1
    state = update(state, begin_import(ticket, 2))
    state = update(state, import_file(ticket, "partial.log", "discard me"))
    state = update(state, import_error(ticket, reason))
    state = update(state, import_file(ticket, "late.log", "discard me too"))
    assert_true(state.batch is None)
    assert_eq(state.notice, reason)
    assert_eq(state.docs.map(doc => doc.name), ["old.log", "current.log"])
    assert_eq(state.current, original.current)
    assert_eq(state.grid.selected_key, original.grid.selected_key)
    assert_eq(source(state, state.rows[state.cursor]), "line two")
  }
  let recovered = update(state, begin_import(3, 1))
  let recovered = update(recovered, import_file(3, "valid.log", "fresh"))
  assert_eq(recovered.docs.map(doc => doc.name), ["valid.log"])
  assert_eq(recovered.current, 0)
  assert_eq(recovered.notice, "")
}

///|
test "import accepts 120000 lines and rejects an oversized file atomically" {
  let original = initial_state()
  let boundary = "line\n".repeat(119_999) + "last"
  let accepted = update(original, begin_import(1, 1))
  let accepted = update(accepted, import_file(1, "limit.log", boundary))
  let accepted = drain_p64_import(accepted)
  assert_eq(accepted.rows.length(), 120_000)
  assert_eq(source(accepted, accepted.rows[119_999]), "last")
  let rejected = update(accepted, begin_import(2, 2))
  let rejected = update(rejected, import_file(2, "partial.log", "discard me"))
  let rejected = update(
    rejected,
    import_file(2, "oversize.log", boundary + "\n"),
  )
  let rejected = drain_p64_import(rejected)
  assert_true(rejected.batch is None)
  assert_eq(rejected.notice, "Too many lines")
  assert_eq(rejected.docs.map(doc => doc.name), ["limit.log"])
  assert_eq(rejected.rows.length(), 120_000)
}

///|
test "same-name files have separate rows and preserve LF, CRLF and blank lines" {
  let state = with_files(initial_state(), [
    ("same.log", "first\r\n\r\nthird\n"),
    ("same.log", "second\nlast"),
  ])
  assert_eq(state.docs[0].lines, ["first", "", "third", ""])
  assert_eq(state.docs[1].lines, ["second", "last"])
  let files = items(state)
  assert_eq(files[1].label, files[2].label)
  assert_true(files[1].key != files[2].key)
  let first_row = state.grid.selected_key
  let second = update(state, Tree(Click(files[2].key)))
  assert_eq(second.current, 1)
  assert_eq(source(second, second.rows[0]), "second")
  assert_true(second.grid.selected_key != first_row)
}

///|
test "preferences and settings preserve workspace state across scaled viewport changes" {
  let state = with_files(initial_state(), [("local.log", "local")])
  let state = update(state, preferences(true, 300.0))
  let invalid = update(state, preferences(false, 361.0))
  assert_true(is_dark(invalid))
  assert_eq(sidebar_width(invalid), 300.0F)
  let settings = update(invalid, Navigate(Settings))
  assert_true(settings.page is Settings)
  let settings = update(settings, Font(Edge(true)))
  let settings = update(settings, Font(Step(1)))
  let settings = update(settings, Split(Edge(false)))
  assert_eq(settings.font.value, 18.0)
  assert_eq(sidebar_width(settings), 164.0F)
  let resized = update(settings, resize(settings, 780, 1200, 2.0).unwrap())
  assert_eq(resized.width, 390.0F)
  assert_eq(resized.height, 600.0F)
  assert_true(resize(resized, 780, 1200, 2.0) is None)
  let restored = update(update(resized, Theme), Navigate(File))
  assert_false(is_dark(restored))
  assert_eq(restored.font.value, 18.0)
  assert_eq(source(restored, restored.rows[0]), "local")
}

///|
priv struct ExplorerReplay {
  rt : @element.Runtime[State, Msg]
  shaper : @engine.DeterministicMetricsShaper
  mut now : UInt64
}

///|
fn ExplorerReplay::step(
  self : ExplorerReplay,
  events : Array[@engine.HostEvent],
) -> Unit raise {
  self.now += 16_000_000UL
  let _ = self.rt.frame(events, self.now, self.shaper, _ => Accepted)
}

///|
fn ExplorerReplay::frame(
  self : ExplorerReplay,
  events : Array[@engine.HostEvent],
  settle~ : Bool = true,
) -> Unit raise {
  self.step(events)
  if !settle {
    return
  }
  for _ in 0..<8 {
    if !self.rt.needs_tick() {
      break
    }
    self.step([])
  }
  assert_false(self.rt.needs_tick(), msg="Explorer did not settle")
}

///|
fn explorer_replay(
  state : State,
  copy~ : (UInt64, String) -> @element.CommandResult? = (_, _) => Some(Done),
) -> ExplorerReplay raise {
  let rt = @element.Runtime::new(
    explorer_app(),
    state,
    state.width,
    state.height,
    1.0,
    frame_task~,
  )
  rt.set_host_caps(@engine.host_cap_all)
  rt.set_primary_mod(@engine.mod_ctrl)
  rt.set_ax_capture(true)
  rt.enable_commands(commands(), copy~)
  let replay : ExplorerReplay = {
    rt,
    shaper: @engine.DeterministicMetricsShaper::new(),
    now: 0UL,
  }
  replay.frame([])
  replay
}

///|
fn ExplorerReplay::nodes(
  self : ExplorerReplay,
) -> Array[@element.AxSnapshotNode] raise {
  let snapshot = self.rt.capture_ax_snapshot().unwrap()
  assert_false(snapshot.tree_truncated)
  snapshot.nodes
}

///|
fn ExplorerReplay::node(
  self : ExplorerReplay,
  role : @element.AxRole,
  label : String,
) -> @element.AxSnapshotNode raise {
  let nodes = self
    .nodes()
    .filter(node => node.role == role && node.label == label)
  assert_eq(nodes.length(), 1, msg="expected one AX node named \{label}")
  nodes[0]
}

///|
fn ExplorerReplay::click(
  self : ExplorerReplay,
  node : @element.AxSnapshotNode,
  button~ : @engine.PointerButton = Primary,
  settle~ : Bool = true,
) -> Unit raise {
  let { x, y, w, h, } = node.rect
  assert_true(w > 0.0 && h > 0.0, msg="empty hit box for \{node.label}")
  let px = x + w / 2.0
  let py = y + h / 2.0
  let seq = (self.now / 16_000_000UL).to_uint()
  self.frame(
    [
      Pointer(1U, self.now, seq, Down, button, 0U, px, py),
      Pointer(1U, self.now + 1UL, seq, Up, button, 0U, px, py),
    ],
    settle~,
  )
}

///|
fn ExplorerReplay::key(
  self : ExplorerReplay,
  code : UInt32,
  modifiers~ : UInt32 = 0U,
  chars~ : String = "",
  interps~ : Array[@engine.KeyInterp] = [],
  settle~ : Bool = true,
) -> Unit raise {
  let session = self.rt.ime_session_id()
  let seq = self.now / 16_000_000UL + 1UL
  self.frame(
    [
      Key(
        1U,
        self.now,
        code,
        modifiers,
        Down,
        false,
        false,
        session,
        seq,
        chars,
        interps,
      ),
      Key(
        1U,
        self.now + 1UL,
        code,
        modifiers,
        Up,
        false,
        false,
        session,
        0UL,
        "",
        [],
      ),
    ],
    settle~,
  )
}

///|
fn ExplorerReplay::edit_search(
  self : ExplorerReplay,
  text : String,
  settle~ : Bool = true,
) -> Unit raise {
  self.click(self.node(TextField, "Search files"), settle~)
  self.key(0U, modifiers=@engine.mod_ctrl, chars="a", settle~)
  self.key(
    @engine.key_code_synthetic_ime,
    interps=[InsertText(-1, 0, text)],
    settle~,
  )
  assert_eq(self.node(TextField, "Search files").value, text)
}

///|
fn ExplorerReplay::search(
  self : ExplorerReplay,
  text : String,
  settle~ : Bool = true,
) -> Unit raise {
  self.edit_search(text)
  self.click(self.node(Button, "Search"), settle~)
}

///|
test "Runtime renders a bounded list at the start and end of 100000 rows" {
  let replay = explorer_replay(initial_state())
  let _ = replay.node(StaticText, "100000 lines")
  let first = replay
    .nodes()
    .filter(node => node.role == Row && node.row_index == 0)
  assert_eq(first.length(), 1)
  assert_true(replay.rt.scene().live_node_count() < 512)
  replay.click(first[0])
  replay.key(@engine.vk_down)
  assert_eq(replay.rt.state().grid.selected_key, Some(2UL))
  let { x, y, w, h, } = first[0].rect
  replay.frame([
    Scroll(
      1U,
      replay.now,
      None,
      None,
      true,
      0U,
      x + w / 2.0,
      y + h / 2.0,
      0.0,
      4_000_000.0,
    ),
  ])
  let last = replay
    .nodes()
    .filter(node => node.role == Row && node.row_index == 99_999)
  assert_eq(last.length(), 1)
  replay.click(last[0])
  let _ = replay.node(StaticText, "session.log · Line 100000")
  assert_eq(replay.rt.state().grid.selected_key, Some(100_000UL))
  assert_true(replay.rt.scene().live_node_count() < 512)
}

///|
test "Runtime search, sort and copy keep the full selected line across same-name files" {
  let full_line = "needle omega: " + "段 🚀 ".repeat(110) + "TAIL  "
  let copies : Array[(UInt64, String)] = []
  let replay = explorer_replay(
    with_files(initial_state(), [
      ("same.log", "ignore\r\n" + full_line + "\r\n"),
      ("same.log", "needle alpha\nignore"),
    ]),
    copy=(id, text) => {
      copies.push((id, text))
      None
    },
  )
  replay.search("needle")
  let _ = replay.node(StaticText, "2 matches")
  let selected = replay.rt.state().grid.selected_key
  assert_true(selected is Some(_))
  replay.click(replay.node(Button, "Text"))
  let _ = replay.node(Button, "Text, sorted ascending")
  let _ = replay.node(Row, "same.log · 1 · needle alpha")
  assert_eq(replay.rt.state().cursor, 1)
  assert_eq(replay.rt.state().grid.selected_key, selected)
  replay.click(replay.node(Button, "Text, sorted ascending"))
  let _ = replay.node(Button, "Text, sorted descending")
  assert_eq(replay.rt.state().cursor, 0)
  assert_eq(replay.rt.state().grid.selected_key, selected)
  let first = replay
    .nodes()
    .filter(node => node.role == Row && node.row_index == 0)
  assert_eq(first.length(), 1)
  assert_true(
    first[0].label.has_prefix("Selected · same.log · 2 · needle omega: "),
  )
  assert_false(first[0].label.contains("TAIL"))
  replay.click(first[0], button=Secondary)
  replay.click(replay.node(MenuItem, "Copy line"))
  assert_eq(copies.length(), 1)
  assert_true(
    copies[0].1 == full_line,
    msg="clipboard lost part of the original line",
  )
  replay.rt.finish_copy(copies[0].0, Done)
  replay.frame([])
  let _ = replay.node(StaticText, "Copied")

  replay.search("not present")
  let _ = replay.node(StaticText, "0 matches")
  let _ = replay.node(StaticText, "No matches")
  assert_false(replay.nodes().any(node => node.role == Row))
  let copy = replay.node(Button, "Copy line")
  assert_false(copy.enabled)
  replay.click(copy)
  assert_eq(copies.length(), 1)
  replay.click(replay.node(Button, "Clear"))
  let _ = replay.node(StaticText, "3 lines")
  assert_eq(replay.node(TextField, "Search files").value, "")
}

///|
test "Runtime settings and file navigation remain usable after resizing to 390 points" {
  let replay = explorer_replay(
    with_files(initial_state(), [("first.log", "one"), ("second.log", "two")]),
  )
  let _ = replay.node(ListBox, "Files")
  replay.click(replay.node(Tab(false), "Settings"))
  let dark = replay.node(Switch(false), "Dark mode")
  let slider = replay.node(Group, "Text size, 14")
  assert_true(slider.rect.x > dark.rect.x)
  replay.click(dark)
  assert_true(is_dark(replay.rt.state()))
  let _ = replay.node(Switch(true), "Dark mode")
  replay.click(slider)
  replay.key(@engine.vk_end)
  assert_eq(replay.rt.state().font.value, 18.0)
  let _ = replay.node(StaticText, "Text size · 18 pt")

  replay.frame([Signal(1U, replay.now, ViewportChanged(780, 1200, 2.0))])
  assert_eq(replay.rt.state().width, 390.0F)
  assert_false(
    replay.nodes().any(node => node.role == ListBox && node.label == "Files"),
  )
  let dark = replay.node(Switch(true), "Dark mode")
  let slider = replay.node(Group, "Text size, 18")
  assert_true(slider.rect.y > dark.rect.y)
  assert_true(slider.rect.x + slider.rect.w <= 390.0F)

  replay.click(replay.node(Button, "Next file"))
  let _ = replay.node(Tab(true), "File")
  let _ = replay.node(Row, "Selected · second.log · 1 · two")
  assert_true(is_dark(replay.rt.state()))
  assert_eq(replay.rt.state().font.value, 18.0)
  replay.frame([Signal(1U, replay.now, ViewportChanged(1100, 740, 1.0))])
  let _ = replay.node(ListBox, "Files")
  let _ = replay.node(Row, "Selected · second.log · 1 · two")
}

///|
test "Runtime keeps the old file visible during partial and cancelled imports" {
  let replay = explorer_replay(
    with_files(initial_state(), [("old.log", "previous")]),
  )
  replay.rt.dispatch_msg(begin_import(1, 2))
  replay.rt.dispatch_msg(import_file(1, "partial.log", "discard me"))
  replay.frame([])
  let _ = replay.node(Status, "Opening files: 50%")
  let _ = replay.node(Row, "Selected · old.log · 1 · previous")

  replay.rt.dispatch_msg(import_error(1, "Cancelled"))
  replay.rt.dispatch_msg(import_file(1, "late.log", "discard me too"))
  replay.frame([])
  let _ = replay.node(StaticText, "Cancelled")
  let _ = replay.node(Row, "Selected · old.log · 1 · previous")

  replay.rt.dispatch_msg(begin_import(2, 2))
  replay.rt.dispatch_msg(import_file(2, "first.log", "new first line"))
  replay.rt.dispatch_msg(import_file(2, "second.log", "new second line"))
  replay.frame([])
  let _ = replay.node(StaticText, "2 files  /  UTF-8")
  let _ = replay.node(Row, "Selected · first.log · 1 · new first line")
  let _ = replay.node(ListOption(false, false), "second.log")
}

///|
fn ExplorerReplay::visible_row(
  self : ExplorerReplay,
  index : Int32,
  at_top~ : Bool = false,
) -> @element.AxSnapshotNode raise {
  let nodes = self.nodes()
  let rows = nodes.filter(node => node.role == Row && node.row_index == index)
  assert_eq(rows.length(), 1, msg="expected table row \{index + 1}")
  let row = rows[0]
  assert_true(row.parent_idx >= 0)
  let list = nodes[row.parent_idx]
  assert_true(list.role is List)
  let center = row.rect.y + row.rect.h / 2.0
  assert_true(
    row.rect.h > 0.0 &&
    center >= list.rect.y &&
    center < list.rect.y + list.rect.h,
    msg="table row \{index + 1} is outside the viewport",
  )
  if at_top {
    assert_true(
      (row.rect.y - list.rect.y).abs() < 0.5,
      msg="list did not scroll to the top",
    )
  }
  row
}

///|
test "Runtime End and Home select and reveal the last and first table rows" {
  let replay = explorer_replay(initial_state())
  replay.click(replay.visible_row(0, at_top=true))
  replay.key(@engine.vk_end)
  assert_eq(replay.rt.state().grid.selected_key, Some(100_000UL))
  let _ = replay.visible_row(99_999)
  replay.key(@engine.vk_home)
  assert_eq(replay.rt.state().grid.selected_key, Some(1UL))
  let _ = replay.visible_row(0, at_top=true)
}

///|
test "Runtime reveals the final selection after End and PageUp in one frame" {
  let replay = explorer_replay(initial_state())
  let first = replay.visible_row(0)
  replay.click(first)
  let viewport = replay.nodes()[replay.visible_row(0).parent_idx].rect
  let page = (viewport.h / first.rect.h).floor().to_int()
  assert_true(page > 1)
  let session = replay.rt.ime_session_id()
  let seq = replay.now / 16_000_000UL + 1UL
  replay.frame([
    Key(
      1U,
      replay.now,
      @engine.vk_end,
      0U,
      Down,
      false,
      false,
      session,
      seq,
      "",
      [],
    ),
    Key(
      1U,
      replay.now + 1UL,
      @engine.vk_end,
      0U,
      Up,
      false,
      false,
      session,
      0UL,
      "",
      [],
    ),
    Key(
      1U,
      replay.now + 2UL,
      @engine.vk_page_up,
      0U,
      Down,
      false,
      false,
      session,
      seq + 1UL,
      "",
      [],
    ),
    Key(
      1U,
      replay.now + 3UL,
      @engine.vk_page_up,
      0U,
      Up,
      false,
      false,
      session,
      0UL,
      "",
      [],
    ),
  ])
  let selected = 100_000 - page
  assert_eq(replay.rt.state().grid.selected_key, Some(selected.to_uint64()))
  let _ = replay.visible_row(selected - 1)
}

///|
test "Runtime importing and searching reset a scrolled table to the top" {
  let replay = explorer_replay(initial_state())
  replay.click(replay.visible_row(0))
  replay.key(@engine.vk_end)
  let _ = replay.visible_row(99_999)

  let content = "needle first\n" + "needle middle\n".repeat(998) + "needle last"
  replay.rt.dispatch_msg(begin_import(1, 1))
  replay.rt.dispatch_msg(import_file(1, "replacement.log", content))
  replay.frame([])
  let first = replay.visible_row(0, at_top=true)
  assert_eq(first.label, "Selected · replacement.log · 1 · needle first")
  assert_eq(first.row_count, 1_000)

  replay.click(first)
  replay.key(@engine.vk_end)
  let _ = replay.visible_row(999)
  replay.search("needle")
  let _ = replay.node(StaticText, "1000 matches")
  let first = replay.visible_row(0, at_top=true)
  assert_eq(first.label, "Selected · replacement.log · 1 · needle first")
}

///|
test "Runtime keeps the last row selected when End and Enter arrive in one frame" {
  let replay = explorer_replay(initial_state())
  replay.click(replay.visible_row(0))
  let session = replay.rt.ime_session_id()
  let seq = replay.now / 16_000_000UL + 1UL
  let key = fn(
    code : UInt32,
    offset : UInt64,
    phase : @engine.KeyPhase,
    seq : UInt64,
  ) -> @engine.HostEvent {
    Key(
      1U,
      replay.now + offset,
      code,
      0U,
      phase,
      false,
      false,
      session,
      seq,
      "",
      [],
    )
  }
  replay.frame([
    key(@engine.vk_end, 0UL, Down, seq),
    key(@engine.vk_end, 1UL, Up, 0UL),
    key(@engine.vk_return, 2UL, Down, seq + 1UL),
    key(@engine.vk_return, 3UL, Up, 0UL),
  ])
  assert_eq(replay.rt.state().grid.selected_key, Some(100_000UL))
  let last = replay.visible_row(99_999)
  assert_true(last.label.has_prefix("Selected · session.log · 100000 · "))
}

///|
test "Runtime opens the context menu from blank space in the second row" {
  let replay = explorer_replay(
    with_files(initial_state(), [("sample.log", "alpha\nbeta")]),
  )
  assert_eq(replay.rt.state().grid.selected_key, Some(1UL))
  let row = replay.visible_row(1)
  let text = replay.node(StaticText, "beta")
  let line = replay.node(StaticText, "2")
  let center_x = row.rect.x + row.rect.w / 2.0
  assert_true(center_x > text.rect.x + text.rect.w)
  assert_true(center_x > line.rect.x + line.rect.w)
  replay.click(row, button=Secondary)
  let _ = replay.node(MenuItem, "Copy line")
  assert_eq(replay.rt.state().grid.selected_key, Some(2UL))
}

///|
test "a release after import must not act on a replacement document" {
  for copy in [false, true] {
    let copies : Array[String] = []
    let h = explorer_replay(
      with_files(initial_state(), [("a.log", "alpha\nbeta")]),
      copy=(_, text) => {
        copies.push(text)
        Some(Done)
      },
    )
    h.rt.dispatch_msg(begin_import(1, 1))
    h.frame([])
    let node = if copy {
      h.node(Button, "Copy line")
    } else {
      h.nodes().filter(n => n.role == Row && n.row_index == 1)[0]
    }
    let x = node.rect.x + node.rect.w / 2.0
    let y = node.rect.y + node.rect.h / 2.0
    h.frame([Pointer(1U, h.now, 73U, Down, Primary, 0U, x, y)])
    assert_true(h.rt.scene().is_valid(h.rt.scene().captured_pointer()))
    h.rt.dispatch_msg(import_file(1, "b.log", "new\nreplacement"))
    h.frame([])
    h.frame([Pointer(1U, h.now, 73U, Up, Primary, 0U, x, y)])
    assert_eq(copies, [])
    assert_eq(h.rt.state().grid.selected_key, Some(1UL))
  }
}

///|
fn assert_committed_view(actual : State, committed : State) -> Unit raise {
  assert_true(actual.page == committed.page)
  assert_eq(actual.rows, committed.rows)
  assert_eq(actual.query, committed.query)
  assert_eq(actual.grid.selected_key, committed.grid.selected_key)
}

///|
fn ExplorerReplay::finish_search(
  self : ExplorerReplay,
  committed : State,
) -> Int32 raise {
  for frames in 0..<40 {
    let state = self.rt.state()
    if state.search is None {
      return frames
    }
    assert_committed_view(state, committed)
    assert_true(self.rt.needs_tick())
    self.step([])
  }
  fail("Explorer search did not finish within 40 frames")
}

///|
test "Runtime replaces pending search and commits the 100006-line scan only once" {
  let replay = explorer_replay(initial_state())
  replay.click(replay.visible_row(0))
  replay.key(@engine.vk_end)
  let _ = replay.visible_row(99_999)
  let before = replay.rt.state()
  let before = { ..before, rows: before.rows.copy(), }
  assert_eq(before.docs.map(doc => doc.lines.length()), [100_000, 3, 3])

  replay.search("INFO", settle=false)
  assert_true(replay.rt.state().search is Some(_))
  assert_committed_view(replay.rt.state(), before)
  replay.step([])
  assert_true(replay.rt.state().search is Some(_))
  assert_committed_view(replay.rt.state(), before)
  let _ = replay.visible_row(99_999)

  replay.edit_search("Snapshot saved", settle=false)
  replay.key(
    @engine.vk_return,
    interps=[Selector(@engine.sel_insert_newline)],
    settle=false,
  )
  assert_true(
    replay.rt.state().search is Some(job) && job.query == "Snapshot saved",
  )
  let frames = replay.finish_search(before)
  assert_true(frames >= 24, msg="search scanned more than 4096 rows per frame")
  let done = replay.rt.state()
  assert_true(done.page is Matches)
  assert_eq(done.query, "Snapshot saved")
  assert_eq(done.rows, Array::makei(16_667, i => 3 + 6 * i))
  assert_eq(done.grid.selected_key, Some(4UL))
  replay.frame([])
  let _ = replay.node(StaticText, "16667 matches")
  let first = replay.visible_row(0, at_top=true)
  assert_eq(
    first.label,
    "Selected · session.log · 4 · INFO    Snapshot saved",
  )
  replay.step([])
  assert_true(replay.rt.state().search is None)
  assert_committed_view(replay.rt.state(), done)
  assert_false(replay.rt.needs_tick())
}

///|
test "Runtime Cancel search and Escape keep the last committed results" {
  let replay = explorer_replay(initial_state())
  let before = replay.rt.state()
  replay.search("Cache expired", settle=false)
  let _ = replay.finish_search(before)
  replay.frame([])
  let committed = replay.rt.state()
  let committed = { ..committed, rows: committed.rows.copy(), }
  assert_eq(committed.rows, [stride + 1])

  for escape in [false, true] {
    replay.search("INFO", settle=false)
    let cancel = replay.node(Button, "Cancel search")
    assert_true(replay.rt.state().search is Some(_))
    assert_committed_view(replay.rt.state(), committed)
    let _ = replay.node(StaticText, "1 match")
    if escape {
      replay.key(@engine.vk_escape)
    } else {
      replay.click(cancel)
    }
    assert_true(replay.rt.state().search is None)
    assert_committed_view(replay.rt.state(), committed)
    let _ = replay.node(Button, "Search")
  }
}

///|
test "Runtime Clear, import Begin and page navigation abandon pending search" {
  let replay = explorer_replay(initial_state())
  replay.search("INFO", settle=false)
  assert_true(replay.rt.state().search is Some(_))
  replay.click(replay.node(Button, "Clear"))
  assert_true(replay.rt.state().search is None)
  assert_true(replay.rt.state().page is File)
  assert_eq(replay.rt.state().query, "")
  assert_eq(replay.node(TextField, "Search files").value, "")

  replay.search("INFO", settle=false)
  assert_true(replay.rt.state().search is Some(_))
  replay.rt.dispatch_msg(begin_import(1, 2))
  replay.frame([])
  let importing = replay.rt.state()
  assert_true(importing.search is None)
  assert_true(importing.batch is Some(_))
  assert_true(importing.page is File)
  assert_eq(importing.rows.length(), 100_000)
  assert_eq(importing.query, "")
  replay.rt.dispatch_msg(import_error(1, "Cancelled"))
  replay.frame([])

  replay.search("INFO", settle=false)
  assert_true(replay.rt.state().search is Some(_))
  replay.click(replay.node(Tab(false), "Settings"))
  assert_true(replay.rt.state().search is None)
  assert_true(replay.rt.state().page is Settings)
  assert_true(replay.rt.state().rows.is_empty())
  assert_eq(replay.rt.state().query, "")
}

///|
test "Runtime matches Unicode across the UTF-16 frame budget and finishes short searches in one step" {
  // The first slice ends between the surrogate halves of the matching rocket.
  let long = "🚀".repeat(65_535) + "x🚀段 tail"
  let replay = explorer_replay(
    with_files(initial_state(), [
      ("unicode.log", long + "\n🛸段\n🚀段\n🚀單"),
    ]),
  )
  let before = replay.rt.state()
  replay.search("🚀段", settle=false)
  assert_true(replay.rt.state().search is Some(_))
  let _ = replay.finish_search(before)
  assert_eq(replay.rt.state().query, "🚀段")
  assert_eq(replay.rt.state().rows, [0, 2])
  replay.frame([])

  replay.rt.dispatch_msg(begin_import(1, 1))
  replay.rt.dispatch_msg(import_file(1, "short.log", "alpha\n段🚀\nbeta"))
  replay.frame([])
  replay.search("段🚀", settle=false)
  let done = replay.rt.state()
  assert_true(done.search is None)
  assert_true(done.page is Matches)
  assert_eq(done.rows, [1])
  assert_eq(done.query, "段🚀")
}

///|
test "Runtime ignores a held Copy line release after search replaces the results" {
  let copies : Array[String] = []
  let replay = explorer_replay(initial_state(), copy=(_, text) => {
    copies.push(text)
    Some(Done)
  })
  let before = replay.rt.state()
  replay.search("Cache expired", settle=false)
  let _ = replay.finish_search(before)
  let committed = replay.rt.state()
  assert_eq(committed.rows, [stride + 1])

  replay.search("Build completed", settle=false)
  assert_true(replay.rt.state().search is Some(_))
  let { x, y, w, h, } = replay.node(Button, "Copy line").rect
  let px = x + w / 2.0
  let py = y + h / 2.0
  let seq = 73U
  replay.step([Pointer(1U, replay.now, seq, Down, Primary, 0U, px, py)])
  assert_true(replay.rt.scene().is_valid(replay.rt.scene().captured_pointer()))
  assert_true(replay.rt.state().search is Some(_))

  let _ = replay.finish_search(committed)
  assert_eq(replay.rt.state().rows, [stride + 2])
  let copy = replay.node(Button, "Copy line")
  let { x, y, w, h, } = copy.rect
  assert_true(px >= x && px < x + w && py >= y && py < y + h)
  replay.frame([Pointer(1U, replay.now, seq, Up, Primary, 0U, px, py)])
  assert_eq(copies, [])

  replay.click(copy)
  assert_eq(copies, ["INFO    Build completed"])
}

///|
test "Explorer KMP agrees with String.contains per line across adjacent files" {
  let initial = with_files(initial_state(), [
    ("first.log", "abababac\nabab\nac\nababac ababac\nabab"),
    ("second.log", "ac\nzzababac"),
  ])
  let query = "ababac"
  let expected = []
  for file, doc in initial.docs {
    for row, line in doc.lines {
      if line.contains(query) {
        expected.push(file * stride + row)
      }
    }
  }
  let done = advance_search(start_search(initial, query))
  assert_true(done.search is None)
  assert_eq(done.rows, expected)
}

///|
test "Runtime shows synchronous Copy denied during search and after results commit" {
  let copies : Array[String] = []
  let replay = explorer_replay(initial_state(), copy=(_, text) => {
    copies.push(text)
    Some(Denied)
  })
  let before = replay.rt.state()
  replay.search("Snapshot saved", settle=false)
  replay.click(replay.node(Button, "Copy line"), settle=false)
  assert_true(replay.rt.state().search is Some(_))
  let _ = replay.node(StaticText, "Copy denied")

  let _ = replay.finish_search(before)
  replay.frame([])
  assert_eq(replay.rt.state().query, "Snapshot saved")
  let _ = replay.node(StaticText, "Copy denied")
  assert_eq(copies, ["INFO    Connected to the local workspace"])
}

///|
test "Runtime accepts a late Copy denial after search completes or Escape cancels" {
  for escape in [false, true] {
    let copies : Array[(UInt64, String)] = []
    let replay = explorer_replay(initial_state(), copy=(id, text) => {
      copies.push((id, text))
      None
    })
    let before = replay.rt.state()
    replay.search("Snapshot saved", settle=false)
    replay.click(replay.node(Button, "Copy line"), settle=false)
    assert_true(replay.rt.state().search is Some(_))
    let _ = replay.node(StaticText, "Copying…")
    assert_eq(copies.length(), 1)
    assert_eq(copies[0].1, "INFO    Connected to the local workspace")

    if escape {
      replay.key(@engine.vk_escape)
      assert_committed_view(replay.rt.state(), before)
    } else {
      let _ = replay.finish_search(before)
      replay.frame([])
      assert_eq(replay.rt.state().query, "Snapshot saved")
    }
    assert_true(replay.rt.state().search is None)
    let _ = replay.node(StaticText, "Copying…")

    replay.rt.finish_copy(copies[0].0, Denied)
    replay.frame([])
    let _ = replay.node(StaticText, "Copy denied")
    assert_eq(copies.length(), 1)
  }
}
