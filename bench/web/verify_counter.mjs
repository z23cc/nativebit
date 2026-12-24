import assert from "node:assert/strict";
import { engines } from "./engines.mjs";

const url = process.argv[2];
const button = count => `[role="button"][aria-label="Add one. Clicks: ${count}"]`;

async function drawnCanvas(page, previous = null) {
  const result = await page.waitForFunction(before => {
    const canvas = document.querySelector("canvas");
    const ctx = canvas?.getContext("2d");
    if (!ctx || canvas.width < 32 || canvas.height < 32) return false;
    const { width, height } = canvas;
    if (before && (width === before[0] || height === before[1])) return false;
    const corner = ctx.getImageData(2, 2, 1, 1).data;
    const inside = ctx.getImageData(Math.floor(width / 4), Math.floor(height / 4), 1, 1).data;
    return corner[3] === 255 && inside[3] === 255 &&
      corner.some((value, index) => value !== inside[index]) && [width, height];
  }, previous);
  try {
    return await result.jsonValue();
  } finally {
    await result.dispose();
  }
}

async function clickCounter(page, count) {
  const box = await page.locator(button(count)).boundingBox();
  assert(box?.width && box.height, "Counter button needs a hit target");
  await page.mouse.click(box.x + box.width / 2, box.y + box.height / 2);
  await page.locator(button(count + 1)).waitFor({ state: "attached" });
}

async function checkIdle(page) {
  const before = await page.evaluate(async () => {
    await document.fonts.ready;
    const { count, nextFrame } = window.__counterRafProbe;
    let previous = count();
    let stable = 0;
    for (let i = 0; i < 120; i++) {
      await nextFrame();
      const current = count();
      stable = current === previous ? stable + 1 : 0;
      if (stable === 2) return current;
      previous = current;
    }
    throw new Error("Counter did not settle for two frames");
  });
  await new Promise(resolve => setTimeout(resolve, 10_000));
  const after = await page.evaluate(() => window.__counterRafProbe.count());
  assert.equal(after, before, "idle Counter requested another animation frame");
}

async function checkRemount(page) {
  const lifecycle = await page.evaluate(async () => {
    const canvas = document.querySelector("#app");
    const mirror = document.querySelector("#mirror");
    const host = window.__nbWebHost;
    const input = () => ({
      editContext: Boolean(canvas.editContext),
      textareas: document.querySelectorAll("textarea[data-nb-ime]").length,
    });
    const cleanup = () => ({
      ...input(),
      mirrorChildren: mirror.childElementCount,
      globalPresent: Object.hasOwn(window, "__nbWebHost"),
    });
    const mounted = input();
    host.dispose();
    const first = cleanup();
    host.dispose();
    const second = cleanup();

    const { startApp, pastePng } = await import(new URL("./js/nb_web_host.mjs", document.baseURI).href);
    const { connectStore } = await import(new URL("./js/store.mjs", document.baseURI).href);
    const next = await startApp(canvas, mirror, new URL("./web.wasm", document.baseURI),
      { debugGlobal: "__nbWebHost", pastePng,
        setup: ctx => connectStore(ctx, "nativebit-dev-state", { devOnly: true }) });
    return { mounted, first, second, remounted: input(), fresh: next !== host && window.__nbWebHost === next };
  });
  assert.equal(Number(lifecycle.mounted.editContext) + lifecycle.mounted.textareas, 1);
  const cleared = { editContext: false, textareas: 0, mirrorChildren: 0, globalPresent: false };
  assert.deepEqual(lifecycle.first, cleared, "dispose left Counter resources mounted");
  assert.deepEqual(lifecycle.second, cleared, "repeated dispose changed the cleaned state");
  assert(lifecycle.fresh, "remount did not install a fresh host");
  assert.deepEqual(lifecycle.remounted, lifecycle.mounted, "remount changed the default input route");

  await page.locator(button(0)).waitFor({ state: "attached" });
  await clickCounter(page, 0);
  await page.evaluate(async () => {
    await window.__counterRafProbe.nextFrame();
    await window.__counterRafProbe.nextFrame();
  });
  const labels = await page.locator('#mirror [role="button"]').evaluateAll(
    nodes => nodes.map(node => node.getAttribute("aria-label")));
  assert.deepEqual(labels, ["Add one. Clicks: 1"], "one click after remount should increment once");
}

for (const engine of engines) {
  const browser = await engine.launch();
  try {
    const page = await browser.newPage({ viewport: { width: 800, height: 600 }, deviceScaleFactor: 2 });
    page.setDefaultTimeout(12000);
    await page.addInitScript(() => {
      const nativeRaf = window.requestAnimationFrame.bind(window);
      let requests = 0;
      window.requestAnimationFrame = callback => {
        requests++;
        return nativeRaf(callback);
      };
      window.__counterRafProbe = {
        count: () => requests,
        // The test's settling frames bypass the counter.
        nextFrame: () => new Promise(resolve => nativeRaf(resolve)),
      };
    });
    const errors = [];
    page.on("pageerror", error => errors.push(error.message));
    const response = await page.goto(url);
    assert(response?.ok(), "Counter page did not load");
    assert.equal(await page.evaluate(() => getComputedStyle(document.documentElement).overscrollBehavior), "none");
    await page.locator(button(0)).waitFor({ state: "attached" });
    const initialSize = await drawnCanvas(page);
    await clickCounter(page, 0);
    // Rejected initializations must leave the existing count and input route intact.
    const refusals = await page.evaluate(() => {
      const { nb_wb_init } = window.__nbWebHost.exports;
      return [2048, 2048 | 4096, 2048 | 4096 | 8192].map(caps =>
        nb_wb_init(800, 600, 2, 8, caps));
    });
    assert.deepEqual(refusals, [4, 4, 4]);
    await page.setViewportSize({ width: 640, height: 480 });
    await drawnCanvas(page, initialSize);
    await clickCounter(page, 1);
    await checkIdle(page);
    assert.equal(await page.locator(button(2)).count(), 1);
    await checkRemount(page);
    assert.deepEqual(errors, []);
    console.log("WEB_COUNTER_PASS", engine.name());
  } finally {
    await browser.close();
  }
}
