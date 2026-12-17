import assert from "node:assert/strict";
import { pathToFileURL } from "node:url";
import { connectFetchSse } from "../../platform/web_signal/js/nb_fetch_sse.mjs";
import { instantiateTsxApp } from "../../platform/web_signal/js/nb_tsx_web_host.mjs";

const SSE_HEADERS = { "content-type": "text/event-stream" };
const encoder = new TextEncoder();
const STALE = -1;
const SECRET_BOUNDARY = -4;

async function within(promise, label) {
  let timer;
  try {
    return await Promise.race([
      promise,
      new Promise((_, reject) => {
        timer = setTimeout(() => reject(new Error("Timed out: " + label)), 5_000);
      }),
    ]);
  } finally {
    clearTimeout(timer);
  }
}

function manualClock(onSet = () => {}) {
  let id = 0;
  const timers = new Map();
  return {
    timers,
    setTimeout(callback, delay) {
      timers.set(++id, { callback, delay });
      onSet(delay);
      return id;
    },
    clearTimeout(id) { timers.delete(id); },
    fire(delay) {
      const match = [...timers].find(([, timer]) => timer.delay === delay);
      assert(match, "expected active timer with delay " + delay);
      const [id, { callback }] = match;
      timers.delete(id);
      callback();
    },
  };
}

async function verifyFraming() {
  const events = [], resumes = [];
  const retrying = Promise.withResolvers();
  const heartbeatMs = 50;
  const clock = manualClock(delay => {
    if (delay !== heartbeatMs) retrying.resolve();
  });
  const bytes = encoder.encode("\ufeff: comment\r\nid: 春\r\nretry: 17\r\nretry: +99\r\n" +
    "event: changed\r\ndata:   leading\rdata: 春\n\r\n" +
    "id: ignored\0id\ndata:\n\nunknown: field\nevent: ignored\n\n" +
    "data: next\n\nid: abandoned\ndata: truncated\n");
  const response = new Response(new ReadableStream({
    start(controller) {
      // A byte per chunk fixes the boundaries independently of the HTTP stack.
      for (let offset = 0; offset < bytes.length; offset++) {
        controller.enqueue(bytes.subarray(offset, offset + 1));
      }
      controller.close();
    },
  }), { headers: SSE_HEADERS });
  const stream = connectFetchSse("http://fixture.invalid", {
    clock,
    heartbeatMs,
    backoffMs: [2],
    fetch: async (_, { headers }) => {
      resumes.push(headers.get("Last-Event-ID"));
      return resumes.length === 1 ? response : new Response(null, { status: 204 });
    },
    onEvent: event => events.push(event),
    onError: assert.fail,
  });
  try {
    await within(Promise.race([retrying.promise, stream.done]), "fragmented frame retry");
    assert.deepEqual(events, [
      { event: "changed", data: "  leading\n春", id: "春" },
      { event: "message", data: "", id: "春" },
      { event: "message", data: "next", id: "春" },
    ]);
    assert.equal(stream.lastEventId, "春");
    assert.equal(response.body.locked, false);
    assert.deepEqual([...clock.timers.values()].map(timer => timer.delay), [17]);
    clock.fire(17);
    await within(stream.done, "204 after fragmented frame retry");
    assert.deepEqual(resumes, [null, String.fromCharCode(...encoder.encode("春"))]);
    assert.equal(clock.timers.size, 0);
  } finally {
    stream.close();
    await stream.done;
  }
}

async function verifySizeLimits() {
  const limit = 1024 * 1024;
  for (const [message, frame] of [
    ["SSE line exceeds size limit", "x".repeat(limit + 1)],
    ["SSE event exceeds size limit", ("data: " + "x".repeat(limit / 2) + "\n").repeat(2) + "\n"],
  ]) {
    const clock = manualClock();
    const errors = [];
    const response = new Response(frame, { headers: SSE_HEADERS });
    const stream = connectFetchSse("http://fixture.invalid", {
      clock,
      fetch: async () => response,
      onEvent: assert.fail,
      onError(error) { errors.push(error.message); stream.close(); },
    });
    try {
      await within(stream.done, message);
      assert.deepEqual(errors, [message]);
      assert.equal(response.body.locked, false);
      assert.equal(clock.timers.size, 0);
    } finally {
      stream.close();
      await stream.done;
    }
  }
}

