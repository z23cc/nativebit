///|
priv struct LogReplay {
  rt : @element.Runtime[State, Msg]
  shaper : @engine.DeterministicMetricsShaper
  mut now : UInt64
}

///|
fn LogReplay::frame(
  self : LogReplay,
  events : Array[@engine.HostEvent],
  submit~ : @engine.SubmitResult = Accepted,
) -> @engine.SubmitResult? raise {
  self.now += 16_000_000UL
  self.rt.frame(events, self.now, self.shaper, _ => submit)
}

///|
fn LogReplay::settle(self : LogReplay) -> Unit raise {
  for _ in 0..<8 {
    if !self.rt.needs_tick() {
      break
    }
    let _ = self.frame([])
  }
  assert_false(self.rt.needs_tick(), msg="log viewer did not settle")
}

///|
fn log_replay(
  copy~ : (UInt64, String) -> @element.CommandResult? = (_, _) => Some(Done),
  bindings~ : @element.CommandBindings[State, Msg] = commands(),
) -> LogReplay raise {
  let rt = @element.Runtime::new(
    logviewer_app(),
    initial_state(),
    1060.0,
    720.0,
    1.0,
  )
  rt.set_host_caps(@engine.host_cap_all)
  rt.set_primary_mod(@engine.mod_ctrl)
  rt.set_ax_capture(true)
  rt.enable_commands(bindings, copy~)
  let replay : LogReplay = {
    rt,
    shaper: @engine.DeterministicMetricsShaper::new(),
    now: 0UL,
  }
  let _ = replay.frame([])
  replay.settle()
  replay
}

///|
fn LogReplay::node(
  self : LogReplay,
  role : @element.AxRole,
  label : String,
) -> @element.AxSnapshotNode raise {
  let snapshot = self.rt.capture_ax_snapshot().unwrap()
  assert_false(snapshot.tree_truncated)
  let nodes = snapshot.nodes.filter(node => {
    node.role == role && node.label == label
  })
  assert_eq(nodes.length(), 1, msg="expected one AX node named \{label}")
  nodes[0]
}

///|
fn LogReplay::click_events(
  self : LogReplay,
  node : @element.AxSnapshotNode,
) -> Array[@engine.HostEvent] raise {
  let { x, y, w, h, } = node.rect
  assert_true(w > 0.0 && h > 0.0, msg="empty hit box for \{node.label}")
  let x = x + w / 2.0
  let y = y + h / 2.0
  let seq = (self.now / 16_000_000UL).to_uint()
  [
    Pointer(1U, self.now, seq, Down, Primary, 0U, x, y),
    Pointer(1U, self.now + 1UL, seq, Up, Primary, 0U, x, y),
  ]
}

///|
fn LogReplay::click(
  self : LogReplay,
  role : @element.AxRole,
  label : String,
) -> Unit raise {
  let _ = self.frame(self.click_events(self.node(role, label)))
  self.settle()
}

