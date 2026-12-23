///|
/// A window that overrides every optional menu/cursor/titlebar capability and records its calls.
priv struct CapsWindow {
  id : UInt32
  mut answer : @engine.SubmitResult
  mut session : UInt32
  /// The window's current text metrics generation.
  mut gen : UInt32
  /// The next `submit` moves `gen`, as a font change between staging and acceptance would.
  mut bump_gen_in_submit : Bool
  mut maximized : Bool
  actions : Array[@signal.WindowControl]
  controls : Array[(UInt32, Array[(@signal.WindowControl, @nb.Rect)])]
  mut unified : Bool
  mut safe_right : Float
  mut insets : (Float, Float)
  cursors : Array[@host.CursorKind]
  drag_calls : Array[(UInt32, Array[@nb.Rect])]
  menu_calls : Array[UInt64]
  mut menu_ok : Bool
  popups : Array[(FixedArray[Byte], UInt32, Float, Float)]
  mut popup_ok : Bool
  /// What the driver's `dragging()` said at each popup call.
  popup_dragging : Array[Bool]
  mut probe : () -> Bool
}

///|
fn CapsWindow::new(id~ : UInt32 = 1U) -> CapsWindow {
  {
    id,
    answer: Accepted,
    session: 0U,
    gen: 0U,
    bump_gen_in_submit: false,
    maximized: false,
    controls: [],
    actions: [],
    unified: false,
    safe_right: 0.0,
    insets: (0.0, 0.0),
    cursors: [],
    drag_calls: [],
    menu_calls: [],
    menu_ok: true,
    popups: [],
    popup_ok: true,
    popup_dragging: [],
    probe: () => false,
  }
}

///|
impl SignalWindowPort for CapsWindow with fn window_id(self) {
  self.id
}

///|
impl SignalWindowPort for CapsWindow with fn submit(self, _) {
  if self.bump_gen_in_submit {
    self.bump_gen_in_submit = false
    self.gen = self.gen + 1U
  }
  self.answer
}

///|
impl SignalWindowPort for CapsWindow with fn sync_ime_model(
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
  self.session = session
}

///|
impl SignalWindowPort for CapsWindow with fn sync_ime_geometry(_, _, _, _) {
  ()
}

///|
impl SignalWindowPort for CapsWindow with fn discard_ime(_, _) {
  ()
}

///|
impl SignalWindowPort for CapsWindow with fn write_clipboard(_, _) {
  ()
}

///|
impl SignalWindowPort for CapsWindow with fn read_clipboard(_) {
  ""
}

///|
impl SignalWindowPort for CapsWindow with fn ax_active(_) {
  false
}

///|
impl SignalWindowPort for CapsWindow with fn ax_expire(_, _) {
  false
}

///|
impl SignalWindowPort for CapsWindow with fn now_ns(_) {
  1_000_000_000UL
}

///|
impl SignalWindowPort for CapsWindow with fn publish_ax(_, _, _) {
  true
}

///|
impl SignalWindowPort for CapsWindow with fn metrics_gen(self) {
  self.gen
}

///|
impl SignalWindowPort for CapsWindow with fn set_cursor(self, cursor) {
  self.cursors.push(cursor)
}

///|
impl SignalWindowPort for CapsWindow with fn set_unified_titlebar(self, enabled) {
  self.unified = enabled
}

///|
impl SignalWindowPort for CapsWindow with fn titlebar_insets(self) {
  {
    height: self.insets.0,
    safe_left: self.insets.1,
    safe_right: self.safe_right,
  }
}

///|
impl SignalWindowPort for CapsWindow with fn set_window_controls(
  self,
  gen,
  regions,
) {
  self.controls.push((gen, regions))
}

///|
impl SignalWindowPort for CapsWindow with fn minimize_window(self) {
  self.actions.push(Minimize)
  true
}

///|
impl SignalWindowPort for CapsWindow with fn toggle_maximize_window(self) {
  self.actions.push(Maximize)
  self.maximized = !self.maximized
  true
}

///|
impl SignalWindowPort for CapsWindow with fn close_window(self) {
  self.actions.push(Close)
  true
}

///|
impl SignalWindowPort for CapsWindow with fn window_maximized(self) {
  self.maximized
}

///|
impl SignalWindowPort for CapsWindow with fn set_drag_rects(
  self,
  metrics_gen,
  rects,
) {
  self.drag_calls.push((metrics_gen, rects))
}

