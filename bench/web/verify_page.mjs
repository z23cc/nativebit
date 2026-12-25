import assert from "node:assert/strict";
import { engines } from "./engines.mjs";
import { audit, fuzz, hostile, plain } from "./inline_inputs.mjs";

const [local, base] = process.argv.slice(2);
const leak = base + "/leak";
const svg = encodeURIComponent(`<svg xmlns="http://www.w3.org/2000/svg" width="4" height="4"><image href="${leak}/svg"/></svg>`);
const report = `<style>@import url('${leak}/import'); p {color:rgb(17, 34, 51);background:url('${leak}/style')}</style>
  <meta http-equiv="refresh" content="0;url=${leak}/meta">
  <form action="${leak}/form"><button>Go</button></form>
  <p class="label" onclick="alert(1)">Report</p><a href="${leak}/link">Details</a>
  <img src="${leak}/image"><img src="data:image/svg+xml,${svg}">
  <title>hidden</title><script>hidden</script><!-- <b>hidden</b> -->
  <p inert title="a > b" class="weather">水位 < 2.5 m，风速 <5 kn</p>
  <table><tr><td rowspan="2">47</td></tr></table>`;

for (const engine of engines) {
  const browser = await engine.launch();
  try {
    const page = await browser.newPage({ ignoreHTTPSErrors: true });
    page.on("pageerror", e => { throw e; });
    await page.goto(local);
    const res = await page.evaluate(async base => {
      const { createRenderer } = await import("/js/nb_canvas_renderer.mjs");
      const { createMirror } = await import("/js/nb_aria_mirror.mjs");
      const { createInput } = await import("/js/nb_input_ime.mjs");
      const { connectWebPages } = await import("/js/web_page.mjs");
      const canvas = document.querySelector("canvas"), mirror = document.querySelector("#mirror");
      const renderer = createRenderer(canvas, { accept() {} });
      const input = createInput(canvas, () => 0, { mirror });
      const mirrorHost = createMirror(mirror, input);
      const ctx = { canvas, mirror, renderer, input, mirrorHost, wake() {} };
      const adapter = connectWebPages(ctx);
      const mod = await WebAssembly.compile(await (await fetch("/app.wasm")).arrayBuffer(),
        { builtins: ["js-string"], importedStringConstants: "_" });
      const host = { ...adapter.imports, ...renderer.imports };
      const app = ctx.exports = (await WebAssembly.instantiate(mod, { host })).exports;
      window.app = app;
      return [app.unsupported(), app.load(base + "/denied"), app.load("http://example.com/home"),
        document.querySelectorAll("iframe").length, app.load(base + "/home"), app.step()];
    }, base);
    assert.deepEqual(res, [1,0,0,0,1,0]);
    await page.waitForFunction(() => !app.loading());
    assert.equal(await page.locator("iframe").getAttribute("sandbox"), "allow-scripts allow-same-origin allow-forms");
    const frame = page.frameLocator("iframe");
    let downloads = 0;
    page.on("download", () => downloads++);
    await frame.getByText("new").click();
    await frame.getByText("download").click();
    assert.equal(page.context().pages().length, 1);
    // A browser cannot see or veto a redirect in an approved cross-origin frame.
    assert.equal(await page.evaluate(u => app.load(u), base + "/jump"), 1);
    await page.waitForEvent("framenavigated", {predicate:f => f.url() === base + "/denied", timeout:5000})
      .catch(e => { if (!page.frames().some(f=>f.url()===base+"/denied")) throw e; });
    assert.equal(await page.evaluate(s => app.inline(s), report), 1);
    await page.waitForFunction(() => !app.loading());
    assert.equal(await page.locator("iframe").getAttribute("sandbox"), "");
    assert.equal(downloads, 0);
    assert.equal(await frame.locator("p.label").evaluate(el=>getComputedStyle(el).color),"rgb(17, 34, 51)");
    assert.equal(await frame.locator("script,form,a,base,meta[http-equiv=refresh],[onclick]").count(), 0);
    assert.equal(await frame.locator("img[src]").count(), 1);
    assert.equal(await frame.locator(".weather").textContent(), "水位 < 2.5 m，风速 <5 kn");
    assert.ok(!(await frame.locator("body").textContent()).includes("hidden"));
    const show = async html => {
      assert.equal(await page.evaluate(s => app.inline(s), html), 1);
      await page.waitForFunction(() => !app.loading());
    };
    const inputs = [...hostile(base), ...fuzz(base, 11, 6000)];
    const bad = [];
    // Each input makes an iframe, and a browser frees them only between tasks.
    for (let i = 0; i < inputs.length; i += 2000) bad.push(...await page.evaluate(([list, source]) => {
      const audit = eval(`(${source})`), bad = [];
      for (const s of list) {
        const found = app.inline(s) === 1 ? audit(new DOMParser().parseFromString(
          document.querySelector("iframe").srcdoc, "text/html").documentElement) : ["refused"];
        if (found.length) bad.push([found, s]);
      }
      return bad;
    }, [inputs.slice(i, i + 2000), String(audit)]));
    const live = [], changed = [];
    for (const s of hostile(base)) {
      await show(s);
      const found = await frame.locator("html").evaluate(audit);
      if (found.length) live.push([found, s]);
    }
    for (const [name, s] of Object.entries(plain)) {
      await show(s);
      const text = await frame.locator("body").innerText();
      const want = await page.evaluate(s => {
        const f = document.createElement("iframe");
        f.sandbox = "allow-same-origin";
        document.body.append(f);
        f.contentDocument.write(s);
        f.contentDocument.close();
        const text = f.contentDocument.body.innerText;
        f.remove();
        return text;
      }, s);
      if (text !== want) changed.push([name, text]);
      if (s.includes("rgb(1,2,3)") &&
          await frame.locator("p").last().evaluate(e => getComputedStyle(e).color) !== "rgb(1, 2, 3)") changed.push([name, "no style"]);
    }
    // Quadratic work on the largest input takes minutes, linear work a few milliseconds.
    const slow = await page.evaluate(() => ["<", "<p ", "<p a='", "<p a=\"", "<style", "<style>", "</style", "<style></style>", "<style></styl",
      "<script></scrip", "<title><", "<!--", "<!--->", "<!", "<?", "</", "</ ", "<p class='<>'>"].map(s => {
      const text = s.repeat(524288 / s.length), start = performance.now();
      app.inline(text);
      return [s, Math.round(performance.now() - start)];
    }).filter(x => x[1] > 1000));
    console.log(engine.name(), "inline inputs", inputs.length, "violations", bad.flatMap(x => x[0]).length, "in", bad.length, "live", live.length, "changed", changed.length, "slow", slow.length);
    assert.deepEqual({ bad: bad.slice(0, 5), live: live.slice(0, 5), changed, slow }, { bad: [], live: [], changed: [], slow: [] });
    assert.equal(await page.evaluate(u => app.load_still(u), base + "/script?web"), 1);
    await page.waitForFunction(() => !app.loading_still());
    const still = page.locator("iframe[src*='script']");
    assert.equal(await still.getAttribute("sandbox"), "allow-same-origin allow-forms");
    assert.equal(await page.frames().find(f => f.url().endsWith("/script?web")).title(), "Before");
    assert.equal(await page.evaluate(() => {app.close();return document.querySelectorAll("iframe").length;}), 0);
    console.log(engine.name(), "iframe grant, sandbox, static page and teardown PASS");
  } finally { await browser.close(); }
}
