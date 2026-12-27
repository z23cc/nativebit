///|
/// Run a real host step and propagate assertions from the non-raising window port.
fn retry_with_input(
  host : SignalHost,
  during : Ref[() -> Unit],
  shaper : @engine.DeterministicMetricsShaper,
  input : () -> Unit raise,
) -> Unit raise {
  let mut ran = false
  let mut failure = None
  during.val = () => {
    ran = true
    input() catch {
      e => failure = Some(e)
    }
  }
  let report = host.step_report(shaper)
  during.val = () => ()
  if failure is Some(e) {
    raise e
  }
  assert_true(ran)
  assert_eq(report.submitted, Some(Retry))
  assert_eq(report.code, 1)
}

///|
priv struct RecordingWindow {
  during : Ref[() -> Unit]
  id : UInt32
  drop_changes : Array[Bool]
  mut submits : Int32
  mut discards : Int32
  mut ime_models : Int32
  mut session : UInt32
  mut clipboard : String
  mut answer : @engine.SubmitResult
  mut ax_on : Bool
  mut ax_accepts : Bool
  ax_packets : Array[(FixedArray[Byte], UInt32)]
  /// The clock, which moves `tick` on every read (1 s unless a test paces it).
  mut now : UInt64
  mut tick : UInt64
  /// The next `ax_expire` reports a dropped AX cache.
  mut expire : Bool
}

///|
impl SignalWindowPort for RecordingWindow with fn window_id(self) {
  self.id
}

///|
impl SignalWindowPort for RecordingWindow with fn set_file_drop(self, enabled) {
  self.drop_changes.push(enabled)
}

///|
impl SignalWindowPort for RecordingWindow with fn submit(self, _) {
  self.submits = self.submits + 1
  (self.during.val)()
  self.answer
}

///|
impl SignalWindowPort for RecordingWindow with fn sync_ime_model(
  self,
  _,
  session,
  _,
  _,
  _,
  _,
  _,
  _,
) {
  self.ime_models = self.ime_models + 1
  self.session = session
}

///|
impl SignalWindowPort for RecordingWindow with fn sync_ime_geometry(_, _, _, _) {
  ()
}

///|
impl SignalWindowPort for RecordingWindow with fn discard_ime(self, _) {
  self.discards = self.discards + 1
}

///|
impl SignalWindowPort for RecordingWindow with fn write_clipboard(self, text) {
  self.clipboard = text
}

///|
impl SignalWindowPort for RecordingWindow with fn read_clipboard(self) {
  self.clipboard
}

///|
impl SignalWindowPort for RecordingWindow with fn ax_active(self) {
  self.ax_on
}

///|
impl SignalWindowPort for RecordingWindow with fn ax_expire(self, _) {
  let dropped = self.expire
  self.expire = false
  dropped
}

///|
impl SignalWindowPort for RecordingWindow with fn now_ns(self) {
  self.now = self.now + self.tick
  self.now
}

///|
impl SignalWindowPort for RecordingWindow with fn publish_ax(self, bytes, rev) {
  self.ax_packets.push((bytes, rev))
  self.ax_accepts
}

///|
priv struct ListBundle {
  host : @runtime_abi.RuntimeHost?
  mut calls : Int32
  dispatched : Array[String]
}

///|
impl @runtime_abi.BundlePort for ListBundle with fn load(self, _) {
  self.calls = self.calls + 1
  0
}

///|
impl @runtime_abi.BundlePort for ListBundle with fn mount(self, scope, root) {
  self.calls = self.calls + 1
  guard self.host is Some(h) else { return 0 }
  let l = h.nb_rt_mount_vlist(scope, root, 11, 0, "row", 400.0)
  h.nb_rt_vlist_set_synthetic_count(l, 100_000)
}

///|
impl @runtime_abi.BundlePort for ListBundle with fn dispatch(
  self,
  _,
  payload,
  _,
) {
  self.calls = self.calls + 1
  self.dispatched.push(payload)
  0
}

///|
impl @runtime_abi.BundlePort for ListBundle with fn flush(self) {
  self.calls = self.calls + 1
  0
}

///|
impl @runtime_abi.BundlePort for ListBundle with fn drain(self, _) {
  self.calls = self.calls + 1
  0
}

///|
impl @runtime_abi.BundlePort for ListBundle with fn dispose(self, _) {
  self.calls = self.calls + 1
  0
}

///|
impl @runtime_abi.BundlePort for ListBundle with fn close(self) {
  self.calls = self.calls + 1
  0
}

