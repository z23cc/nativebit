import assert from "node:assert/strict";
import { engines } from "./engines.mjs";

const [, , origin, root] = process.argv;
const base = origin + "/app";
const deep = "/orders/42/details?sort=desc#paid";
for (const engine of engines) {
  const chromium = engine.name() === "chromium";
  const browser = await engine.launch({ headless: true,
    ...(chromium ? { channel: "chromium" } : {}),
    ignoreDefaultArgs: chromium ? ["--disable-back-forward-cache"] : [] });
  try {
    const p = await browser.newPage();
    p.setDefaultTimeout(6000);
    const errors = [], paths = [], dialogs = [];
    let accept = false;
    let dismissed;
    const cancelled = new Promise(resolve => { dismissed = resolve; });
    p.on("dialog", async d => {
      dialogs.push(d.type());
      if (accept) await d.accept(); else { await d.dismiss(); dismissed(); }
    });
    p.on("pageerror", e => { console.error(e); errors.push(e.message); });
    p.on("response", r => {
      if (!r.url().startsWith("http")) return;
      paths.push(new URL(r.url()).pathname);
      if (r.status() >= 400) errors.push(r.url());
      if (r.request().resourceType() !== "document" && /text\/html/.test(r.headers()["content-type"])) errors.push(r.url());
    });
    await p.addInitScript(() => {
      const bound = new Set();
      for (const name of ["addEventListener", "removeEventListener"]) {
        const original = window[name];
        window[name] = function (type, f, ...args) {
          if (type === "beforeunload") name === "addEventListener" ? bound.add(f) : bound.delete(f);
          return original.call(this, type, f, ...args);
        };
      }
      window.guards = () => bound.size;
    });
    const current = async (path, prefix = base) => {
      await p.waitForFunction(path => window.app?.read() === path, path);
      assert.equal(p.url(), prefix + path);
    };
    const write = async (path, replace = false) => {
      assert.equal(await p.evaluate(([s, r]) => app.write(s, r), [path, replace]), 1);
      await current(path);
    };
    const travel = async url => {
      await p.goto(url);
      await p.waitForFunction(() => window.restored !== undefined);
      await p.goto(origin + "/away.html");
      await p.goBack({ waitUntil: "commit" });
      await p.waitForFunction(() => window.restored !== undefined);
      return p.evaluate(() => window.restored);
    };
    const baseline = await travel(origin + "/control.html");
    await p.goto(root + deep);
    await current(deep, root);
    await p.goto(base + deep);
    await current(deep);
    await p.reload();
    await current(deep);
    for (const file of ["app.mjs", "js/history.mjs", "web.wasm", "regular.ttf"]) {
      assert(paths.includes("/app/" + file), file);
      assert(paths.includes("/" + file), file);
    }
    assert.deepEqual(errors, []);
    assert.equal(await p.evaluate(() => connectHistory(ctx, { base: "/elsewhere/" }).imports.history_read()), "/");
    assert.equal(await p.evaluate(() => connectHistory(ctx, { base: "/app" }).imports.history_read()), deep);
    for (const base of ["http://[", "https://example.org/", "javascript:void(0)"]) {
      assert.equal(await p.evaluate(base => connectHistory(ctx, { base }).imports.history_write("/x", 0), base), "");
    }
    await p.click("button");
    await write("/next");
    await write("/two?x=1#detail", true);
    await p.goBack();
    await current(deep);
    await p.goForward();
    await current("/two?x=1#detail");
    await p.evaluate(path => app.back(path), deep);
    await current(deep);
    await p.evaluate(() => app.forward());
    await current("/two?x=1#detail");
    await p.evaluate(() => app.back("/orders"));
    await current("/orders");
    await p.evaluate(() => { location.hash = "row"; });
    await current("/orders#row");
    for (const path of ["//example.org", "https://example.org", "/\\evil", "javascript:void(0)", "/%2e%2e/out"]) {
      assert.equal(await p.evaluate(s => app.write(s, false), path), 0);
    }
    await current("/orders#row");
    await p.goto(base + "/index.html?nb-url=web%2Bnotes%3A%2Fnew");
    await current("/new");
    const failures = await p.evaluate(() => {
      let failed = 0;
      for (let i = 0; i < 200; i++) {
        const old = app.read(), path = "/burst/" + i;
        const ok = app.write(path, false);
        if (!ok) failed++;
        if (app.read() !== (ok ? path : old) || location.pathname !== "/app" + app.read()) throw Error("diverged at " + i);
      }
      const push = history.pushState;
      history.pushState = () => { throw new DOMException("quota", "SecurityError"); };
      try { if (app.write("/rejected", false)) throw Error("claimed success"); }
      finally { history.pushState = push; }
      return failed;
    });
    await p.goto(base + deep);
    await current(deep);
    await p.click("button");
    const guard = dirty => p.evaluate(d => {
      app.dirty(d);
      const e = new Event("beforeunload", { cancelable: true });
      dispatchEvent(e);
      return [guards(), e.defaultPrevented];
    }, dirty);
    assert.deepEqual(await guard(false), [0, false]);
    assert.deepEqual(await guard(true), [1, true]);
    assert.deepEqual(await guard(false), [0, false]);
    const restored = await travel(base + deep);
    if (chromium || baseline) assert.equal(restored, true);
    await current(deep);
    await p.click("button");
    await p.evaluate(() => app.dirty(true));
    // A cancelled navigation has no load event in WebKit.
    const leave = () => p.evaluate(() => { setTimeout(() => location.assign("/away.html"), 0); });
    const first = p.waitForEvent("dialog", { predicate: d => d.type() === "beforeunload" });
    await leave();
    await first;
    await cancelled;
    await current(deep);
    accept = true;
    await leave();
    await p.waitForURL(origin + "/away.html");
    assert.equal(p.url(), origin + "/away.html");
    assert.deepEqual(dialogs, ["beforeunload", "beforeunload"]);
    await p.goto(base + deep);
    await current(deep);
    assert.equal(await p.evaluate(() => { app.dirty(true); app.close(); hooks.dispose(); return guards(); }), 0);
    assert.deepEqual(errors, []);
    console.log(engine.name(), { failures, dialogs, restored, baseline });
  } finally { await browser.close(); }
}
