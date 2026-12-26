import assert from "node:assert/strict";
import { execFileSync } from "node:child_process";
import { once } from "node:events";
import { access, copyFile, mkdir, mkdtemp, readFile, rm, writeFile } from "node:fs/promises";
import { createServer } from "node:http";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { setTimeout as delay } from "node:timers/promises";
import { fileURLToPath, pathToFileURL } from "node:url";
import { verifyAdversarial } from "../../../examples/web_tsx_smoke/adversarial.mjs";
import { withChromePage } from "../../../scripts/chrome_page.mjs";
import { connectFetchSse } from "./nb_fetch_sse.mjs";
import { instantiateTsxApp } from "./nb_tsx_web_host.mjs";
import { decodeAx, decodeFrame, packBytesU16, unpackU16Bytes } from "../../web/js/nb_wire.mjs";

const root = fileURLToPath(new URL("../../../", import.meta.url));
const example = "examples/web_tsx_smoke";
const compiler = "tools/nb-tsx";

export async function build(dir, source = null) {
  for (const name of ["nb_fetch_sse", "nb_tsx_web_host", "test_tsx_web_host"]) {
    await assert.rejects(access(join(root, "platform/web/js", name + ".mjs")), { code: "ENOENT" });
  }
  await mkdir(join(dir, "dist"));
  await Promise.all([
    source === null ? copyFile(join(root, example, "App.tsx"), join(dir, "App.tsx")) :
      writeFile(join(dir, "App.tsx"), source),
    copyFile(join(root, compiler, "runtime.d.ts"), join(dir, "runtime.d.ts")),
    copyFile(join(root, compiler, "fixtures/taskdesk.contract.ts"), join(dir, "contract.ts")),
    writeFile(join(dir, "augment.ts"), `import type { Operations as Generated } from "./contract";
declare module "@nativebit/tsx" { interface Operations extends Generated {} }`),
    writeFile(join(dir, "tsconfig.json"), JSON.stringify({
      compilerOptions: {
        strict: true, exactOptionalPropertyTypes: true, noEmit: true, types: [],
        lib: ["ES2023"], target: "ES2023", module: "ESNext", moduleResolution: "bundler",
        jsx: "react-jsx", jsxImportSource: "@nativebit/tsx",
      },
      include: ["*.ts", "*.tsx"],
    })),
    writeFile(join(dir, "dist/package.json"), '{"type":"module"}'),
  ]);
  execFileSync("bun", ["run", compiler + "/cli.ts", join(dir, "App.tsx"),
    "-p", join(dir, "tsconfig.json"), "--out-dir", join(dir, "dist"),
    "--ir", compiler + "/fixtures/taskdesk.ir.json"], { cwd: root, stdio: "inherit" });
  execFileSync("moon", ["build", "--target", "wasm-gc", "--release", "--strip", example],
    { cwd: root, stdio: "inherit" });
  return {
    bytes: await readFile(join(root, "_build/wasm-gc/release/build/z23cc/nativebit_examples/web_tsx_smoke", "web_tsx_smoke.wasm")),
    templatesJson: await readFile(join(dir, "dist/row_templates.ir.json"), "utf8"),
    bundle: join(dir, "dist/app.bundle.js"),
  };
}

function headlessImports() {
  const shapes = new Map(), presented = [], ax = [], ime = [], discarded = [], copied = [];
  const staged = new Map();
  let id = 0, submit = 0;
  function shape(text, size) {
    const width = text.length * size / 2;
    const bytes = new Uint8Array(60);
    const view = new DataView(bytes.buffer);
    view.setFloat32(0, width, true);
    view.setFloat32(4, size, true);
    view.setUint32(8, 1, true);
    view.setUint32(16, text.length, true);
    const sizeMetrics = [width, size * 0.8, size * 0.2, 0, size * 0.8, 0, -size * 0.8, width, size * 0.2];
    sizeMetrics.forEach((n, i) => view.setFloat32(20 + i * 4, n, true));
    shapes.set(++id, { text, metrics: packBytesU16(bytes), unit: size / 2 });
    return id;
  }
  const host = {
    shapes, presented, ax, ime, discarded, copied,
    // Runs while the window has a frame.
    during: undefined,
    set submit(value) { submit = value; },
    imports: {
      shape_paragraph: shape, shape_styled: shape,
      shape_line_spans_u16: () => "",
      shape_read_metrics_u16: id => shapes.get(id).metrics,
      shape_caret_x: (id, _, offset) => shapes.get(id).unit * offset,
      shape_utf16_for_x: (id, _, x) => Math.round(x / shapes.get(id).unit),
      shape_glyph_utf16_for_x: (id, _, x) => Math.floor(x / shapes.get(id).unit),
      release_shape: id => shapes.delete(id),
      sync_ime_model: (...args) => ime.push(args),
      sync_ime_geometry() {},
      discard_ime: session => discarded.push(session),
      clipboard_write: text => copied.push(text),
      command_copy: () => 2,
      ax_stage_value: (rev, lo, hi, value) => staged.set(`${rev}/${hi}:${lo}`, value),
      publish_ax_snapshot(packed, len) {
        const packet = decodeAx(unpackU16Bytes(packed, len), 7);
        for (const node of packet.nodes) {
          if (node.mode === 3) {
            node.value = staged.get(`${packet.rev}/${node.hi}:${node.lo}`);
            assert.equal(node.value?.length, node.totalCU, "stage external AX values before publication");
          }
        }
        staged.clear();
        ax.push(packet);
      },
      submit_frame_ext(packed, len) {
        const frame = decodeFrame(unpackU16Bytes(packed, len));
        presented.push({ packed, frame, submit });
        host.during?.();
        return submit;
      },
    },
  };
  return host;
}