///|
test "SignalHost drives wheel and clicks from host events headlessly" {
  let host = @runtime_abi.RuntimeHost::new(
    @signal.SceneDriver::new(@signal.Graph::new()),
    @runtime_abi.HostConfig::new(contract_version="c@1", platform="macos"),
  )
  let bundle : ListBundle = { host: Some(host), calls: 0, dispatched: [], }
  let tpl =
    #|{"version":1,"contract_version":"c@1","templates":[{"id":"row","row_height_pt":20,
    #| "on_click_action":"pick","slots":[{"slot_id":"t","kind":"text","field":"title"}]}]}
  assert_eq(host.load(bundle, tpl), 0)
  let win : RecordingWindow = {
    id: 1U,
    drop_changes: [],
    submits: 0,
    discards: 0,
    ime_models: 0,
    session: 0U,
    clipboard: "",
    answer: Accepted,
    ax_on: false,
    ax_accepts: true,
    ax_packets: [],
    now: 0UL,
    tick: 1_000_000_000UL,
    expire: false,
    during: Ref(() => ()),
  }
  let mac = SignalHost::new(host, win, width_pt=300.0, height_pt=500.0)
  let shaper = @engine.DeterministicMetricsShaper::new()
  assert_eq(mac.step(shaper), 0)
  assert_eq(host.state(), Mounted)
  let scene = host.driver().scene()
  let r = scene.abs_rect(scene.find_by_key(11UL)).unwrap()
  let (x, y) = (r.x + 5.0, r.y + 5.0)
  // Per step, the bundle sees exactly its `flush` and `drain`; scrolling adds
  // nothing to that.
  let before = bundle.calls
  for _ in 0..<50 {
    mac.handle_events([Scroll(1U, 0UL, None, None, true, 0U, x, y, 0.0, 200.0)])
    assert_eq(mac.step(shaper), 0)
  }
  assert_eq(bundle.calls - before, 50 * 2)
  assert_true(host.driver().scroll_converges() > 0)
  let (_, sy) = scene.scroll_offset_d(scene.find_by_key(11UL)).unwrap()
  let row = ((sy + 5.0) / 20.0).floor().to_int()
  mac.handle_events([
    Pointer(1U, 0UL, 1U, Down, Primary, 0U, x, y),
    Pointer(1U, 0UL, 1U, Up, Primary, 0U, x, y),
  ])
  mac.step(shaper) |> ignore
  assert_eq(bundle.dispatched, ["syn-\{row}"])
  // A refused scroll gets one fresh flush and drain, without a second click.
  win.answer = Retry
  mac.handle_events([Scroll(1U, 0UL, None, None, true, 0U, x, y, 0.0, 40.0)])
  assert_eq(mac.step(shaper), 1)
  let after_retry = bundle.calls
  win.answer = Accepted
  assert_eq(mac.step(shaper), 0)
  assert_eq(bundle.calls - after_retry, 2)
  assert_eq(bundle.dispatched, ["syn-\{row}"])
  mac.handle_events([Signal(1U, 0UL, CloseRequested)])
  assert_true(mac.exit_requested())
  assert_eq(mac.stat(1), 0)
  assert_eq(host.close(), 0)
  assert_eq(host.live_handles(), 0)
}

///|
fn mac_ime_events(
  session : UInt32,
  interps : Array[@engine.KeyInterp],
) -> Array[@engine.HostEvent] {
  [Key(1U, 0UL, 0U, 0U, Down, true, false, session, 0UL, "", interps)]
}

///|
test "SignalHost sends a single window IME discard when focus leaves the composing field" {
  let driver = @signal.SceneDriver::new(@signal.Graph::new())
  let host = @runtime_abi.RuntimeHost::new(
    driver,
    @runtime_abi.HostConfig::new(contract_version="c@1", platform="macos"),
  )
  let bundle : ListBundle = { host: Some(host), calls: 0, dispatched: [], }
  let templates =
    #|{"version":1,"contract_version":"c@1","templates":[{"id":"row","row_height_pt":20,"slots":[]}]}
  assert_eq(host.load(bundle, templates), 0)
  assert_eq(host.mount(), 0)
  let owner = driver.root().unwrap()
  let scope = owner.scope()
  let buffer = @signal.TextBuffer::new(scope)
  let layout = @engine.LayoutStyle::default().with_h(Pt(24.0))
  let first = driver
    .mount_text_field(scope, owner, 21UL, buffer, layout~)
    .unwrap()
  let second = driver
    .mount_text_field(
      scope,
      owner,
      22UL,
      @signal.TextBuffer::new(scope),
      layout~,
    )
    .unwrap()
  let win : RecordingWindow = {
    id: 1U,
    drop_changes: [],
    submits: 0,
    discards: 0,
    ime_models: 0,
    session: 0U,
    clipboard: "",
    answer: Accepted,
    ax_on: false,
    ax_accepts: true,
    ax_packets: [],
    now: 0UL,
    tick: 1_000_000_000UL,
    expire: false,
    during: Ref(() => ()),
  }
  let mac = SignalHost::new(host, win, width_pt=300.0, height_pt=500.0)
  let shaper = @engine.DeterministicMetricsShaper::new()
  assert_eq(mac.step(shaper), 0)
  let click = (node : @signal.NodeHandle) => {
    let r = driver.scene().abs_rect(node.id()).unwrap()
    mac.handle_events([
      Pointer(1U, 0UL, 1U, Down, Primary, 0U, r.x + 2.0, r.y + 2.0),
      Pointer(1U, 0UL, 2U, Up, Primary, 0U, r.x + 2.0, r.y + 2.0),
    ])
  }
  click(first)
  // The window stamps IME input with the session of the last model it got.
  assert_eq(mac.step(shaper), 0)
  assert_true(win.session > 0U)
  mac.handle_events(
    mac_ime_events(win.session, [SetMarkedText(-1, 0, 1, 0, "n", [])]),
  )
  assert_eq(mac.step(shaper), 0)
  assert_eq(buffer.marked(), "n")
  mac.handle_events(
    mac_ime_events(win.session, [SetMarkedText(-1, 0, 2, 0, "ni", [])]),
  )
  assert_eq(mac.step(shaper), 0)
  assert_eq(buffer.marked(), "ni")
  mac.handle_events(mac_ime_events(win.session, [InsertText(-1, 0, "你")]))
  mac.step(shaper) |> ignore
  assert_eq(buffer.text(), "你")
  assert_eq(win.discards, 0)
  mac.handle_events(
    mac_ime_events(win.session, [
      SetMarkedText(-1, 0, 1, 0, "!", []),
      UnmarkText,
    ]),
  )
  mac.step(shaper) |> ignore
  assert_eq(buffer.text(), "你!")
  assert_eq(win.discards, 0)
  mac.handle_events(
    mac_ime_events(win.session, [SetMarkedText(-1, 0, 1, 0, "x", [])]),
  )
  assert_true(buffer.is_composing())
  click(second)
  mac.step(shaper) |> ignore
  assert_eq(driver.scene().focused_id(), second.id())
  assert_false(buffer.is_composing())
  assert_eq(buffer.text(), "你!x")
  assert_eq(win.discards, 1)
  click(second)
  mac.step(shaper) |> ignore
  assert_eq(win.discards, 1)
  assert_eq(mac.stat(1), 1)
  assert_eq(host.close(), 0)
}

