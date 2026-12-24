import assert from "node:assert/strict";
import { readFile } from "node:fs/promises";
import { devices } from "playwright";
import { engines } from "./engines.mjs";
import { countClipboardWrites, pasteDuringFocusChange } from "./paste.mjs";
import { checkRender, wrongBlanks } from "./render.mjs";
import { checkTurns, turnCases } from "./turns.mjs";

const url = process.argv[2];
const cases = turnCases(await readFile(new URL("../../platform/common/tests/turn_cases.inc", import.meta.url), "utf8"));
const editor = '#mirror [role="textbox"][aria-multiline="true"]';
const search = '#mirror [role="textbox"][aria-multiline="false"]';
const list = '#mirror [role="listbox"]';

async function center(page, selector) {
  const box = await page.locator(selector).boundingBox();
  assert(box?.width && box.height, selector);
  return { x: box.x + box.width / 2, y: box.y + box.height / 2 };
}

function compose(textarea, type, data) {
  return textarea.evaluate((node, args) => {
    node.dispatchEvent(new CompositionEvent(args.type, { data: args.data, bubbles: true }));
  }, { type, data });
}

async function check(page, engine) {
  await page.emulateMedia({ reducedMotion: "no-preference" });
  await page.goto(engine.name() === "webkit" ? url : url + "?forceTextarea=1");
  await page.waitForFunction(() => window.__nbWebHost || !document.querySelector("#failure").hidden);
  assert.equal(await page.locator("#failure").textContent(), "");
  assert.equal(await page.evaluate(() => __nbWebHost.reducedMotion), false);
  const canvas = page.locator("#workbench");
  // The editor's own node, which is a textarea in both ways that this runs in.
  const textarea = page.locator(editor);
  await page.locator(editor).waitFor({ state: "attached" });
  assert.equal(await page.locator("textarea[data-nb-ime]").count(), 1);
  assert(await page.locator(list + ' [role="option"][aria-setsize="100000"]').count() > 0);
  await page.setViewportSize({ width: 1180, height: 760 });
  await page.waitForFunction(() => {
    const canvas = document.querySelector("#workbench");
    return canvas.width === 1180 * devicePixelRatio && canvas.height === 760 * devicePixelRatio;
  });
  assert.equal(await canvas.evaluate(node => node.getContext("2d").getImageData(5, 5, 1, 1).data[3]), 255);

  const at = await center(page, editor);
  await page.mouse.click(at.x, at.y);
  await page.waitForFunction(selector => document.activeElement === document.querySelector(selector), editor);
  const initial = await page.locator(editor).inputValue();
  await page.keyboard.insertText("Test");
  await page.waitForFunction(selector => document.querySelector(selector).value.includes("Test"), editor);
  const before = await page.evaluate(() => [__nbWebHost.stat(1), __nbWebHost.stat(8), __nbWebHost.stat(12)]);
  // Synthetic composition events check the fallback bridge without an OS input method.
  await compose(textarea, "compositionstart", "");
  await compose(textarea, "compositionupdate", "ni");
  await page.waitForFunction(() => __nbWebHost.stat(5) === 1);
  const editorId = await page.locator(editor).getAttribute("data-nb-id");
  assert(editorId, "composing editor has no mirror ID");
  for (const width of [639, 640, 1180]) {
    await page.setViewportSize({ width, height: 760 });
    await page.waitForFunction(w =>
      document.querySelector("#workbench").width === w * devicePixelRatio && !__nbWebHost.pendingFrame, width);
    assert.equal(await page.locator(editor).getAttribute("data-nb-id"), editorId, `editor ID at width ${width}`);
    assert.deepEqual(await page.evaluate(() => [5, 12].map(k => __nbWebHost.stat(k))),
      [1, before[2]], `composition and IME session at width ${width}`);
    const field = await page.locator(editor).boundingBox();
    const rows = await page.locator(list).boundingBox();
    assert(width < 640 ? rows.y >= field.y + field.height : rows.x + rows.width <= field.x,
      `list placement at width ${width}: ${JSON.stringify({ field, rows })}`);
  }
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
  const field = await page.locator(editor).boundingBox();
  const top = field.y + await textarea.evaluate(el => parseFloat(el.style.paddingTop));
  await page.mouse.move(at.x, at.y);
  await page.mouse.wheel(0, 32);
  await page.waitForFunction(([selector, previous]) =>
    parseFloat(document.querySelector(selector).style.paddingTop) < previous, [editor, top - field.y]);
  const moved = field.y + await textarea.evaluate(el => parseFloat(el.style.paddingTop));
  assert(moved >= field.y && moved <= field.y + field.height, "IME anchor left the editor");
  assert(await textarea.evaluate(el => document.activeElement === el), "wheel moved IME focus");
  assert.deepEqual(await page.evaluate(() => [1, 2, 5, 12].map(k => __nbWebHost.stat(k))),
    [before[0], 0, 1, before[2]]);
  await compose(textarea, "compositionend", "你好");
  await page.waitForFunction(epoch => __nbWebHost.stat(1) === epoch + 1 && !__nbWebHost.stat(5), before[0]);
  const committed = await page.locator(editor).inputValue();
  assert(committed.includes("你好") && committed.length === initial.length + "Test你好".length);
  assert.equal(await page.evaluate(() => __nbWebHost.stat(2)), 0);

  const oldSearch = await page.locator(search).inputValue();
  await page.evaluate(pasteDuringFocusChange, { ...await center(page, search), marker: "late-paste" });
  await page.waitForFunction(session => __nbWebHost.stat(12) !== session, before[2]);
  assert.equal(await page.locator(search).inputValue(), oldSearch);
  assert.equal(await page.locator(editor).inputValue(), committed);
  await page.keyboard.insertText("ok");
  await page.waitForFunction(selector => document.querySelector(selector).value.includes("ok"), search);

  // Real keys and the real clipboard, which only Chromium wants permission for.
  if (engine.name() === "chromium") await page.context().grantPermissions(["clipboard-read", "clipboard-write"]);
  await page.evaluate(countClipboardWrites);
  const whole = await page.locator(search).inputValue();
  const becomes = (text, writes) => page.waitForFunction(([selector, text, writes]) =>
    document.querySelector(selector).value === text && __clipboardWrites === writes, [search, text, writes]);
  await page.keyboard.press("ControlOrMeta+a");
  await page.keyboard.press("ControlOrMeta+x");
  await becomes("", 1);
  await page.keyboard.press("ControlOrMeta+v");
  await becomes(whole, 1);
  await page.keyboard.press("ControlOrMeta+a");
  await page.keyboard.press("ControlOrMeta+c");
  await becomes(whole, 2);
  await page.keyboard.press("ArrowRight");
  await page.keyboard.press("ControlOrMeta+v");
  await becomes(whole + whole, 2);

  await page.emulateMedia({ reducedMotion: "reduce" });
  await page.waitForFunction(() => __nbWebHost.reducedMotion === true);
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

  await page.emulateMedia({ reducedMotion: "no-preference" });
  await page.waitForFunction(() => __nbWebHost.reducedMotion === false);
  const theme = page.getByRole("button", { name: "主题", exact: true });
  await theme.focus();
  await page.waitForFunction(() => !__nbWebHost.pendingFrame);
  for (const key of ["Enter", "Space"]) {
    const [dark, actions] = await page.evaluate(() => [__nbWebHost.stat(6), __nbWebHost.axActionCount]);
    await page.keyboard.press(key);
    await page.waitForFunction(old => __nbWebHost.stat(6) !== old, dark);
    assert.equal(await page.evaluate(() => __nbWebHost.axActionCount), actions + 1);
    assert(await theme.evaluate(el => document.activeElement === el), "theme activation moved focus");
    assert.equal(await page.locator(editor).inputValue(), committed);
  }
}

