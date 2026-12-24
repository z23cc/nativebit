import { strict as assert } from "node:assert";
import { createServer } from "node:http";
import { readFile } from "node:fs/promises";
import { engines } from "./engines.mjs";

const source = await readFile(new URL("../../platform/web/history.mjs", import.meta.url));
let version = 1;
const server = createServer((req, res) => {
  if (req.url === "/worker.js") {
    res.setHeader("Content-Type", "text/javascript");
    res.setHeader("Cache-Control", "no-store");
    return res.end(`// version ${version}
      onmessage = e => { if (e.data === "nb:activate") e.waitUntil(self.skipWaiting()); };
      onactivate = e => e.waitUntil(clients.claim());`);
  }
  if (req.url === "/history.mjs") {
    res.setHeader("Content-Type", "text/javascript");
    return res.end(source);
  }
  res.setHeader("Content-Type", "text/html");
  res.end('<title>Site</title><meta name="description" content="Original"><canvas></canvas>');
});
await new Promise(resolve => server.listen(0, "127.0.0.1", resolve));
const url = "http://127.0.0.1:" + server.address().port;
try {
  for (const engine of engines) {
    const browser = await engine.launch({ headless: true });
    try {
      const page = await browser.newPage();
      await page.goto(url);
      const actual = await page.evaluate(async () => {
        const {connectHistory} = await import("/history.mjs");
        const hooks = connectHistory({ canvas: document.querySelector("canvas") });
        const {page_head: mount, page_drop: drop} = hooks.imports;
        const state = () => [document.title,document.querySelector("meta[name=description]").content,
          document.querySelector("link[rel=canonical]")?.href ?? "",document.documentElement.lang];
        const first = mount("Inbox", "/inbox", "Mail", "", "", "en");
        const second = mount("<b>x</b>", "/read", "<script>oops</script>", "a,b", "noindex", "de");
        const result = [state(), document.querySelectorAll("script,b").length];
        for (const bad of ["//elsewhere.invalid", "javascript:alert(1)", "blob:"+location.origin+"/id"])
          result.push(mount("Bad", bad, "", "", "", ""));
        drop(second);
        result.push(state());
        const third = mount("Third", "", "", "", "", "");
        drop(first);
        result.push(state());
        hooks.dispose();
        drop(third);
        result.push(state());
        return result;
      });
      assert.deepEqual(actual, [
        ["<b>x</b>", "<script>oops</script>", url+"/read", "de"],0,0,0,0,
        ["Inbox", "Mail", url+"/inbox", "en"], ["Third","Original","",""], ["Site","Original","",""],
      ]);
      console.log("PAGE_HEAD_PASS",engine.name());
      await updates(await browser.newContext());
      console.log("PAGE_UPDATE_PASS",engine.name());
    } finally { await browser.close(); }
  }
} finally { server.close(); }

async function updates(context) {
  const open = async () => {
    const p = await context.newPage();
    await p.addInitScript(() => sessionStorage.loads = Number(sessionStorage.loads || 0) + 1);
    await p.goto(url);
    await p.evaluate(async () => {
      const {connectHistory} = await import("/history.mjs");
      const sw = navigator.serviceWorker;
      window.registration = await sw.register("/worker.js");
      await sw.ready;
      if (!sw.controller) await new Promise(resolve => sw.addEventListener("controllerchange", resolve, {once:true}));
      window.seen = 0;
      window.hooks = connectHistory({canvas:document.querySelector("canvas"), wake(){}}, {registration});
      if (!hooks.imports.update_watch(() => seen++)) throw Error("watch failed");
    });
    return p;
  };
  const a = await open();
  version++;
  await a.evaluate(() => registration.update());
  await a.waitForFunction(() => seen === 1);
  const b = await open(); // Already waiting on mount.
  await b.waitForFunction(() => seen === 1);
  await b.evaluate(() => navigator.serviceWorker.oncontrollerchange = () => window.changed = true);
  const loaded = a.waitForEvent("load");
  assert.deepEqual(await a.evaluate(() => [hooks.imports.update_take(),hooks.imports.update_take()]), [1,0]);
  await loaded;
  await b.waitForFunction(() => window.changed);
  assert.equal(await a.evaluate(() => sessionStorage.loads), "2");
  assert.equal(await b.evaluate(() => sessionStorage.loads), "1");
  assert.equal(await b.evaluate(() => hooks.imports.update_take()), 0);
  await context.close();
}