async function verifyWasm({ bytes, templatesJson, bundle }) {
  const { default: app } = await import(pathToFileURL(bundle));
  assert.equal(globalThis.__nbRowTemplatesJson.trim(), templatesJson.trim());
  const actions = [], lifecycle = [];
  const original = { ...app };
  let form, scope, node, failSelection = false, selectedAttempts = 0;
  const visibilityWrites = [];
  app.load = (host, meta) => {
    const load = original.load({
      ...host,
      nb_rt_open_form(...args) {
        form = host.nb_rt_open_form(...args);
        return form;
      },
      nb_rt_vlist_set_selected(...args) {
        selectedAttempts++;
        return failSelection ? -3 : host.nb_rt_vlist_set_selected(...args);
      },
      nb_rt_set_visible(handle, visible) {
        visibilityWrites.push([handle, visible]);
        return host.nb_rt_set_visible(handle, visible);
      },
    }, meta);
    assert.deepEqual(JSON.parse(meta), {
      abi_version: 1, contract_version: "taskdesk@0.1.0", platform: "web", contract_sha256: "",
      keymaps: JSON.parse(templatesJson).keymaps.map(({ id }) => id),
    });
    lifecycle.push("load");
    return load;
  };
  app.mount = (...args) => {
    [scope, node] = args;
    lifecycle.push("mount");
    return original.mount(...args);
  };
  app.dispatch = (...args) => {
    actions.push(args);
    return original.dispatch(...args);
  };
  app.dispose = (...args) => { lifecycle.push("dispose"); return original.dispose(...args); };
  app.close = () => { lifecycle.push("close"); return original.close(); };
  const host = headlessImports();
  const session = await instantiateTsxApp(bytes, { app, templatesJson, imports: host.imports });
  const step = () => session.step(640, 560);
  const click = (x, y) => {
    session.push("push_pointer", x, y, 0, 0, 0, 1);
    session.push("push_pointer", x, y, 2, 0, 0, 2);
  };
  try {
    assert.equal(session.mount(), 0);
    assert.equal(step(), 0);
    assert.equal(session.stat(0), 1);
    // Simulate the focus events from a handler moving focus back to the canvas.
    session.push("push_window_focus", 0);
    session.enqueue(() => {
      session.push("push_window_focus", 0);
      session.push("push_window_focus", 1);
    });
    step();
    // With no text input focused, a plain, shifted or Mod+Shift key matches by
    // its key text (the input layer reports Mod+Shift+1 as `1`).
    for (const [mods, char, name] of [[0, "k", "plain_k"], [1, "J", "shift_j"], [3, "1", "outline"]]) {
      assert.equal(session.push("push_key", 0x100, mods, 0, 0, char, ""), 5);
      step();
      assert.deepEqual(actions.at(-1), [name, "", 1]);
    }
    actions.length = 0;
    const [entries, calls] = [session.appJsCalls, session.bundleCalls];
    for (let i = 0; i < 240; i++) {
      session.push("push_scroll", 12, 12, 0, 40, 0, 0, 0, i * 16);
      step();
    }
    assert.equal(session.stat(0), 241);
    assert.equal(session.appJsCalls, entries);
    assert.equal(session.bundleCalls, calls);
    click(12, 12);
    step();
    assert.deepEqual(actions, [["select_task", "syn-240", 1]]);
    assert.equal(session.appJsCalls, entries + 1);
    assert.equal(session.bundleCalls, calls + 2, "one dispatch plus runtime flush");

    let axCount = host.ax.length;
    host.submit = 1;
    session.push("push_scroll", 12, 12, 0, 40, 0, 0, 0, 5000);
    assert.equal(step(), 1);
    assert.equal(session.stat(3), 1);
    assert.equal(host.ax.length, axCount);
    // A refused frame holds nothing up: the next step draws the newest state.
    actions.length = 0;
    assert.equal(session.push("push_key", 0x100, 2, 0, 0, "s", ""), 5);
    assert.equal(session.push("push_key", 0x100, 2, 0, 0, "q", ""), 7);
    host.submit = 0;
    step();
    assert.equal(host.ax.length, ++axCount);
    assert.deepEqual(actions, [["save", "", 1]]);
    actions.length = 0;

    // Inside a frame a chord the accepted keymap matches is claimed at once (9);
    // plain typing and an unbound chord only wait for its end.
    const tiers = [];
    host.during = () => {
      host.during = undefined;
      for (const [mods, char] of [[2, "s"], [2, "q"], [0, "k"]]) {
        tiers.push(session.exports.nb_tsx_push_key(0x100, mods, 0, 0, char, "", 0, 0));
      }
      tiers.push(session.exports.nb_rt_set_visible(node, 1));
    };
    session.push("push_scroll", 12, 12, 0, 40, 0, 0, 0, 5050);
    step();
    assert.deepEqual(tiers, [9, 8, 8, -6]);
    assert.equal(host.ax.length, ++axCount);
    step();
    assert.deepEqual(actions, [["save", "", 1], ["plain_k", "", 1]], "waiting keys dispatch after the frame");
    actions.length = 0;

    host.submit = 3;
    const epoch = session.stat(1);
    session.push("push_scroll", 12, 12, 0, 40, 0, 0, 0, 5100);
    assert.equal(step(), 1);
    assert.equal(session.stat(3), 3);
    assert.equal(session.stat(1), epoch + 1);
    assert.equal(host.ax.length, axCount);
    host.submit = 0;
    step();
    assert.equal(session.stat(3), 0);
    assert.equal(host.ax.length, ++axCount);
    session.push("font_ready");
    step();
    assert.equal(session.stat(1), epoch + 2);

    const [title, secret, error, checkbox] = host.ax.at(-1).nodes;
    assert.equal(title.flags & 0x800, 0x800);
    assert.equal(title.mode, 3);
    assert.equal(title.value, "x".repeat(33_000));
    assert.equal(error.role, 24);
    assert.equal(error.relation, 0);
    click(title.x + 2, title.y + 2);
    step();
    assert.equal(host.ime.at(-1)[0], 1);
    const titleSession = host.ime.at(-1)[1];
    assert.equal(session.push("push_key", 0x100, 2, 0, 0, "a", ""), 3);
    assert.equal(session.push("push_key", 0x100, 2, 0, 0, "c", ""), 3);
    step();
    assert.deepEqual(host.copied, ["draft"], "non-Apple primary modifier routes Ctrl+A/C");
    const beforeKeymap = session.appJsCalls;
    const key = char => session.push("push_key", 0x100, 2, 0, 0, char, "");
    assert.equal(key("k"), 5);
    assert.equal(step(), 0);
    assert.equal(session.appJsCalls, beforeKeymap + 1);
    assert.deepEqual(actions.at(-1), ["open_palette", "", 1]);
    assert.equal(key("j"), 7);
    assert.equal(step(), 0);
    assert.equal(session.appJsCalls, beforeKeymap + 1);
    // Typing into the focused field is not a shortcut: its text arrives as input.
    assert.equal(session.push("push_key", 0x100, 0, 0, 0, "k", ""), 7);
    assert.equal(step(), 0);
    assert.equal(session.appJsCalls, beforeKeymap + 1);

    session.push("push_ime_marked", "ni", 2, 0, -1, 0, 0);
    assert.equal(key("k"), 2);
    assert.equal(step(), 0);
    assert.equal(session.appJsCalls, beforeKeymap + 1);
    assert.equal(host.discarded.length, 0);
    click(secret.x + 2, secret.y + 2);
    session.push("push_ime_commit", "你");
    step();
    assert.equal(session.stat(9), 1, "old composition did not edit new owner");
    assert.notEqual(host.ime.at(-1)[1], titleSession);
    assert.deepEqual(host.discarded, [titleSession]);
    const status = () => JSON.parse(session.exports.nb_rt_form_status_json(form));
    assert.equal(status().secret_has_value, false);
    session.push("push_ime_commit", "still not IME input");
    step();
    assert.equal(status().secret_has_value, false);

    // A paste behind a focus change after Retry must not edit the next owner.
    host.submit = 1;
    session.push("push_scroll", 12, 12, 0, 40, 0, 0, 0, 5200);
    assert.equal(step(), 1);
    click(title.x + 2, title.y + 2);
    session.push("push_paste", "late secret clipboard");
    host.submit = 0;
    step();
    step();
    assert.equal(status().secret_has_value, false);
    assert(!JSON.stringify(host.ime).includes("late secret clipboard"));
    click(secret.x + 2, secret.y + 2);
    step();
    for (const key of "guarded") session.push("push_key", 0x100, 0, 0, 0, key, "");
    step();
    assert.equal(status().secret_has_value, true);
    assert(!JSON.stringify(status()).includes("guarded"));
    assert(!JSON.stringify(host.ime).includes("guarded"));
    assert.equal(session.exports.nb_rt_bind_field(scope, node, form, "/audit_note", 1), -4);

    const [[conflict], [frozen]] = visibilityWrites;
    assert.deepEqual(visibilityWrites, [[conflict, 0], [frozen, 0]]);
    const beforeToggle = session.appJsCalls;
    click(checkbox.x + 2, checkbox.y + 2);
    step();
    assert.deepEqual(visibilityWrites.at(-1), [conflict, 1], "native checkbox refreshes Show");
    assert.equal(session.appJsCalls, beforeToggle);
    session.push("push_key", 49, 0, 0, 0, " ", "");
    step();
    assert.deepEqual(visibilityWrites.at(-1), [conflict, 0], "Space uses the native checkbox path");
    session.exports.smoke_set_frozen(1);
    step();
    assert.deepEqual(visibilityWrites.at(-1), [frozen, 1], "background FormPort change refreshes Show");

    const attempts = selectedAttempts;
    failSelection = true;
    click(12, 12);
    assert.equal(step(), -3, "failed reactive flush surfaces its ABI code");
    assert.equal(session.stat(11), -3);
    assert.equal(selectedAttempts, attempts + 1);
    failSelection = false;
    assert.equal(step(), 0);
    assert.equal(selectedAttempts, attempts + 2, "compiler replays the dirty effect on the next step");

    const delivered = [];
    await loopback((req, res) => {
      res.writeHead(200, { "content-type": "text/event-stream" }).end("id: delivered\ndata: updated\n\n");
    }, async url => {
      const open = options => session.connectSse(url, {
        ...options, onEvent: ({ data }) => delivered.push(data),
        backoffMs: [5000],
      });
      // A refused frame does not hold back what the server sent.
      const next = open({});
      const queued = session.enqueue(() => delivered.push("job"));
      assert(queued);
      host.submit = 1;
      session.push("push_scroll", 12, 12, 0, 40, 0, 0, 0, 5500);
      step();
      assert.deepEqual(delivered, ["job"]);
      const cancelled = open({ lastEventId: "initial" });
      const deadline = Date.now() + 2000;
      while ((!next.lastEventId || cancelled.lastEventId === "initial") && Date.now() < deadline) {
        await delay(10);
      }
      assert.equal(next.lastEventId, "delivered");
      assert.equal(cancelled.lastEventId, "delivered");
      cancelled.close();
      await cancelled.done;
      step();
      assert.deepEqual(delivered, ["job", "updated"], "cancelled queued callback was dropped");
      host.submit = 0;
      step();
      step();
      assert.deepEqual(delivered, ["job", "updated"]);
      next.close();
      await next.done;
    });
  } finally {
    session.dispose();
  }
  assert.deepEqual(lifecycle, ["load", "mount", "dispose", "close"]);
  assert.equal(session.stat(6), 0);
  assert.equal(session.stat(7), 0);
  assert.equal(host.shapes.size, 0);
  assert.equal(session.exports.nb_rt_set_visible(node, 1), -1);
  console.log("TSX_WASM_GC_PASS (240 frames, syn-240, Retry, NeedReshape, font epoch, keymap, IME, AX v7)");
}

