///|
/// The nine sandbox probes (Spike debt items D5-D10). Each is a bundle
/// written to defeat one piece of the glue, and each runs through the
/// production path: `QuickJsBundle` primitives against a `RuntimeHost`.

///|
const LIMIT : Int64 = 33_554_432L

///|
let probe_templates : String = "{\"version\":1,\"contract_version\":\"probe@1\",\"templates\":[]}"

///|
/// A bundle whose `dispatch` body is `dispatch_body` and whose `mount` body is
/// `mount_body`; `h` is the host object.
fn probe_source(
  dispatch_body~ : String = "return 0;",
  mount_body~ : String = "return 0;",
) -> String {
  "globalThis.__nbRowTemplatesJson = '\{probe_templates}';\n" +
  "let h;\n" +
  "globalThis.__nbApp = {\n" +
  "  load(host, meta) { h = host; return 0; },\n" +
  "  mount(scope, root) { \{mount_body} },\n" +
  "  dispatch(name, payload, gen) { \{dispatch_body} },\n" +
  "  flush() { return 0; }, drain() { return 0; },\n" +
  "  dispose() { return 0; }, close() { h = undefined; return 0; },\n" +
  "};\n"
}

///|
fn probe_host() -> @runtime_abi.RuntimeHost {
  @runtime_abi.RuntimeHost::new(
    @signal.SceneDriver::new(@signal.Graph::new()),
    @runtime_abi.HostConfig::new(contract_version="probe@1"),
  )
}

///|
/// Loads a probe bundle into a fresh host. `timeout_ms = 0` disables the
/// deadline so the out-of-memory probes reach the limit instead.
fn probe_bundle(
  src : String,
  timeout_ms~ : Int32 = @quickjs.default_timeout_ms,
) -> (@runtime_abi.RuntimeHost, @quickjs.QuickJsBundle) raise {
  let host = probe_host()
  let bundle = @quickjs.QuickJsBundle::new(host, src, timeout_ms~)
  assert_eq(host.load(bundle, bundle.row_templates_json()), @runtime_abi.OK)
  (host, bundle)
}

///|
fn dispatch(b : @quickjs.QuickJsBundle) -> Int32 {
  @runtime_abi.BundlePort::dispatch(b, "probe", "", 1)
}

///|
/// Small objects: `new Array(50e6)` is sparse and string doubling hits an
/// engine limit first.
const OOM_WALK : String = "const a = []; for (let i = 0; i < 50000000; i++) { a.push({ i, pad: '0123456789abcdef' }); } globalThis.walked = a.length;"

///|
/// D5 + D6 + D8 for one out-of-memory probe: the call fails as
/// `OutOfMemory` however the script swallowed it, the peak stays under the
/// hard limit, nothing runs afterwards, and closing frees every byte.
fn assert_contained_oom(dispatch_body : String) -> Unit raise {
  let before = @quickjs.live_bytes_total()
  let (host, bundle) = probe_bundle(probe_source(dispatch_body~), timeout_ms=0)
  assert_eq(dispatch(bundle), @runtime_abi.ERR_INVALID_ARG)
  assert_true(bundle.last_fault() is Some((OutOfMemory, _)))
  let rt = bundle.runtime()
  assert_true(rt.oom_tripped())
  assert_true(rt.peak_bytes() <= LIMIT)
  // Poisoned: later primitives fail without entering script.
  let entries = bundle.js_entries()
  assert_eq(dispatch(bundle), @runtime_abi.ERR_INVALID_ARG)
  assert_true(bundle.last_fault() is Some((Poisoned, _)))
  assert_eq(bundle.js_entries(), entries)
  assert_eq(host.close(), @runtime_abi.ERR_INVALID_ARG)
  assert_true(rt.is_disposed())
  assert_eq(@quickjs.live_bytes_total(), before)
}

///|
test "D5 probe 1: an OOM swallowed by try/catch is still reported" {
  assert_contained_oom(
    "try { \{OOM_WALK} } catch (e) { globalThis.swallowed = 1; } return 0;",
  )
}

///|
test "D5 probe 2: an OOM behind an async handler is still reported" {
  assert_contained_oom("return (async () => { \{OOM_WALK} return 0; })();")
}

///|
test "D5 probe 3: an OOM in an unawaited .then microtask is still reported" {
  assert_contained_oom(
    "Promise.resolve().then(() => { \{OOM_WALK} }); return 0;",
  )
}

