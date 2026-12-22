///|
/// End to end: `tools/nb-tsx` compiled `fixtures/TaskDeskSlice.tsx` into
/// `_build/quickjs/fixture/` (`build.sh`); here the real bundle runs in a real
/// QuickJS-NG runtime against a real `RuntimeHost` and `SceneDriver`.

///|
let fixture_sha256 : String = "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"

///|
/// A form backend for `tasks_update`: four readable pointers and the
/// `writeOnly` `/audit_note`.
struct TaskForms {
  mut conflict : Bool
  mut opened : Int32
  mut closed : Int32
  on_open : () -> Unit
}

///|
impl @runtime_abi.FormPort for TaskForms with fn pointer_kind(_, op, pointer) {
  if op != "tasks_update" {
    return Unknown
  }
  match pointer {
    "/audit_note" => WriteOnly
    "/title" | "/status" | "/priority" | "/needs_review" => Readable
    _ => Unknown
  }
}

///|
impl @runtime_abi.FormPort for TaskForms with fn open_form(self, _, _, _) {
  (self.on_open)()
  self.opened = self.opened + 1
  self.opened
}

///|
impl @runtime_abi.FormPort for TaskForms with fn close_form(self, _) {
  self.closed = self.closed + 1
  0
}

///|
impl @runtime_abi.FormPort for TaskForms with fn read_field(_, _, pointer) {
  match pointer {
    "/needs_review" => "false"
    "/priority" => "2"
    "/status" => "open"
    _ => "Fix login"
  }
}

///|
impl @runtime_abi.FormPort for TaskForms with fn write_field(_, _, _, _) {
  ()
}

///|
impl @runtime_abi.FormPort for TaskForms with fn write_secret(_, _, _, _) {
  ()
}

///|
impl @runtime_abi.FormPort for TaskForms with fn submit_form(_, _) {
  0
}

///|
impl @runtime_abi.FormPort for TaskForms with fn resolve_conflict(_, _, _) {
  0
}

///|
impl @runtime_abi.FormPort for TaskForms with fn resolve_frozen(_, _, _) {
  0
}

///|
impl @runtime_abi.FormPort for TaskForms with fn status(self, _) {
  { ..@runtime_abi.FormStatus::idle(), has_conflict: self.conflict, }
}

///|
/// The compiled fixture, from the module root or from this package's
/// directory, whichever the test runner started in.
fn load_fixture(
  host : @runtime_abi.RuntimeHost,
) -> @quickjs.QuickJsBundle raise @quickjs.JsError {
  let candidates = [
    "_build/quickjs/fixture/app.bundle.js", "../../_build/quickjs/fixture/app.bundle.js",
  ]
  let mut last : @quickjs.JsError? = None
  for path in candidates {
    try @quickjs.QuickJsBundle::from_file(host, path) catch {
      e => last = Some(e)
    } noraise {
      b => return b
    }
  }
  match last {
    Some(e) => raise e
    None => panic()
  }
}

///|
fn task_host(forms : TaskForms) -> @runtime_abi.RuntimeHost {
  let driver = @signal.SceneDriver::new(
    @signal.Graph::new(),
    viewport_w=900.0,
    viewport_h=600.0,
  )
  let host = @runtime_abi.RuntimeHost::new(
    driver,
    @runtime_abi.HostConfig::new(
      contract_version="taskdesk@0.1.0",
      contract_sha256=fixture_sha256,
      platform="macos",
      write_only_fields=["audit_note"],
    ),
    forms~,
  )
  for id in [1, 2, 10, 11, 12, 13] {
    host.register_style(id, @runtime_abi.StyleSpec::default()) |> ignore
  }
  host
}

///|
/// One platform step in `SignalMacHost::step` order: dispatch the accepted
/// actions, drain, flush and submit.
fn step(host : @runtime_abi.RuntimeHost) -> @runtime_abi.FlushOutcome {
  host.dispatch_pending() |> ignore
  host.drain(4) |> ignore
  host.flush(@engine.DeterministicMetricsShaper::new())
}

///|
fn find_text(
  host : @runtime_abi.RuntimeHost,
  pred : (String) -> Bool,
) -> @engine.AxSceneNode? {
  for n in host.driver().scene().collect_ax_scene_nodes() {
    if n.kind is Text && pred(n.text) {
      return Some(n)
    }
  }
  None
}