async function verifyTransport(loopback) {
  const hits = [], events = [], errors = [], auth = [];
  let firstResponse;
  await loopback((req, res) => {
    hits.push([req.url, req.headers.authorization, req.headers["last-event-id"]]);
    if (req.url === "/resume" && !firstResponse) {
      firstResponse = res;
      res.writeHead(200, SSE_HEADERS);
      res.write("id: committed\ndata: before reset\n\nid: partial\ndata: unfinished\n");
    } else {
      res.writeHead(req.url === "/forbidden" ? 403 : 401).end();
    }
  }, async url => {
    for (const path of ["/resume", "/forbidden"]) {
      const clock = manualClock(delay => {
        if (delay === 5) queueMicrotask(() => clock.fire(delay));
      });
      const stream = connectFetchSse(url + path, {
        token: "loopback-adversarial", clock, backoffMs: [5],
        onEvent(event) {
          events.push(event);
          firstResponse.destroy();
        },
        onAuthFailure: status => auth.push(status),
        onError: error => errors.push(error),
      });
      try {
        await within(stream.done, path + " auth termination");
        assert.equal(stream.lastEventId, path === "/resume" ? "committed" : "");
        assert.equal(clock.timers.size, 0);
      } finally {
        stream.close();
        await stream.done;
      }
    }
  });
  assert.deepEqual(hits, [
    ["/resume", "Bearer loopback-adversarial", undefined],
    ["/resume", "Bearer loopback-adversarial", "committed"],
    ["/forbidden", "Bearer loopback-adversarial", undefined],
  ]);
  assert.deepEqual(events, [{ event: "message", data: "before reset", id: "committed" }]);
  assert.equal(errors.length, 1, "the socket reset surfaced before the 401");
  assert.deepEqual(auth, [401, 403]);
}

async function verifyClose() {
  const clock = manualClock();
  const opened = Promise.withResolvers();
  const failed = Promise.withResolvers();
  let fetches = 0, cancels = 0;
  const response = new Response(new ReadableStream({
    cancel() { cancels++; },
  }), { headers: SSE_HEADERS });
  const stream = connectFetchSse("http://fixture.invalid", {
    clock, heartbeatMs: 50, backoffMs: [19],
    fetch: async () => { fetches++; return response; },
    onOpen: opened.resolve,
    onEvent: assert.fail,
    onAuthFailure: assert.fail,
    onError: failed.resolve,
  });
  try {
    await within(opened.promise, "open stalled response");
    assert.equal(response.body.locked, true);
    clock.fire(50);
    const error = await within(failed.promise, "heartbeat cancellation");
    assert.equal(error.message, "SSE heartbeat timeout");
    assert.equal(response.body.locked, false);
    assert.equal(cancels, 1);
    assert.deepEqual([...clock.timers.values()].map(timer => timer.delay), [19]);
    await Promise.all([
      Promise.resolve().then(stream.close),
      Promise.resolve().then(stream.close),
      within(stream.done, "concurrent close while backing off"),
    ]);
    assert.equal(clock.timers.size, 0);
    assert.equal(fetches, 1);
  } finally {
    stream.close();
    await stream.done;
  }

  const fetchResult = Promise.withResolvers();
  let requestSignal, lateCancels = 0;
  const lateResponse = new Response(new ReadableStream({
    cancel() { lateCancels++; },
  }), { headers: SSE_HEADERS });
  const pending = connectFetchSse("http://fixture.invalid", {
    clock,
    fetch(_, { signal }) { requestSignal = signal; return fetchResult.promise; },
    onOpen: assert.fail, onEvent: assert.fail, onAuthFailure: assert.fail, onError: assert.fail,
  });
  pending.close();
  pending.close();
  fetchResult.resolve(lateResponse);
  await within(pending.done, "fetch resolved after close");
  assert.equal(requestSignal.aborted, true);
  assert.equal(lateCancels, 1);
  assert.equal(lateResponse.body.locked, false);
  assert.equal(clock.timers.size, 0);

  const callbackError = new Error("test callback failed");
  const delivered = [];
  const throwingResponse = new Response("data: first\n\ndata: second\n\n", { headers: SSE_HEADERS });
  const throwing = connectFetchSse("http://fixture.invalid", {
    clock,
    fetch: async () => throwingResponse,
    onEvent(event) { delivered.push(event.data); throw callbackError; },
    onError: assert.fail,
    onAuthFailure: assert.fail,
  });
  try {
    await assert.rejects(within(throwing.done, "throwing callback cleanup"), error => error === callbackError);
    assert.deepEqual(delivered, ["first"]);
    assert.equal(throwingResponse.body.locked, false);
    assert.equal(clock.timers.size, 0);
  } finally {
    throwing.close();
  }
}