///|
fn mac_two_fields(
  first_filter~ : @signal.InputFilterSpec = @signal.InputFilterSpec::default(),
  on_close? : (@signal.TextBuffer) -> Bool,
  on_toolbar_action? : (@signal.TextBuffer, UInt32) -> Unit,
) -> (
  SignalHost,
  RecordingWindow,
  @signal.TextBuffer,
  @signal.NodeHandle,
  @signal.TextBuffer,
) raise {
  let driver = @signal.SceneDriver::new(@signal.Graph::new())
  let host = @runtime_abi.RuntimeHost::new(
    driver,
    @runtime_abi.HostConfig::new(contract_version="c@1", platform="macos"),
  )
  let bundle : ListBundle = { host: Some(host), calls: 0, dispatched: [], }
  let templates =
    #|{"version":1,"contract_version":"c@1","templates":[{"id":"row","row_height_pt":20,"slots":[]}]}
  assert_eq(host.load(bundle, templates), 0)
  assert_eq(host.mount(), 0)
  let owner = driver.root().unwrap()
  let scope = owner.scope()
  let layout = @engine.LayoutStyle::default().with_h(Pt(24.0))
  let a = @signal.TextBuffer::new(scope, filter=first_filter)
  let b = @signal.TextBuffer::new(scope)
  let first = driver.mount_text_field(scope, owner, 31UL, a, layout~).unwrap()
  driver.mount_text_field(scope, owner, 32UL, b, layout~).unwrap() |> ignore
  let win : RecordingWindow = {
    id: 1U,
    drop_changes: [],
    submits: 0,
    discards: 0,
    ime_models: 0,
    session: 0U,
    clipboard: "",
    answer: Accepted,
    ax_on: false,
    ax_accepts: true,
    ax_packets: [],
    now: 0UL,
    tick: 1_000_000_000UL,
    expire: false,
    during: Ref(() => ()),
  }
  let mac = SignalHost::new(
    host,
    win,
    width_pt=300.0,
    height_pt=500.0,
    on_close?=on_close.map(ask => () => ask(a)),
    on_toolbar_action?=on_toolbar_action.map(run => i => run(a, i)),
  )
  (mac, win, a, first, b)
}

///|
fn mac_key(
  session : UInt32,
  chars : String,
  mods~ : UInt32 = 0U,
  interps~ : Array[@engine.KeyInterp] = [],
) -> @engine.HostEvent {
  Key(1U, 0UL, 0U, mods, Down, false, false, session, 0UL, chars, interps)
}

///|
test "SignalHost keeps a key typed right after Tab in the same batch" {
  let (mac, win, a, first, b) = mac_two_fields()
  let shaper = @engine.DeterministicMetricsShaper::new()
  assert_eq(mac.step(shaper), 0)
  let r = mac.host().driver().scene().abs_rect(first.id()).unwrap()
  mac.handle_events([
    Pointer(1U, 0UL, 1U, Down, Primary, 0U, r.x + 2.0, r.y + 2.0),
    Pointer(1U, 0UL, 1U, Up, Primary, 0U, r.x + 2.0, r.y + 2.0),
  ])
  assert_eq(mac.step(shaper), 0)
  let s = win.session
  // Both keys quote the session the window had before the Tab moved focus; the
  // window interpreted both for the first field, so the letter is `InsertText`.
  mac.handle_events([
    mac_key(s, "", interps=[Selector(@engine.sel_insert_tab)]),
    mac_key(s, "x", interps=[InsertText(-1, 0, "x")]),
  ])
  assert_eq(mac.step(shaper), 0)
  assert_eq(a.text(), "")
  assert_eq(b.text(), "x")
  // An IME interp of that session is late, and dropped.
  let log = mac.host().driver().dispatch_log()
  mac.handle_events(mac_ime_events(s, [InsertText(-1, 0, "你")]))
  // A composing key with no interps quotes the session the same way.
  mac.handle_events(mac_ime_events(s, []))
  mac.step(shaper) |> ignore
  assert_eq(b.text(), "x")
  assert_eq(log.stale_ime(), 2)
}

///|
test "SignalHost pastes the system clipboard on primary-mod V" {
  let (mac, win, a, first, _) = mac_two_fields()
  let shaper = @engine.DeterministicMetricsShaper::new()
  assert_eq(mac.step(shaper), 0)
  let r = mac.host().driver().scene().abs_rect(first.id()).unwrap()
  mac.handle_events([
    Pointer(1U, 0UL, 1U, Down, Primary, 0U, r.x + 2.0, r.y + 2.0),
    Pointer(1U, 0UL, 1U, Up, Primary, 0U, r.x + 2.0, r.y + 2.0),
  ])
  win.clipboard = "pasted"
  mac.handle_events([mac_key(win.session, "v", mods=@engine.mod_meta)])
  assert_eq(mac.step(shaper), 0)
  assert_eq(a.text(), "pasted")
  mac.handle_events([mac_key(win.session, "a", mods=@engine.mod_meta)])
  win.clipboard = ""
  // The copy reaches the system clipboard once its batch is through.
  mac.handle_events([mac_key(win.session, "c", mods=@engine.mod_meta)])
  assert_eq(win.clipboard, "pasted")
}

///|
test "SignalHost routes Ctrl+N with or without the Cocoa moveDown selector" {
  let (mac, win, a, first, _) = mac_two_fields()
  let driver = mac.host().driver()
  driver
  .root()
  .unwrap()
  .bind_keymap(
    () => ([@engine.chord_char(@engine.mod_ctrl, 'n')], [17U]),
    action=(0, 7),
  )
  |> ignore
  let shaper = @engine.DeterministicMetricsShaper::new()
  assert_eq(mac.step(shaper), 0)
  let rect = driver.scene().abs_rect(first.id()).unwrap()
  mac.handle_events([
    Pointer(1U, 0UL, 1U, Down, Primary, 0U, rect.x + 2.0, rect.y + 2.0),
    Pointer(1U, 0UL, 1U, Up, Primary, 0U, rect.x + 2.0, rect.y + 2.0),
  ])
  assert_eq(mac.step(shaper), 0)
  assert_eq(driver.scene().focused_id(), first.id())
  let selector : @engine.KeyInterp = Selector(@engine.sel_move_down)
  for interps in [[selector], []] {
    mac.handle_events([
      Key(
        1U,
        0UL,
        45U,
        @engine.mod_ctrl,
        Down,
        false,
        false,
        win.session,
        0UL,
        "n",
        interps,
      ),
    ])
    assert_eq(driver.take_actions(), [Command(17U, 0, 7)])
    assert_eq(a.text(), "")
  }
}

