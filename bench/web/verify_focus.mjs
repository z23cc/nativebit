import assert from "node:assert/strict";
import { execFileSync } from "node:child_process";
import { mkdtemp, readFile, rm } from "node:fs/promises";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { fileURLToPath } from "node:url";
import { build, loopback } from "../../platform/web_signal/js/test_tsx_web_host.mjs";

const root = fileURLToPath(new URL("../../", import.meta.url));
const { chromium } = await import(process.env.PLAYWRIGHT_MODULE || "playwright");
const directory = await mkdtemp(join(tmpdir(), "nativebit-focus-"));

async function serve(test) {
  const elm = "apps/web_workbench";
  execFileSync("moon", ["build", "--target", "wasm-gc", "--release", "--strip", elm],
    { cwd: root, stdio: "inherit" });
  // Keep the two smoke fixture hit targets, but give both an IME session.
  const source = await readFile(join(root, "examples/web_tsx_smoke/App.tsx"), "utf8");
  const fixture = await build(directory, source.replace(
    '<SecretField<"tasks_update"> form="edit_task" pointer="/audit_note" />',
    '<Field<"tasks_update"> form="other" pointer="/title" />'));
  const files = new Map([
    ["/", ["text/html", '<canvas style="width:640px;height:560px"></canvas><div id="mirror" style="position:absolute;top:8px;left:8px;pointer-events:none"></div>']],
    ["/smoke.wasm", ["application/wasm", fixture.bytes]],
    ["/bundle.mjs", ["text/javascript", await readFile(fixture.bundle)]],
    ["/index.html", ["text/html", await readFile(join(root, elm, "index.html"))]],
    ["/app.mjs", ["text/javascript", await readFile(join(root, elm, "app.mjs"))]],
    ["/web_workbench.wasm", ["application/wasm", await readFile(join(root,
      "_build/wasm-gc/release/build/z23cc/nativebit_apps/web_workbench/web_workbench.wasm"))]],
  ]);
  await loopback(async (req, res) => {
    const path = req.url.split("?")[0];
    let file = files.get(path);
    if (/^\/platform\/(web|web_signal)\/js\/nb_[a-z0-9_]+\.mjs$/.test(path)) {
      file = ["text/javascript", await readFile(join(root, path))];
    }
    if (file) res.writeHead(200, { "Content-Type": file[0] }).end(file[1]);
    else res.writeHead(404).end();
  }, url => test(url, fixture.templatesJson));
}

// Hold the next RAF to make the race deterministic even on a slow test machine.
function observe(legacy) {
  const raf = window.requestAnimationFrame.bind(window);
  window.requestAnimationFrame = fn => raf(function tick(now) {
    if (window.hold) raf(tick);
    else fn(now);
  });
  const instantiate = WebAssembly.instantiate;
  window.lastKey = null;
  window.frames = 0;
  window.owner = 0;
  window.ack = 0;
  WebAssembly.instantiate = async (module, { host }) => {
    const submit = host.submit_frame_ext, sync = host.sync_ime_model;
    host.submit_frame_ext = (...args) => {
      window.frames++;
      return window.retry ? 1 : submit(...args);
    };
    host.sync_ime_model = (...args) => {
      window.owner = args[1];
      window.ack = args[2];
      return sync(...args);
    };
    const { exports } = await instantiate(module, { host });
    const entry = { ...exports };
    const prefix = exports.nb_tsx_mount ? "nb_tsx_" : "nb_wb_";
    if (legacy) delete entry[prefix + "sync_input"];
    const key = prefix + "push_key";
    entry[key] = (...args) => {
      if (args[2] === 0) window.lastKey = args;
      return exports[key](...args);
    };
    return { exports: entry };
  };
}