///|
fn click(host : @runtime_abi.RuntimeHost, x : Float, y : Float) -> Unit {
  let d = host.driver()
  d.push_pointer(x, y, Down)
  d.push_pointer(x, y, Up)
}

///|
test "nb-tsx keymap enters QuickJS once on a hit and zero times on a miss" {
  let forms : TaskForms = {
    conflict: false,
    opened: 0,
    closed: 0,
    on_open: () => (),
  }
  let host = task_host(forms)
  let bundle = load_fixture(host)
  assert_eq(host.load(bundle, bundle.row_templates_json()), @runtime_abi.OK)
  assert_eq(host.mount(), @runtime_abi.OK)
  assert_true(step(host) is Frame(_, Some(Accepted)))
  let driver = host.driver()
  let before = bundle.js_entries()
  assert_eq(
    driver.push_key(@signal.KeyInput::chord(@engine.mod_meta, 'j')),
    Unhandled,
  )
  assert_eq(host.dispatch_pending(), 0)
  assert_eq(bundle.js_entries(), before)

  assert_eq(driver.push_key(@signal.KeyInput::chord(@engine.mod_meta, 'k')), L3)
  assert_eq(host.dispatch_pending(), 1)
  assert_eq(host.dispatch_pending(), 0)
  assert_eq(bundle.js_entries(), before + 1L)
  assert_true(step(host) is Frame(_, Some(Accepted)))
  assert_true(find_text(host, t => t == "Selected by keymap") is Some(_))
  assert_eq(host.close(), @runtime_abi.OK)
}

///|
test "nb-tsx bundle: 240 scroll frames enter no JS, a row click enters once with its exact key" {
  let forms : TaskForms = {
    conflict: false,
    opened: 0,
    closed: 0,
    on_open: () => (),
  }
  let host = task_host(forms)
  let bundle = load_fixture(host)
  let templates = bundle.row_templates_json()
  assert_eq(host.load(bundle, templates), @runtime_abi.OK)
  assert_true(host.templates() is Some(t) && t.find("task_row") is Some(_))
  assert_eq(host.mount(), @runtime_abi.OK)
  assert_true(step(host) is Frame(_, Some(Accepted)))
  assert_eq(host.state(), Mounted)
  assert_eq(forms.opened, 1)
  // Switch the list to 100,000 synthetic rows through the real `stress`
  // button, exactly as a user would.
  let button = find_text(host, t => t == "100k").unwrap()
  let br = button.presented_rect
  click(host, br.x + br.w / 2.0, br.y + br.h / 2.0)
  assert_true(step(host) is Frame(_, Some(Accepted)))
  assert_true(step(host) is Frame(_, _))
  let scene = host.driver().scene()
  let list = scene
    .collect_ax_scene_nodes()
    .search_by(n => (n.control_flags & @engine.ctrl_virtual_list) != 0U)
    .unwrap()
  let list_node = scene.collect_ax_scene_nodes()[list]
  assert_eq(list_node.vl_total_rows, 100_000)
  let lr = list_node.presented_rect
  assert_true(lr.w > 0.0 && lr.h > 0.0)
  let (cx, cy) = (lr.x + lr.w / 2.0, lr.y + lr.h / 2.0)

  // 240 scroll frames: rows are rebuilt and reused in MoonBit only.
  let entries_before = bundle.js_entries()
  let host_calls_before = bundle.host_calls()
  let mut accepted = 0
  for _ in 0..<240 {
    host.driver().push_scroll(cx, cy, 0.0, 120.0) |> ignore
    if step(host) is Frame(_, Some(Accepted)) {
      accepted = accepted + 1
    }
  }
  assert_eq(accepted, 240)
  assert_eq(bundle.js_entries() - entries_before, 0L)
  assert_eq(bundle.host_calls() - host_calls_before, 0L)
  let (_, sy) = scene.scroll_offset_d(list_node.id).unwrap()
  assert_true(sy > 20_000.0)

  // Frame 241: click a visible row. The click enters JS exactly once, with
  // the stable key of the row under the pointer.
  let click_y = lr.y + 100.0
  let row = ((click_y - lr.y).to_double() + sy) / 44.0
  let expected = "syn-\{row.floor().to_int()}"
  click(host, cx, click_y)
  let before_dispatch = bundle.js_entries()
  assert_eq(host.dispatch_pending(), 1)
  assert_eq(bundle.js_entries() - before_dispatch, 1L)
  // The handler queued `setSelectedId`; the next flush applies it, and that
  // flush is the one further entry.
  let before_flush = bundle.js_entries()
  assert_true(
    host.flush(@engine.DeterministicMetricsShaper::new())
    is Frame(_, Some(Accepted)),
  )
  assert_eq(bundle.js_entries() - before_flush, 1L)
  assert_eq(
    find_text(host, t => t.has_prefix("syn-")).map(n => n.text),
    Some(expected),
  )

  // A backend status change reaches the bundle's status effects even though
  // script did nothing: the `has_conflict` buttons appear.
  assert_true(
    find_text(host, t => t == "Reload Server") is Some(n) &&
    n.presented_rect.h == 0.0,
  )
  forms.conflict = true
  let before_status = bundle.js_entries()
  assert_true(step(host) is Frame(_, Some(Accepted)))
  assert_eq(bundle.js_entries() - before_status, 1L)
  assert_true(
    find_text(host, t => t == "Reload Server") is Some(n) &&
    n.presented_rect.h > 0.0,
  )
  let idle = bundle.js_entries()
  for _ in 0..<10 {
    step(host) |> ignore
  }
  assert_eq(bundle.js_entries(), idle)

  let live_before_close = @quickjs.live_bytes_total() -
    bundle.runtime().live_bytes()
  assert_eq(host.close(), @runtime_abi.OK)
  assert_true(bundle.is_closed())
  assert_eq(host.live_handles(), 0)
  assert_eq(@quickjs.live_bytes_total(), live_before_close)
  assert_eq(forms.closed, forms.opened)
}