function verifyHandleBoundaries(session, rootScope, rootNode, mountedForm) {
  const rt = session.exports;
  const originalHandles = session.stat(6);
  const originalNodes = session.stat(7);
  for (const seed of [
    '{"audit_note":"sample"}',
    '{"metadata":[{"audit_note":"sample"}]}',
    '{"metadata":[{"audit\\u005fnote":"sample"}]}',
  ]) {
    assert.equal(rt.nb_rt_open_form("tasks_update", "rev-1", seed), SECRET_BOUNDARY);
  }
  assert.equal(rt.nb_rt_bind_field(rootScope, rootNode, mountedForm, "/audit_note", 1), SECRET_BOUNDARY);
  assert.equal(rt.nb_rt_bind_secret_field(rootScope, rootNode, mountedForm, "/title"), SECRET_BOUNDARY);
  assert.equal(session.stat(6), originalHandles);
  assert.equal(session.stat(7), originalNodes);

  const scope = rt.nb_rt_scope_child(rootScope);
  assert(scope > 0);
  const node = rt.nb_rt_create_text(scope, rootNode, 4242, 0, "old", 0);
  assert(node > 0);
  assert.equal(rt.nb_rt_scope_dispose(scope), 0);
  const newScope = rt.nb_rt_scope_child(rootScope);
  assert(newScope > 0 && newScope !== scope);
  const newNode = rt.nb_rt_create_text(newScope, rootNode, 4242, 0, "new", 0);
  assert(newNode > 0 && newNode !== node);
  assert.equal(rt.nb_rt_scope_dispose(scope), STALE);
  assert.equal(rt.nb_rt_set_text(node, "stale"), STALE);
  assert.equal(rt.nb_rt_set_text(newNode, "live"), 0);
  assert.equal(rt.nb_rt_scope_dispose(newScope), 0);

  const oldForm = rt.nb_rt_open_form("tasks_update", "rev-1", '{"title":"readable"}');
  assert(oldForm > 0);
  assert.equal(rt.nb_rt_close_form(oldForm), 0);
  const newForm = rt.nb_rt_open_form("tasks_update", "rev-2", "{}");
  assert(newForm > 0 && newForm !== oldForm);
  assert.equal(rt.nb_rt_submit_form(oldForm), STALE);
  assert.equal(rt.nb_rt_close_form(oldForm), STALE);
  assert.equal(rt.nb_rt_submit_form(newForm), 0);
  assert.equal(rt.nb_rt_close_form(newForm), 0);
  assert.equal(session.stat(6), originalHandles);
  assert.equal(session.stat(7), originalNodes);
}

