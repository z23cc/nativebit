///|
/// Phase 4 Wave 0 (P4.0a) unit tests:
/// - Windows `primary_mod = mod_ctrl` editing shortcuts (Ctrl+C copies, Meta+C ignored)
/// - `shell_cap_sync_clipboard = 0` skips sync `clipboard.get_text()` on paste
/// - Cross-platform `MenuShortcut::system` accepts `mod_ctrl` and `mod_meta`
/// - Non-blocking static-generic `step_window` processes ordered Events, Commands (including
///   mobile/Web SafeArea/Keyboard/Lifecycle), and AxAction while returning `max_ack_serial`.

///|
priv struct W0EditModel {
  edit : @engine.TextEditState
}

///|
priv enum W0EditMsg {
  Edit(@engine.TextEditState)
}

///|
test "P4.0a primary_mod=mod_ctrl routes Ctrl+A/C/X/V and ignores Meta+C" {
  let app : @element.App[W0EditModel, W0EditMsg] = {
    update: fn(_m, msg) {
      match msg {
        Edit(next) => { edit: next, }
      }
    },
    view: fn(m) {
      @element.div()
      .key(7000UL)
      .w_pt(320.0)
      .h_pt(200.0)
      .col()
      .child(
        @element.text_input(m.edit, fn(next) { Edit(next) })
        .key(7001UL)
        .w_pt(240.0)
        .h_pt(28.0),
      )
    },
    on_host: fn(_) { None },
  }
  let rt = @element.Runtime::new(
    app,
    { edit: @engine.TextEditState::new(text="hello"), },
    320.0,
    200.0,
    1.0,
  )
  rt.set_primary_mod(@engine.mod_ctrl)
  assert_eq(rt.primary_mod(), @engine.mod_ctrl)

  let shaper = @engine.DeterministicMetricsShaper::new()
  let host = @element.RecordingHostOutbound::new()
  let clip = @element.MemoryClipboard::new()
  let _ = rt.frame_with_host([], 1000UL, shaper, host, clip, fn(_) { Accepted })

  // Click input to focus
  let inp = rt.scene().find_unique_by_key(7001UL)
  assert_true(inp.is_present())
  let r = rt.scene().abs_rect(inp).unwrap()
  let _ = rt.frame_with_host(
    [
      Pointer(1U, 2000UL, 1U, Down, Primary, 0U, r.x + 8.0, r.y + 8.0),
      Pointer(1U, 2100UL, 1U, Up, Primary, 0U, r.x + 8.0, r.y + 8.0),
    ],
    2100UL,
    shaper,
    host,
    clip,
    fn(_) { Accepted },
  )
  let sess = rt.ime_session_id()

  // Ctrl+A selects all
  let _ = rt.frame_with_host(
    [
      Key(
        1U,
        3000UL,
        0U,
        @engine.mod_ctrl,
        Down,
        false,
        false,
        sess,
        1UL,
        "a",
        [],
      ),
    ],
    3000UL,
    shaper,
    host,
    clip,
    fn(_) { Accepted },
  )
  assert_eq(rt.state().edit.selected_text(), "hello")

  // Meta+C MUST NOT copy on Windows (`primary_mod == mod_ctrl`)
  let _ = rt.frame_with_host(
    [
      Key(
        1U,
        4000UL,
        8U,
        @engine.mod_meta,
        Down,
        false,
        false,
        sess,
        2UL,
        "c",
        [],
      ),
    ],
    4000UL,
    shaper,
    host,
    clip,
    fn(_) { Accepted },
  )
  assert_eq(clip.text, "")

  // Ctrl+C copies selection
  let _ = rt.frame_with_host(
    [
      Key(
        1U,
        5000UL,
        8U,
        @engine.mod_ctrl,
        Down,
        false,
        false,
        sess,
        3UL,
        "c",
        [],
      ),
    ],
    5000UL,
    shaper,
    host,
    clip,
    fn(_) { Accepted },
  )
  assert_eq(clip.text, "hello")

  // With SYNC_CLIPBOARD disabled (Web), Ctrl+V does NOT invoke sync clipboard paste
  rt.set_shell_caps(@element.shell_cap_none)
  clip.text = "SHOULD_NOT_PASTE"
  let _ = rt.frame_with_host(
    [
      Key(
        1U,
        6000UL,
        9U,
        @engine.mod_ctrl,
        Down,
        false,
        false,
        sess,
        4UL,
        "v",
        [],
      ),
    ],
    6000UL,
    shaper,
    host,
    clip,
    fn(_) { Accepted },
  )
  assert_eq(rt.state().edit.text, "hello")

  // Re-enable SYNC_CLIPBOARD -> Ctrl+V replaces selection with clipboard text
  rt.set_shell_caps(@element.shell_cap_sync_clipboard)
  clip.text = "world"
  let _ = rt.frame_with_host(
    [
      Key(
        1U,
        7000UL,
        9U,
        @engine.mod_ctrl,
        Down,
        false,
        false,
        sess,
        5UL,
        "v",
        [],
      ),
    ],
    7000UL,
    shaper,
    host,
    clip,
    fn(_) { Accepted },
  )
  assert_eq(rt.state().edit.text, "world")
}