///|
impl SignalWindowPort for CapsWindow with fn set_menu(self, _, revision) {
  self.menu_calls.push(revision)
  self.menu_ok
}

///|
impl SignalWindowPort for CapsWindow with fn popup_context_menu(
  self,
  bytes,
  trigger_seq_id,
  x,
  y,
) {
  self.popups.push((bytes, trigger_seq_id, x, y))
  self.popup_dragging.push((self.probe)())
  self.popup_ok
}

///|
/// Two text fields, a draggable box, and a menu command callback that sees the first field's
/// text at the moment it runs.
fn caps_host(
  id~ : UInt32 = 1U,
  on_menu_command? : (@signal.TextBuffer, UInt32, UInt64, UInt32) -> Unit,
  on_toolbar_action? : (@signal.TextBuffer, UInt32) -> Unit,
) -> (
  SignalHost,
  CapsWindow,
  @signal.TextBuffer,
  @signal.NodeHandle,
  @signal.NodeHandle,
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
  let box = @signal.NodeHandle::box(
    scope,
    driver.scene(),
    901UL,
    layout=@engine.LayoutStyle::default().with_w(Pt(120.0)).with_h(Pt(60.0)),
  )
  owner.append(box) |> ignore
  let win = CapsWindow::new(id~)
  win.probe = () => driver.dragging()
  let mac = SignalHost::new(
    host,
    win,
    width_pt=300.0,
    height_pt=500.0,
    on_menu_command?=on_menu_command.map(run => (w, r, i) => run(a, w, r, i)),
    on_toolbar_action?=on_toolbar_action.map(run => i => run(a, i)),
  )
  (mac, win, a, first, box)
}

///|
/// Focuses the first field with a click and returns the window's IME session.
fn caps_focus(
  mac : SignalHost,
  win : CapsWindow,
  first : @signal.NodeHandle,
) -> UInt32 raise {
  let shaper = @engine.DeterministicMetricsShaper::new()
  assert_eq(mac.step(shaper), 0)
  let r = mac.host().driver().scene().abs_rect(first.id()).unwrap()
  mac.handle_events([
    Pointer(win.id, 0UL, 1U, Down, Primary, 0U, r.x + 2.0, r.y + 2.0),
    Pointer(win.id, 0UL, 1U, Up, Primary, 0U, r.x + 2.0, r.y + 2.0),
  ])
  assert_eq(mac.step(shaper), 0)
  assert_true(win.session != 0U)
  win.session
}

///|
/// Presses inside the box so a drag is open, and returns the point.
fn caps_press_box(
  mac : SignalHost,
  win : CapsWindow,
  box : @signal.NodeHandle,
  phases : Array[@engine.PointerPhase],
) -> (Float, Float) raise {
  let driver = mac.host().driver()
  assert_true(driver.on_drag(box, ev => phases.push(ev.phase)))
  assert_eq(mac.step(@engine.DeterministicMetricsShaper::new()), 0)
  let r = driver.scene().abs_rect(box.id()).unwrap()
  let (x, y) = (r.x + 10.0, r.y + 10.0)
  mac.handle_events([Pointer(win.id, 0UL, 7U, Down, Primary, 0U, x, y)])
  assert_eq(phases, [Down])
  assert_true(driver.dragging())
  (x, y)
}

///|
fn menu_batch(items : Array[@host.DispatchItem]) -> @host.DispatchBatch {
  { items, max_barrier_serial: 5UL, }
}

///|
const BIG_REV : UInt64 = 0x1_2345_6789UL

///|
test "MenuCommand keeps a revision above 32 bits and reaches on_menu_command" {
  let seen = []
  let (mac, _, _, _, _) = caps_host(on_menu_command=(_, w, r, i) => {
    seen.push((w, r, i))
  })
  assert_eq(
    mac.process(menu_batch([Command(MenuCommand(1U, BIG_REV, 42U))])),
    5UL,
  )
  assert_eq(seen, [(1U, BIG_REV, 42U)])
  mac.process(
    menu_batch([Command(MenuCommand(1U, 0xFFFF_FFFF_FFFF_FFFFUL, 0xFFFFFFFFU))]),
  )
  |> ignore
  assert_eq(seen[1], (1U, 0xFFFF_FFFF_FFFF_FFFFUL, 0xFFFFFFFFU))
  assert_eq(mac.shutdown(), 0)
}