///|
priv struct BrokenBundle {
  mut mounts : Int32
}

///|
impl @runtime_abi.BundlePort for BrokenBundle with fn load(_, _) {
  0
}

///|
impl @runtime_abi.BundlePort for BrokenBundle with fn mount(self, _, _) {
  self.mounts = self.mounts + 1
  -3
}

///|
impl @runtime_abi.BundlePort for BrokenBundle with fn dispatch(_, _, _, _) {
  0
}

///|
impl @runtime_abi.BundlePort for BrokenBundle with fn flush(_) {
  0
}

///|
impl @runtime_abi.BundlePort for BrokenBundle with fn drain(_, _) {
  0
}

///|
impl @runtime_abi.BundlePort for BrokenBundle with fn dispose(_, _) {
  0
}

///|
impl @runtime_abi.BundlePort for BrokenBundle with fn close(_) {
  0
}

///|
test "SignalHost idles once settled and does not remount a failed bundle" {
  let (mac, _, _, _, _) = mac_two_fields()
  let shaper = @engine.DeterministicMetricsShaper::new()
  assert_true(mac.needs_frame())
  assert_eq(mac.step(shaper), 0)
  assert_false(mac.needs_frame())
  mac.handle_events([
    mac_key(0U, "", interps=[Selector(@engine.sel_insert_tab)]),
  ])
  assert_true(mac.needs_frame())
  mac.step(shaper) |> ignore
  assert_false(mac.needs_frame())
  let host = @runtime_abi.RuntimeHost::new(
    @signal.SceneDriver::new(@signal.Graph::new()),
    @runtime_abi.HostConfig::new(contract_version="c@1", platform="macos"),
  )
  let bundle : BrokenBundle = { mounts: 0, }
  let templates =
    #|{"version":1,"contract_version":"c@1","templates":[{"id":"row","row_height_pt":20,"slots":[]}]}
  assert_eq(host.load(bundle, templates), 0)
  let win : RecordingWindow = {
    id: 1U,
    drop_changes: [],
    submits: 0,
    discards: 0,
    ime_models: 0,
    session: 0U,
    clipboard: "",
    answer: Accepted,
    ax_on: false,
    ax_accepts: true,
    ax_packets: [],
    now: 0UL,
    tick: 1_000_000_000UL,
    expire: false,
    during: Ref(() => ()),
  }
  let broken = SignalHost::new(host, win)
  broken.check_mount()
  assert_eq(broken.step(shaper), -3)
  let failed = try broken.check_mount() catch {
    MountFailed(code) => code
    SubmitStalled(_, _) => -999
  } noraise {
    _ => 0
  }
  assert_eq(failed, -3)
  broken.handle_events([Signal(1U, 0UL, WindowExposed)])
  assert_eq(broken.step(shaper), -3)
  assert_eq(bundle.mounts, 1)
  assert_eq(broken.stat(7), -3)
  assert_false(broken.needs_frame())
}

///|
priv struct AxForms {
  mut errors : Array[(String, String)]
  mut needs_review : String
  mut title : String
}

///|
impl @runtime_abi.FormPort for AxForms with fn pointer_kind(_, _, pointer) {
  match pointer {
    "/audit_note" => WriteOnly
    "/title" | "/needs_review" => Readable
    _ => Unknown
  }
}

///|
impl @runtime_abi.FormPort for AxForms with fn open_form(_, _, _, _) {
  1
}

///|
impl @runtime_abi.FormPort for AxForms with fn close_form(_, _) {
  0
}

///|
impl @runtime_abi.FormPort for AxForms with fn read_field(self, _, pointer) {
  if pointer == "/needs_review" {
    self.needs_review
  } else {
    self.title
  }
}

///|
impl @runtime_abi.FormPort for AxForms with fn write_field(
  self,
  _,
  pointer,
  value,
) {
  if pointer == "/title" {
    self.title = value
  }
}

///|
impl @runtime_abi.FormPort for AxForms with fn write_secret(_, _, _, _) {
  ()
}

///|
impl @runtime_abi.FormPort for AxForms with fn submit_form(_, _) {
  0
}

///|
impl @runtime_abi.FormPort for AxForms with fn resolve_conflict(_, _, _) {
  0
}

///|
impl @runtime_abi.FormPort for AxForms with fn resolve_frozen(_, _, _) {
  0
}

///|
impl @runtime_abi.FormPort for AxForms with fn status(self, _) {
  { ..@runtime_abi.FormStatus::idle(), field_errors: self.errors, }
}

///|
/// Mounts a button, a text field, a check box and a secret field.
priv struct AxFormBundle {
  host : @runtime_abi.RuntimeHost?
  mut save : Int32
  dispatched : Array[String]
  mut flush_rc : Int32
}

///|
impl @runtime_abi.BundlePort for AxFormBundle with fn load(_, _) {
  0
}

///|
impl @runtime_abi.BundlePort for AxFormBundle with fn mount(self, scope, root) {
  let h = self.host.unwrap()
  self.save = h.nb_rt_create_text(scope, root, 3, 0, "Save", 0)
  h.nb_rt_register_action(scope, self.save, "save") |> ignore
  let form = h.nb_rt_open_form("tasks_update", "r1", "")
  h.nb_rt_bind_field(scope, root, form, "/title", @runtime_abi.WIDGET_TEXT)
  |> ignore
  h.nb_rt_bind_field(
    scope,
    root,
    form,
    "/needs_review",
    @runtime_abi.WIDGET_CHECKBOX,
  )
  |> ignore
  h.nb_rt_bind_secret_field(scope, root, form, "/audit_note") |> ignore
  0
}

///|
impl @runtime_abi.BundlePort for AxFormBundle with fn dispatch(self, name, _, _) {
  self.dispatched.push(name)
  0
}

///|
impl @runtime_abi.BundlePort for AxFormBundle with fn flush(self) {
  self.flush_rc
}