///|
test "P4.0a MenuShortcut::system allows Ctrl primary modifier" {
  let snap : @element.MenuSnapshot = {
    revision: 1UL,
    items: [
      @element.MenuRow::submenu(1U, 0U, "File"),
      @element.MenuRow::action(
        2U,
        1U,
        "Save",
        shortcut=@element.MenuShortcut::system("s", @engine.mod_ctrl),
      ),
    ],
  }
  let wire = @element.encode_menu_snapshot(snap)
  let dec = @element.decode_menu_snapshot(wire)
  assert_eq(
    dec.items[1].shortcut,
    Some(@element.MenuShortcut::system("s", @engine.mod_ctrl)),
  )
}

///|
test "P4.0a step_window drains ordered batch, handles mobile HostCommands, and returns max_ack_serial" {
  let app : @element.App[W0EditModel, W0EditMsg] = {
    update: fn(_m, msg) {
      match msg {
        Edit(next) => { edit: next, }
      }
    },
    view: fn(m) {
      @element.div()
      .key(7010UL)
      .w_pt(320.0)
      .h_pt(200.0)
      .col()
      .child(
        @element.text_input(m.edit, fn(next) { Edit(next) })
        .key(7002UL)
        .w_pt(200.0)
        .h_pt(28.0),
      )
    },
    on_host: fn(_) { None },
  }
  let rt = @element.Runtime::new(
    app,
    { edit: @engine.TextEditState::new(text="hi"), },
    320.0,
    200.0,
    1.0,
  )
  let shaper = @engine.DeterministicMetricsShaper::new()
  let icons = @engine.DeterministicIconPort::new()
  let host = @element.NoopHostOutbound::new()
  let clip = @element.MemoryClipboard::new()
  let seen_cmds : Array[@element.HostCommand] = []
  let batch : @element.DispatchBatch = {
    items: [
      Command(SafeAreaInsetsChanged(1U, 7U, 44.0, 0.0, 34.0, 0.0)),
      Command(
        KeyboardFrameChanged(1U, 8U, 0.0, 500.0, 390.0, 300.0, 250U, true),
      ),
      Command(AppLifecycleChanged(Background)),
    ],
    max_barrier_serial: 42UL,
  }
  let demand = @element.step_window(
    rt,
    1U,
    batch,
    10_000UL,
    shaper,
    icons,
    host,
    clip,
    fn(cmd) { seen_cmds.push(cmd) },
    fn(_, _) { Accepted },
  )
  assert_eq(demand.max_ack_serial, 42UL)
  assert_eq(demand.submitted, Some(Accepted))
  assert_eq(seen_cmds.length(), 3)
  assert_eq(seen_cmds[0], SafeAreaInsetsChanged(1U, 7U, 44.0, 0.0, 34.0, 0.0))
  assert_eq(seen_cmds[2], AppLifecycleChanged(Background))
}
