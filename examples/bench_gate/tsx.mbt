///|
/// The TSX implementation: the workload's screen from `tsx/<workload>.tsx`,
/// compiled by `tsx/build.sh`, run by QuickJS-NG against a
/// `runtime_abi.RuntimeHost` on the same `SceneDriver` as the Signal version.

///|
/// What script did in each step, in step order (warmup included).
priv struct TsxCounts {
  /// Application handler calls: the actions `dispatch_pending` dispatched.
  handler_calls : Array[Int32]
  /// QuickJS entries, dispatch and flush alike.
  js_entries : Array[Int64]
  /// From the write to `dispatch_pending` returning: W8's key routing and
  /// handler. Disclosed apart; it is inside the timed interval.
  route_ns : Array[UInt64]
}

///|
let tsx_contract_version : String = "bench@0.1.0"

///|
/// The styles the TSX screens name by `styleId`, matching the Elm views. The
/// mount root (full viewport, a column) is each screen's root box.
fn tsx_styles() -> Array[(Int32, @runtime_abi.StyleSpec)] {
  let text = @engine.TextStyle::default()
  let styles : Array[(Int32, @runtime_abi.StyleSpec)] = [
    (
      2,
      {
        layout: {
          ..@engine.LayoutStyle::default().with_h(Pt(cell_height)),
          direction: Row,
        },
        paint: None,
        text,
      },
    ),
    (
      3,
      {
        layout: @engine.LayoutStyle::default()
        .with_w(Pt(cell_width))
        .with_h(Pt(cell_height)),
        paint: None,
        text: { ..text, font_size_pt: 8.0, wrap: false, },
      },
    ),
    (
      4,
      {
        layout: @engine.LayoutStyle::default(),
        paint: None,
        text: { ..text, font_size_pt: 12.0, wrap: false, },
      },
    ),
    tsx_field_box_style(W3, 6),
    tsx_field_box_style(W5, 7),
    tsx_field_box_style(W6, 8),
    tsx_field_text_style(true, 9),
    tsx_field_text_style(false, 10),
    (
      11,
      {
        layout: {
          ..@engine.LayoutStyle::default().with_w(Pt(@workloads.FieldWidth)),
          direction: Column,
        },
        paint: None,
        text,
      },
    ),
  ]
  // One style per log label, so the host can find each label it writes.
  for index in 0..<=@workloads.W3AppendCount {
    styles.push(
      (
        tsx_log_label_style + index,
        {
          layout: @engine.LayoutStyle::default().with_h(
            Pt(@workloads.LogRowHeight),
          ),
          paint: None,
          text: { ..text, font_size_pt: @workloads.LogSize, wrap: false, },
        },
      ),
    )
  }
  styles
}

///|
/// The first of W3's log label styles, one per label.
let tsx_log_label_style : Int32 = 12

///|
/// An editor's wrapper box: `text_input`'s outer box in the Elm view.
fn tsx_field_box_style(
  workload : Workload,
  id : Int32,
) -> (Int32, @runtime_abi.StyleSpec) {
  let multiline = !(workload is W5)
  let width = if workload is W5 {
    @workloads.W5Width
  } else {
    @workloads.FieldWidth
  }
  (
    id,
    {
      layout: {
        ..@engine.LayoutStyle::default()
        .with_w(Pt(width))
        .with_h(Pt(workload.field_height())),
        direction: if multiline {
          Column
        } else {
          Row
        },
        align_items: if multiline {
          Stretch
        } else {
          Center
        },
        overflow: Clip,
      },
      paint: None,
      text: @engine.TextStyle::default(),
    },
  )
}

///|
/// An editor's managed text node: `text_input`'s inner text in the Elm view.
fn tsx_field_text_style(
  multiline : Bool,
  id : Int32,
) -> (Int32, @runtime_abi.StyleSpec) {
  (
    id,
    {
      layout: { ..@engine.LayoutStyle::default(), flex_shrink: 0.0, },
      paint: None,
      text: {
        font_size_pt: @workloads.InputSize,
        color: field_color,
        wrap: multiline,
      },
    },
  )
}