///|
impl @runtime_abi.BundlePort for AxFormBundle with fn drain(_, _) {
  0
}

///|
impl @runtime_abi.BundlePort for AxFormBundle with fn dispose(_, _) {
  0
}

///|
impl @runtime_abi.BundlePort for AxFormBundle with fn close(_) {
  0
}

///|
fn last_ax(win : RecordingWindow) -> @host.DecodedNbax raise {
  let (bytes, rev) = win.ax_packets[win.ax_packets.length() - 1]
  guard @host.decode_nbax_v7(bytes) is Ok(d) else {
    fail("element rejected the packet")
  }
  assert_eq(d.rev, rev)
  d
}

///|
fn ax_node_by(
  d : @host.DecodedNbax,
  pred : (@host.DecodedNbaxNode) -> Bool,
) -> Int32 {
  d.nodes.search_by(pred).unwrap_or(-1)
}

///|
test "SignalHost publishes the accepted AX tree, never a Retry, and never spins on a refusal" {
  let forms : AxForms = {
    errors: [],
    needs_review: "true",
    title: "Fix login",
  }
  let driver = @signal.SceneDriver::new(@signal.Graph::new())
  let host = @runtime_abi.RuntimeHost::new(
    driver,
    @runtime_abi.HostConfig::new(contract_version="c@1", platform="macos", write_only_fields=[
      "audit_note",
    ]),
    forms~,
  )
  host.register_style(0, @runtime_abi.StyleSpec::default()) |> ignore
  let bundle : AxFormBundle = {
    host: Some(host),
    save: 0,
    dispatched: [],
    flush_rc: 0,
  }
  let templates =
    #|{"version":1,"contract_version":"c@1","templates":[{"id":"row","row_height_pt":20,"slots":[]}]}
  assert_eq(host.load(bundle, templates), 0)
  let win : RecordingWindow = {
    id: 1U,
    drop_changes: [],
    submits: 0,
    discards: 0,
    ime_models: 0,
    session: 0U,
    clipboard: "",
    answer: Accepted,
    ax_on: false,
    ax_accepts: true,
    ax_packets: [],
    now: 0UL,
    tick: 1_000_000_000UL,
    expire: false,
    during: Ref(() => ()),
  }
  let mac = SignalHost::new(host, win, width_pt=300.0, height_pt=500.0)
  let shaper = @engine.DeterministicMetricsShaper::new()
  // No assistive client: frames go out, AX does not.
  assert_eq(mac.step(shaper), 0)
  assert_eq(win.ax_packets.length(), 0)
  assert_false(mac.needs_frame())
  // A client arrives: the accepted tree goes out with no new frame.
  win.ax_on = true
  assert_true(mac.needs_frame())
  assert_eq(mac.step(shaper), -2)
  assert_eq(win.ax_packets.length(), 1)
  let d = last_ax(win)
  assert_eq(d.frame_id, driver.scene().accepted_frame_id())
  let save = ax_node_by(d, n => n.label == "Save")
  assert_true(d.nodes[save].role is Button)
  let title = ax_node_by(d, n => n.inline_value == "Fix login")
  assert_true(d.nodes[title].role is TextField)
  assert_eq(d.nodes[title].flags & @host.ax_node_flag_invalid, 0U)
  let check = ax_node_by(d, n => n.role is CheckBox(_))
  assert_true(d.nodes[check].role is CheckBox(true))
  assert_false(mac.needs_frame())
  assert_eq(mac.step(shaper), -2)
  assert_eq(win.ax_packets.length(), 1)
  // A field error is an annotation change: published without a frame.
  forms.errors = [("/title", "required")]
  host.sync_forms()
  assert_true(mac.needs_frame())
  mac.step(shaper) |> ignore
  assert_eq(win.ax_packets.length(), 2)
  let d = last_ax(win)
  let title = ax_node_by(d, n => n.inline_value == "Fix login")
  assert_eq(
    d.nodes[title].flags & @host.ax_node_flag_invalid,
    @host.ax_node_flag_invalid,
  )
  // Only the next accepted frame replaces the window's tree.
  assert_eq(host.nb_rt_set_text(bundle.save, "Saved"), 0)
  win.answer = Retry
  assert_eq(mac.step(shaper), 1)
  assert_eq(win.ax_packets.length(), 2)
  win.answer = Accepted
  assert_eq(mac.step(shaper), 0)
  assert_eq(win.ax_packets.length(), 3)
  assert_true(ax_node_by(last_ax(win), n => n.label == "Saved") >= 0)
  // A backend reload of a clean check box: one sync is enough for the next
  // accepted tree to carry the reloaded state.
  forms.needs_review = "false"
  host.sync_forms()
  assert_true(
    host.flush(shaper, submit=_ => Accepted, viewport_w=300.0, viewport_h=500.0)
    is Frame(Staged(Accepted)),
  )
  guard @host.decode_nbax_v7(driver.encode_ax_packet_v7(9U).unwrap()) is Ok(d) else {
    fail("element rejected the packet")
  }
  let check = ax_node_by(d, n => n.role is CheckBox(_))
  assert_true(d.nodes[check].role is CheckBox(false))
  assert_eq(d.nodes[check].flags & @host.ax_node_flag_checked, 0U)
  mac.step(shaper) |> ignore
  assert_eq(win.ax_packets.length(), 4)
  // A refused packet is counted and retried only after a 500 ms backoff,
  // so a window that keeps refusing never spins the loop.
  win.tick = 0UL
  win.ax_accepts = false
  forms.errors = []
  host.sync_forms()
  win.now = win.now + 1_000_000_000UL
  mac.step(shaper) |> ignore
  assert_eq(mac.stat(9), 1)
  assert_false(mac.needs_frame())
  win.now = win.now + 400_000_000UL
  mac.step(shaper) |> ignore
  assert_eq(win.ax_packets.length(), 5)
  win.now = win.now + 100_000_000UL
  assert_true(mac.needs_frame())
  win.ax_accepts = true
  mac.step(shaper) |> ignore
  assert_eq(win.ax_packets.length(), 6)
  assert_eq(mac.stat(8), 5)
  assert_false(mac.needs_frame())
  assert_eq(host.close(), 0)
}