///|
test "D6 probe 4: allocations past 32 MiB are refused, one big or many small" {
  let before = @quickjs.live_bytes_total()
  // One request over the limit: the host allocator, the only judge of the
  // limit, refuses it, and the runtime is poisoned however the script
  // caught it.
  let (host, bundle) = probe_bundle(
    probe_source(
      dispatch_body="try { globalThis.big = new Uint8Array(64 * 1024 * 1024); return 1; } catch (e) { return 2; }",
    ),
    timeout_ms=0,
  )
  assert_eq(dispatch(bundle), @runtime_abi.ERR_INVALID_ARG)
  guard bundle.last_fault() is Some((OutOfMemory, message)) else {
    fail("expected an out-of-memory failure")
  }
  assert_true(message.contains("out of memory"))
  assert_true(bundle.runtime().oom_tripped())
  assert_true(bundle.runtime().peak_bytes() <= LIMIT)
  assert_eq(dispatch(bundle), @runtime_abi.ERR_INVALID_ARG)
  assert_true(bundle.last_fault() is Some((Poisoned, _)))
  host.close() |> ignore
  // Many 1 MiB buffers until the allocator refuses: the peak never passes
  // the configured bytes.
  let (host, bundle) = probe_bundle(
    probe_source(
      dispatch_body="const a = []; for (;;) { a.push(new Uint8Array(1024 * 1024)); }",
    ),
    timeout_ms=0,
  )
  assert_eq(dispatch(bundle), @runtime_abi.ERR_INVALID_ARG)
  assert_true(bundle.last_fault() is Some((OutOfMemory, _)))
  assert_true(bundle.runtime().oom_tripped())
  let peak = bundle.runtime().peak_bytes()
  assert_true(peak <= LIMIT && peak > LIMIT - 2L * 1024L * 1024L)
  host.close() |> ignore
  assert_eq(@quickjs.live_bytes_total(), before)
}

///|
test "D7 probe 5: a rejection nobody handles fails the call, memory intact" {
  let (host, bundle) = probe_bundle(
    probe_source(
      dispatch_body="Promise.resolve().then(() => { throw new Error('nobody is listening'); }); return 0;",
    ),
  )
  assert_eq(dispatch(bundle), @runtime_abi.ERR_INVALID_ARG)
  assert_true(bundle.last_fault() is Some((UnhandledRejection, _)))
  assert_true(!bundle.runtime().oom_tripped())
  // Not sticky: the next call is fine.
  host.close() |> ignore
}

///|
test "D7 probe 5b: a self-requeueing microtask is cut, not run forever" {
  let (host, bundle) = probe_bundle(
    probe_source(
      dispatch_body="const spin = () => { Promise.resolve().then(spin); }; spin(); return 0;",
    ),
  )
  let t0 = @quickjs.now_ns()
  assert_eq(dispatch(bundle), @runtime_abi.OK)
  // Still queued: the next drain runs a bounded batch and returns.
  assert_true(bundle.runtime().jobs_pending())
  assert_eq(@runtime_abi.BundlePort::drain(bundle, 4), @runtime_abi.OK)
  assert_true(@quickjs.now_ns() - t0 < 500_000_000L)
  host.close() |> ignore
}

///|
test "D8 probe 6: cycles, closures and host references are all freed at close" {
  let before = @quickjs.live_bytes_total()
  for _ in 0..<20 {
    let (host, bundle) = probe_bundle(
      probe_source(
        dispatch_body="const a = { h }; a.self = a; a.f = () => a; globalThis.keep = [a, new Map([[a, a]])]; return 0;",
      ),
    )
    assert_eq(dispatch(bundle), @runtime_abi.OK)
    assert_eq(host.close(), @runtime_abi.OK)
    assert_true(bundle.runtime().is_disposed())
  }
  assert_eq(@quickjs.live_bytes_total(), before)
}

///|
test "D9 probe 7: a valueOf that never returns inside a host binding is cut" {
  let (host, bundle) = probe_bundle(
    probe_source(
      dispatch_body="if (payload === 'ok') return 0; " + VALUE_OF_LOOP,
    ),
  )
  let t0 = @quickjs.now_ns()
  assert_eq(dispatch(bundle), @runtime_abi.ERR_INVALID_ARG)
  let elapsed = @quickjs.now_ns() - t0
  assert_true(bundle.last_fault() is Some((TimedOut, _)))
  assert_true(elapsed < ms(@quickjs.default_timeout_ms + 50))
  // The binding never reached the host, and the runtime recovered.
  assert_eq(bundle.host_calls(), 0L)
  assert_eq(@runtime_abi.BundlePort::dispatch(bundle, "probe", "ok", 1), 0)
  host.close() |> ignore
}

///|
/// A host binding whose argument's `valueOf` never returns, called forever.
const VALUE_OF_LOOP : String = "const bad = { valueOf() { while (true) {} } }; while (true) { h.nb_rt_set_text(bad, 'x'); }"

///|
fn ms(n : Int32) -> Int64 {
  n.to_int64() * 1_000_000L
}

