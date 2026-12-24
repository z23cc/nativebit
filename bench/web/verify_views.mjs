import assert from "node:assert/strict";
import { execFileSync } from "node:child_process";
import { readdir, readFile } from "node:fs/promises";
import { createServer } from "node:http";
import { once } from "node:events";
import { fileURLToPath } from "node:url";
import { engines } from "./engines.mjs";

const root = new URL("../../", import.meta.url);
execFileSync("moon", ["build", "--target", "wasm-gc", "--release", "--strip", "tests/views_web", "tests/views_entry_web"],
  { cwd: fileURLToPath(root), stdio: "inherit" });
const wasm = await readFile(new URL("_build/wasm-gc/release/build/z23cc/nativebit_tests/views_web/views_web.wasm", root));
const entry = await readFile(new URL("_build/wasm-gc/release/build/z23cc/nativebit_tests/views_entry_web/views_entry_web.wasm", root));
const modules = new Map();
const renderer = (await readdir(new URL("platform/web/js/", root))).filter(name => /^nb_.*\.mjs$/.test(name));
for (const path of ["host_views.mjs", ...renderer.map(name => "js/" + name)]) {
  modules.set("/" + path, await readFile(new URL("platform/web/" + path, root)));
}
const server = createServer((req, res) => {
  if (req.url === "/") return res.writeHead(200, { "Content-Type": "text/html" }).end(`<!doctype html>
    <style>body{margin:0} canvas,#mirror{width:480px;height:300px}
    #mirror{position:absolute;inset:0;opacity:0;overflow:hidden;pointer-events:none}</style>
    <canvas></canvas><div id="mirror"></div>`);
  if (req.url === "/entry.wasm") return res.writeHead(200, { "Content-Type": "application/wasm" }).end(entry);
  if (req.url === "/probe.wasm") return res.writeHead(200, { "Content-Type": "application/wasm" }).end(wasm);
  if (modules.has(req.url)) return res.writeHead(200, { "Content-Type": "text/javascript" }).end(modules.get(req.url));
  res.writeHead(404).end();
});