///|
test "SignalHost AX error messages decode as the element wire's aria-errormessage" {
  let (mac, win, _, first, _) = mac_two_fields()
  let driver = mac.host().driver()
  let root = driver.root().unwrap()
  let err = @signal.NodeHandle::text(
    root.scope(),
    driver.scene(),
    40UL,
    "Title is required",
  )
  assert_true(root.append(err))
  assert_true(driver.set_ax_invalid(first, true))
  assert_true(driver.set_ax_error_message(err, Some(first)))
  win.ax_on = true
  let shaper = @engine.DeterministicMetricsShaper::new()
  assert_eq(mac.step(shaper), 0)
  let d = last_ax(win)
  let f = ax_node_by(d, n => n.role is TextField)
  let e = ax_node_by(d, n => n.role is ErrorMessage)
  assert_eq(d.nodes[e].row_index, f)
  assert_eq(d.nodes[e].label, "Title is required")
}

///|
fn decode_signal_ax(driver : @signal.SceneDriver) -> @host.DecodedNbax raise {
  guard driver.encode_ax_packet_v7(1U) is Some(bytes) else {
    fail("expected an accepted AX packet")
  }
  match @host.decode_nbax_v7(bytes) {
    Ok(packet) => packet
    Err(reason) => fail(reason)
  }
}

///|
test "NBAX v7 virtual list preserves absolute row indices across hidden siblings" {
  let (mac, _, _, _, _) = mac_two_fields()
  let driver = mac.host().driver()
  let root = driver.root().unwrap()
  let rows : Map[Int32, @signal.NodeHandle] = Map([])
  let list = @signal.mount_virtual_list(
    root.scope(),
    root,
    80UL,
    row_h=20.0,
    viewport_h=100.0,
    () => 200,
    (_, row_node, row) => rows[row] = row_node,
    stride=1,
    overscan=0,
  )
  driver.track_virtual_list(list)
  let shaper = @engine.DeterministicMetricsShaper::new()
  assert_eq(mac.step(shaper), 0)
  assert_true(driver.scene().apply_scroll_request(list.id(), 0.0, 400.0))
  assert_eq(mac.step(shaper), 0)
  let (first, end) = list.window()
  assert_true(first > 0 && end >= first + 3)
  let hidden = first + 1
  assert_true(driver.set_ax_label(list.node(), "Regression list"))
  assert_true(driver.set_hidden(rows[hidden], true))
  let d = decode_signal_ax(driver)
  let l = ax_node_by(d, n => n.role is List && n.label == "Regression list")
  assert_true(l >= 0)
  assert_eq(d.nodes[l].row_count, 200)
  assert_eq(
    d.nodes
    .filter(n => n.role is Row && n.parent_idx == l)
    .map(n => (n.parent_idx, n.row_index, n.row_count)),
    Array::makei(end - first, i => first + i)
    .filter(row => row != hidden)
    .map(row => (l, row + 1, 200)),
  )
}

///|
test "NBAX v7 truncates a label at a surrogate boundary and sets the string flag" {
  let (mac, _, _, field, _) = mac_two_fields()
  let driver = mac.host().driver()
  let prefix = "x".repeat(255)
  assert_true(driver.set_ax_label(field, prefix + "😀tail"))
  assert_eq(mac.step(@engine.DeterministicMetricsShaper::new()), 0)
  let d = decode_signal_ax(driver)
  let f = ax_node_by(d, n => n.role is TextField)
  assert_eq(d.nodes[f].label, prefix)
  assert_true(d.str_truncated)
}

///|
test "NBAX v7 clamps the selection against the surrogate-safe inline value" {
  let filter = { ..@signal.InputFilterSpec::default(), max_utf16_len: 40000, }
  let (mac, _, buffer, _, _) = mac_two_fields(first_filter=filter)
  let driver = mac.host().driver()
  let prefix = "a".repeat(32767)
  assert_true(buffer.set_text(prefix + "😀tail"))
  assert_true(buffer.select_all())
  assert_eq(mac.step(@engine.DeterministicMetricsShaper::new()), 0)
  let d = decode_signal_ax(driver)
  let f = ax_node_by(d, n => n.role is TextField)
  let node = d.nodes[f]
  assert_true(node.inline_value == prefix)
  assert_eq(node.value_total_cu, 32767U)
  assert_eq(node.sel_start, 0)
  assert_eq(node.sel_len, 32767)
  assert_true(d.str_truncated)
}

///|
test "NBAX v7 strips focus and value on passive roles, and actions when disabled" {
  let (mac, _, buffer, field, _) = mac_two_fields()
  let driver = mac.host().driver()
  let scene = driver.scene()
  assert_true(buffer.set_text("editable"))
  let shaper = @engine.DeterministicMetricsShaper::new()
  assert_eq(mac.step(shaper), 0)
  assert_true(scene.try_restore_focus(field.id(), 300.0, 500.0))
  assert_eq(mac.step(shaper), 0)
  let und = decode_signal_ax(driver)
  assert_true(und.focused_idx >= 0)
  let id = und.nodes[und.focused_idx].packed_id
  let roles : Array[@signal.AxRole] = [Status, ErrorMessage, Status]
  for role in roles {
    assert_true(driver.set_ax_role(field, Some(role)))
    let d = decode_signal_ax(driver)
    assert_eq(d.focused_idx, -1)
    let f = ax_node_by(d, n => n.packed_id == id)
    assert_eq(d.nodes[f].inline_value, "")
    assert_eq(d.nodes[f].flags, 1U)
  }
  assert_true(driver.set_ax_role(field, None))
  let restored = decode_signal_ax(driver)
  assert_eq(restored.nodes[restored.focused_idx].packed_id, id)
  assert_eq(restored.nodes[restored.focused_idx].inline_value, "editable")
  assert_true(scene.set_control_flags(field.id(), @engine.ctrl_disabled))
  assert_eq(mac.step(shaper), 0)
  let d = decode_signal_ax(driver)
  let f = ax_node_by(d, n => n.packed_id == id)
  assert_eq(d.nodes[f].flags & (1U | 4U | 8U), 0U)
}

