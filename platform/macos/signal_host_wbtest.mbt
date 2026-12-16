///|
priv struct RecordingWindow {
  mut submits : Int32
  mut discards : Int32
  mut ime_models : Int32
  mut session : UInt32
  mut clipboard : String
  mut answer : @engine.SubmitResult
  mut ax_on : Bool
  mut ax_accepts : Bool
  ax_packets : Array[(FixedArray[Byte], UInt32)]
}

///|
impl SignalWindowPort for RecordingWindow with fn submit(self, _) {
  self.submits = self.submits + 1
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
  let h = self.host.unwrap()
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
test "SignalMacHost drives wheel and clicks from host events headlessly" {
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
    submits: 0,
    discards: 0,
    ime_models: 0,
    session: 0U,
    clipboard: "",
    answer: Accepted,
    ax_on: false,
    ax_accepts: true,
    ax_packets: [],
  }
  let mac = SignalMacHost::new(host, win, width_pt=300.0, height_pt=500.0)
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
    Pointer(1U, 0UL, 2U, Up, Primary, 0U, x, y),
  ])
  mac.step(shaper) |> ignore
  assert_eq(bundle.dispatched, ["syn-\{row}"])
  // A Retry holds the frame: the next step resends without re-flushing script.
  win.answer = Retry
  mac.handle_events([Scroll(1U, 0UL, None, None, true, 0U, x, y, 0.0, 40.0)])
  assert_eq(mac.step(shaper), 1)
  let held = bundle.calls
  win.answer = Accepted
  assert_eq(mac.step(shaper), 0)
  // Nothing reached the bundle: while the frame is held, dispatch and drain
  // wait, and the resend skips `flush`.
  assert_eq(bundle.calls - held, 0)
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
test "SignalMacHost sends a single window IME discard when focus leaves the composing field" {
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
    submits: 0,
    discards: 0,
    ime_models: 0,
    session: 0U,
    clipboard: "",
    answer: Accepted,
    ax_on: false,
    ax_accepts: true,
    ax_packets: [],
  }
  let mac = SignalMacHost::new(host, win, width_pt=300.0, height_pt=500.0)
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
  assert_eq(buffer.text(), "你!")
  assert_eq(win.discards, 1)
  click(second)
  mac.step(shaper) |> ignore
  assert_eq(win.discards, 1)
  assert_eq(mac.stat(1), 1)
  assert_eq(host.close(), 0)
}