///|
fn LogReplay::key(
  self : LogReplay,
  code : UInt32,
  modifiers~ : UInt32 = 0U,
  chars~ : String = "",
  composing~ : Bool = false,
  interps~ : Array[@engine.KeyInterp] = [],
) -> Unit raise {
  let session = self.rt.ime_session_id()
  let seq = self.now / 16_000_000UL + 1UL
  let _ = self.frame([
    Key(
      1U,
      self.now,
      code,
      modifiers,
      Down,
      composing,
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
  ])
  self.settle()
}

///|
fn LogReplay::replace_search(self : LogReplay, text : String) -> Unit raise {
  self.click(TextField, "Search logs")
  self.key(0U, modifiers=@engine.mod_ctrl, chars="a")
  self.key(@engine.key_code_synthetic_ime, interps=[InsertText(-1, 0, text)])
}

///|
fn LogReplay::results(self : LogReplay, count : Int32) -> Unit raise {
  assert_eq(hit_count(self.rt.state()), count)
  let unit = if count == 1 { "result" } else { "results" }
  let _ = self.node(StaticText, "\{count} \{unit}")
}

///|
fn LogReplay::visible_line(self : LogReplay, id : Int32) -> Unit raise {
  assert_eq(selected_id(self.rt.state()), id)
  let _ = self.node(StaticText, "Line \{id}")
  let (label, _) = @element.ax_truncate_utf16(
    source(id),
    @element.nbax_max_label_cu,
  )
  let row = self.node(Row, label)
  let list = self.node(List, "Log entries")
  let { y, h, .. } = row.rect
  let center = y + h / 2.0
  assert_true(
    h > 0.0 && center >= list.rect.y && center < list.rect.y + list.rect.h,
  )
}

///|
fn LogReplay::scroll_y(self : LogReplay) -> Double {
  let scene = self.rt.scene()
  let list = scene.find_unique_by_key(@element.hash_key_str("logs-list"))
  let (_, y) = scene.scroll_offset_d(list).unwrap()
  y
}

///|
test "log viewer traverses real focus targets and submits only after IME commit" {
  let replay = log_replay()
  replay.results(100000)
  replay.visible_line(1)
  for
    (role, label) in [
      (@element.AxRole::Button, "Dark theme"),
      (Button, "Append 100"),
      (TextField, "Search logs"),
    ] {
    replay.key(@engine.vk_tab)
    assert_true(replay.node(role, label).focused)
  }

  replay.key(@engine.key_code_synthetic_ime, interps=[
    SetMarkedText(-1, 0, 2, 0, "超时", []),
  ])
  assert_eq(replay.node(TextField, "Search logs").value, "超时")
  replay.results(100000)
  assert_eq(selected_id(replay.rt.state()), 1)
  replay.key(@engine.vk_return, composing=true, interps=[
    InsertText(-1, 0, "超时"),
    Selector(@engine.sel_insert_newline),
  ])
  assert_eq(replay.node(TextField, "Search logs").value, "超时")
  replay.results(100000)
  replay.key(@engine.vk_return, interps=[Selector(@engine.sel_insert_newline)])
  replay.results(1000)
  replay.visible_line(100)

  for
    (role, label) in [
      (@element.AxRole::Button, "Search"),
      (Button, "Next"),
      (Button, "Clear"),
      (List, "Log entries"),
      (Button, "Copy line"),
    ] {
    replay.key(@engine.vk_tab)
    assert_true(replay.node(role, label).focused)
  }

  replay.click(Button, "Next")
  replay.visible_line(200)
  replay.click(Button, "Clear")
  replay.results(100000)
  replay.visible_line(200)
  assert_true(replay.scroll_y() > 0.0)
}

///|
test "log viewer reports clipboard outcomes once across retry and async completion" {
  let calls : Array[(UInt64, String)] = []
  let replay = log_replay(copy=(id, text) => {
    calls.push((id, text))
    match calls.length() {
      1 => None
      2 => Some(Denied)
      _ => Some(Unavailable)
    }
  })
  replay.replace_search("超时")
  replay.click(Button, "Search")
  replay.click(Button, "Next")
  replay.visible_line(200)

  let copy = replay.node(Button, "Copy line")
  assert_eq(replay.frame(replay.click_events(copy), submit=Retry), Some(Retry))
  replay.settle()
  assert_eq(calls.length(), 1)
  let (id, text) = calls[0]
  assert_eq(text, "#200 ERROR 请求超时 🚀")
  replay.rt.finish_copy(id, Done)
  let _ = replay.frame([])
  let _ = replay.node(StaticText, "Copied")

  replay.rt.finish_copy(id, Denied)
  let _ = replay.frame([])
  let _ = replay.node(StaticText, "Copied")
  replay.click(Button, "Copy line")
  let _ = replay.node(StaticText, "Copy denied")
  replay.click(Button, "Copy line")
  let _ = replay.node(StaticText, "Clipboard unavailable")
  assert_eq(calls.length(), 3)
  assert_true(calls[1].0 > id && calls[2].0 > calls[1].0)
  assert_eq(calls[1].1, text)
  assert_eq(calls[2].1, text)
}

///|
test "log viewer scrolls by mouse and reveals keyboard selection with bounded layout work" {
  let replay = log_replay()
  let list = replay.node(List, "Log entries")
  let { x, y, w, h, } = list.rect
  let _ = replay.frame([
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
      240.0,
    ),
  ])
  replay.settle()
  assert_true(replay.scroll_y() > 0.0)
  assert_eq(selected_id(replay.rt.state()), 1)

  let first_visible = replay.rt.capture_ax_snapshot().unwrap().nodes.filter(node => {
      node.role == Row && node.rect.y >= y && node.rect.y + node.rect.h <= y + h
    })[0]
  let _ = replay.frame(replay.click_events(first_visible))
  replay.settle()
  assert_eq(selected_id(replay.rt.state()), first_visible.row_index + 1)
  assert_true(replay.node(List, "Log entries").focused)
  replay.key(@engine.vk_down)
  replay.visible_line(first_visible.row_index + 2)

  let scene = replay.rt.scene()
  let before_layouts = scene.layout_count()
  replay.key(@engine.vk_end)
  replay.visible_line(100000)
  let jump_layouts = scene.layout_count() - before_layouts
  assert_true(jump_layouts > 0 && jump_layouts <= 12)
  assert_true(scene.live_node_count() < 512)
  replay.key(@engine.vk_up)
  replay.visible_line(99999)
}

