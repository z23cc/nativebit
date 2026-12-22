///|
test "QuickJS refuses a host call from inside another call's argument conversion" {
  let before = @quickjs.live_bytes_total()
  // The outer `bind_field` has converted its string slot when the last
  // argument's `valueOf` calls the host again. The inner call is refused
  // with QuickJS-NG's uncatchable InternalError, so neither call reaches the
  // host and the entry fails however the script tries to catch it.
  let (host, bundle) = probe_bundle(
    probe_source(
      mount_body="const big = 'p'.repeat(4096); try { h.nb_rt_bind_field(1, 1, 1, big, { valueOf() { try { h.nb_rt_create_text(1, 1, 7, 0, 'q'.repeat(4096), 0); } catch (e) { return 1; } return 1; } }); } catch (e) { return 0; } return 8;",
    ),
  )
  assert_eq(host.mount(), @runtime_abi.ERR_INVALID_ARG)
  guard bundle.last_fault() is Some((Threw, message)) else {
    fail("expected the entry to fail")
  }
  assert_true(message.contains("host binding unavailable"))
  assert_eq(bundle.host_calls(), 0L)
  // Every converted string was released.
  let rt = bundle.runtime()
  host.close() |> ignore
  assert_eq(rt.live_bytes(), 0L)
  assert_eq(@quickjs.live_bytes_total(), before)
}

///|
test "QuickJS Int32 slots take exact integers only" {
  let (host, bundle) = probe_bundle(
    probe_source(
      mount_body="const r = [h.nb_rt_set_visible(4294967297, 1), h.nb_rt_set_visible(NaN, 1), h.nb_rt_set_visible(undefined, 1), h.nb_rt_set_visible(1.5, 1), h.nb_rt_set_visible(1, 2147483648), h.nb_rt_set_visible(Infinity, 1)]; return r.every(x => x === -3) ? 0 : 1;",
      dispatch_body="h.nb_rt_set_visible(-0, 1); return 0;",
    ),
  )
  defer host.close() |> ignore
  assert_eq(host.mount(), @runtime_abi.OK)
  // None of them reached the host: no wrap-around to a live handle, no
  // NaN read as handle 0.
  assert_eq(bundle.host_calls(), 0L)
  assert_eq(dispatch(bundle), @runtime_abi.OK)
  assert_eq(bundle.host_calls(), 1L)
}

///|
test "QuickJS: handling an earlier entry's rejection does not hide a new one" {
  let (host, bundle) = probe_bundle(
    probe_source(
      dispatch_body="globalThis.n = (globalThis.n || 0) + 1; if (globalThis.n === 1) { globalThis.old = Promise.reject(new Error('old')); return 0; } if (globalThis.n === 2) { Promise.reject(new Error('fresh')); globalThis.old.catch(() => {}); return 0; } return 0;",
    ),
  )
  defer host.close() |> ignore
  assert_eq(dispatch(bundle), @runtime_abi.ERR_INVALID_ARG)
  assert_true(bundle.last_fault() is Some((UnhandledRejection, _)))
  // The late handler belongs to the first entry's promise: the fresh one is
  // still unhandled.
  assert_eq(dispatch(bundle), @runtime_abi.ERR_INVALID_ARG)
  assert_true(bundle.last_fault() is Some((UnhandledRejection, _)))
  // Nothing is carried over.
  assert_eq(dispatch(bundle), @runtime_abi.OK)
}

///|
test "QuickJS flush stays dirty when microtasks ran after it returned" {
  let src = "globalThis.__nbRowTemplatesJson = '\{probe_templates}';\n" +
    "globalThis.__nbApp = {\n" +
    "  load() { return 0; }, mount() { return 0; }, dispatch() { return 0; },\n" +
    "  flush() { globalThis.f = (globalThis.f || 0) + 1; if (globalThis.f === 1) { Promise.resolve().then(() => { globalThis.late = 1; }); } return 0; },\n" +
    "  drain() { return 0; }, dispose() { return 0; }, close() { return 0; },\n" +
    "};\n"
  let (host, bundle) = probe_bundle(src)
  defer host.close() |> ignore
  assert_eq(dispatch(bundle), @runtime_abi.OK)
  let entries = bundle.js_entries()
  for _ in 0..<3 {
    assert_eq(@runtime_abi.BundlePort::flush(bundle), @runtime_abi.OK)
  }
  // The first flush queued a job that ran after it returned; the second
  // flush picks up what it wrote; the third has nothing to do.
  assert_eq(bundle.js_entries(), entries + 2L)
}