///|
test "MenuCommand routes window id zero and this window's id, and ignores any other" {
  for id in [1U, 7U, 0U] {
    let seen = []
    let (mac, _, _, _, _) = caps_host(id~, on_menu_command=(_, w, r, i) => {
      seen.push((w, r, i))
    })
    mac.process(
      menu_batch([
        Command(MenuCommand(0U, 10UL, 1U)),
        Command(MenuCommand(id + 1U, 11UL, 2U)),
        Command(MenuCommand(id, 12UL, 3U)),
        Command(MenuCommand(0xFFFFFFFFU, 13UL, 4U)),
      ]),
    )
    |> ignore
    let expected = if id == 0U {
      // Window id 0 and the broadcast id are the same window.
      [(0U, 10UL, 1U), (0U, 12UL, 3U)]
    } else {
      [(0U, 10UL, 1U), (id, 12UL, 3U)]
    }
    assert_eq(seen, expected)
    assert_eq(mac.shutdown(), 0)
  }
}

///|
test "MenuCommand without a handler is ignored and does not block later input" {
  let toolbar = []
  let (mac, _, _, _, _) = caps_host(on_toolbar_action=(_, i) => toolbar.push(i))
  mac.process(
    menu_batch([
      Command(MenuCommand(1U, 1UL, 1U)),
      Command(ToolbarAction(1U, 9U)),
    ]),
  )
  |> ignore
  assert_eq(toolbar, [9U])
  assert_eq(mac.shutdown(), 0)
}

///|
test "MenuCommand after shutdown does not reach the app" {
  let seen = []
  let (mac, _, _, _, _) = caps_host(on_menu_command=(_, _, _, i) => seen.push(i))
  assert_eq(mac.shutdown(), 0)
  mac.process(menu_batch([Command(MenuCommand(1U, 1UL, 1U))])) |> ignore
  assert_eq(seen, [])
}

///|
test "MenuCommand runs in arrival order between earlier and later input with no frame in flight" {
  let log = []
  let (mac, win, field, first, _) = caps_host(
    on_menu_command=(buf, _, rev, item) => {
      log.push(("menu", rev, item, buf.text()))
    },
    on_toolbar_action=(buf, i) => log.push(("toolbar", 0UL, i, buf.text())),
  )
  let s = caps_focus(mac, win, first)
  mac.process(
    menu_batch([
      Events(1U, [typed(s, 1UL, "a")]),
      Command(MenuCommand(1U, BIG_REV, 5U)),
      Events(1U, [typed(s, 2UL, "b")]),
      Command(ToolbarAction(1U, 6U)),
    ]),
  )
  |> ignore
  // Each command sees exactly the input before it.
  assert_eq(log, [("menu", BIG_REV, 5U, "a"), ("toolbar", 0UL, 6U, "ab")])
  assert_eq(field.text(), "ab")
  assert_eq(mac.shutdown(), 0)
}

///|
test "Retry queues MenuCommand and later input in arrival order until the frame is accepted" {
  let log = []
  let (mac, win, field, first, _) = caps_host(
    on_menu_command=(buf, w, rev, item) => {
      log.push(("menu", w, rev, item, buf.text()))
    },
    on_toolbar_action=(buf, i) => log.push(("toolbar", 0U, 0UL, i, buf.text())),
  )
  let s = caps_focus(mac, win, first)
  let shaper = @engine.DeterministicMetricsShaper::new()
  win.answer = Retry
  mac.handle_events([Signal(1U, 0UL, ViewportChanged(320, 500, 1.0))])
  assert_eq(mac.step(shaper), 1)
  assert_true(mac.host().driver().graph().is_write_gate_closed())
  mac.process(
    menu_batch([
      Events(1U, [typed(s, 1UL, "a")]),
      Command(MenuCommand(1U, BIG_REV, 5U)),
    ]),
  )
  |> ignore
  mac.process(
    menu_batch([
      Events(1U, [typed(s, 2UL, "b")]),
      Command(MenuCommand(0U, BIG_REV + 1UL, 6U)),
      Command(ToolbarAction(1U, 7U)),
      Events(1U, [typed(s, 3UL, "c")]),
    ]),
  )
  |> ignore
  // Nothing past the Retry has been applied, and nothing ran out of order.
  assert_eq(log, [])
  assert_eq(field.text(), "")
  assert_true(mac.needs_frame())
  assert_eq(mac.step(shaper), 1)
  assert_eq(log, [])
  assert_eq(field.text(), "")
  win.answer = Accepted
  assert_eq(mac.step(shaper), 0)
  // The earlier input settles before each command, and the later input after it.
  assert_eq(log, [
    ("menu", 1U, BIG_REV, 5U, "a"),
    ("menu", 0U, BIG_REV + 1UL, 6U, "ab"),
    ("toolbar", 0U, 0UL, 7U, "ab"),
  ])
  assert_eq(field.text(), "abc")
  assert_false(mac.host().driver().graph().is_write_gate_closed())
  assert_eq(mac.shutdown(), 0)
}