///|
/// The editor screens' form backend: one readable `/text` field holding the
/// workload's seed, then whatever the field writes back.
priv struct BenchForms {
  mut text : String
}

///|
impl @runtime_abi.FormPort for BenchForms with fn pointer_kind(_, _, pointer) {
  if pointer == "/text" {
    Readable
  } else {
    Unknown
  }
}

///|
impl @runtime_abi.FormPort for BenchForms with fn open_form(_, _, _, _) {
  1
}

///|
impl @runtime_abi.FormPort for BenchForms with fn close_form(_, _) {
  0
}

///|
impl @runtime_abi.FormPort for BenchForms with fn read_field(self, _, _) {
  self.text
}

///|
impl @runtime_abi.FormPort for BenchForms with fn write_field(self, _, _, value) {
  self.text = value
}

///|
impl @runtime_abi.FormPort for BenchForms with fn write_secret(_, _, _, _) {
  ()
}

///|
impl @runtime_abi.FormPort for BenchForms with fn submit_form(_, _) {
  0
}

///|
impl @runtime_abi.FormPort for BenchForms with fn resolve_conflict(_, _, _) {
  0
}

///|
impl @runtime_abi.FormPort for BenchForms with fn resolve_frozen(_, _, _) {
  0
}

///|
impl @runtime_abi.FormPort for BenchForms with fn status(_, _) {
  @runtime_abi.FormStatus::idle()
}

///|
/// The scene key the TSX runtime gives a node with `key={text}`: the
/// runtime's `keyPair` hash, packed as `RuntimeHost` packs it.
fn tsx_key(text : String) -> UInt64 {
  let mut lo = 0x811C9DC5U
  let mut hi = 5381U
  for i in 0..<text.length() {
    let c = text.code_unit_at(i).to_int().reinterpret_as_uint()
    lo = (lo ^ c) * 16777619U
    hi = (hi * 33U) ^ c
  }
  if hi == 0U {
    hi = 1U
  }
  (hi.to_uint64() << 32) | lo.to_uint64()
}