async function verifySessionClose(session, nextWake) {
  const clock = manualClock();
  let callbacks = 0, cancels = 0;
  const response = new Response(new ReadableStream({
    start(controller) { controller.enqueue(encoder.encode("data: queued\n\n")); },
    cancel() { cancels++; },
  }), { headers: SSE_HEADERS });
  const stream = session.connectSse("http://fixture.invalid", {
    clock, fetch: async () => response,
    onEvent() { callbacks++; },
  });
  try {
    assert.equal(session.enqueue(() => {
      session.dispose();
      session.dispose();
      assert.equal(session.step(640, 560), STALE);
    }), true);
    // Wait for the body to be read without running a Wasm frame.
    await within(nextWake(), "TSX SSE callback queued");
    assert.equal(callbacks, 0);
    session.step(640, 560);
    await within(stream.done, "session disposal while draining");
    assert.equal(callbacks, 0);
    assert.equal(cancels, 1);
    assert.equal(response.body.locked, false);
    assert.equal(clock.timers.size, 0);
    assert.equal(session.enqueue(assert.fail), false);
    assert.throws(() => session.connectSse("http://fixture.invalid"), /session closed/);
  } finally {
    stream.close();
    await stream.done;
  }
}

async function verifyStreamCallbacks(session, nextWake) {
  const clock = manualClock();
  const callbacks = [];
  const response = new Response(new ReadableStream({
    start(controller) { controller.enqueue(encoder.encode("id: queued\ndata: event\n\n")); },
  }), { headers: SSE_HEADERS });
  const stream = session.connectSse("http://fixture.invalid", {
    clock,
    fetch: async () => response,
    onOpen: () => callbacks.push("open"),
    onEvent: event => callbacks.push(event.data),
  });
  try {
    await within(nextWake(2), "TSX open and event callbacks queued");
    assert.equal(stream.lastEventId, "queued");
    assert.deepEqual(callbacks, []);
    stream.close();
    await within(stream.done, "explicitly closed TSX stream");
    assert.equal(session.step(640, 560), 0);
    assert.deepEqual(callbacks, [], "explicit close must discard queued SSE callbacks");
    assert.equal(clock.timers.size, 0);
  } finally {
    stream.close();
    await stream.done;
  }

  const revoked = session.connectSse("http://fixture.invalid", {
    clock,
    fetch: async () => new Response(null, { status: 401 }),
    onAuthFailure: status => callbacks.push(status),
  });
  try {
    await within(revoked.done, "naturally closed TSX stream");
    assert.deepEqual(callbacks, []);
    assert.equal(session.step(640, 560), 0);
    assert.deepEqual(callbacks, [401], "natural shutdown preserves the terminal auth callback");
    assert.equal(clock.timers.size, 0);
  } finally {
    revoked.close();
    await revoked.done;
  }
}

function verifyCallbackError(session, wakeCount) {
  const error = new Error("deferred callback failed");
  let ran = 0;
  assert.equal(session.enqueue(() => { throw error; }), true);
  assert.equal(session.enqueue(() => ran++), true);
  const before = wakeCount();
  assert.throws(() => session.step(640, 560), actual => actual === error);
  assert.equal(session.stat(11), -3);
  assert.equal(ran, 0);
  assert.equal(wakeCount(), before + 1, "drain schedules the remaining job after a throw");
  assert.equal(session.step(640, 560), 0);
  assert.equal(ran, 1);
}

function verifyImportError(session, host, fault) {
  const error = new Error(fault + " failed");
  host.fault = error;
  if (fault.startsWith("shape_")) {
    session.push("font_ready");
  } else {
    const [title] = host.ax.at(-1).nodes;
    session.push("push_pointer", title.x + 2, title.y + 2, 0, 0);
    session.push("push_pointer", title.x + 2, title.y + 2, 2, 0);
  }
  assert.throws(() => session.step(640, 560), actual => actual === error);
  assert.equal(session.recoverableError, false);
  assert.equal(session.stat(0), 1, "the failed host import must not publish a frame");
}