async function run(browser, dpr) {
  const page = await browser.newPage({ viewport: { width:480, height:300 }, deviceScaleFactor:dpr });

  await page.goto("http://127.0.0.1:" + server.address().port);
  const state = await page.evaluate(async () => {
    const { createRenderer } = await import("/js/nb_canvas_renderer.mjs");
    const { createMirror } = await import("/js/nb_aria_mirror.mjs");
    const { createInput } = await import("/js/nb_input_ime.mjs");
    const { connectHostViews } = await import("/host_views.mjs");
    const canvas = document.querySelector("canvas"), mirror = document.querySelector("#mirror");
    const renderer = createRenderer(canvas, { accept() {} });
    const events = [], life = [], reports = [];
    window.reportError = error => reports.push(error.message);
    const input = createInput(canvas, (...args) => {
      events.push(args);
      // The app keymap claims every forwarded key.
      if (args[0] === "nb_wb_push_key") return 5;
    }, { mirror });
    const mirrorHost = createMirror(mirror, input);
    const adapter = connectHostViews({ canvas, renderer, mirror, mirrorHost, input }, new Map([["station", () => {
      const el = document.createElement("button");
      el.style.cssText = "border:0;padding:0;background:linear-gradient(#f5b241 50%,#007b86 50%);color:white;text-align:left;font:600 16px system-ui";
      el.innerHTML = '<span style="position:absolute;left:28px;top:242px">HARBOR &nbsp; / &nbsp; 07</span>' +
        '<span style="position:absolute;left:26px;top:263px;font-size:46px">2.48 m</span>' +
        '<span style="position:absolute;left:28px;top:329px;font-weight:400">High tide at 09:42</span>';
      el.addEventListener("click", () => events.push(["native"]));
      return {
        element: el,
        suspend(asleep) {
          life.push(asleep);
          if (!asleep) throw new Error("resume");
        },
        destroy() { life.push("released"); throw new Error("destroy"); },
      };
    }], ["peer", () => ({ element: document.createElement("div"), destroy() { life.push("peer"); } })]]), ["p"]);
    const host = { ...renderer.imports, ...adapter.imports, publish_ax_snapshot: mirrorHost.publish_ax_snapshot };
    let refuse = false;
    host.view_begin = (id, scale) => adapter.imports.view_begin(refuse ? id + 1 : id, scale);
    const mod = await WebAssembly.compile(await (await fetch("/probe.wasm")).arrayBuffer(),
      { builtins: ["js-string"], importedStringConstants: "_" });
    const app = (await WebAssembly.instantiate(mod, { host })).exports;
    const results = [app.step(devicePixelRatio, 0), app.step(devicePixelRatio, 200)];
    const hits = canvas.previousElementSibling, before = [...hits.querySelectorAll("div")];
    const same = app.step(devicePixelRatio, 200);
    const after = [...hits.querySelectorAll("div")];
    const reused = before.length > 1 && before.length === after.length && before.every((el,i) => el === after[i]);
    window.test = { same, reused, reports, app, adapter, renderer, input, mirrorHost, events, life, refuse: v => { refuse = v; } };
    const edge = canvas.getContext("2d").getImageData(40*devicePixelRatio,46*devicePixelRatio,24*devicePixelRatio,24*devicePixelRatio);
    const coverage = new Set([...edge.data].filter((_, i) => i%4===3));
    return [coverage.size,results, document.querySelector("button")?.getBoundingClientRect().y, mirror.querySelectorAll("[data-nb-id]").length];
  });

  const path = process.env.VIEW_PROOFS && process.env.VIEW_PROOFS + "/p37-web-" + browser.browserType().name() + "-" + dpr + ".png";
  const png = await page.screenshot({ path });
  const samples = await page.evaluate(async src => {
    const img = new Image();
    img.src = src;
    await img.decode();
    const c = document.createElement("canvas");
    c.width = img.width;
    c.height = img.height;
    const ctx = c.getContext("2d");
    ctx.drawImage(img, 0, 0);
    const edge = ctx.getImageData(40*devicePixelRatio,46*devicePixelRatio,24*devicePixelRatio,24*devicePixelRatio);
    const count = [...edge.data].filter((v,i) => i%4===0 && v>0 && v<227).length;
    return [count,...[[41,47],[190,164],[404,110],[41,245],[192,249]].map(([x,y]) =>
      [...ctx.getImageData(x*devicePixelRatio,y*devicePixelRatio,1,1).data])];
  }, "data:image/png;base64," + png.toString("base64"));

  assert.ok(samples[0] > 0 && state[0] > 2);
  assert.deepEqual(state.slice(1), [[0,0], -154, 2]);
  const background = [227,238,247,255];
  assert.deepEqual(samples.slice(1), [background,[0,123,134,255],[210,232,234,255],background,background]);
  const interaction = await page.evaluate(() => {
    const btn = document.querySelector("button");
    const group = document.querySelector('[role="group"][aria-label="Tide"]');
    const owns = group && document.getElementById(group.getAttribute("aria-owns"));
    const hit = (x,y) => btn.contains(document.elementFromPoint(x,y));
    return { owned: owns?.contains(btn), count: document.querySelectorAll("button").length,
      corner: hit(41,47), menu: hit(320,100), button: hit(90,110), outside: hit(11,18) };
  });
  assert.deepEqual(interaction, { owned:true, count:1, corner:false, menu:false, button:true, outside:false });
  await page.mouse.click(90,110);
  await page.mouse.move(320,100);
  await page.mouse.down();
  await page.mouse.move(90,110);
  await page.mouse.up();
  const trace = await page.evaluate(() => window.test.events);
  assert.equal(trace.filter(([name]) => name === "native").length, 1);
  assert.deepEqual(trace.filter(([name,,,phase]) => name === "nb_wb_push_pointer" && phase !== 1)
    .map(([,x,y,phase]) => [x,y,phase]), [[320,100,0],[90,110,2]]);
  const focused = await page.evaluate(() => {
    const { app,events } = window.test;
    const button = document.querySelector("button");
    button.focus({ preventScroll: true });
    const actions = events.filter(e => e[0] === "nb_wb_view_input");
    document.querySelector("canvas").focus();
    app.tab(1);
    const keys = [];
    for (const [key,code,mods] of [["Tab","Tab",{}],["Tab","Tab",{shiftKey:true}],
      ["Tab","Tab",{isComposing:true}],["Escape","Escape",{}],["з","KeyP",{ctrlKey:true}],["c","KeyC",{ctrlKey:true}]]) {
      const e = new KeyboardEvent("keydown",{key,code,bubbles:true,cancelable:true,...mods});
      button.dispatchEvent(e);
      keys.push(e.defaultPrevented);
    }
    button.dispatchEvent(new WheelEvent("wheel", {bubbles:true,cancelable:true,deltaY:12}));
    return { focus: document.activeElement === button, action:actions.at(-1)?.[2], keys,
      wheel:events.filter(([name]) => name === "nb_wb_push_scroll").length };
  });
  assert.deepEqual(focused,{ focus:true, action:1, keys:[true,true,false,true,true,false], wheel:1 });
  const shutdown = await page.evaluate(() => {
    const { app,adapter,input,mirrorHost,renderer,life,refuse,reports,reused,same } = window.test;
    adapter.imports.view_create("peer", 42n, 1n, 2n, 99n);
    const button = document.querySelector("button");
    refuse(true);
    const rejected = app.step(devicePixelRatio, 50);
    const y = button.getBoundingClientRect().y;
    refuse(false);
    const accepted = app.step(devicePixelRatio, 50);
    const newY = button.getBoundingClientRect().y;
    // The page can sleep with no rendering turn. The two sources coalesce.
    let hidden = true;
    Object.defineProperty(document, "hidden", { configurable: true, get: () => hidden });
    document.dispatchEvent(new Event("visibilitychange"));
    app.hide(1); app.hide(1); app.hide(0);
    hidden = false;
    document.dispatchEvent(new Event("visibilitychange"));
    const resumed = app.step(devicePixelRatio, 50);
    button.focus = () => { throw new Error("focus"); };
    app.tab(0);
    app.unmount();
    const held = button.isConnected;
    const covered = app.step(devicePixelRatio, 50);
    const removed = !button.isConnected;
    renderer.dispose(); input.dispose(); mirrorHost.dispose(); adapter.dispose();
    const restored = document.querySelector("canvas").style.touchAction === "" &&
      document.querySelector("#mirror").style.opacity === "";
    return { rejected, y, accepted, newY, held, covered, removed, life, restored, reports, same, reused, resumed };
  });
  assert.deepEqual(shutdown, { rejected:2, y:-154, accepted:0, newY:-4, held:true, covered:0,
    removed:true, restored:true, life:[true,false,"released","peer"], reports:["resume","focus","destroy"],
    same:0, reused:true, resumed:0 });
  console.log(browser.browserType().name(), "DPR", dpr, "intermediate pixels", samples[0]);
  await page.close();
}
// Exercise the production entry, native focus and bidirectional entry across two fields.
async function entryTest(browser) {
  const page = await browser.newPage({ viewport: { width:480, height:300 } });
  await page.goto("http://127.0.0.1:" + server.address().port);
  await page.evaluate(async () => {
    const { startApp } = await import("/js/nb_web_host.mjs");
    const { connectHostViews } = await import("/host_views.mjs");
    for (const side of ["before","after"]) {
      const link = document.createElement("input");
      link.id = side;
      link.style.position = "fixed";
      link.style.top = "265px";
      document.body[side === "before" ? "prepend" : "append"](link);
    }
    window.native = [];
    const fields = new Map([["fields", () => {
      const fieldset = document.createElement("div");
      fieldset.innerHTML = '<input id="from" aria-label="From"><input id="to" aria-label="To">';
      fieldset.onclick = () => window.native.push("fields");
      return fieldset;
    }], ["neighbor", () => {
      const neighbor = document.createElement("div");
      neighbor.onclick = () => window.native.push("neighbor");
      return neighbor;
    }]]);
    const canvas = document.querySelector("canvas");
    window.app = await startApp(canvas, document.querySelector("#mirror"), "/entry.wasm",
      { setup: ctx => window.adapter = connectHostViews(ctx, fields) });
  });
  const group = page.getByRole("group", { name: "Stations" });
  assert.equal(await group.ariaSnapshot(), '- group "Stations":\n  - textbox "From"\n  - textbox "To"');
  assert.equal((await page.locator("#mirror").ariaSnapshot()).match(/textbox /g)?.length, 2);
  await page.locator("#to").focus();
  await page.waitForFunction(() => window.app.exports.focused() === 1, null, { timeout: 30000 });
  const focus = () => page.evaluate(() => document.activeElement.id);
  assert.equal(await focus(), "to");
  await page.keyboard.press("Tab");
  assert.equal(await focus(), "after");
  await page.keyboard.press("Shift+Tab");
  assert.equal(await focus(), "to");
  await page.keyboard.press("Shift+Tab");
  assert.equal(await focus(), "from");
  await page.keyboard.press("Shift+Tab");
  assert.equal(await focus(), "before");
  await page.keyboard.press("Tab");
  assert.equal(await focus(), "from");
  await page.keyboard.press("Tab");
  assert.equal(await focus(), "to");
  await page.keyboard.type("Bay");
  assert.equal(await page.locator("#to").inputValue(), "Bay");
  await page.mouse.click(420,200);
  assert.equal(await focus(), "to");
  const restored = await page.evaluate(() => {
    const to = document.querySelector("#to");
    to.setSelectionRange(1, 1);
    document.querySelector("canvas").focus();
    window.adapter.imports.view_action(1n,1n,1n,7);
    return [document.activeElement.id, to.selectionStart, to.selectionEnd];
  });
  assert.deepEqual(restored, ["to",1,1]);
  await page.mouse.click(400, 76);
  await page.mouse.click(275, 76);
  await page.mouse.click(150, 76);
  assert.deepEqual(await page.evaluate(() => [window.native, window.app.exports.downs(), window.app.exports.observed()]),
    [["neighbor", "fields"], 2, 2]);
  await page.evaluate(() => window.app.dispose());
  assert.equal(await page.locator("#mirror input").count(), 0);
  console.log(browser.browserType().name(), "DOM views, focus and AX passed");
  await page.close();
}

server.listen(0,"127.0.0.1");
await once(server,"listening");
try {
  for (const type of engines) {
    const browser = await type.launch({ headless:true });
    try { for (const scale of [1,2]) await run(browser, scale); await entryTest(browser); }
    finally { await browser.close(); }
  }
} finally { server.close(); }