///|
test "log viewer copies the full long line and keeps the anchor through theme and resize" {
  let copies : Array[String] = []
  let replay = log_replay(copy=(_, text) => {
    copies.push(text)
    Some(Done)
  })
  let wide_list = replay.node(List, "Log entries")
  replay.replace_search("#37 ")
  replay.click(Button, "Search")
  replay.results(1)
  replay.visible_line(37)
  replay.click(Button, "Copy line")
  let long_line = source(37)
  assert_true(long_line.length() > @element.nbax_max_label_cu)
  assert_eq(copies.length(), 1)
  assert_true(
    copies[0] == long_line,
    msg="clipboard did not receive the entire long line",
  )
  let _ = replay.node(StaticText, "Copied")

  replay.click(Button, "Clear")
  replay.visible_line(37)
  replay.click(Button, "Dark theme")
  let _ = replay.node(Button, "Light theme")
  replay.visible_line(37)
  let _ = replay.frame([Signal(1U, replay.now, ViewportChanged(390, 600, 1.0))])
  replay.settle()
  replay.visible_line(37)
  let _ = replay.node(Button, "Light theme")
  let narrow_list = replay.node(List, "Log entries")
  assert_true(narrow_list.rect.w < wide_list.rect.w)
  assert_true(narrow_list.rect.x + narrow_list.rect.w <= 390.0)
}

///|
test "log viewer appends through StreamGate and isolates the previous query epoch" {
  let bindings = commands()
  let (stream_id, _) = bindings.append.unwrap()
  let posted : Array[(UInt64, UInt64, String)] = []
  let replay = log_replay(bindings={
    ..bindings,
    pending: state => {
      let pending = (bindings.pending)(state)
      for cmd in pending {
        if cmd.effect is Append(epoch, seq, chunk) {
          posted.push((epoch, seq, chunk))
        }
      }
      pending
    },
  })
  replay.replace_search("超时")
  replay.click(Button, "Search")
  replay.click(Button, "Next")
  replay.visible_line(200)
  replay.click(Button, "Append 100")
  replay.results(1001)
  replay.visible_line(200)
  assert_eq(replay.rt.state().count, 100100)
  assert_false(posted.is_empty())
  let (old_epoch, old_seq, chunk) = posted[0]

  replay.replace_search("no-such-entry")
  replay.click(Button, "Search")
  replay.results(0)
  let _ = replay.node(StaticText, "No matches")
  let snapshot = replay.rt.capture_ax_snapshot().unwrap()
  assert_false(snapshot.nodes.any(node => node.role == Row))

  let canceled = replay.rt.stream_stats(stream_id).unwrap().dropped_canceled
  assert_eq(
    replay.rt.post_stream_append_status(
      stream_id,
      old_epoch,
      old_seq + 1UL,
      chunk,
    ),
    Dropped,
  )
  assert_eq(
    replay.rt.stream_stats(stream_id).unwrap().dropped_canceled,
    canceled + 1UL,
  )
  let _ = replay.frame([])
  replay.settle()
  replay.results(0)
  assert_eq(replay.rt.state().count, 100100)
  let _ = replay.node(StaticText, "No matches")

  replay.click(Button, "Clear")
  replay.results(100100)
  replay.visible_line(200)
  replay.click(Button, "Append 100")
  replay.results(100200)
  replay.visible_line(200)
}

///|
test "a later navigation key wins over a jump in the same input batch" {
  let replay = log_replay()
  let _ = replay.frame([Signal(1U, replay.now, ViewportChanged(1060, 696, 1.0))])
  replay.settle()
  replay.click(Row, source(1))
  assert_true(replay.node(List, "Log entries").focused)
  let session = replay.rt.ime_session_id()
  let _ = replay.frame([
    Key(
      1U,
      replay.now,
      @engine.vk_end,
      0U,
      Down,
      false,
      false,
      session,
      1UL,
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
      2UL,
      "",
      [],
    ),
  ])
  replay.settle()
  replay.visible_line(99988)
}
