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
/// The styles the TSX screens name by `styleId`, matching the Elm views.
fn tsx_styles() -> Array[(Int32, @runtime_abi.StyleSpec)] {
  let text = @engine.TextStyle::default()
  [
    (
      1,
      {
        layout: {
          ..@engine.LayoutStyle::default()
          .with_w(Pt(viewport_w))
          .with_h(Pt(viewport_h)),
          direction: Column,
          overflow: Clip,
        },
        paint: None,
        text,
      },
    ),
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
  ]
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
  let driver = @signal.SceneDriver::new(
    @signal.Graph::new(),
    viewport_w~,
    viewport_h~,
  )
  let host = @runtime_abi.RuntimeHost::new(
    driver,
    @runtime_abi.HostConfig::new(
      contract_version=tsx_contract_version,
      platform="macos",
    ),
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
      viewport_w~,
      viewport_h~,
      scale~,
      clear_color~,
    )
    is Frame(_, Some(Accepted)) else {
    fail("TSX \{path}: the mounted frame was not accepted")
  }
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
  }
  let counts : TsxCounts = { handler_calls: [], js_entries: [], route_ns: [], }
  let fixture : BenchFixture = {
    scene,
    step: (input, _) => {
      let entries = bundle.js_entries()
      let start = @macos_host.host_now_ns()
      write(input)
      let handled = host.dispatch_pending()
      counts.route_ns.push(elapsed_ns(start, @macos_host.host_now_ns()))
      ignore(host.drain(4))
      let outcome = host.flush(
        shaper,
        submit=packet => submit(packet, []),
        viewport_w~,
        viewport_h~,
        scale~,
        clear_color~,
      )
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
  }
  (fixture, counts)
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
      "input write (W8: host key F1 routed to the root Keymap), dispatch_pending, drain, flush: begin_frame, submit, on_submit_result",
    ),
  }
}