///|
test "a MenuCommand for another window behind Retry is dropped without blocking the queue" {
  let log = []
  let (mac, win, field, first, _) = caps_host(id=3U, on_menu_command=(
    _,
    w,
    _,
    i,
  ) => log.push(("menu", w, i)))
  let s = caps_focus(mac, win, first)
  let shaper = @engine.DeterministicMetricsShaper::new()
  win.answer = Retry
  mac.handle_events([Signal(3U, 0UL, ViewportChanged(320, 500, 1.0))])
  assert_eq(mac.step(shaper), 1)
  mac.process(
    menu_batch([
      Command(MenuCommand(9U, 1UL, 1U)),
      Events(3U, [typed(s, 1UL, "x")]),
      Command(MenuCommand(3U, 2UL, 2U)),
    ]),
  )
  |> ignore
  assert_eq(log, [])
  win.answer = Accepted
  assert_eq(mac.step(shaper), 0)
  assert_eq(log, [("menu", 3U, 2U)])
  assert_eq(field.text(), "x")
  assert_eq(mac.shutdown(), 0)
}

///|
test "a window port without the optional methods keeps working and reports defaults" {
  let (mac, win, _) = list_host()
  let port : &SignalWindowPort = win
  assert_eq(port.titlebar_insets().height, 0.0)
  assert_false(port.set_menu([b'M'], 1UL))
  assert_false(port.popup_context_menu([b'M'], 1U, 1.0, 2.0))
  port.set_cursor(IBeam)
  port.set_drag_rects(3U, [{ x: 0.0, y: 0.0, w: 1.0, h: 1.0, }])
  // The same through the host's wrappers.
  let shaper = @engine.DeterministicMetricsShaper::new()
  assert_eq(mac.step(shaper), 0)
  assert_false(mac.needs_frame())
  assert_eq(mac.titlebar_insets(), (0.0, 0.0))
  assert_eq(mac.metrics_gen(), 0U)
  assert_eq(mac.accepted_metrics_gen(), 0U)
  mac.set_cursor(Arrow)
  mac.set_cursor(Arrow)
  mac.set_drag_rects(0U, [])
  assert_false(mac.set_menu([b'M'], 5UL))
  assert_false(mac.set_menu([b'M'], 5UL))
  assert_false(mac.popup_context_menu([b'M'], 1U, 1.0, 2.0))
  // A refused popup leaves the window clean.
  assert_false(mac.needs_frame())
  assert_eq(mac.shutdown(), 0)
}

///|
test "set_cursor deduplicates consecutive shapes and re-sends after a change" {
  let (mac, win, _, _, _) = caps_host()
  mac.set_cursor(Arrow)
  mac.set_cursor(Arrow)
  mac.set_cursor(IBeam)
  mac.set_cursor(IBeam)
  mac.set_cursor(IBeam)
  mac.set_cursor(Arrow)
  mac.set_cursor(PointingHand)
  mac.set_cursor(PointingHand)
  assert_eq(win.cursors, [Arrow, IBeam, Arrow, PointingHand])
  assert_eq(mac.shutdown(), 0)
}

///|
test "titlebar_insets passes the window's current value through" {
  let (mac, win, _, _, _) = caps_host()
  assert_eq(mac.titlebar_insets(), (0.0, 0.0))
  win.insets = (28.0, 72.5)
  assert_eq(mac.titlebar_insets(), (28.0, 72.5))
  win.insets = (0.0, 0.0)
  assert_eq(mac.titlebar_insets(), (0.0, 0.0))
  assert_eq(mac.shutdown(), 0)
}

