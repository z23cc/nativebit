///|
/// The focus-keymap and cmd-palette-ime gates on the TSX path: the screens in
/// `tsx/FocusKeymap.tsx` and `tsx/CmdPalette.tsx`, compiled by
/// `tsx/build.sh`, run by QuickJS against a `RuntimeHost`. The scenarios are
/// the Signal ones in `focus_ime_wbtest.mbt`.

///|
/// Each form a gate screen opens, by the order it opened, seeded from `seeds`
/// (then empty). `writes` counts the values the host forwarded.
priv struct GateForms {
  texts : Array[String]
  seeds : Array[String]
  mut writes : Int32
}

///|
/// By default the first form is the editor, seeded with `editor`.
fn GateForms::new(seeds~ : Array[String] = ["editor"]) -> GateForms {
  { texts: [], seeds, writes: 0, }
}

///|
impl @runtime_abi.FormPort for GateForms with fn pointer_kind(_, _, pointer) {
  if pointer == "/text" {
    Readable
  } else {
    Unknown
  }
}

///|
impl @runtime_abi.FormPort for GateForms with fn open_form(self, _, _, _) {
  self.texts.push(self.seeds.get(self.texts.length()).unwrap_or(""))
  self.texts.length()
}

///|
impl @runtime_abi.FormPort for GateForms with fn close_form(_, _) {
  0
}

///|
impl @runtime_abi.FormPort for GateForms with fn read_field(self, port, _) {
  self.texts[port - 1]
}

///|
impl @runtime_abi.FormPort for GateForms with fn write_field(
  self,
  port,
  _,
  value,
) {
  self.texts[port - 1] = value
  self.writes += 1
}

///|
impl @runtime_abi.FormPort for GateForms with fn write_secret(_, _, _, _) {
  ()
}

///|
impl @runtime_abi.FormPort for GateForms with fn submit_form(_, _) {
  0
}

///|
impl @runtime_abi.FormPort for GateForms with fn resolve_conflict(_, _, _) {
  0
}

///|
impl @runtime_abi.FormPort for GateForms with fn resolve_frozen(_, _, _) {
  0
}

///|
impl @runtime_abi.FormPort for GateForms with fn status(_, _) {
  @runtime_abi.FormStatus::idle()
}

///|
/// Mounts a gate screen, from the module root or this package's directory,
/// whichever the test runner started in.
fn tsx_gate(
  name : String,
  primary : UInt32,
  forms : GateForms,
) -> (@runtime_abi.RuntimeHost, @quickjs.QuickJsBundle) raise {
  let driver = @signal.SceneDriver::new(
    @signal.Graph::new(),
    viewport_w=400.0,
    viewport_h=300.0,
  )
  driver.set_primary_mod(primary)
  let host = @runtime_abi.RuntimeHost::new(
    driver,
    @runtime_abi.HostConfig::new(
      contract_version=tsx_contract_version,
      platform="macos",
    ),
    forms~,
  )
  let mut bundle = None
  for root in ["_build", "../../_build"] {
    let path = "\{root}/bench_tsx/\{name}/app.bundle.js"
    bundle = Some(@quickjs.QuickJsBundle::from_file(host, path)) catch {
      _ => continue
    }
    break
  }
  guard bundle is Some(bundle) else {
    fail("no \{name} bundle: run examples/bench_gate/tsx/build.sh")
  }
  assert_eq(host.load(bundle, bundle.row_templates_json()), 0)
  assert_eq(host.mount(), 0)
  (host, bundle)
}

///|
fn gate_text(host : @runtime_abi.RuntimeHost, key : String) -> String {
  let scene = host.driver().scene()
  scene.text_of(scene.find_by_key(tsx_key(key))).unwrap().0
}

///|
fn gate_child(
  host : @runtime_abi.RuntimeHost,
  key : String,
  index : Int32,
) -> @engine.StableId {
  let scene = host.driver().scene()
  scene.children_ids(scene.find_by_key(tsx_key(key)))[index]
}