// More blanks than a line has room for leave the caret in the field, whether it wraps or scrolls.
async function checkTypedBlanks(page) {
  for (const selector of [editor, search]) {
    const at = await center(page, selector);
    await page.mouse.click(at.x, at.y);
    await page.keyboard.press("ControlOrMeta+a");
    const caret = async text => {
      await page.keyboard.insertText(text);
      await page.waitForFunction(([selector, text]) => !__nbWebHost.pendingFrame &&
        document.querySelector(selector).value.endsWith(text), [selector, text]);
      return page.locator(selector).evaluate(el => {
        const { x, y } = el.getBoundingClientRect();
        return { x: x + parseFloat(el.style.paddingLeft), y: y + parseFloat(el.style.paddingTop) };
      });
    };
    const word = await caret("word");
    const field = await page.locator(selector).boundingBox();
    const blanks = await caret(" ".repeat(400));
    assert(blanks.x > word.x && blanks.x < field.x + field.width && blanks.y === word.y,
      `caret behind blanks in ${selector}: ${JSON.stringify({ word, blanks, field })}`);
  }
}

async function checkMotionAfterDispose(page) {
  const probe = await page.evaluateHandle(() => {
    const host = __nbWebHost;
    host.dispose();
    const state = { host, frames: host.rafCount, changed: false };
    matchMedia("(prefers-reduced-motion: reduce)").addEventListener("change", event => {
      state.changed = event.matches;
    }, { once: true });
    return state;
  });
  await page.emulateMedia({ reducedMotion: "reduce" });
  await page.waitForFunction(state => state.changed, probe);
  assert(await probe.evaluate(({ host, frames }) =>
    host.disposed && !window.__nbWebHost && !host.pendingFrame && host.rafCount === frames),
    "motion change woke a disposed workbench");
  await probe.dispose();
}

