import assert from "node:assert/strict";
import { chromium, webkit } from "playwright";
import { pasteDuringFocusChange } from "./paste.mjs";

const url = process.argv[2];
const editor = '#mirror [role="textbox"][aria-multiline="true"]';
const search = '#mirror [role="textbox"][aria-multiline="false"]';
const list = '#mirror [role="listbox"]';

async function center(page, selector) {
  const box = await page.locator(selector).boundingBox();
  assert(box?.width && box.height, selector);
  return { x: box.x + box.width / 2, y: box.y + box.height / 2 };
}

async function check(page, engine) {
  await page.goto(engine === webkit ? url : url + "?forceTextarea=1");
  await page.waitForFunction(() => window.__nbWebHost || !document.querySelector("#failure").hidden);
  assert.equal(await page.locator("#failure").textContent(), "");
  const canvas = page.locator("#workbench");
  const textarea = page.locator("textarea[data-nb-ime]");
  await page.locator(editor).waitFor({ state: "attached" });
  assert.equal(await textarea.count(), 1);
  assert(await page.locator(list + ' [role="option"][aria-setsize="100000"]').count() > 0);
  await page.setViewportSize({ width: 1180, height: 760 });
  await page.waitForFunction(() => {
    const canvas = document.querySelector("#workbench");
    return canvas.width === 1180 * devicePixelRatio && canvas.height === 760 * devicePixelRatio;
  });
  assert.equal(await canvas.evaluate(node => node.getContext("2d").getImageData(5, 5, 1, 1).data[3]), 255);

  const at = await center(page, editor);
  await page.mouse.click(at.x, at.y);
  await page.waitForFunction(() => document.activeElement === document.querySelector("textarea[data-nb-ime]"));
  const initial = await page.locator(editor).textContent();
  await page.keyboard.insertText("Test");
  await page.waitForFunction(selector => document.querySelector(selector).textContent.includes("Test"), editor);
  const before = await page.evaluate(() => [__nbWebHost.stat(1), __nbWebHost.stat(8), __nbWebHost.stat(12)]);
  // Synthetic composition events check the fallback bridge without an OS input method.
  const compose = (type, data) => textarea.evaluate((node, args) => {
    node.dispatchEvent(new CompositionEvent(args.type, { data: args.data, bubbles: true }));
  }, { type, data });
  await compose("compositionstart", "");
  await compose("compositionupdate", "ni");
  await page.waitForFunction(() => __nbWebHost.stat(5) === 1);
  await page.evaluate(async () => {
    const face = new FontFace("WorkbenchProbe", 'local("Times New Roman"),local("Liberation Serif"),local("DejaVu Serif")');
    document.fonts.add(face);
    await document.fonts.load('18px "WorkbenchProbe"');
    await document.fonts.ready;
  });
  const row = await center(page, list);
  await page.mouse.move(row.x, row.y);
  const wheelProbe = await page.evaluateHandle(({ editor, list }) => {
    const field = document.querySelector(editor);
    const positions = () => Array.from(document.querySelectorAll(`${list} [aria-posinset]`),
      option => option.getAttribute("aria-posinset")).join(",");
    const mutations = [];
    const observer = new MutationObserver(records => mutations.push(...records));
    observer.observe(field, { attributes: true });
    return { field, positions, before: positions(), mutations, observer };
  }, { editor, list });
  await page.mouse.wheel(0, 240);
  await page.waitForFunction(scroll => __nbWebHost.stat(8) !== scroll, before[1]);
  await page.waitForFunction(({ positions, before }) => {
    const after = positions();
    return Boolean(before && after && before !== after);
  }, wheelProbe);
  const { sameEditor, attributes } = await wheelProbe.evaluate(({ field, mutations, observer }, selector) => {
    mutations.push(...observer.takeRecords());
    observer.disconnect();
    return {
      sameEditor: document.querySelector(selector) === field,
      attributes: mutations.map(record => record.attributeName),
    };
  }, editor);
  await wheelProbe.dispose();
  assert(sameEditor, "wheel replaced the editor element during composition");
  assert.deepEqual(attributes, [], "wheel rewrote editor attributes during composition");
  assert.deepEqual(await page.evaluate(() => [1, 2, 5, 12].map(k => __nbWebHost.stat(k))),
    [before[0], 0, 1, before[2]]);
  await compose("compositionend", "你好");
  await page.waitForFunction(epoch => __nbWebHost.stat(1) === epoch + 1 && !__nbWebHost.stat(5), before[0]);
  const committed = await page.locator(editor).textContent();
  assert(committed.includes("你好") && committed.length === initial.length + "Test你好".length);
  assert.equal(await page.evaluate(() => __nbWebHost.stat(2)), 0);

  const oldSearch = await page.locator(search).textContent();
  await page.evaluate(pasteDuringFocusChange, { ...await center(page, search), marker: "late-paste" });
  await page.waitForFunction(session => __nbWebHost.stat(12) !== session, before[2]);
  assert.equal(await page.locator(search).textContent(), oldSearch);
  assert.equal(await page.locator(editor).textContent(), committed);
  await page.keyboard.insertText("ok");
  await page.waitForFunction(selector => document.querySelector(selector).textContent.includes("ok"), search);

  await page.keyboard.press("ControlOrMeta+k");
  await page.waitForFunction(() => __nbWebHost.stat(7) === 1);
  await page.keyboard.press("Escape");
  await page.waitForFunction(() => __nbWebHost.stat(7) === 0);

  await page.waitForFunction(() => !__nbWebHost.pendingFrame);
  const counters = () => page.evaluate(() => [__nbWebHost.rafCount, __nbWebHost.stat(0), __nbWebHost.stat(8)]);
  const idle = await counters();
  await new Promise(resolve => setTimeout(resolve, 350));
  assert.deepEqual(await counters(), idle, "idle must not submit frames");
  assert.equal(await page.evaluate(() => __nbWebHost.stat(1)), before[0] + 1);
}

for (const engine of [webkit, chromium]) {
  const browser = await engine.launch();
  try {
    console.log(engine.name(), browser.version());
    const page = await browser.newPage({ viewport: { width: 1080, height: 720 }, deviceScaleFactor: 2 });
    page.setDefaultTimeout(12000);
    const errors = [];
    page.on("pageerror", error => errors.push(error.message));
    try {
      await check(page, engine);
    } catch (error) {
      console.error(await page.evaluate(() => ({
        stats: [0, 1, 2, 5, 8, 12].map(k => window.__nbWebHost?.stat(k)),
        pending: window.__nbWebHost?.pendingFrame,
      })), errors);
      throw error;
    }
    assert.deepEqual(errors, []);
    console.log("WEB_FALLBACK_PASS", engine.name());
  } finally {
    await browser.close();
  }
}