///|
test "TSX focus-keymap: Tab enters the toolbar, Right roves and Primary+Shift+S runs once" {
  let shaper = @engine.DeterministicMetricsShaper::new()
  for primary in [@engine.mod_meta, @engine.mod_ctrl] {
    let (host, bundle) = tsx_gate("FocusKeymap", primary, GateForms::new())
    defer ignore(host.close())
    let driver = host.driver()
    let scene = driver.scene()
    assert_true(host.flush(shaper) is Frame(Staged(_), Some(Accepted)))
    let menu = scene.find_by_key(tsx_key("menu"))
    let palette = scene.find_by_key(tsx_key("palette"))
    let jump_top = scene.find_by_key(tsx_key("jump_top"))
    let tab = @signal.KeyInput::key(@engine.vk_tab)
    assert_eq(driver.push_key(tab), L4)
    assert_eq(scene.focused_id(), menu)
    assert_eq(driver.push_key(@signal.KeyInput::key(@engine.vk_right)), L2_5)
    assert_eq(scene.focused_id(), palette)
    assert_eq(driver.push_key(tab), L4)
    assert_eq(scene.focused_id(), jump_top)
    let other = if primary == @engine.mod_meta {
      @engine.mod_ctrl
    } else {
      @engine.mod_meta
    }
    let entries = bundle.js_entries()
    assert_eq(
      driver.push_key(
        @signal.KeyInput::chord(other | @engine.mod_shift, 's', key_code=1U),
      ),
      Unhandled,
    )
    assert_eq(host.dispatch_pending(), 0)
    assert_eq(bundle.js_entries(), entries)
    assert_eq(
      driver.push_key(
        @signal.KeyInput::chord(primary | @engine.mod_shift, 's', key_code=1U),
      ),
      L3,
    )
    assert_eq(host.dispatch_pending(), 1)
    assert_true(host.flush(shaper) is Frame(Staged(_), Some(Accepted)))
    assert_eq(gate_text(host, "saves"), "saves 1")
    assert_eq(scene.focused_id(), jump_top)
  }
}

///|
priv enum GateWindow {
  GateWindow
}

///|
impl @macos_host.SignalWindowPort for GateWindow with fn submit(_, _) {
  Accepted
}

///|
impl @macos_host.SignalWindowPort for GateWindow with fn sync_ime_model(
  _,
  _,
  _,
  _,
  _,
  _,
  _,
  _,
  _,
) {
  ()
}

///|
impl @macos_host.SignalWindowPort for GateWindow with fn sync_ime_geometry(
  _,
  _,
  _,
  _,
) {
  ()
}

///|
impl @macos_host.SignalWindowPort for GateWindow with fn discard_ime(_, _) {
  ()
}

///|
impl @macos_host.SignalWindowPort for GateWindow with fn write_clipboard(_, _) {
  ()
}

///|
impl @macos_host.SignalWindowPort for GateWindow with fn read_clipboard(_) {
  ""
}

///|
impl @macos_host.SignalWindowPort for GateWindow with fn ax_active(_) {
  false
}

///|
impl @macos_host.SignalWindowPort for GateWindow with fn ax_expire(_, _) {
  false
}

///|
impl @macos_host.SignalWindowPort for GateWindow with fn publish_ax(_, _, _) {
  false
}

///|
impl @macos_host.SignalWindowPort for GateWindow with fn now_ns(_) {
  0UL
}