async function checkTouch(page) {
  await page.emulateMedia({ reducedMotion: "reduce" });
  await page.goto(url);
  await page.locator(editor).waitFor({ state: "attached" });
  assert.equal(await page.evaluate(() => __nbWebHost.reducedMotion), true);
  // The editor's own node, which is a textarea in both ways that this runs in.
  const textarea = page.locator(editor);
  assert.equal(await page.locator("textarea[data-nb-ime]").count(), 1);
  assert.equal(await page.evaluate(() => __nbWebHost.stat(13) & 64), 64);
  const field = await page.locator(editor).boundingBox();
  const rows = await page.locator(list).boundingBox();
  const { width, height } = page.viewportSize();
  assert.equal(await page.getByRole("textbox", { name: "多行中文 IME 编辑器" }).count(), 1);
  for (const box of [field, rows]) {
    assert(box.x >= 0 && box.x + box.width <= width && box.y >= 0 && box.y + box.height <= height);
  }
  assert(field.width >= 280 && field.height >= 100, "phone editor must fit a usable line");
  assert(rows.height > 80 && rows.y >= field.y + field.height);
  const at = await center(page, editor);
  await page.touchscreen.tap(at.x, at.y);
  await page.waitForFunction(selector => document.activeElement === document.querySelector(selector), editor);
  const initial = await page.locator(editor).inputValue();
  const before = await page.evaluate(() => [2, 8, 12].map(k => __nbWebHost.stat(k)));
  await compose(textarea, "compositionstart", "");
  await compose(textarea, "compositionupdate", "ni");
  await page.waitForFunction(() => __nbWebHost.stat(5) === 1);
  // Separate frames expose premature focus changes on touch-down before the scroll threshold.
  const swipe = async selector => page.evaluate(async ({ x, y }) => {
    const canvas = document.querySelector("#workbench");
    for (const [type, dy] of [["pointerdown", 0], ["pointermove", 48], ["pointerup", 48]]) {
      canvas.dispatchEvent(new PointerEvent(type, {
        pointerId: 42, pointerType: "touch", isPrimary: true, button: 0,
        clientX: x, clientY: y - dy, cancelable: true,
      }));
      await new Promise(requestAnimationFrame);
    }
  }, await center(page, selector));
  await swipe(list);
  assert(await page.evaluate(() => __nbWebHost.stat(8)) > before[1]);
  const caret = () => textarea.evaluate(node => node.getBoundingClientRect().top + parseFloat(node.style.paddingTop));
  const top = await caret();
  await swipe(editor);
  const moved = await caret();
  assert(top > field.y && moved >= field.y && moved < top, `IME anchor did not follow editor scroll: ${top} → ${moved}`);
  for (const size of [{ width: 844, height: 390 }, { width: 640, height: 520 }, { width, height }]) {
    await page.setViewportSize(size);
    await page.waitForFunction(({ width, height }) => {
      const canvas = document.querySelector("#workbench");
      return canvas.width === width * devicePixelRatio && canvas.height === height * devicePixelRatio;
    }, size);
    const current = await page.locator(editor).boundingBox();
    assert(current.x + current.width <= size.width && current.height > 80,
      `editor at width ${size.width}: ${JSON.stringify(current)}`);
    assert.deepEqual(await page.evaluate(() => [2, 5, 12].map(k => __nbWebHost.stat(k))),
      [before[0], 1, before[2]]);
  }
  await compose(textarea, "compositionend", "你好");
  await page.waitForFunction(() => !__nbWebHost.stat(5));
  const value = await page.locator(editor).inputValue();
  assert.equal(value.replace("你好", ""), initial);
  const next = await center(page, search);
  await page.touchscreen.tap(next.x, next.y);
  await page.waitForFunction(session => __nbWebHost.stat(12) !== session, before[2]);
  await page.keyboard.insertText("mobile");
  await page.waitForFunction(selector => document.querySelector(selector).value.includes("mobile"), search);
  assert.equal(await page.locator(editor).inputValue(), value);
  const dark = await page.evaluate(() => __nbWebHost.stat(6));
  await page.getByRole("button", { name: "主题", exact: true }).evaluate(node => node.click());
  await page.waitForFunction(old => __nbWebHost.stat(6) !== old, dark);
}

for (const engine of engines) {
  const browser = await engine.launch();
  try {
    console.log(engine.name(), browser.version());
    const page = await browser.newPage({ viewport: { width: 1080, height: 720 }, deviceScaleFactor: 2 });
    page.setDefaultTimeout(12000);
    const errors = [];
    page.on("pageerror", error => errors.push(error.message));
    try {
      await check(page, engine);
      await checkTypedBlanks(page);
      assert.deepEqual(await page.evaluate(wrongBlanks), []);
      for (const scale of [1, 2]) await page.evaluate(checkRender, scale);
      assert.deepEqual((await page.evaluate(checkTurns, { cases })).failures, []);
      await checkMotionAfterDispose(page);
      console.log("WEB_RENDER_PASS", engine.name());
    } catch (error) {
      console.error(await page.evaluate(() => ({
        stats: [0, 1, 2, 5, 8, 12].map(k => window.__nbWebHost?.stat(k)),
        pending: window.__nbWebHost?.pendingFrame,
      })), errors);
      throw error;
    }
    assert.deepEqual(errors, []);
    console.log("WEB_FALLBACK_PASS", engine.name());
    const phone = await browser.newPage(devices["iPhone 13"]);
    phone.setDefaultTimeout(12000);
    phone.on("pageerror", error => errors.push(error.message));
    await checkTouch(phone);
    assert.deepEqual(errors, []);
    console.log("WEB_TOUCH_PASS", engine.name());
  } finally {
    await browser.close();
  }
}