///|
test "set_drag_rects forwards the metrics generation and every rect, without deduplication" {
  let (mac, win, _, _, _) = caps_host()
  let rects : Array[@nb.Rect] = [
    { x: 0.0, y: 0.0, w: 100.0, h: 28.0, },
    { x: 200.0, y: 0.0, w: 50.0, h: 28.0, },
  ]
  mac.set_drag_rects(4U, rects)
  mac.set_drag_rects(4U, rects)
  mac.set_drag_rects(5U, [])
  assert_eq(win.drag_calls, [(4U, rects), (4U, rects), (5U, [])])
  assert_eq(mac.shutdown(), 0)
}

///|
test "accepted_metrics_gen advances only for an accepted frame across which metrics_gen held" {
  let (mac, win, _, _, _) = caps_host()
  let shaper = @engine.DeterministicMetricsShaper::new()
  win.gen = 5U
  assert_eq(mac.metrics_gen(), 5U)
  assert_eq(mac.accepted_metrics_gen(), 0U)
  assert_eq(mac.step(shaper), 0)
  assert_eq(mac.accepted_metrics_gen(), 5U)
  // The window's generation moves with no frame: nothing is accepted for it yet.
  win.gen = 6U
  assert_eq(mac.metrics_gen(), 6U)
  assert_eq(mac.accepted_metrics_gen(), 5U)
  // A Retry is not an accepted frame, whatever the generation.
  win.answer = Retry
  mac.handle_events([Signal(1U, 0UL, ViewportChanged(310, 500, 1.0))])
  assert_eq(mac.step(shaper), 1)
  assert_eq(mac.accepted_metrics_gen(), 5U)
  // The generation moves between staging and the window's answer: accepted, but for no
  // single generation, so it is not recorded.
  win.answer = Accepted
  win.bump_gen_in_submit = true
  assert_eq(mac.step(shaper), 0)
  assert_eq(mac.metrics_gen(), 7U)
  assert_eq(mac.accepted_metrics_gen(), 5U)
  // The next accepted frame at a stable generation catches up.
  mac.handle_events([Signal(1U, 0UL, ViewportChanged(320, 500, 1.0))])
  assert_eq(mac.step(shaper), 0)
  assert_eq(mac.accepted_metrics_gen(), 7U)
  assert_eq(mac.shutdown(), 0)
}

///|
test "set_menu deduplicates nonzero revisions and never caches a refusal" {
  let (mac, win, _, _, _) = caps_host()
  let m1 : FixedArray[Byte] = [b'M', b'1']
  let m2 : FixedArray[Byte] = [b'M', b'2']
  assert_true(mac.set_menu(m1, 5UL))
  assert_true(mac.set_menu(m1, 5UL))
  assert_true(mac.set_menu(m2, 5UL))
  assert_eq(win.menu_calls, [5UL])
  assert_true(mac.set_menu(m2, 6UL))
  assert_true(mac.set_menu(m2, 6UL))
  assert_eq(win.menu_calls, [5UL, 6UL])
  // A revision above 32 bits is not mistaken for its low word.
  assert_true(mac.set_menu(m2, 0x1_0000_0006UL))
  assert_true(mac.set_menu(m2, 0x1_0000_0006UL))
  assert_true(mac.set_menu(m2, 6UL))
  assert_eq(win.menu_calls, [5UL, 6UL, 0x1_0000_0006UL, 6UL])
  // A refused install is reported, never cached, and the next try goes to the window again.
  win.menu_ok = false
  assert_false(mac.set_menu(m1, 9UL))
  assert_false(mac.set_menu(m1, 9UL))
  assert_eq(win.menu_calls, [5UL, 6UL, 0x1_0000_0006UL, 6UL, 9UL, 9UL])
  // The refusal also did not evict the last accepted revision.
  assert_true(mac.set_menu(m1, 6UL))
  assert_eq(win.menu_calls.length(), 6)
  win.menu_ok = true
  assert_true(mac.set_menu(m1, 9UL))
  assert_true(mac.set_menu(m1, 9UL))
  assert_eq(win.menu_calls.length(), 7)
  assert_eq(mac.shutdown(), 0)
}

///|
test "set_menu with revision zero is always forwarded" {
  let (mac, win, _, _, _) = caps_host()
  assert_true(mac.set_menu([b'M'], 0UL))
  assert_true(mac.set_menu([b'M'], 0UL))
  assert_eq(win.menu_calls, [0UL, 0UL])
  assert_eq(mac.shutdown(), 0)
}