///|
test "TSX cmd-palette-ime: composing blocks Mod+M, Chinese commits, Ctrl+N and Return run and restore focus" {
  let shaper = @engine.DeterministicMetricsShaper::new()
  let forms = GateForms::new()
  let (host, bundle) = tsx_gate("CmdPalette", @engine.mod_meta, forms)
  defer ignore(host.close())
  let driver = host.driver()
  let scene = driver.scene()
  assert_true(host.flush(shaper) is Frame(Staged(_), Some(Accepted)))
  let editor = gate_child(host, "editor", 0)
  assert_eq(driver.push_key(@signal.KeyInput::key(@engine.vk_tab)), L4)
  assert_eq(scene.focused_id(), editor)
  let editor_session = driver.ime_session()
  assert_eq(
    driver.push_key(
      @signal.KeyInput::chord(@engine.mod_meta, 'k', key_code=40U),
    ),
    L3,
  )
  assert_eq(host.dispatch_pending(), 1)
  // The palette shows: its scope takes focus into the query field.
  assert_true(host.flush(shaper) is Frame(Staged(_), Some(Accepted)))
  let query = gate_child(host, "palette", 0)
  let candidate = scene.find_by_key(tsx_key("candidate"))
  assert_eq(scene.focused_id(), query)
  assert_eq(driver.push_key(@signal.KeyInput::key(@engine.vk_tab)), L4)
  assert_eq(scene.focused_id(), candidate)
  assert_eq(driver.push_key(@signal.KeyInput::key(@engine.vk_tab)), L4)
  assert_eq(scene.focused_id(), query)
  // Discards from leaving a field during setup precede the measured session.
  ignore(host.dispatch_pending())
  ignore(host.take_platform_actions())
  let session = driver.ime_session()
  assert_true(session != editor_session)
  driver.dispatch_log().reset()
  let entries = bundle.js_entries()
  assert_true(
    driver.push_ime_marked("liebiao", session~, sel_start=0, sel_len=7, clauses=[
      { start: 0U, len: 7U, style: @engine.clause_style_selected, },
    ]),
  )
  assert_true(host.flush(shaper) is Frame(Staged(_), Some(Accepted)))
  let ime = driver.ime_model().unwrap()
  assert_eq((ime.text, ime.marked_start, ime.marked_len), ("liebiao", 0, 7))
  assert_eq(
    driver.push_key(
      @signal.KeyInput::chord(@engine.mod_meta, 'm', key_code=46U),
    ),
    L1,
  )
  // Exercise a command bound inside the trap using the actual host route.
  let mac = @macos_host.SignalMacHost::new(host, GateWindow)
  let move_down : Array[@engine.HostEvent] = [
    Key(1U, 0UL, 45U, @engine.mod_ctrl, Down, false, false, session, 0UL, "n", [
      Selector(@engine.sel_move_down),
    ]),
  ]
  mac.handle_events(move_down)
  assert_eq(scene.focused_id(), query)
  assert_eq(host.dispatch_pending(), 0)
  assert_eq(bundle.js_entries(), entries)
  assert_eq(bench_ime_dispatches(driver), 0)
  assert_false(host.take_platform_actions().iter().any(a => a is DiscardIme(_)))
  assert_eq(driver.ime_session(), session)
  assert_true(driver.push_ime_commit("列表", session~))
  assert_eq(host.dispatch_pending(), 0)
  assert_true(host.flush(shaper) is Frame(Staged(_), Some(Accepted)))
  assert_eq(forms.texts[1], "列表")
  assert_eq(driver.ime_model().unwrap().marked_len, 0)
  let keymap_hits = driver.dispatch_log().l3()
  mac.handle_events(move_down)
  assert_eq(driver.dispatch_log().l3(), keymap_hits + 1)
  assert_eq(host.dispatch_pending(), 1)
  assert_true(host.flush(shaper) is Frame(Staged(_), Some(Accepted)))
  assert_eq(gate_text(host, "status"), "active 1 ran ")
  let enter = {
    ..@signal.KeyInput::key(@engine.vk_return),
    selector: @engine.sel_insert_newline,
    ime_session: session,
  }
  assert_eq(driver.push_key(enter), L3)
  assert_eq(host.dispatch_pending(), 1)
  // The palette hides and hands focus back to the editor.
  assert_true(host.flush(shaper) is Frame(Staged(_), Some(Accepted)))
  assert_eq(gate_text(host, "status"), "active 1 ran 列表中部")
  assert_eq(scene.focused_id(), editor)
  assert_true(driver.ime_session() > session)
  assert_false(driver.push_ime_marked("stale", session~))
  assert_eq(driver.ime_model().unwrap().text, "editor")
}