async function verify(browser, url, templatesJson, signal, forceTextarea, legacy) {
  const page = await browser.newPage({ viewport: { width: 1180, height: 760 } });
  const cdp = await page.context().newCDPSession(page);
  const errors = [];
  page.on("pageerror", error => errors.push(error.message));
  await page.addInitScript(observe, legacy);
  await page.goto(url + (signal ? "/" : "/index.html?forceTextarea=" + Number(forceTextarea)));
  if (signal) {
    await page.evaluate(async options => {
      const { startTsxApp } = await import("/platform/web_signal/js/nb_tsx_web_host.mjs");
      const { default: app } = await import("/bundle.mjs");
      window.tsx = await startTsxApp(document.querySelector("canvas"),
        document.querySelector("#mirror"), "/smoke.wasm", { app, ...options });
    }, { templatesJson, forceTextarea });
  } else {
    await page.waitForFunction(() => window.__nbWebHost);
  }

  const settle = () => page.evaluate(() => {
    window.hold = false;
    return new Promise(done => requestAnimationFrame(() => requestAnimationFrame(() => done())));
  });
  const snapshot = () => page.evaluate(() => {
    // What takes the text: the element with the focus, or before there is one what waits for it.
    const field = [document.activeElement, document.querySelector("canvas"), document.querySelector("textarea[data-nb-ime]")]
      .map(el => el?.editContext ?? (el instanceof HTMLTextAreaElement ? el : null)).find(Boolean);
    return {
      text: field.text ?? field.value, owner, ack, frames, textarea: field instanceof HTMLTextAreaElement,
      stale: window.tsx?.stat(9), selected: [field.selectionStart, field.selectionEnd],
    };
  });
  const point = async selector => {
    const r = await page.locator("#mirror " + selector).boundingBox();
    return [r.x + (signal ? 2 : r.width / 2), r.y + (signal ? 2 : r.height / 2)];
  };
  await settle();
  const a = await point(signal ? '[aria-label="Title"]' : '[role=textbox][aria-multiline=false]');
  const b = await point(signal ? '[aria-label="Audit note"]' : '[role=textbox][aria-multiline=true]');
  const press = key => page.keyboard.press(key);
  const click = () => page.mouse.click(...a);
  const tab = () => press("Tab");
  const mark = text => cdp.send("Input.imeSetComposition",
    { text, selectionStart: text.length, selectionEnd: text.length });
  const insert = text => cdp.send("Input.insertText", { text });
  const ime = async () => { await mark("ni"); await insert("你"); };
  const hold = () => page.evaluate(() => { window.hold = true; });
  const label = [signal ? "TSX" : "Elm", forceTextarea ? "textarea" : "EditContext",
    legacy ? "legacy" : "sync"].join(" ");
  console.log("Testing", label);
  async function browserKeys() {
    const results = await page.evaluate(() => [
      { key: "Dead", code: "Quote" },
      { key: "Process", keyCode: 229 },
      { key: "a", keyCode: 229 },
      { key: "a", isComposing: true },
      { key: "@", ctrlKey: true, altKey: true, modifierAltGraph: true },
    ].map(init => {
      const event = new KeyboardEvent("keydown", { code: "KeyA", cancelable: true, ...init });
      const allowed = document.activeElement.dispatchEvent(event);
      return [allowed, lastKey[5]];
    }));
    assert.deepEqual(results, Array(5).fill([true, ""]));
  }
  async function change(focus, write, token) {
    await hold();
    const old = await snapshot();
    await focus();
    const current = await snapshot();
    assert.equal(current.frames, old.frames);
    if (!legacy) {
      assert.notEqual(current.owner, old.owner, "owner changed before next RAF");
      assert.equal(current.textarea, forceTextarea);
    }
    if (legacy) await browserKeys();
    await write();
    assert.equal((await snapshot()).frames, old.frames);
    await settle();
    const next = await snapshot();
    assert.notEqual(next.owner, old.owner);
    if (legacy) {
      assert(next.text.includes(token));
      assert.equal(await page.evaluate(() => lastKey[5]), token, "fallback uses the key queue");
    } else {
      assert.equal(next.owner, current.owner);
      assert(next.ack > current.ack, "fresh edit sequence");
      if (token === "q") assert.equal(await page.evaluate(() => lastKey[5]), "");
      const [start, end] = current.selected;
      assert.equal(next.text, current.text.slice(0, start) + token + current.text.slice(end), token);
    }
    assert.equal(next.stale, old.stale);
  }
  if (legacy) {
    await change(click, () => press("q"), "q");
    await change(tab, () => press("j"), "j");
  } else {
    await change(click, () => insert("π"), "π");
    await change(tab, ime, "你");
    await change(click, ime, "你");
    await change(tab, () => insert("π"), "π");
    for (let i = 0; i < 8; i++) {
      await change(click, () => press("q"), "q");
      await change(tab, () => press("q"), "q");
    }
    for (const focus of [click, tab]) {
      await focus();
      await settle();
      const { text, selected: [start, end] } = await snapshot();
      await press("r");
      await settle();
      assert.equal((await snapshot()).text, text.slice(0, start) + "r" + text.slice(end));
    }
    if (signal) await click();
    await settle();
    const mod = await page.evaluate(() => navigator.platform.includes("Mac") ? "Meta" : "Control");
    await press(mod + "+a");
    await settle();
    const before = await snapshot();
    assert.deepEqual(before.selected, [0, before.text.length]);
    await hold();
    await page.keyboard.type("aaaabbbb");
    await settle();
    assert.equal((await snapshot()).text, "aaaabbbb");
    await press(mod + "+z");
    await settle();
    const undo = (await snapshot()).text;
    if (!signal) assert.notEqual(undo, "aaaabbbb");
    await press(mod + "+Shift+z");
    await settle();
    assert.equal((await snapshot()).text, "aaaabbbb");
    console.log("selection, repeat, undo changed =", undo !== "aaaabbbb");

    for (const commit of [true, false]) {
      await click();
      await settle();
      await mark("pin");
      await settle();
      await hold();
      const owner = (await snapshot()).owner;
      await page.evaluate(() => {
        Object.defineProperty(navigator, "clipboard", { configurable: true, value: {
          readText: () => new Promise(resolve => { window.paste = resolve; }),
        } });
        // Made up: a real paste carries its text, and only one without text is read late.
        document.activeElement.dispatchEvent(new ClipboardEvent("paste", { cancelable: true }));
      });
      await page.mouse.click(...b);
      assert.equal((await snapshot()).owner, owner, "do not rebind a live composition");
      if (commit) await insert("拼");
      else await mark("");
      await settle();
      await page.evaluate(() => window.paste("late-paste"));
      await settle();
      const after = await snapshot();
      assert.notEqual(after.owner, owner);
      assert.doesNotMatch(after.text, /拼|late-paste/);
    }
    if (signal) {
      await page.evaluate(() => {
        window.retry = true;
        document.querySelector("canvas").style.width = "660px";
        tsx.wake();
      });
      await page.waitForFunction(() => tsx.stat(3) === 1);
      await hold();
      const before = await snapshot();
      await click();
      await browserKeys();
      await page.keyboard.type("uvw");
      await page.evaluate(() => { window.retry = false; });
      await settle();
      const after = await snapshot();
      assert.notEqual(after.owner, before.owner);
      assert.equal(after.stale, before.stale);
      assert.match(after.text, /uvw/);
    }
  }
  assert.deepEqual(errors, []);
  await page.close();
  console.log("PASS", label);
}

try {
  await serve(async (url, templatesJson) => {
    const browser = await chromium.launch({ channel: "chrome", executablePath: process.env.CHROME_PATH });
    try {
      for (const signal of [false, true]) {
        for (const textarea of [false, true]) {
          for (const legacy of [false, true]) {
            await verify(browser, url, templatesJson, signal, textarea, legacy);
          }
        }
      }
    } finally {
      await browser.close();
    }
  });
} finally {
  await rm(directory, { recursive: true, force: true });
}