///|
test "startup budget: mount outlives the frame budget, dispatch does not" {
  // 40 ms of script: more than a frame, well inside the startup budget.
  let busy = "const end = Date.now() + 40; while (Date.now() < end) {} return 0;"
  let (host, bundle) = probe_bundle(
    probe_source(mount_body=busy, dispatch_body=busy),
  )
  assert_eq(host.mount(), @runtime_abi.OK)
  assert_eq(dispatch(bundle), @runtime_abi.ERR_INVALID_ARG)
  assert_true(bundle.last_fault() is Some((TimedOut, _)))
  host.close() |> ignore
}

///|
test "startup budget: a mount that never returns is cut at the startup budget" {
  let (host, bundle) = probe_bundle(probe_source(mount_body="while (true) {}"))
  let t0 = @quickjs.now_ns()
  assert_eq(host.mount(), @runtime_abi.ERR_INVALID_ARG)
  let elapsed = @quickjs.now_ns() - t0
  assert_true(bundle.last_fault() is Some((TimedOut, _)))
  assert_true(elapsed >= ms(@quickjs.default_startup_timeout_ms))
  assert_true(elapsed < ms(@quickjs.default_startup_timeout_ms + 50))
  // The runtime recovered.
  assert_eq(dispatch(bundle), @runtime_abi.OK)
  host.close() |> ignore
}

///|
test "startup budget: a valueOf that never returns in mount is cut at the frame budget" {
  let (host, bundle) = probe_bundle(probe_source(mount_body=VALUE_OF_LOOP))
  let t0 = @quickjs.now_ns()
  assert_eq(host.mount(), @runtime_abi.ERR_INVALID_ARG)
  let elapsed = @quickjs.now_ns() - t0
  assert_true(bundle.last_fault() is Some((TimedOut, _)))
  assert_true(elapsed < ms(@quickjs.default_timeout_ms + 50))
  assert_eq(bundle.host_calls(), 0L)
  assert_eq(dispatch(bundle), @runtime_abi.OK)
  host.close() |> ignore
}

///|
test "D10 probe 8: a thrown object's toString is never invoked" {
  let before = @quickjs.live_bytes_total()
  let (host, bundle) = probe_bundle(
    probe_source(
      dispatch_body="throw { toString() { globalThis.escaped = new Uint8Array(256 * 1024 * 1024); return 'boom'; } };",
    ),
  )
  assert_eq(dispatch(bundle), @runtime_abi.ERR_INVALID_ARG)
  guard bundle.last_fault() is Some((Threw, message)) else {
    fail("expected a Threw fault")
  }
  assert_true(message.contains("toString not invoked"))
  assert_true(!bundle.runtime().oom_tripped())
  assert_true(bundle.runtime().peak_bytes() <= LIMIT)
  host.close() |> ignore
  assert_eq(@quickjs.live_bytes_total(), before)
}

///|
test "D10 probe 9: an Error whose message getter allocates stays inside the limit" {
  let before = @quickjs.live_bytes_total()
  let (host, bundle) = probe_bundle(
    probe_source(
      dispatch_body="class Boom extends Error { get message() { globalThis.escaped = new Uint8Array(256 * 1024 * 1024); return 'boom'; } } throw new Boom();",
    ),
  )
  assert_eq(dispatch(bundle), @runtime_abi.ERR_INVALID_ARG)
  // The getter runs while the error is formatted. Its allocation is refused
  // inside the sandbox by the allocator, which poisons the runtime.
  assert_true(bundle.last_fault() is Some((OutOfMemory, _)))
  assert_true(bundle.runtime().oom_tripped())
  assert_true(bundle.runtime().peak_bytes() <= LIMIT)
  host.close() |> ignore
  assert_eq(@quickjs.live_bytes_total(), before)
}

///|
test "QuickJS string slots reject non-strings without invoking conversion or the host" {
  let (host, bundle) = probe_bundle(
    probe_source(
      dispatch_body=(
        #|let coerced = false;
        #|const object = { toString() { coerced = true; return 'text'; } };
        #|for (const value of [object, new String('text'), 123, null, undefined, Symbol('text')]) {
        #|  if (h.nb_rt_set_text(0, value) !== -3) return 1;
        #|}
        #|return coerced ? 2 : 0;
      ),
    ),
  )
  defer host.close() |> ignore
  assert_eq(dispatch(bundle), @runtime_abi.OK)
  assert_eq(bundle.host_calls(), 0L)
}