async function verifyWasm({ bytes, templatesJson, bundle }, headlessImports) {
  const module = await WebAssembly.compile(bytes, {
    builtins: ["js-string"], importedStringConstants: "_",
  });
  const url = pathToFileURL(bundle);
  for (let cycle = 0; cycle < 100; cycle++) {
    // close() clears the generated module's component; each instance needs fresh setup.
    url.searchParams.set("adversarial", String(cycle));
    const { default: compiled } = await import(url.href);
    const host = headlessImports();
    const fault = new Map([[3, "shape_paragraph"], [4, "shape_read_metrics_u16"],
      [5, "sync_ime_model"], [6, "sync_ime_model"]]).get(cycle);
    if (fault) {
      const original = host.imports[fault];
      host.imports[fault] = (...args) => {
        if (host.fault) {
          const error = host.fault;
          host.fault = undefined;
          throw error;
        }
        return original(...args);
      };
    }
    let rootScope, rootNode, form;
    const lifecycle = [];
    const app = {
      ...compiled,
      load(abi, meta) {
        lifecycle.push("load");
        return compiled.load({
          ...abi,
          nb_rt_open_form(...args) {
            form = abi.nb_rt_open_form(...args);
            return form;
          },
        }, meta);
      },
      mount(scope, node) {
        lifecycle.push("mount");
        rootScope = scope;
        rootNode = node;
        return compiled.mount(scope, node);
      },
      dispose(scope) { lifecycle.push("dispose"); return compiled.dispose(scope); },
      close() { lifecycle.push("close"); return compiled.close(); },
    };
    let notifyWake, wakes = 0;
    const session = await instantiateTsxApp(module, {
      app, templatesJson, imports: host.imports, wake: () => { wakes++; notifyWake?.(); },
    });
    const label = "Wasm cycle " + (cycle + 1);
    try {
      assert.equal(session.mount(), 0, label);
      assert.equal(session.step(640, 560), 0, label);
      assert.equal(session.stat(0), 1, label);
      assert(form > 0 && rootScope > 0 && rootNode > 0, label);
      assert(host.shapes.size > 0, label);
      const nextWake = (count = 1) => new Promise(resolve => {
        notifyWake = () => {
          if (--count !== 0) return;
          notifyWake = undefined;
          resolve();
        };
      });
      if (cycle === 0) verifyHandleBoundaries(session, rootScope, rootNode, form);
      if (cycle === 1) await verifyStreamCallbacks(session, nextWake);
      if (cycle === 2) verifyCallbackError(session, () => wakes);
      if (cycle === 6) {
        const error = new Error("synchronous IME import failed");
        host.fault = error;
        const [title] = host.ax.at(-1).nodes;
        session.push("push_pointer", title.x + 2, title.y + 2, 0, 0);
        assert.throws(() => session.syncInput(), actual => actual === error);
        assert.equal(session.recoverableError, false);
        assert.equal(session.stat(0), 1);
      } else if (fault) verifyImportError(session, host, fault);
      if (cycle === 99) await verifySessionClose(session, nextWake);
    } finally {
      session.dispose();
      session.dispose();
    }
    assert.deepEqual(lifecycle, ["load", "mount", "dispose", "close"], label);
    assert.equal(session.stat(6), 0, label + " handles");
    assert.equal(session.stat(7), 0, label + " nodes");
    assert.equal(host.shapes.size, 0, label + " shapes");
    assert.equal(session.exports.nb_rt_set_visible(rootNode, 1), STALE, label);
  }
}

export async function verifyAdversarial({ fixture, headlessImports, loopback }) {
  await verifyFraming();
  await verifySizeLimits();
  await verifyTransport(loopback);
  await verifyClose();
  await verifyWasm(fixture, headlessImports);
  console.log("TSX_ADVERSARIAL_PASS (SSE framing, transport and cancellation, 100 Wasm cycles)");
}