///|
test "popup_context_menu refuses while a frame is in flight and does not touch the pointer" {
  let (mac, win, _, _, box) = caps_host()
  let phases = []
  let (x, y) = caps_press_box(mac, win, box, phases)
  let shaper = @engine.DeterministicMetricsShaper::new()
  win.answer = Retry
  mac.handle_events([Signal(1U, 0UL, ViewportChanged(320, 500, 1.0))])
  assert_eq(mac.step(shaper), 1)
  assert_true(mac.host().driver().graph().is_write_gate_closed())
  assert_false(mac.popup_context_menu([b'P'], 4U, x, y))
  assert_eq(win.popups, [])
  assert_true(mac.host().driver().dragging())
  assert_eq(phases, [Down])
  win.answer = Accepted
  assert_eq(mac.step(shaper), 0)
  assert_eq(mac.shutdown(), 0)
}

///|
test "popup_context_menu at a safe point cancels pointer capture before calling the window" {
  let (mac, win, _, _, box) = caps_host()
  let phases = []
  let (x, y) = caps_press_box(mac, win, box, phases)
  assert_false(mac.needs_frame())
  assert_true(mac.popup_context_menu([b'P', b'Q'], 4U, x, y))
  assert_eq(win.popups, [([b'P', b'Q'], 4U, x, y)])
  // The drag was already cancelled when the window was asked to show the menu.
  assert_eq(win.popup_dragging, [false])
  assert_eq(phases, [Down, Cancel])
  assert_false(mac.host().driver().dragging())
  // The window was changed by the popup, so a frame is wanted.
  assert_true(mac.needs_frame())
  // The late release the native loop may leave behind drives nothing.
  mac.handle_events([Pointer(1U, 0UL, 7U, Up, Primary, 0U, x, y)])
  assert_eq(phases, [Down, Cancel])
  assert_eq(mac.shutdown(), 0)
}

///|
test "a refused popup still cancelled the pointer and leaves the window clean" {
  let (mac, win, _, _, box) = caps_host()
  let phases = []
  let (x, y) = caps_press_box(mac, win, box, phases)
  win.popup_ok = false
  assert_false(mac.popup_context_menu([b'P'], 4U, x, y))
  assert_eq(win.popup_dragging, [false])
  assert_eq(phases, [Down, Cancel])
  assert_false(mac.needs_frame())
  assert_eq(mac.shutdown(), 0)
}

///|
test "popup_context_menu refuses once the run is ending" {
  let (mac, win, _, _, _) = caps_host()
  mac.request_exit()
  assert_false(mac.popup_context_menu([b'P'], 1U, 1.0, 2.0))
  assert_eq(win.popups, [])
  assert_eq(mac.shutdown(), 0)
}

///|
test "SceneDriver::request_context_menu is drained by process: capture cancelled, then the popup" {
  let (mac, win, _, _, box) = caps_host()
  let phases = []
  let (x, y) = caps_press_box(mac, win, box, phases)
  let driver = mac.host().driver()
  assert_true(
    driver.request_context_menu([b'C', b'M'], x, y, trigger_seq_id=7U),
  )
  assert_eq(win.popups, [])
  mac.process(menu_batch([])) |> ignore
  assert_eq(win.popups, [([b'C', b'M'], 7U, x, y)])
  assert_eq(win.popup_dragging, [false])
  assert_eq(phases, [Down, Cancel])
  assert_false(driver.dragging())
  // Consumed once: no ContextMenuDismissed event is needed and none is awaited.
  assert_eq(driver.take_context_menu_request(), None)
  mac.process(menu_batch([])) |> ignore
  assert_eq(win.popups.length(), 1)
  assert_true(mac.needs_frame())
  assert_eq(mac.shutdown(), 0)
}

///|
test "a request drained for a refusing window is consumed, not retried" {
  let (mac, win, _, _, _) = caps_host()
  win.popup_ok = false
  assert_true(
    mac
    .host()
    .driver()
    .request_context_menu([b'C'], 1.0, 2.0, trigger_seq_id=1U),
  )
  mac.process(menu_batch([])) |> ignore
  assert_eq(win.popups.length(), 1)
  assert_eq(mac.host().driver().take_context_menu_request(), None)
  mac.process(menu_batch([])) |> ignore
  assert_eq(win.popups.length(), 1)
  assert_eq(mac.shutdown(), 0)
}