///|
fn mac_two_fields() -> (
  SignalMacHost,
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
  let a = @signal.TextBuffer::new(scope)
  let b = @signal.TextBuffer::new(scope)
  let first = driver.mount_text_field(scope, owner, 31UL, a, layout~).unwrap()
  driver.mount_text_field(scope, owner, 32UL, b, layout~).unwrap() |> ignore
  let win : RecordingWindow = {
    submits: 0,
    discards: 0,
    ime_models: 0,
    session: 0U,
    clipboard: "",
    answer: Accepted,
    ax_on: false,
    ax_accepts: true,
    ax_packets: [],
  }
  let mac = SignalMacHost::new(host, win, width_pt=300.0, height_pt=500.0)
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
test "SignalMacHost keeps a key typed right after Tab in the same batch" {
  let (mac, win, a, first, b) = mac_two_fields()
  let shaper = @engine.DeterministicMetricsShaper::new()
  assert_eq(mac.step(shaper), 0)
  let r = mac.host().driver().scene().abs_rect(first.id()).unwrap()
  mac.handle_events([
    Pointer(1U, 0UL, 1U, Down, Primary, 0U, r.x + 2.0, r.y + 2.0),
    Pointer(1U, 0UL, 2U, Up, Primary, 0U, r.x + 2.0, r.y + 2.0),
  ])
  assert_eq(mac.step(shaper), 0)
  let s = win.session
  // Both keys quote the session the window had before the Tab moved focus.
  mac.handle_events([
    mac_key(s, "", interps=[Selector(@engine.sel_insert_tab)]),
    mac_key(s, "x"),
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
test "SignalMacHost pastes the system clipboard on primary-mod V" {
  let (mac, win, a, first, _) = mac_two_fields()
  let shaper = @engine.DeterministicMetricsShaper::new()
  assert_eq(mac.step(shaper), 0)
  let r = mac.host().driver().scene().abs_rect(first.id()).unwrap()
  mac.handle_events([
    Pointer(1U, 0UL, 1U, Down, Primary, 0U, r.x + 2.0, r.y + 2.0),
    Pointer(1U, 0UL, 2U, Up, Primary, 0U, r.x + 2.0, r.y + 2.0),
  ])
  win.clipboard = "pasted"
  mac.handle_events([mac_key(win.session, "v", mods=@engine.mod_meta)])
  assert_eq(mac.step(shaper), 0)
  assert_eq(a.text(), "pasted")
  mac.handle_events([mac_key(win.session, "a", mods=@engine.mod_meta)])
  mac.handle_events([mac_key(win.session, "c", mods=@engine.mod_meta)])
  win.clipboard = ""
  mac.step(shaper) |> ignore
  assert_eq(win.clipboard, "pasted")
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
test "SignalMacHost idles once settled and does not remount a failed bundle" {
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
    submits: 0,
    discards: 0,
    ime_models: 0,
    session: 0U,
    clipboard: "",
    answer: Accepted,
    ax_on: false,
    ax_accepts: true,
    ax_packets: [],
  }
  let broken = SignalMacHost::new(host, win)
  assert_eq(broken.step(shaper), -3)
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
    "Fix login"
  }
}

///|
impl @runtime_abi.FormPort for AxForms with fn write_field(_, _, _, _) {
  ()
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
impl @runtime_abi.BundlePort for AxFormBundle with fn dispatch(_, _, _, _) {
  0
}

///|
impl @runtime_abi.BundlePort for AxFormBundle with fn flush(_) {
  0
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
fn last_ax(win : RecordingWindow) -> @element.DecodedNbax raise {
  let (bytes, rev) = win.ax_packets[win.ax_packets.length() - 1]
  guard @element.decode_nbax_v5(bytes) is Ok(d) else {
    fail("element rejected the packet")
  }
  assert_eq(d.rev, rev)
  d
}

///|
fn ax_node_by(
  d : @element.DecodedNbax,
  pred : (@element.DecodedNbaxNode) -> Bool,
) -> Int32 {
  d.nodes.search_by(pred).unwrap_or(-1)
}

///|
test "SignalMacHost publishes the accepted AX tree, never a Retry, and never spins on a refusal" {
  let forms : AxForms = { errors: [], needs_review: "true", }
  let driver = @signal.SceneDriver::new(@signal.Graph::new())
  let host = @runtime_abi.RuntimeHost::new(
    driver,
    @runtime_abi.HostConfig::new(contract_version="c@1", platform="macos", write_only_fields=[
      "audit_note",
    ]),
    forms~,
  )
  host.register_style(0, @runtime_abi.StyleSpec::default()) |> ignore
  let bundle : AxFormBundle = { host: Some(host), save: 0, }
  let templates =
    #|{"version":1,"contract_version":"c@1","templates":[{"id":"row","row_height_pt":20,"slots":[]}]}
  assert_eq(host.load(bundle, templates), 0)
  let win : RecordingWindow = {
    submits: 0,
    discards: 0,
    ime_models: 0,
    session: 0U,
    clipboard: "",
    answer: Accepted,
    ax_on: false,
    ax_accepts: true,
    ax_packets: [],
  }
  let mac = SignalMacHost::new(host, win, width_pt=300.0, height_pt=500.0)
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
  assert_eq(d.nodes[title].flags & @element.ax_node_flag_invalid, 0U)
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
    d.nodes[title].flags & @element.ax_node_flag_invalid,
    @element.ax_node_flag_invalid,
  )
  // A Retry keeps the window's tree; the accepted resend replaces it.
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
    is Frame(_, Some(Accepted)),
  )
  guard @element.decode_nbax_v5(driver.encode_ax_packet_v5(9U).unwrap())
    is Ok(d) else {
    fail("element rejected the packet")
  }
  let check = ax_node_by(d, n => n.role is CheckBox(_))
  assert_true(d.nodes[check].role is CheckBox(false))
  assert_eq(d.nodes[check].flags & @element.ax_node_flag_checked, 0U)
  mac.step(shaper) |> ignore
  assert_eq(win.ax_packets.length(), 4)
  // A refused packet is counted and not retried until the tree changes.
  win.ax_accepts = false
  forms.errors = []
  host.sync_forms()
  mac.step(shaper) |> ignore
  assert_eq(mac.stat(9), 1)
  assert_false(mac.needs_frame())
  mac.step(shaper) |> ignore
  assert_eq(win.ax_packets.length(), 5)
  assert_eq(mac.stat(8), 4)
  assert_eq(host.close(), 0)
}

///|
test "SignalMacHost AX error messages decode as the element wire's aria-errormessage" {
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