///|
test "NBAX v7 clears an error relation when its owner is disposed" {
  let (mac, _, _, _, _) = mac_two_fields()
  let driver = mac.host().driver()
  let root = driver.root().unwrap()
  let scope = root.scope()
  let child = scope.child()
  let field = driver
    .mount_text_field(
      child,
      root,
      70UL,
      @signal.TextBuffer::new(child, initial="owner"),
      layout=@engine.LayoutStyle::default().with_h(Pt(24.0)),
    )
    .unwrap()
  let err = @signal.NodeHandle::text(scope, driver.scene(), 71UL, "Required")
  assert_true(root.append(err))
  assert_true(driver.set_ax_invalid(field, true))
  assert_true(driver.set_ax_error_message(err, Some(field)))
  let shaper = @engine.DeterministicMetricsShaper::new()
  assert_eq(mac.step(shaper), 0)
  let before = decode_signal_ax(driver)
  let owner = ax_node_by(before, n => n.inline_value == "owner")
  let error = ax_node_by(before, n => n.role is ErrorMessage)
  assert_true(owner >= 0 && error > owner)
  assert_eq(before.nodes[error].row_index, owner)
  let owner_id = before.nodes[owner].packed_id
  child.dispose()
  assert_eq(mac.step(shaper), 0)
  let after = decode_signal_ax(driver)
  assert_eq(ax_node_by(after, n => n.packed_id == owner_id), -1)
  let error = ax_node_by(after, n => n.role is ErrorMessage)
  assert_eq(after.nodes[error].row_index, -1)
}

///|
test "NBAX v7 keeps a focused field under a zero-area semantic ancestor" {
  let (mac, _, _, _, _) = mac_two_fields()
  let driver = mac.host().driver()
  let root = driver.root().unwrap()
  let scope = root.scope()
  let scene = driver.scene()
  let layout = @engine.LayoutStyle::default().with_w(Pt(120.0)).with_h(Pt(24.0))
  let panel = @signal.NodeHandle::box(scope, scene, 92UL, layout~)
  assert_true(root.append(panel))
  assert_true(driver.register_action(panel, 92))
  let buffer = @signal.TextBuffer::new(scope, initial="nested")
  let field = driver
    .mount_text_field(scope, panel, 93UL, buffer, layout~)
    .unwrap()
  let shaper = @engine.DeterministicMetricsShaper::new()
  assert_eq(mac.step(shaper), 0)
  assert_true(scene.try_restore_focus(field.id(), 300.0, 500.0))
  assert_true(scene.set_layout(panel.id(), layout.with_h(Pt(0.0))))
  assert_eq(mac.step(shaper), 0)
  assert_eq(scene.focused_id(), field.id())
  let d = decode_signal_ax(driver)
  let f = ax_node_by(d, n => n.inline_value == "nested")
  assert_true(f >= 0)
  assert_eq(d.focused_idx, f)
  let p = d.nodes[f].parent_idx
  assert_true(d.nodes[p].role is Button)
  assert_eq(d.nodes[p].rect.h, 0.0)
}

///|
test "SignalHost waits for a new accepted frame after replay changes focus" {
  let (mac, win, _, field, other) = mac_two_fields()
  let driver = mac.host().driver()
  let shaper = @engine.DeterministicMetricsShaper::new()
  win.ax_on = true
  assert_eq(mac.step(shaper), 0)
  assert_eq(last_ax(win).focused_idx, -1)
  assert_true(other.set_text("new frame"))
  win.answer = Retry
  retry_with_input(mac, win.during, shaper, () => {
    assert_true(driver.push_ax_action(2, field.key()))
    assert_false(driver.scene().focused_id().is_present())
    assert_eq(win.ax_packets.length(), 1)
  })
  assert_eq(driver.scene().focused_id(), field.id())
  assert_eq(win.ax_packets.length(), 1)
  win.answer = Accepted
  assert_eq(mac.step(shaper), 0)
  assert_eq(driver.scene().focused_id(), field.id())
  assert_eq(win.ax_packets.length(), 2)
  let d = last_ax(win)
  assert_true(d.focused_idx >= 0)
  assert_eq(d.nodes[d.focused_idx].inline_value, "")
  assert_eq(d.frame_id, driver.scene().accepted_frame_id())
}

///|
fn ax_form_host(
  on_close? : (AxForms) -> Bool,
  on_toolbar_action? : (AxForms, UInt32) -> Unit,
) -> (
  SignalHost,
  RecordingWindow,
  AxFormBundle,
  AxForms,
  @runtime_abi.RuntimeHost,
) raise {
  let forms : AxForms = {
    errors: [],
    needs_review: "true",
    title: "Fix login",
  }
  let driver = @signal.SceneDriver::new(@signal.Graph::new())
  let host = @runtime_abi.RuntimeHost::new(
    driver,
    @runtime_abi.HostConfig::new(contract_version="c@1", platform="macos", write_only_fields=[
      "audit_note",
    ]),
    forms~,
  )
  host.register_style(0, @runtime_abi.StyleSpec::default()) |> ignore
  let bundle : AxFormBundle = {
    host: Some(host),
    save: 0,
    dispatched: [],
    flush_rc: 0,
  }
  let templates =
    #|{"version":1,"contract_version":"c@1","templates":[{"id":"row","row_height_pt":20,"slots":[]}]}
  assert_eq(host.load(bundle, templates), 0)
  let win : RecordingWindow = {
    id: 1U,
    drop_changes: [],
    submits: 0,
    discards: 0,
    ime_models: 0,
    session: 0U,
    clipboard: "",
    answer: Accepted,
    ax_on: true,
    ax_accepts: true,
    ax_packets: [],
    now: 1_000_000_000UL,
    tick: 0UL,
    expire: false,
    during: Ref(() => ()),
  }
  let mac = SignalHost::new(
    host,
    win,
    width_pt=300.0,
    height_pt=500.0,
    on_close?=on_close.map(ask => () => ask(forms)),
    on_toolbar_action?=on_toolbar_action.map(run => i => run(forms, i)),
  )
  (mac, win, bundle, forms, host)
}