///|
fn[T : @engine.TextLayoutPort] tsx_fixture(
  workload : Workload,
  name : String,
  shaper : T,
  submit : (FixedArray[Byte], FixedArray[Byte]) -> @engine.SubmitResult,
  bundle_root~ : String = "_build/bench_tsx",
) -> (BenchFixture, TsxCounts) raise {
  let (width, height) = workload.viewport()
  let driver = @signal.SceneDriver::new(
    @signal.Graph::new(),
    viewport_w=width,
    viewport_h=height,
  )
  let forms = BenchForms::{
    text: if workload is (W3 | W5 | W6) {
      workload.field_seed()
    } else {
      ""
    },
  }
  let host = @runtime_abi.RuntimeHost::new(
    driver,
    @runtime_abi.HostConfig::new(
      contract_version=tsx_contract_version,
      platform="macos",
    ),
    forms~,
  )
  for style in tsx_styles() {
    ignore(host.register_style(style.0, style.1))
  }
  let path = "\{bundle_root}/\{name}/app.bundle.js"
  let bundle = @quickjs.QuickJsBundle::from_file(host, path) catch {
    @quickjs.JsError(_, message) =>
      fail(
        "TSX bundle \{path} (run examples/bench_gate/tsx/build.sh): \{message}",
      )
  }
  let rc = host.load(bundle, bundle.row_templates_json())
  guard rc == @runtime_abi.OK else { fail("TSX load \{path}: \{rc}") }
  let rc = host.mount()
  guard rc == @runtime_abi.OK else {
    let message = match bundle.last_fault() {
      Some((_, message)) => message
      None => ""
    }
    fail("TSX mount \{path}: \{rc} \{message}")
  }
  let scene = driver.scene()
  // Keys route only against an accepted frame (and its keymap): settle the
  // mounted frame before the first input, or W8's first write is dropped.
  guard host.flush(
      shaper,
      submit=packet => submit(packet, []),
      viewport_w=width,
      viewport_h=height,
      scale~,
      clear_color~,
    )
    is Frame(_, Some(Accepted)) else {
    fail("TSX \{path}: the mounted frame was not accepted")
  }
  let mut overlay : () -> Unit = () => ()
  let write : (BenchInput) -> Unit = match workload {
    W2 => {
      // Rows are the host's data, never script's.
      guard host.vlist_handle_by_template("bench_rows") is Some(list) &&
        host.nb_rt_vlist_set_synthetic_count(list, list_rows) == @runtime_abi.OK else {
        fail("TSX W2 has no bench_rows list")
      }
      let list = scene.find_by_key(tsx_key("bench/list"))
      guard list.is_present() else { fail("TSX W2 list key not found") }
      input => {
        if input is Scroll(y) {
          ignore(scene.apply_scroll_request(list, 0.0, y))
        }
      }
    }
    // The root Keymap binds F1 to `write`; nothing has focus, so the key
    // reaches it.
    W8 =>
      input => {
        if input is ChangeCell(_) {
          ignore(driver.push_key(@signal.KeyInput::key(@engine.vk_f1)))
        }
      }
    W3 | W5 | W6 => {
      let edit = tsx_editor(host, workload, shaper)
      overlay = edit.overlay
      edit.write
    }
  }
  let counts : TsxCounts = { handler_calls: [], js_entries: [], route_ns: [], }
  let mut discard = 0
  let fixture : BenchFixture = {
    scene,
    step: (input, _) => {
      let entries = bundle.js_entries()
      let start = @macos_host.host_now_ns()
      write(input)
      let handled = host.dispatch_pending()
      counts.route_ns.push(elapsed_ns(start, @macos_host.host_now_ns()))
      ignore(host.drain(4))
      overlay()
      let outcome = host.flush(
        shaper,
        submit=packet => submit(packet, []),
        viewport_w=width,
        viewport_h=height,
        scale~,
        clear_color~,
      )
      for action in host.take_platform_actions() {
        if action is DiscardIme(_) {
          discard += 1
        }
      }
      counts.handler_calls.push(handled)
      counts.js_entries.push(bundle.js_entries() - entries)
      match outcome {
        Frame(_, result) => result
        Refused(_) => None
      }
    },
    dispose: () => {
      scene.release_all_shapes(shaper)
      ignore(host.close())
    },
    ime: () => {
      guard workload is W6 else { None }
      // A discard the last frame emitted is still in the driver's outbox:
      // `dispatch_pending` hands it over (no script runs on W6).
      ignore(host.dispatch_pending())
      for action in host.take_platform_actions() {
        if action is DiscardIme(_) {
          discard += 1
        }
      }
      let preserved = match driver.ime_model() {
        Some(m) =>
          m.marked_len > 0 &&
          m.text[m.marked_start:m.marked_start + m.marked_len] ==
          @workloads.W6Marked
        None => false
      }
      Some({
        discard,
        preserved,
        dispatches: Some(bench_ime_dispatches(driver)),
      })
    },
  }
  (fixture, counts)
}

///|
priv struct TsxEditor {
  write : (BenchInput) -> Unit
  overlay : () -> Unit
}