// The bundle binds keymaps by index into its own manifest: an IR from another
// build must fail the mount, not bind the wrong table. A module without the
// keymap export names it when a bundle needs it.
async function verifyKeymapIdentity({ bytes, templatesJson, bundle }) {
  const fresh = async label => (await import(pathToFileURL(bundle).href + "?" + label)).default;
  const other = JSON.parse(templatesJson);
  other.keymaps = [{ id: "km_other", bindings: [{ key: "F1", action: "other" }] }];
  const mismatched = await instantiateTsxApp(bytes, {
    app: await fresh("mismatch"), templatesJson: JSON.stringify(other), imports: headlessImports().imports,
  });
  try {
    assert.equal(mismatched.mount(), -5);
  } finally {
    mismatched.dispose();
  }
  const instantiate = WebAssembly.instantiate;
  WebAssembly.instantiate = async (...args) => {
    const { exports } = await instantiate(...args);
    const { nb_rt_bind_keymap: _, ...rest } = exports;
    return { exports: rest };
  };
  let missing;
  try {
    missing = await instantiateTsxApp(bytes, {
      app: await fresh("missing"), templatesJson, imports: headlessImports().imports,
    });
  } finally {
    WebAssembly.instantiate = instantiate;
  }
  try {
    assert.throws(() => missing.mount(), /Missing Wasm export: nb_rt_bind_keymap/);
  } finally {
    missing.dispose();
  }
}