///|
fn ax_batch(items : Array[@host.DispatchItem]) -> @host.DispatchBatch {
  { items, max_barrier_serial: 41UL, }
}

///|
test "SignalHost routes AX actions by packed id and records the quit request" {
  let (mac, win, bundle, _, host) = ax_form_host()
  let shaper = @engine.DeterministicMetricsShaper::new()
  assert_eq(mac.step(shaper), 0)
  let d = last_ax(win)
  let save = d.nodes[ax_node_by(d, n => n.label == "Save")].packed_id
  let title = d.nodes[ax_node_by(d, n => n.inline_value == "Fix login")].packed_id
  // The packed ids are the wire's; no scene key would name these nodes.
  assert_eq(
    mac.process(
      ax_batch([
        AxAction(1U, Press(save), rev=d.rev),
        AxAction(1U, Focus(title), rev=d.rev),
      ]),
    ),
    41UL,
  )
  mac.step(shaper) |> ignore
  assert_eq(bundle.dispatched, ["save"])
  let focused = host.driver().scene().focused_id()
  assert_eq(
    (focused.gen.to_uint64() << 32) |
    focused.idx.reinterpret_as_uint().to_uint64(),
    title,
  )
  mac.process(ax_batch([AxAction(1U, SetValue(title, "Renamed"), rev=d.rev)]))
  |> ignore
  win.now = win.now + 1_000_000_000UL
  mac.step(shaper) |> ignore
  let d = last_ax(win)
  assert_true(ax_node_by(d, n => n.inline_value == "Renamed") >= 0)
  // A stale generation names no node, and a revision the window never took offers nothing.
  mac.process(
    ax_batch([
      AxAction(1U, Press(save + (1UL << 32)), rev=d.rev),
      AxAction(1U, Press(save), rev=d.rev + 1U),
    ]),
  )
  |> ignore
  mac.step(shaper) |> ignore
  assert_eq(bundle.dispatched, ["save"])
  assert_false(mac.exit_requested())
  mac.process(ax_batch([Command(AppQuitRequested(77UL))])) |> ignore
  assert_true(mac.exit_requested())
  assert_eq(mac.quit_token(), 77UL)
  assert_eq(host.close(), 0)
}

///|
test "SignalHost paces AX publishes, republishes a dropped cache, and idles on a refused flush" {
  let (mac, win, bundle, forms, host) = ax_form_host()
  let shaper = @engine.DeterministicMetricsShaper::new()
  // A new client gets the tree at once.
  assert_eq(mac.step(shaper), 0)
  assert_eq(win.ax_packets.length(), 1)
  // A change 10 ms later waits out the 100 ms throttle.
  win.now = win.now + 10_000_000UL
  forms.errors = [("/title", "required")]
  host.sync_forms()
  assert_false(mac.needs_frame())
  assert_eq(mac.wait_ms(), 90)
  mac.step(shaper) |> ignore
  assert_eq(win.ax_packets.length(), 1)
  win.now = win.now + 90_000_000UL
  assert_true(mac.needs_frame())
  mac.step(shaper) |> ignore
  assert_eq(win.ax_packets.length(), 2)
  // A focus move goes out at once, throttle or not.
  win.now = win.now + 1_000_000UL
  let d = last_ax(win)
  let title = d.nodes[ax_node_by(d, n => n.inline_value == "Fix login")].packed_id
  mac.process(ax_batch([AxAction(1U, Focus(title), rev=d.rev)])) |> ignore
  mac.step(shaper) |> ignore
  assert_eq(win.ax_packets.length(), 3)
  assert_eq(last_ax(win).nodes[last_ax(win).focused_idx].packed_id, title)
  // The window dropped its AX cache: the next step publishes it in full.
  win.now = win.now + 1_000_000UL
  win.expire = true
  mac.step(shaper) |> ignore
  assert_eq(win.ax_packets.length(), 4)
  // A flush the host keeps refusing stops pacing the loop until new input.
  bundle.flush_rc = -3
  assert_eq(host.nb_rt_set_text(bundle.save, "Saved"), 0)
  assert_true(mac.needs_frame())
  assert_true(mac.step(shaper) < 0)
  assert_true(host.needs_frame())
  assert_false(mac.needs_frame())
  assert_eq(mac.wait_ms(), 250)
  mac.handle_events([Signal(1U, 0UL, WindowExposed)])
  assert_true(mac.needs_frame())
  bundle.flush_rc = 0
  win.now = win.now + 1_000_000_000UL
  assert_eq(mac.step(shaper), 0)
  assert_true(ax_node_by(last_ax(win), n => n.label == "Saved") >= 0)
  assert_eq(host.close(), 0)
}

///|
test "immediate AX actions confirm execution and never replay a busy request" {
  let (mac, win, bundle, _, host) = ax_form_host()
  let shaper = @engine.DeterministicMetricsShaper::new()
  assert_eq(mac.step(shaper), 0)
  let tree = last_ax(win)
  let save = tree.nodes[ax_node_by(tree, n => n.label == "Save")].packed_id
  assert_false(mac.try_ax_action(Press(save), rev=0U))
  assert_false(mac.try_ax_action(Press(save), rev=tree.rev + 1U))
  assert_false(mac.try_ax_action(Press(save + (1UL << 32)), rev=tree.rev))
  mac.handle_events([Signal(1U, win.now, WindowExposed)])
  win.answer = Retry
  retry_with_input(mac, win.during, shaper, () => {
    assert_false(mac.try_ax_action(Press(save), rev=tree.rev))
    assert_eq(host.driver().pending_input(), 0)
  })
  win.answer = Accepted
  assert_eq(mac.step(shaper), 0)
  assert_true(bundle.dispatched.is_empty())
  assert_true(mac.try_ax_action(Press(save), rev=tree.rev))
  mac.step(shaper) |> ignore
  assert_eq(bundle.dispatched, ["save"])
  assert_eq(host.close(), 0)
}