///|
/// W3, W5 and W6: the screen's managed field, and for W3 the log labels and
/// for W6 the list, all written by the host, never by script.
fn[T : @engine.TextLayoutPort] tsx_editor(
  host : @runtime_abi.RuntimeHost,
  workload : Workload,
  shaper : T,
) -> TsxEditor raise {
  let driver = host.driver()
  let scene = driver.scene()
  let (width, height) = workload.viewport()
  let wrapper = scene.find_by_key(tsx_key("bench/editor"))
  guard wrapper.is_present() && scene.children_ids(wrapper) is [field, ..] else {
    fail("TSX editor screen has no bench/editor field")
  }
  ignore(scene.set_text_target(wrapper, field))
  let labels = if workload is W3 {
    Array::makei(@workloads.W3AppendCount + 1, index => {
      host.text_handle_by_style(tsx_log_label_style + index).unwrap_or(0)
    })
  } else {
    []
  }
  guard !labels.contains(0) else { fail("TSX W3 has no log labels") }
  let list = if workload is W6 {
    guard host.vlist_handle_by_template("bench_rows") is Some(list) &&
      host.nb_rt_vlist_set_synthetic_count(list, list_rows) == @runtime_abi.OK else {
      fail("TSX W6 has no bench_rows list")
    }
    let list = scene.find_by_key(tsx_key("bench/list"))
    guard list.is_present() else { fail("TSX W6 list key not found") }
    Some(list)
  } else {
    None
  }
  let set_label = (index : Int32, text : String) => {
    ignore(host.nb_rt_set_text(labels[index], text))
  }
  {
    write: input => {
      match input {
        FocusField =>
          ignore(driver.push_key(@signal.KeyInput::key(@engine.vk_tab)))
        Burst(frame) => {
          let ch = @workloads.w3_input(
            frame,
            (seq, chunk) => {
              set_label(
                (seq - 1UL).to_int() % @workloads.W3AppendCount,
                chunk.strip_suffix("\n").unwrap().to_owned(),
              )
            },
            (_, diagnostic) => set_label(@workloads.W3AppendCount, diagnostic),
          )
          ignore(driver.push_key(@signal.KeyInput::text(ch)))
        }
        TypeChar(_, ch) => ignore(driver.push_key(@signal.KeyInput::text(ch)))
        Compose => {
          ignore(
            driver.push_ime_marked(
              @workloads.W6Marked,
              session=driver.ime_session(),
              sel_start=@workloads.W6MarkedSelection,
            ),
          )
          driver.dispatch_log().reset()
        }
        Scroll(offset) =>
          if list is Some(list) {
            ignore(scene.apply_scroll_request(list, 0.0, offset))
          }
        _ => ()
      }
    },
    // The caret and composition overlay, as the Signal version draws it. The
    // host owns the field's buffer, so its state is read back through the
    // driver's IME model.
    overlay: () => {
      guard scene.focused_id() == field && driver.ime_model() is Some(m) else {
        return
      }
      ignore(driver.graph().flush())
      if scene.needs_layout() {
        scene.layout(width, height, shaper)
        scene.clear_dirty(@engine.dirty_layout)
      }
      scene.clear_all_text_overlays()
      let state : @engine.TextEditState = {
        ..@engine.TextEditState::new(text=m.text),
        anchor: m.sel_start,
        focus: m.sel_start + m.sel_len,
        marked_start: m.marked_start,
        marked_len: m.marked_len,
      }
      ignore(
        scene.apply_text_edit_overlay(
          wrapper,
          state,
          @engine.TextOverlayStyle::default(),
          true,
          false,
          width,
          height,
          shaper,
        ),
      )
    },
  }
}

///|
/// The TSX-only BENCH_JSON fields, over the sampled steps.
fn tsx_report(counts : TsxCounts, frames : Int32) -> Map[String, Json] {
  let sampled = counts.handler_calls.length() - frames
  let handler_calls = counts.handler_calls[sampled:].to_owned()
  let js_entries = counts.js_entries[sampled:].to_owned()
  let route = counts.route_ns[sampled:].to_owned()
  route.sort()
  {
    "app_handler_calls": Json::array(
      handler_calls.map(n => Json::number(n.to_double())),
    ),
    "js_entries": Json::array(js_entries.map(n => Json::number(n.to_double()))),
    "write_route_p50_ms": Json::number(percentile_ms(route, 50)),
    "write_route_p95_ms": Json::number(percentile_ms(route, 95)),
    "timed_interval": Json::string(
      "host input (W2/W6 scroll, W3/W5 keys and W3 label text, W6 composition, W8 key F1 routed to the root Keymap), dispatch_pending, drain, the W3/W5/W6 caret overlay, then flush: bundle flush, begin_frame, submit, on_submit_result",
    ),
    "tsx_notes": Json::string(
      "Setup flushes and submits the mounted frame before warmup: keys route only against an accepted frame. bench_gate is the one manifest outside js_runtime/ that links libnb_qjs.a (ARCHIVE_LINKERS in scripts/check_js_runtime_isolation.py). The editor caret overlay is drawn by the host as in the Signal version, from the driver's IME model.",
    ),
  }
}