export async function loopback(handler, test) {
  const server = createServer(handler);
  server.listen(0, "127.0.0.1");
  await once(server, "listening");
  try {
    await test("http://127.0.0.1:" + server.address().port);
  } finally {
    server.closeAllConnections();
    await new Promise(resolve => server.close(resolve));
  }
}

async function verifySse() {
  const hits = [], events = [], errors = [], revoked = [];
  await loopback((req, res) => {
    hits.push([req.url, req.headers.authorization, req.headers["last-event-id"]]);
    if (req.url !== "/events" || hits.length > 1) {
      res.writeHead(req.url === "/forbidden" ? 403 : 401).end();
      return;
    }
    res.writeHead(200, { "content-type": "text/event-stream; charset=utf-8" });
    const text = Buffer.from("\ufeffid: cursor-1\r\nevent: changed\ndata: 春\rdata:second\r\n\r\n");
    const split = text.indexOf(Buffer.from("春")) + 1;
    res.write(text.subarray(0, split));
    setTimeout(() => res.write(text.subarray(split)), 8);
    const heartbeats = setInterval(() => res.write(": keep-alive\r\n\r\n"), 15);
    // Keep-alives go on for longer than the limit, and the limit leaves a busy machine time to answer.
    const stop = setTimeout(() => clearInterval(heartbeats), 620);
    res.once("close", () => { clearInterval(heartbeats); clearTimeout(stop); });
  }, async url => {
    const token = "loopback-token";
    const first = connectFetchSse(url + "/events", {
      token, heartbeatMs: 400, backoffMs: [5],
      onEvent: event => events.push(event), onError: error => errors.push(error.message),
      onAuthFailure: status => revoked.push(status),
    });
    const abort = setTimeout(first.close, 3500);
    try { await first.done; } finally { clearTimeout(abort); }
    await connectFetchSse(url + "/forbidden", { token, onAuthFailure: code => revoked.push(code) }).done;
    assert.deepEqual(hits, [["/events", "Bearer " + token, undefined],
      ["/events", "Bearer " + token, "cursor-1"], ["/forbidden", "Bearer " + token, undefined]]);
    assert.deepEqual(events, [{ data: "春\nsecond", event: "changed", id: "cursor-1" }]);
    assert.deepEqual(errors, ["SSE heartbeat timeout"]);
    assert.deepEqual(revoked, [401, 403]);

    const closing = connectFetchSse(url + "/events", { onAuthFailure: assert.fail });
    closing.close();
    closing.close();
    await closing.done;
  });
  console.log("TSX_FETCH_SSE_PASS (real HTTP, heartbeat, resume headers, auth stop, close)");
}