///|
test "QuickJS recovers after a thrown Symbol or an ordinary Proxy" {
  let (host, bundle) = probe_bundle(
    probe_source(
      dispatch_body=(
        #|if (name === 'symbol') throw Symbol('diagnostic');
        #|if (name === 'proxy') {
        #|  globalThis.proxyTrap = 'untouched';
        #|  throw new Proxy({}, { get() { globalThis.proxyTrap = 'called'; } });
        #|}
        #|return 0;
      ),
    ),
  )
  defer host.close() |> ignore
  for name in ["symbol", "proxy"] {
    assert_eq(
      @runtime_abi.BundlePort::dispatch(bundle, name, "", 1),
      @runtime_abi.ERR_INVALID_ARG,
    )
    assert_true(bundle.last_fault() is Some((Threw, _)))
    assert_eq(dispatch(bundle), @runtime_abi.OK)
  }
  assert_eq(bundle.runtime().global_string("proxyTrap"), "untouched")
}

///|
test "QuickJS rejects a dispatch payload larger than its runtime budget before entry" {
  let host = probe_host()
  let before = @quickjs.live_bytes_total()
  let bundle = @quickjs.QuickJsBundle::new(
    host,
    probe_source(),
    mem_limit_bytes=1024 * 1024,
    timeout_ms=0,
  )
  defer @runtime_abi.BundlePort::close(bundle) |> ignore
  assert_eq(host.load(bundle, bundle.row_templates_json()), @runtime_abi.OK)
  let entries = bundle.js_entries()
  let payload = "x".repeat(2 * 1024 * 1024)
  assert_eq(
    @runtime_abi.BundlePort::dispatch(bundle, "probe", payload, 1),
    @runtime_abi.ERR_INVALID_ARG,
  )
  assert_true(bundle.last_fault() is Some((OutOfMemory, _)))
  assert_eq(bundle.js_entries(), entries)
  let rt = bundle.runtime()
  // A refused argument is an out-of-memory like any other: sticky.
  assert_true(rt.oom_tripped())
  assert_eq(dispatch(bundle), @runtime_abi.ERR_INVALID_ARG)
  assert_true(bundle.last_fault() is Some((Poisoned, _)))
  assert_eq(bundle.js_entries(), entries)
  assert_true(rt.peak_bytes() <= 1_048_576L)
  host.close() |> ignore
  assert_true(rt.is_disposed())
  assert_eq(rt.live_bytes(), 0L)
  assert_eq(@quickjs.live_bytes_total(), before)
}

///|
test "QuickJS close rejects later bundle calls without entering JS" {
  let before = @quickjs.live_bytes_total()
  let (host, bundle) = probe_bundle(probe_source())
  let rt = bundle.runtime()
  assert_eq(host.close(), @runtime_abi.OK)
  assert_true(bundle.is_closed() && rt.is_disposed())
  let entries = bundle.js_entries()
  let calls = bundle.host_calls()
  let codes = [
    @runtime_abi.BundlePort::load(bundle, ""),
    @runtime_abi.BundlePort::mount(bundle, 1, 2),
    dispatch(bundle),
    @runtime_abi.BundlePort::flush(bundle),
    @runtime_abi.BundlePort::drain(bundle, 0),
    @runtime_abi.BundlePort::dispose(bundle, 1),
  ]
  for code in codes {
    assert_eq(code, @runtime_abi.ERR_STALE_HANDLE)
  }
  assert_eq(@runtime_abi.BundlePort::close(bundle), @runtime_abi.OK)
  assert_eq(bundle.js_entries(), entries)
  assert_eq(bundle.host_calls(), calls)
  assert_eq(rt.live_bytes(), 0L)
  assert_eq(@quickjs.live_bytes_total(), before)
}

///|
test "QuickJS drain enters once for queued work and skips idle drains" {
  let (host, bundle) = probe_bundle(
    probe_source(
      dispatch_body=(
        #|let remaining = 10001;
        #|const tick = () => {
        #|  if (--remaining > 0) Promise.resolve().then(tick);
        #|  else globalThis.drainFinished = 'yes';
        #|};
        #|Promise.resolve().then(tick);
        #|return 0;
      ),
    ),
    timeout_ms=0,
  )
  defer host.close() |> ignore
  let rt = bundle.runtime()
  let entries = bundle.js_entries()
  assert_false(rt.jobs_pending())
  assert_eq(@runtime_abi.BundlePort::drain(bundle, 0), @runtime_abi.OK)
  assert_eq(bundle.js_entries(), entries)
  assert_eq(dispatch(bundle), @runtime_abi.OK)
  assert_true(rt.jobs_pending())
  assert_eq(bundle.js_entries(), entries + 1L)
  assert_eq(@runtime_abi.BundlePort::drain(bundle, 0), @runtime_abi.OK)
  assert_false(rt.jobs_pending())
  assert_eq(bundle.js_entries(), entries + 2L)
  assert_eq(@runtime_abi.BundlePort::drain(bundle, 0), @runtime_abi.OK)
  assert_eq(bundle.js_entries(), entries + 2L)
  assert_eq(rt.global_string("drainFinished"), "yes")
}