///|
test "nb-tsx bundle: 100 mount/frame/dispose rounds leave no handles and no growing heap" {
  let forms : TaskForms = {
    conflict: false,
    opened: 0,
    closed: 0,
    on_open: () => (),
  }
  let host = task_host(forms)
  let live_total_before = @quickjs.live_bytes_total()
  let bundle = load_fixture(host)
  assert_eq(host.load(bundle, bundle.row_templates_json()), @runtime_abi.OK)
  let rt = bundle.runtime()
  let mut live_at_10 = 0L
  let mut live_at_99 = 0L
  for round in 0..<100 {
    assert_eq(host.mount(), @runtime_abi.OK)
    assert_true(step(host) is Frame(_, Some(Accepted)))
    assert_true(host.live_handles() > 0)
    assert_eq(host.dispose(host.root_scope()), @runtime_abi.OK)
    assert_eq(host.live_handles(), 0)
    assert_eq(host.state(), Loaded)
    rt.run_gc()
    if round == 10 {
      live_at_10 = rt.live_bytes()
    } else if round == 99 {
      live_at_99 = rt.live_bytes()
    }
  }
  assert_eq(forms.opened, 100)
  assert_eq(forms.closed, 100)
  // Steady state: the heap after round 99 is where it was after round 10.
  assert_true(live_at_99 <= live_at_10 + 16384L)
  assert_eq(host.close(), @runtime_abi.OK)
  assert_eq(host.live_handles(), 0)
  assert_true(rt.is_disposed())
  assert_eq(@quickjs.live_bytes_total(), live_total_before)
}