async function verifyBrowser({ bytes, templatesJson, bundle }) {
  const playwright = process.env.PLAYWRIGHT_MODULE;
  const chrome = process.env.CHROME_PATH ?? "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome";
  if (!playwright && !await access(chrome).then(() => true, () => false)) {
    console.log("TSX_CHROMIUM_SKIP (set CHROME_PATH or PLAYWRIGHT_MODULE to enable)");
    return;
  }
  const files = new Map([
    ["/", ["text/html", '<canvas style="width:640px;height:560px" tabindex="0"></canvas><div id="mirror"></div>']],
    ["/smoke.wasm", ["application/wasm", bytes]],
    ["/bundle.mjs", ["text/javascript", await readFile(bundle)]],
    ["/templates.json", ["application/json", templatesJson]],
  ]);
  const browserRequests = [];
  await loopback(async (req, res) => {
    if (req.url === "/events") {
      browserRequests.push([req.headers.authorization, req.headers["last-event-id"]]);
      if (browserRequests.length === 1) {
        res.writeHead(200, { "content-type": "text/event-stream" })
          .end("id: browser-cursor\nevent: changed\ndata: refresh\n\n");
      } else {
        res.writeHead(403).end();
      }
      return;
    }
    let entry = files.get(req.url);
    if (!entry && /^\/platform\/(web|web_signal)\/js\/nb_[a-z0-9_]+\.mjs$/.test(req.url)) {
      entry = ["text/javascript", await readFile(join(root, req.url.slice(1)))];
    }
    if (entry) res.writeHead(200, { "content-type": entry[0] }).end(entry[1]);
    else res.writeHead(404).end();
  }, async url => {
    const exercise = `(async () => {
      const { startTsxApp } = await import("/platform/web_signal/js/nb_tsx_web_host.mjs");
      const { default: app } = await import("/bundle.mjs");
      const templatesJson = await (await fetch("/templates.json")).text();
      const canvas = document.querySelector("canvas"), mirror = document.querySelector("#mirror");
      const contextListeners = new Map([["contextlost", new Set()], ["contextrestored", new Set()]]);
      for (const [method, update] of [["addEventListener", "add"], ["removeEventListener", "delete"]]) {
        const original = canvas[method].bind(canvas);
        canvas[method] = (type, handler, options) => {
          original(type, handler, options);
          contextListeners.get(type)?.[update](handler);
        };
      }
      function checkContextListeners(expected) {
        for (const [type, handlers] of contextListeners) {
          if (handlers.size !== expected) throw new Error(type + " listeners: " + handlers.size);
        }
      }
      const dispatch = app.dispatch, load = app.load;
      let action, form;
      app.load = (host, meta) => load({
        ...host,
        nb_rt_open_form(...args) { return form = host.nb_rt_open_form(...args); },
      }, meta);
      app.dispatch = (...args) => { action = args; return dispatch(...args); };
      const order = [], demands = [], errors = [];
      let requestExtraFrame = false, nextBefore, nextAfter;
      const beforeStep = () => {
        order.push("before");
        const job = nextBefore;
        nextBefore = undefined;
        job?.();
        if (!requestExtraFrame) return;
        requestExtraFrame = false;
        return true;
      };
      const afterStep = () => {
        order.push("after");
        const job = nextAfter;
        nextAfter = undefined;
        job?.();
      };
      const instantiate = WebAssembly.instantiate;
      let retry = false;
      WebAssembly.instantiate = async (...args) => {
        const { host } = args[1];
        const submit = host.submit_frame_ext;
        host.submit_frame_ext = (...frame) => retry ? 1 : submit(...frame);
        const { exports } = await instantiate(...args);
        return { exports: {
          ...exports,
          nb_tsx_step(...args) {
            order.push("step");
            const demand = exports.nb_tsx_step(...args);
            demands.push(demand);
            return demand;
          },
        } };
      };
      let session;
      try {
        session = await startTsxApp(canvas, mirror, "/smoke.wasm", {
          app, templatesJson, forceTextarea: true,
          beforeStep, afterStep, onError: error => errors.push(error),
        });
      } finally {
        WebAssembly.instantiate = instantiate;
      }
      try {
        // Enqueued handlers run while Wasm is busy. The next key must reach the canvas.
        canvas.focus();
        canvas.blur();
        if (!session.enqueue(() => canvas.focus())) throw new Error("focus enqueue refused");
        await new Promise(resolve => requestAnimationFrame(resolve));
        if (document.activeElement !== canvas) throw new Error("canvas did not regain focus");
        // With no field focused, every key reaches the keymap: a hit is
        // the page's, and the browser must not also save or bookmark.
        const mac = /Mac|iPhone|iPad|iPod/i.test(navigator.userAgentData?.platform || navigator.platform);
        const keys = [];
        for (const [key, code, primary, shiftKey] of [["k", "KeyK", false, false], ["J", "KeyJ", false, true],
          ["!", "Digit1", true, true], ["s", "KeyS", true, false], ["x", "KeyX", false, false]]) {
          const event = new KeyboardEvent("keydown", { key, code, shiftKey, cancelable: true, bubbles: true,
            metaKey: primary && mac, ctrlKey: primary && !mac });
          action = undefined;
          canvas.dispatchEvent(event);
          await new Promise(resolve => requestAnimationFrame(resolve));
          keys.push([key, action?.[0] ?? null, event.defaultPrevented]);
        }
        // AltGraph+Q types "@" on some layouts: text, not the Ctrl+Alt+Q chord.
        const altGraph = new KeyboardEvent("keydown", { key: "@", code: "KeyQ", ctrlKey: true, altKey: true,
          modifierAltGraph: true, cancelable: true, bubbles: true });
        action = undefined;
        canvas.dispatchEvent(altGraph);
        await new Promise(resolve => requestAnimationFrame(resolve));
        keys.push(["@", action?.[0] ?? null, altGraph.defaultPrevented]);
        const invalid = mirror.querySelector('[aria-invalid="true"]');
        const error = document.getElementById(invalid.getAttribute("aria-errormessage"));
        const externalTitle = invalid.value;
        const [entries, calls] = [session.appJsCalls, session.bundleCalls];
        const rect = canvas.getBoundingClientRect();
        const point = { clientX: rect.x + 12, clientY: rect.y + 12 };
        const frame = () => new Promise(resolve => requestAnimationFrame(resolve));
        for (let i = 0; i < 240; i++) {
          canvas.dispatchEvent(new WheelEvent("wheel", { ...point, deltaY: 40 }));
          await frame();
        }
        const scroll = { frames: session.stat(0), calls: session.bundleCalls - calls,
          entries: session.appJsCalls - entries };
        canvas.dispatchEvent(new PointerEvent("pointerdown", { ...point, pointerId: 1, isPrimary: true, pointerType: "mouse" }));
        canvas.dispatchEvent(new PointerEvent("pointerup", { ...point, pointerId: 1, isPrimary: true, pointerType: "mouse" }));
        await frame();
        const secretPoint = { clientX: rect.x + parseFloat(mirror.querySelector('[aria-label="Audit note"]').style.left) + 2,
          clientY: rect.y + parseFloat(mirror.querySelector('[aria-label="Audit note"]').style.top) + 2 };
        canvas.dispatchEvent(new PointerEvent("pointerdown", { ...secretPoint, pointerId: 1, isPrimary: true, pointerType: "mouse" }));
        canvas.dispatchEvent(new PointerEvent("pointerup", { ...secretPoint, pointerId: 1, isPrimary: true, pointerType: "mouse" }));
        await frame();
        const clipboard = new DataTransfer();
        clipboard.setData("text/plain", "pasted secret");
        const paste = new ClipboardEvent("paste", { cancelable: true, clipboardData: clipboard });
        canvas.dispatchEvent(paste);
        await frame();
        const stored = JSON.parse(session.exports.nb_rt_form_status_json(form));
        const events = [];
        let revoked;
        const stream = session.connectSse("/events", {
          token: "browser-token", backoffMs: [5],
          onEvent: event => events.push(event),
          onAuthFailure: status => { revoked = status; },
        });
        const close = setTimeout(stream.close, 2000);
        try { await stream.done; } finally { clearTimeout(close); }
        await frame();
        const result = { keys, text: error.textContent, scroll, action, clickEntries: session.appJsCalls - entries,
          events, revoked, externalTitle: externalTitle.length,
          secretPaste: [paste.defaultPrevented, stored.secret_has_value, document.querySelector("[data-nb-ime]").value],
          painted: canvas.getContext("2d").getImageData(12, 12, 1, 1).data[3] };
        // Behind a frame the platform asked to retry, Mod+S is the page's at
        // once, and saves once the frame goes through.
        const width = canvas.style.width;
        retry = true;
        canvas.style.width = "660px";
        session.wake();
        await frame();
        await frame();
        const inFlight = session.stat(3);
        const save = new KeyboardEvent("keydown", { key: "s", code: "KeyS", cancelable: true, bubbles: true,
          metaKey: mac, ctrlKey: !mac });
        action = undefined;
        canvas.dispatchEvent(save);
        const claimed = save.defaultPrevented;
        retry = false;
        canvas.style.width = width;
        for (let i = 0; i < 3; i++) await frame();
        result.queuedSave = [inFlight, claimed, action?.[0] ?? null];
        const sequence = ["before", "step", "after"];
        if (order.length === 0 || order.some((entry, i) => entry !== sequence[i % 3]) ||
            order.length !== demands.length * 3) {
          throw new Error("expected beforeStep, step, afterStep for every step, including mount");
        }
        document.activeElement.blur();
        await frame();
        await frame();
        const scheduled = session.rafCount, stepped = demands.length;
        requestExtraFrame = true;
        session.wake();
        await frame();
        await frame();
        await frame();
        const idleRafs = session.rafCount;
        await new Promise(resolve => setTimeout(resolve, 300));
        result.beforeStep = {
          scheduled: idleRafs - scheduled,
          order: order.slice(stepped * 3),
          demands: demands.slice(stepped),
          idleRafs: session.rafCount - idleRafs,
        };
        const throwError = message => () => { throw new Error(message); };
        const runFrame = async () => {
          session.wake();
          await frame();
        };
        const assertLive = label => {
          if (session.stat(6) <= 0) throw new Error(label + " disposed the app");
        };
        const afterNormal = demands.length;
        nextBefore = throwError("before hook");
        await runFrame();
        assertLive("before hook");
        if (demands.length !== afterNormal + 1 || order.at(-1) !== "after") {
          throw new Error("a throwing beforeStep must still be followed by step and afterStep");
        }

        const recovered = order.length;
        if (!session.enqueue(throwError("recoverable drain"))) throw new Error("enqueue refused");
        await frame();
        if (order.slice(recovered).join(",") !== "before,step,after" ||
            errors.at(-1)?.message !== "recoverable drain") {
          throw new Error("afterStep must run after a recoverable step");
        }
        nextBefore = throwError("before hook after recoverable error");
        await runFrame();
        assertLive("before hook after recoverable error");

        nextAfter = throwError("after hook");
        await runFrame();
        assertLive("after hook");
        const resumed = demands.length;
        await runFrame();
        if (demands.length !== resumed + 1) throw new Error("the next frame did not run");

        checkContextListeners(1);
        const beforeDisposal = order.length;
        nextBefore = () => session.dispose();
        await runFrame();
        if (session.stat(6) !== 0 || order.slice(beforeDisposal).join(",") !== "before") {
          throw new Error("disposing from beforeStep must skip step and afterStep");
        }

        checkContextListeners(0);
        const { default: freshApp } = await import("/bundle.mjs#after-dispose");
        let afterCalls = 0;
        const afterDisposal = await startTsxApp(canvas, mirror, "/smoke.wasm", {
          app: freshApp, templatesJson, forceTextarea: true, onError: error => errors.push(error),
          afterStep() {
            afterCalls++;
            if (afterCalls === 2) afterDisposal.dispose();
          },
        });
        try {
          checkContextListeners(1);
          afterDisposal.wake();
          await frame();
          if (afterCalls !== 2 || afterDisposal.stat(6) !== 0) {
            throw new Error("disposing from afterStep must close the app");
          }
          checkContextListeners(0);
        } finally { afterDisposal.dispose(); }
        result.hookErrors = errors.map(error => [error.message, error.code ?? null]);
        return result;
      } finally { session.dispose(); }
    })()`;
    let actual;
    if (playwright) {
      const { chromium } = await import(pathToFileURL(playwright));
      const browser = await chromium.launch({ executablePath: process.env.CHROME_PATH });
      try {
        const page = await browser.newPage();
        await page.goto(url);
        actual = await page.evaluate(exercise);
      } finally {
        await browser.close();
      }
    } else {
      await withChromePage(chrome, async call => {
        await call("Page.enable");
        await call("Page.navigate", { url });
        for (let i = 0; i < 100; i++) {
          const ready = await call("Runtime.evaluate", { expression: "Boolean(document.querySelector('canvas'))" });
          if (ready.result.value) break;
          await delay(20);
        }
        const result = await call("Runtime.evaluate", {
          awaitPromise: true, returnByValue: true, expression: exercise,
        });
        assert(!result.exceptionDetails, result.exceptionDetails?.exception?.description);
        actual = result.result.value;
      }, 20_000);
    }
    assert.deepEqual(actual, {
      keys: [["k", "plain_k", true], ["J", "shift_j", true], ["!", "outline", true], ["s", "save", true],
        ["x", null, false], ["@", null, false]],
      queuedSave: [1, true, "save"],
      text: "Enter a title", painted: 255,
      scroll: { frames: 241, calls: 0, entries: 0 }, action: ["select_task", "syn-240", 1],
      clickEntries: 1, events: [{ event: "changed", data: "refresh", id: "browser-cursor" }],
      revoked: 403, externalTitle: 33_000, secretPaste: [true, true, ""],
      beforeStep: { scheduled: 2, order: ["before", "step", "after", "before", "step", "after"],
        demands: [0, 0], idleRafs: 0 },
      hookErrors: [["before hook", null], ["recoverable drain", null],
        ["before hook after recoverable error", null], ["after hook", null]] });
    assert.deepEqual(browserRequests, [["Bearer browser-token", undefined],
      ["Bearer browser-token", "browser-cursor"]]);
    if (playwright) {
      const { chromium, webkit } = await import(pathToFileURL(playwright));
      for (const engine of [chromium, webkit]) {
        const browser = await engine.launch(engine === chromium ? { executablePath: process.env.CHROME_PATH } : {});
        try {
          const page = await browser.newPage();
          await page.goto(url);
          const point = await page.evaluate(async () => {
            const { startTsxApp } = await import("/platform/web_signal/js/nb_tsx_web_host.mjs");
            const { default: app } = await import("/bundle.mjs");
            const templatesJson = await (await fetch("/templates.json")).text();
            const canvas = document.querySelector("canvas"), mirror = document.querySelector("#mirror");
            canvas.style.height = "680px";
            const dispatch = app.dispatch;
            let inPointerUp = false;
            const writes = [];
            window.addEventListener("pointerup", event => { inPointerUp = event.isTrusted; }, true);
            window.addEventListener("pointerup", () => { inPointerUp = false; });
            const clipboard = navigator.clipboard;
            const writeText = clipboard.writeText.bind(clipboard);
            clipboard.writeText = text => {
              writes.push([inPointerUp, text]);
              return writeText(text);
            };
            app.dispatch = (...args) => {
              const rc = dispatch(...args);
              if (rc === 0 && args[0] === "copy_text") session.exports.smoke_copy();
              return rc;
            };
            const session = await startTsxApp(canvas, mirror, "/smoke.wasm", { app, templatesJson });
            window.copyProbe = () => ({ writes, result: session.exports.smoke_copied() });
            await new Promise(resolve => requestAnimationFrame(resolve));
            const point = session.exports.smoke_copy_point();
            if (!point) throw new Error("Copy button was not drawn");
            const [x, y] = point.split(",").map(Number);
            const rect = canvas.getBoundingClientRect();
            return [rect.left + x, rect.top + y];
          });
          await page.mouse.click(...point);
          await page.waitForFunction(() => window.copyProbe().result !== -1);
          assert.deepEqual(await page.evaluate(() => window.copyProbe()), {
            writes: [[true, "nativebit clipboard probe"]], result: 1,
          });
          console.log(`TSX_CLIPBOARD_PASS (${engine.name()}, trusted pointerup, write accepted)`);
        } finally {
          await browser.close();
        }
      }
    }
  });
  console.log(`TSX_CHROMIUM_PASS (${playwright ? "Playwright" : "CDP"}, 240 frames, syn-240, AX v7 DOM, fetch-SSE, step hooks and idle rAF)`);
}

if (process.argv[1] === fileURLToPath(import.meta.url)) {
  const directory = await mkdtemp(join(tmpdir(), "nativebit-web-tsx-"));
  try {
    const fixture = await build(directory);
    await verifyWasm(fixture);
    await verifyKeymapIdentity(fixture);
    await verifySse();
    await verifyAdversarial({ fixture, headlessImports, loopback });
    await verifyBrowser(fixture);
  } finally {
    await rm(directory, { recursive: true, force: true });
  }
}