///|
test "SceneDriver::request_context_menu is drained by step at the end of the turn" {
  let (mac, win, _, _, box) = caps_host()
  let phases = []
  let (x, y) = caps_press_box(mac, win, box, phases)
  let shaper = @engine.DeterministicMetricsShaper::new()
  assert_true(
    mac.host().driver().request_context_menu([b'S'], x, y, trigger_seq_id=8U),
  )
  assert_eq(win.popups, [])
  // No frame is wanted: the drain at the end of the turn does not depend on one.
  assert_eq(mac.step(shaper), -2)
  assert_eq(win.popups, [([b'S'], 8U, x, y)])
  assert_eq(win.popup_dragging, [false])
  assert_eq(phases, [Down, Cancel])
  assert_eq(mac.shutdown(), 0)
}

///|
test "a request staged behind Retry waits for the frame and is then drained by the Accepted step" {
  let (mac, win, _, _, box) = caps_host()
  let phases = []
  let (x, y) = caps_press_box(mac, win, box, phases)
  let driver = mac.host().driver()
  let shaper = @engine.DeterministicMetricsShaper::new()
  win.answer = Retry
  mac.handle_events([Signal(1U, 0UL, ViewportChanged(320, 500, 1.0))])
  assert_eq(mac.step(shaper), 1)
  assert_true(driver.graph().is_write_gate_closed())
  assert_true(driver.request_context_menu([b'R'], x, y, trigger_seq_id=9U))
  // Neither process nor a Retry step shows the menu or cancels the press.
  mac.process(menu_batch([])) |> ignore
  assert_eq(mac.step(shaper), 1)
  assert_eq(win.popups, [])
  assert_true(driver.dragging())
  assert_eq(phases, [Down])
  win.answer = Accepted
  assert_eq(mac.step(shaper), 0)
  assert_eq(win.popups, [([b'R'], 9U, x, y)])
  assert_eq(win.popup_dragging, [false])
  assert_eq(phases, [Down, Cancel])
  assert_eq(driver.take_context_menu_request(), None)
  assert_eq(mac.shutdown(), 0)
}

///|
test "no request is drained after exit was requested" {
  let (mac, win, _, _, _) = caps_host()
  assert_true(
    mac
    .host()
    .driver()
    .request_context_menu([b'X'], 1.0, 1.0, trigger_seq_id=1U),
  )
  mac.request_exit()
  mac.process(menu_batch([])) |> ignore
  assert_eq(win.popups, [])
  assert_eq(mac.shutdown(), 0)
}

///|
test "accepted_metrics_gen is not advanced when metrics_gen moves during Retry resend" {
  let (mac, win, _, _, _) = caps_host()
  let shaper = @engine.DeterministicMetricsShaper::new()
  win.gen = 5U
  mac.handle_events([Signal(1U, 0UL, ViewportChanged(310, 500, 1.0))])
  assert_eq(mac.step(shaper), 0)
  assert_eq(mac.accepted_metrics_gen(), 5U)

  // Next frame is staged under gen=5 and held for Retry.
  win.answer = Retry
  mac.handle_events([Signal(1U, 0UL, ViewportChanged(320, 500, 1.0))])
  assert_eq(mac.step(shaper), 1)
  assert_eq(mac.accepted_metrics_gen(), 5U)

  // Window metrics_gen advances to 6 while the gen=5 frame is still in flight;
  // accepting the held resend must NOT claim accepted_metrics_gen == 6.
  win.gen = 6U
  win.answer = Accepted
  assert_eq(mac.step(shaper), 0)
  assert_eq(mac.accepted_metrics_gen(), 5U)

  // A fresh frame staged and accepted under gen=6 advances accepted_metrics_gen to 6.
  mac.handle_events([Signal(1U, 0UL, ViewportChanged(330, 500, 1.0))])
  assert_eq(mac.step(shaper), 0)
  assert_eq(mac.accepted_metrics_gen(), 6U)
  assert_eq(mac.shutdown(), 0)
}

///|
test "pending context menu is not drained while occluded and is discarded on shutdown" {
  let (mac, win, _, _, _) = caps_host()
  let driver = mac.host().driver()
  mac.handle_events([Signal(1U, 0UL, WindowOccluded)])
  assert_true(driver.request_context_menu([b'O'], 5.0, 6.0, trigger_seq_id=3U))
  mac.process(menu_batch([])) |> ignore
  assert_eq(win.popups, [])
  // Shutdown drops the unpopped request so a newly bound window cannot inherit it.
  assert_eq(mac.shutdown(), 0)
  assert_eq(driver.take_context_menu_request(), None)
}