///|
/// Wave B4: 1,000 mount/dispose rounds of the real bundle on one runtime.
/// Per round the handle table, the scene and the signal graph (root scope
/// children, live scopes) return to their pre-mount state. The heap is sampled
/// after a full GC each round and must not trend upward: the mean of the last
/// 100 rounds may exceed the mean of rounds 100..199 by at most 2 KiB. That
/// slack covers allocator and shape-cache jitter (the measured heap is exactly
/// flat); a per-round leak of even 8 B would add 80 KiB over the 800 rounds
/// between the windows, and a leak every 10th round about 8 KiB per 100 B
/// retained. A 16 KiB ceiling over every sample from round 100 on catches
/// spikes. After close nothing is live.
test "nb-tsx bundle: 1000 mount/dispose rounds return handles, scene and heap to steady state" {
  let forms : TaskForms = {
    conflict: false,
    opened: 0,
    closed: 0,
    on_open: () => (),
  }
  let host = task_host(forms)
  let live_total_before = @quickjs.live_bytes_total()
  let bundle = load_fixture(host)
  assert_eq(host.load(bundle, bundle.row_templates_json()), @runtime_abi.OK)
  let rt = bundle.runtime()
  let driver = host.driver()
  let scene = driver.scene()
  let nodes_before = scene.live_node_count()
  let children_before = driver.root_scope().child_count()
  let scopes_before = driver.graph().live_scopes()
  let samples : Array[Int64] = []
  for _ in 0..<1000 {
    assert_eq(host.mount(), @runtime_abi.OK)
    assert_true(step(host) is Frame(_, Some(Accepted)))
    assert_true(host.live_handles() > 0)
    assert_eq(host.dispose(host.root_scope()), @runtime_abi.OK)
    assert_eq(host.live_handles(), 0)
    assert_eq(host.state(), Loaded)
    step(host) |> ignore
    assert_eq(scene.live_node_count(), nodes_before)
    assert_eq(driver.root_scope().child_count(), children_before)
    assert_eq(driver.graph().live_scopes(), scopes_before)
    rt.run_gc()
    samples.push(rt.live_bytes())
  }
  assert_eq(forms.opened, 1000)
  assert_eq(forms.closed, 1000)
  fn mean(from : Int32, to : Int32) -> Int64 {
    let mut sum = 0L
    for i in from..<to {
      sum = sum + samples[i]
    }
    sum / (to - from).to_int64()
  }

  let early = mean(100, 200)
  let late = mean(900, 1000)
  let mut ceiling = 0L
  for i in 100..<1000 {
    if samples[i] > ceiling {
      ceiling = samples[i]
    }
  }
  assert_true(early > 0L)
  assert_true(late <= early + 2048L)
  assert_true(ceiling <= early + 16384L)
  let live_before_close = rt.live_bytes()
  assert_eq(host.close(), @runtime_abi.OK)
  assert_eq(host.live_handles(), 0)
  assert_true(rt.is_disposed())
  assert_eq(@quickjs.live_bytes_total() - live_total_before, 0L)
  println(
    "B4_NB_1000 early_mean=\{early} late_mean=\{late} ceiling=\{ceiling} before_close=\{live_before_close} nodes=\{nodes_before} scopes=\{scopes_before}",
  )
}

///|
test "QuickJS host callback refuses nested dispatch and close, then completes mount" {
  let mut on_open = () => ()
  let forms : TaskForms = {
    conflict: false,
    opened: 0,
    closed: 0,
    on_open: () => on_open(),
  }
  let host = @runtime_abi.RuntimeHost::new(
    @signal.SceneDriver::new(@signal.Graph::new()),
    @runtime_abi.HostConfig::new(contract_version="probe@1"),
    forms~,
  )
  let bundle = @quickjs.QuickJsBundle::new(
    host,
    probe_source(
      mount_body="return h.nb_rt_open_form('tasks_update', 'r1', '') > 0 ? 0 : 1;",
    ),
  )
  defer host.close() |> ignore
  let nested : Array[Int32] = []
  on_open = () => {
    nested.push(dispatch(bundle))
    nested.push(@runtime_abi.BundlePort::close(bundle))
  }
  assert_eq(host.load(bundle, bundle.row_templates_json()), @runtime_abi.OK)
  let entries = bundle.js_entries()
  assert_eq(host.mount(), @runtime_abi.OK)
  assert_eq(nested, [@runtime_abi.ERR_REENTRANCY, @runtime_abi.ERR_REENTRANCY])
  assert_eq(bundle.js_entries(), entries + 1L)
  assert_eq(bundle.host_calls(), 1L)
  assert_eq(forms.opened, 1)
  assert_false(bundle.is_closed())
  assert_eq(dispatch(bundle), @runtime_abi.OK)
  assert_eq(host.close(), @runtime_abi.OK)
  assert_eq(forms.closed, 1)
}
