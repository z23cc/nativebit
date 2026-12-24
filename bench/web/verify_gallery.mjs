import assert from "node:assert/strict";
import { mkdir } from "node:fs/promises";
import { join } from "node:path";
import { engines, fieldText } from "./engines.mjs";

const fieldShows = (field, text) => field.evaluate((el, text) => new Promise(done => {
  const check = () => (el.value ?? el.textContent) === text ? done() : requestAnimationFrame(check);
  check();
}), text);

const url = process.argv[2];
assert(url, "usage: node bench/web/verify_gallery.mjs <url>");
const screenshots = process.env.GALLERY_SCREENSHOTS;
if (screenshots) await mkdir(screenshots, { recursive: true });

async function canvasPoint(page, target) {
  const box = await target.boundingBox();
  assert(box?.width > 0 && box.height > 0, "missing canvas hit target");
  const point = { x: box.x + box.width / 2, y: box.y + box.height / 2 };
  const onCanvas = await page.evaluate(({ x, y }) =>
    document.elementFromPoint(x, y) === document.querySelector("#app"), point);
  assert(onCanvas, "pointer must hit the canvas");
  return point;
}

async function pointerClick(page, target) {
  const { x, y } = await canvasPoint(page, target);
  await page.mouse.click(x, y);
}

async function assertSettled(page) {
  await page.waitForFunction(() => !window.__nbWebHost.pendingFrame);
}

async function canvasBrightness(page) {
  return page.locator("#app").evaluate(canvas => {
    const { width, height } = canvas;
    const { data } = canvas.getContext("2d").getImageData(0, 0, width, height);
    let bright = 0, samples = 0;
    for (let y = 8; y < height; y += 16) {
      for (let x = 8; x < width; x += 16) {
        const offset = (y * width + x) * 4;
        if (data[offset + 3] !== 255) throw new Error("Gallery canvas is not opaque");
        bright += data[offset] + data[offset + 1] + data[offset + 2];
        samples++;
      }
    }
    return bright / (3 * samples);
  });
}

async function verifyNarrowKeyboard(page, height) {
  const width = 390;
  await page.setViewportSize({ width, height });
  assert((await page.goto(url))?.ok(), `Gallery did not reload at ${width}×${height}`);
  await page.waitForFunction(() => window.__nbWebHost?.acceptedFrames > 0);
  const mirror = page.locator("#mirror");
  const menu = mirror.getByRole("menu");
  const list = mirror.getByRole("listbox", { name: "Accent colors", exact: true });
  const current = name => mirror.locator(`[aria-label="Current: ${name}"]`, { hasText: `Current: ${name}` });
  const press = key => page.keyboard.press(key);

  await current("Iris").waitFor({ state: "attached" });
  await page.locator("#app").focus();
  // Tab through Theme, Sections, Add one and Display name to Sort. Opening the menu
  // proves Sort received focus; Escape restores it before the next Tab.
  for (let tab = 0; tab < 5; tab++) {
    await press("Tab");
    await assertSettled(page);
  }
  await press("Enter");
  await menu.waitFor({ state: "attached" });
  await press("Escape");
  await menu.waitFor({ state: "detached" });
  await press("Tab");
  await assertSettled(page);

  // From the initial Iris row, each Down must reveal the next row without changing the selection.
  for (let position = 2; position <= 24; position++) {
    await press("ArrowDown");
    await assertSettled(page);
    const target = list.locator(`[role="option"][aria-posinset="${position}"]`);
    const row = await target.boundingBox({ timeout: 2000 });
    const palette = await list.boundingBox();
    const visible = row?.width > 0 && row.height > 0 && palette &&
      row.y >= Math.max(0, palette.y) - 1 &&
      row.y + row.height <= Math.min(height, palette.y + palette.height) + 1;
    assert(visible, `${width}×${height}: ArrowDown did not reveal palette row ${position}`);
  }
  await current("Iris").waitFor({ state: "attached" });
  await press("Enter");
  await current("Slate").waitFor({ state: "attached" });
}

async function assertAriaReference(source, attribute, target) {
  const id = await target.getAttribute("id");
  assert(id, `${target} must have an id for ${attribute}`);
  assert.equal(await source.getAttribute(attribute), id, String(source));
}

async function assertTabPanel(mirror, selected) {
  const tabs = mirror.getByRole("tablist", { name: "Sections", exact: true });
  const labels = ["Basics", "Choices", "History", "Schedule", "Layers"];
  assert.deepEqual(await tabs.locator(":scope > [role=tab]").evaluateAll(nodes =>
    nodes.map(node => node.getAttribute("aria-label"))), labels);
  assert.equal(await mirror.getByRole("tabpanel").count(), 1);
  const panel = mirror.getByRole("tabpanel", { name: selected, exact: true });
  for (const name of labels) {
    const tab = tabs.getByRole("tab", { name, exact: true });
    assert.equal(await tab.getAttribute("aria-selected"), String(name === selected));
    assert.equal(await tab.getAttribute("aria-disabled"), String(name === "History"));
    if (name === selected) {
      await assertAriaReference(tab, "aria-controls", panel);
      await assertAriaReference(panel, "aria-labelledby", tab);
    } else {
      assert.equal(await tab.getAttribute("aria-controls"), null);
    }
  }
}

// An app used to wrap at its last Tab stop. Check exit and enter from real page controls.
async function throughPage(page) {
  await page.evaluate(() => {
    for (const side of ["before", "after"]) {
      const outside = document.createElement("input");
      outside.id = side;
      outside.style.position = "fixed";
      document.body[side === "before" ? "prepend" : "append"](outside);
    }
  });
  await page.keyboard.press("Tab");
  assert.equal(await page.evaluate(() => document.activeElement.id), "after");
  await page.focus("#before");
  await page.keyboard.press("Tab");
  await assertSettled(page);
  await page.evaluate(() => document.querySelectorAll("#before,#after").forEach(el => el.remove()));
}

async function verifyChoices(page, shot) {
  const mirror = page.locator("#mirror");
  const role = (kind, name) => mirror.getByRole(kind, { name, exact: true });
  const choices = role("tab", "Choices");
  const basics = role("tab", "Basics");
  const master = role("switch", "Enable alerts");
  const sound = role("switch", "Sound");
  const email = role("checkbox", "Email alerts");
  const desktop = role("checkbox", "Desktop alerts");
  const delivery = role("radiogroup", "Delivery");
  const radios = ["Instant", "Hourly", "Daily"].map(name =>
    delivery.getByRole("radio", { name, exact: true }));
  const [instant, hourly] = radios;
  const dependents = [email, desktop, ...radios];
  const checked = async (target, value) => {
    assert.equal(await target.getAttribute("aria-checked"), String(value), String(target));
  };
  const enabled = async (target, value) => {
    assert.equal(await target.getAttribute("aria-disabled"), String(!value), String(target));
  };
  const selected = async index => {
    for (const [i, radio] of radios.entries()) await checked(radio, i === index);
  };
  const press = async (...keys) => {
    for (const key of keys) {
      await page.keyboard.press(key);
      await assertSettled(page);
    }
  };
  const axPress = async (target, handled) => {
    const count = () => page.evaluate(() => window.__nbWebHost.axActionCount);
    const before = await count();
    await target.evaluate(node => node.click());
    await assertSettled(page);
    assert.equal(await count(), before + Number(handled), String(target));
  };
  const checkSegments = async () => {
    const boxes = await Promise.all(radios.map(radio => radio.boundingBox()));
    const first = boxes[0];
    for (const [i, box] of boxes.entries()) {
      assert(box && box.width > 0 && Math.abs(box.width - first.width) <= 1);
      assert.equal(box.y, first.y);
      if (i) assert(box.x >= boxes[i - 1].x + boxes[i - 1].width);
    }
  };
  const checkDependents = async (alerts, wantsEmail, wantsDesktop, radio) => {
    await checked(master, alerts);
    for (const target of dependents) await enabled(target, alerts && target !== hourly);
    await checked(email, wantsEmail);
    await checked(desktop, wantsDesktop);
    await selected(radio);
  };

  // Leave the list, then re-enter through Theme to Sections.
  await throughPage(page);
  const headings = await Promise.all([basics.boundingBox(), choices.boundingBox()]);
  await press("Tab", "ArrowRight");
  await delivery.waitFor({ state: "attached" });
  await assertTabPanel(mirror, "Choices");
  for (const [i, tab] of [basics, choices].entries()) {
    const box = await tab.boundingBox();
    assert.deepEqual([box.x, box.y], [headings[i].x, headings[i].y]);
  }
  assert.equal(await delivery.getAttribute("aria-checked"), null);
  assert.deepEqual(await delivery.locator(":scope > [role=radio]").evaluateAll(nodes =>
    nodes.map(node => node.getAttribute("aria-label"))), ["Instant", "Hourly", "Daily"]);
  const { width, height } = page.viewportSize();
  for (const target of [basics, choices, master, sound, delivery, ...dependents]) {
    const b = await target.boundingBox();
    assert(b?.width > 0 && b.height > 0 && b.x >= 0 && b.y >= 0 &&
      b.x + b.width <= width && b.y + b.height <= height, `${width}×${height}: ${target} is clipped`);
  }
  await checkDependents(true, true, false, 2);
  await enabled(sound, false);
  await checked(sound, false);
  await checkSegments();
  await shot("choices-light");

  await press("Tab", "Space");
  await checkDependents(false, true, false, 2);
  await axPress(email, false);
  await axPress(sound, false);
  const light = await canvasBrightness(page);
  await throughPage(page);
  await press("Space");
  await role("button", "Light theme").waitFor({ state: "attached" });
  assert((await canvasBrightness(page)) < light, "Choices canvas did not darken");
  await press("Tab", "ArrowLeft");
  await delivery.waitFor({ state: "detached" });
  await assertTabPanel(mirror, "Basics");
  await mirror.locator('[aria-label="Current: Slate"]').waitFor({ state: "attached" });
  await pointerClick(page, choices);
  await assertSettled(page);
  await checkDependents(false, true, false, 2);
  await press("Tab", "Space");
  await checkDependents(true, true, false, 2);
  await shot("choices-dark");

  await press("Tab", "Space");
  await checked(email, false);
  await press("Tab", "Space");
  await checked(desktop, true);
  await press("Tab", "Space");
  await selected(2);
  for (const [key, index] of [["ArrowRight", 0], ["ArrowDown", 2], ["ArrowLeft", 0], ["ArrowUp", 2]]) {
    await press(key);
    await selected(index);
  }
  await throughPage(page);
  await press("Space");
  await role("button", "Dark theme").waitFor({ state: "attached" });
  await pointerClick(page, instant);
  await assertSettled(page);
  await selected(0);
  await axPress(radios[2], true);
  await selected(2);
  await axPress(instant, true);

  await pointerClick(page, master);
  await assertSettled(page);
  await checkDependents(false, false, true, 0);
  await pointerClick(page, email);
  await assertSettled(page);
  await checked(email, false);
  await pointerClick(page, basics);
  await delivery.waitFor({ state: "detached" });
  await assertTabPanel(mirror, "Basics");
  await pointerClick(page, choices);
  await assertSettled(page);
  await checkDependents(false, false, true, 0);
  await press("Tab", "Space");
  await checkDependents(true, false, true, 0);

  const wide = { width: 960, height: 720 };
  await page.setViewportSize(wide);
  await page.waitForFunction(({ width, height }) => {
    const canvas = document.querySelector("#app");
    return canvas.width === width * devicePixelRatio && canvas.height === height * devicePixelRatio;
  }, wide);
  await assertSettled(page);
  await checkDependents(true, false, true, 0);
  const left = await master.boundingBox();
  const right = await delivery.boundingBox();
  assert(
    left && right && left.x + left.width < right.x &&
      left.y < right.y + right.height && right.y < left.y + left.height,
    "desktop Choices cards should sit side by side",
  );

  await pointerClick(page, instant);
  await assertSettled(page);
  await press("End");
  await selected(2);
  await press("Home");
  await selected(0);
  await checkSegments();
  await shot("choices-wide");

  // A screen reader puts DOM focus in the mirror. The canvas keys work there too, and DOM focus
  // follows the control they move to.
  const focused = async target =>
    assert(await target.evaluate(node => node === document.activeElement), `${target} lost DOM focus`);
  const focus = async target => {
    await target.focus();
    await assertSettled(page);
  };
  await focus(email);
  for (const value of [true, false]) {
    await press("Space");
    await checked(email, value);
  }
  await focus(instant);
  for (const [key, index] of [["ArrowRight", 2], ["ArrowDown", 0], ["End", 2], ["Home", 0]]) {
    await press(key);
    await selected(index);
    await focused(radios[index]);
  }
  await focus(choices);
  await press("ArrowLeft");
  await assertTabPanel(mirror, "Basics");
  await focused(basics);
  await press("ArrowRight");
  await assertTabPanel(mirror, "Choices");
  await focused(choices);
  for (const [key, before, after] of [["Enter", "Dark", "Light"], ["Space", "Light", "Dark"]]) {
    await focus(role("button", `${before} theme`));
    await press(key);
    await role("button", `${after} theme`).waitFor({ state: "attached" });
  }
}

// The runtime refuses the focus to a control outside the window. Keys pressed on its mirror element
// must not reach the control that has the focus instead.
async function verifyRefusedFocus(page) {
  await page.setViewportSize({ width: 390, height: 340 });
  assert((await page.goto(url))?.ok(), "Gallery page did not load");
  await page.waitForFunction(() => window.__nbWebHost?.acceptedFrames > 0);
  const mirror = page.locator("#mirror");
  const role = (kind, name) => mirror.getByRole(kind, { name, exact: true });
  const alerts = role("switch", "Enable alerts"), email = role("checkbox", "Email alerts");
  const radios = ["Instant", "Daily"].map(name => role("radio", name));
  const states = () => Promise.all([alerts, email, ...radios].map(node => node.getAttribute("aria-checked")));
  const pressOn = async (target, key) => {
    await target.evaluate(node => node.focus());
    await page.keyboard.press(key);
    await assertSettled(page);
  };
  await role("tab", "Choices").evaluate(node => node.click());
  await alerts.waitFor({ state: "attached" });
  await assertSettled(page);
  assert((await radios[0].boundingBox()).y >= 340, "the radio must be outside the window");
  const initial = await states();
  await pressOn(alerts, "Space");
  await pressOn(alerts, "Space");
  assert.deepEqual(await states(), initial, "two presses on the switch undo each other");
  for (const key of ["Space", "ArrowRight", "Enter"]) await pressOn(radios[0], key);
  assert.deepEqual(await states(), initial, "a refused focus must keep its keys from the focused switch");
  await pressOn(email, "Space");
  assert.deepEqual(await states(), initial.with(1, String(initial[1] !== "true")));
}

async function verifySchedule(page, shot) {
  const mirror = page.locator("#mirror");
  const role = (kind, name) => mirror.getByRole(kind, { name, exact: true });
  const schedule = role("tab", "Schedule");
  const combo = role("combobox", "Time zone");
  const language = role("combobox", "Language");
  const list = mirror.getByRole("listbox");
  const option = name => list.getByRole("option", { name, exact: true });
  const labels = ["London", "Paris", "Tokyo", "Sydney"];
  const actions = () => page.evaluate(() => window.__nbWebHost.axActionCount);
  const press = async (...keys) => {
    for (const key of keys) {
      await page.keyboard.press(key);
      await assertSettled(page);
    }
  };
  const axClicks = async (target, times, accepted = times) => {
    const before = await actions();
    await target.evaluate((node, times) => {
      // The mirror sees the same snapshot for both clicks in one task.
      for (let i = 0; i < times; i++) node.click();
    }, times);
    await assertSettled(page);
    assert.equal(await actions(), before + accepted, String(target));
  };
  const checkCombo = async (value, active) => {
    assert.equal(await combo.textContent(), value);
    assert.equal(await combo.getAttribute("aria-expanded"), String(Boolean(active)));
    assert.equal(await list.count(), Number(Boolean(active)));
    if (!active) {
      assert.equal(await combo.getAttribute("aria-controls"), null);
      assert.equal(await combo.getAttribute("aria-activedescendant"), null);
      return;
    }
    await assertAriaReference(combo, "aria-controls", list);
    await assertAriaReference(combo, "aria-activedescendant", option(active));
    assert.deepEqual(await list.locator(":scope > [role=option]").evaluateAll(nodes =>
      nodes.map(node => node.getAttribute("aria-label"))), labels);
    for (const name of labels) {
      const item = option(name);
      assert.equal(await item.getAttribute("aria-selected"), String(name === value));
      assert.equal(await item.getAttribute("aria-disabled"), String(name === "Paris"));
    }
  };

  await page.setViewportSize({ width: 390, height: 600 });
  await page.waitForFunction(() => {
    const canvas = document.querySelector("#app");
    return canvas.width === 390 * devicePixelRatio && canvas.height === 600 * devicePixelRatio;
  });
  await assertSettled(page);
  await axClicks(role("tab", "History"), 1, 0);
  await assertTabPanel(mirror, "Choices");
  await pointerClick(page, schedule);
  await assertSettled(page);
  await assertTabPanel(mirror, "Schedule");
  await checkCombo("London");
  assert.equal(await language.textContent(), "English");
  assert.equal(await language.getAttribute("aria-disabled"), "true");
  assert.equal(await language.getAttribute("aria-expanded"), "false");
  await axClicks(language, 1, 0);
  await pointerClick(page, language);
  await assertSettled(page);
  await checkCombo("London");
  await shot("schedule-light");

  await pointerClick(page, schedule);
  await assertSettled(page);
  await press("Tab", "Space");
  await checkCombo("London", "London");
  await press("ArrowDown");
  await checkCombo("London", "Tokyo");
  await axClicks(option("Paris"), 1, 0);
  await checkCombo("London", "Tokyo");
  await press("Escape");
  await checkCombo("London");
  await press("Enter", "ArrowDown", "ArrowUp");
  await checkCombo("London", "London");
  await press("ArrowDown", "Enter");
  await checkCombo("Tokyo");
  await press("Enter", "ArrowDown", "Tab");
  await checkCombo("Tokyo");
  const date = role("combobox", "Date");
  assert.equal(await date.textContent(), "2026-12-22");
  await press("Space");
  assert.equal(await date.getAttribute("aria-expanded"), "true");
  await press("ArrowRight", "Escape");
  assert.equal(await date.textContent(), "2026-12-22");
  await press("Enter", "ArrowRight", "Enter");
  assert.equal(await date.textContent(), "2026-12-23");
  assert.equal(await date.getAttribute("aria-expanded"), "false");
  await throughPage(page);
  await press("Space");
  await role("button", "Light theme").waitFor({ state: "attached" });
  await shot("schedule-dark");

  await axClicks(combo, 2);
  await checkCombo("Tokyo", "Tokyo");
  for (const target of [combo, language, ...labels.map(option)]) {
    const b = await target.boundingBox();
    assert(b?.width > 0 && b.height > 0 && b.x >= 0 && b.y >= 0 &&
      b.x + b.width <= 390 && b.y + b.height <= 600, `390×600: ${target} is clipped`);
  }
  await shot("schedule-open");
  await axClicks(combo, 2);
  await checkCombo("Tokyo");
  await axClicks(combo, 1);
  await checkCombo("Tokyo", "Tokyo");
  await axClicks(option("Sydney"), 1);
  await checkCombo("Sydney");

  await pointerClick(page, combo);
  await assertSettled(page);
  await checkCombo("Sydney", "Sydney");
  await pointerClick(page, option("Tokyo"));
  await assertSettled(page);
  await checkCombo("Tokyo");
  await pointerClick(page, combo);
  await assertSettled(page);
  await press("ArrowDown");
  await checkCombo("Tokyo", "Sydney");
  await page.mouse.click(1, 1);
  await assertSettled(page);
  await checkCombo("Tokyo");

  await axClicks(role("tab", "Choices"), 1);
  await assertTabPanel(mirror, "Choices");
  await combo.waitFor({ state: "detached" });
  await axClicks(schedule, 1);
  await assertTabPanel(mirror, "Schedule");
  await checkCombo("Tokyo");
  await page.setViewportSize({ width: 960, height: 720 });
  await page.waitForFunction(() => {
    const canvas = document.querySelector("#app");
    return canvas.width === 960 * devicePixelRatio && canvas.height === 720 * devicePixelRatio;
  });
  await assertSettled(page);
  assert.equal(await date.textContent(), "2026-12-23");
  await shot("schedule-wide");

  for (const caps of [1 << 11, (1 << 11) | (1 << 12)]) {
    const rejected = await page.evaluate(caps => {
      const host = window.__nbWebHost;
      const result = host.exports.nb_wb_init(800, 600, 1, 2, caps);
      return { result, sameHandle: window.__nbWebHost === host };
    }, caps);
    assert.deepEqual(rejected, { result: 4, sameHandle: true });
    await checkCombo("Tokyo");
  }
  await axClicks(combo, 1);
  await checkCombo("Tokyo", "Tokyo");
  await axClicks(option("Sydney"), 1);
  await checkCombo("Sydney");

  const checkFocusedCombo = async (value, active) => {
    assert.equal(await combo.evaluate(node => node.ownerDocument.activeElement === node), true);
    await checkCombo(value, active);
  };
  await combo.focus();
  await assertSettled(page);
  await checkFocusedCombo("Sydney");
  await press("ArrowDown");
  await checkFocusedCombo("Sydney", "Sydney");
  await press("ArrowUp");
  await checkFocusedCombo("Sydney", "Tokyo");
  await press("Enter");
  await checkFocusedCombo("Tokyo");
  await press("ArrowDown");
  await checkFocusedCombo("Tokyo", "Tokyo");
  await press("Home");
  await checkFocusedCombo("Tokyo", "London");
  await press("Space");
  await checkFocusedCombo("London");

  await page.setViewportSize({ width: 320, height: 480 });
  await page.waitForFunction(() => document.querySelector("#app").width === 320 * devicePixelRatio);
  await assertSettled(page);
  await pointerClick(page, combo);
  await assertSettled(page);
  await checkCombo("London", "London");
  for (const target of [schedule, combo, language, ...labels.map(option)]) {
    const b = await target.boundingBox();
    assert(b?.width > 0 && b.height > 0 && b.x >= 0 && b.y >= 0 &&
      b.x + b.width <= 320 && b.y + b.height <= 480, `320×480: ${target} is clipped`);
  }
  await shot("schedule-small");
}

async function verifyLayers(page, viewport, shot) {
  await page.setViewportSize(viewport);
  assert((await page.goto(url))?.ok(), "Gallery page did not load");
  await page.waitForFunction(() => window.__nbWebHost?.acceptedFrames > 0);
  const { width, height } = viewport;
  const mirror = page.locator("#mirror");
  const role = (kind, name) => mirror.getByRole(kind, { name, exact: true });
  const button = name => role("button", name);
  const layers = role("tab", "Layers");
  const review = button("Review changes");
  const show = button("Show toast");
  const dismiss = button("Dismiss toast");
  const tooltip = role("tooltip", "Preview before saving");
  const dialog = role("dialog", "Save changes?");
  const cancel = dialog.getByRole("button", { name: "Cancel", exact: true });
  const save = dialog.getByRole("button", { name: "Save", exact: true });
  const live = mirror.locator(':scope > [role="status"][aria-live="polite"]:not([data-nb-id])');
  const toast = label => mirror.locator(`[data-nb-id][aria-label="${label}"]`);
  const liveText = async () => (await live.allTextContents()).join("").trim();
  const press = async (...keys) => {
    for (const key of keys) {
      await page.keyboard.press(key);
      await assertSettled(page);
    }
  };
  const click = async target => {
    await pointerClick(page, target);
    await assertSettled(page);
  };
  const move = async (x, y) => {
    await page.mouse.move(x, y);
    await assertSettled(page);
  };
  const checkTip = async visible => {
    assert.equal(await tooltip.count(), Number(visible));
    if (visible) {
      await assertAriaReference(review, "aria-describedby", tooltip);
      assert.equal(await tooltip.getAttribute("aria-posinset"), null);
    } else {
      assert.equal(await review.getAttribute("aria-describedby"), null);
    }
  };
  const checkFocus = async target => {
    assert.equal(await target.evaluate(node => node.ownerDocument.activeElement === node),
      true, String(target));
  };
  const checkFits = async targets => {
    for (const target of targets) {
      const b = await target.boundingBox();
      assert(b?.width > 0 && b.height > 0 && b.x >= 0 && b.y >= 0 &&
        b.x + b.width <= width && b.y + b.height <= height,
        `${width}×${height}: ${target} is clipped`);
    }
  };
  const tag = `layers-${width}x${height}`;

  await click(layers);
  await assertTabPanel(mirror, "Layers");
  await checkFits([layers, review, show, dismiss]);
  assert.equal(await dismiss.getAttribute("aria-disabled"), "true");
  assert.equal(await live.count(), 1);
  await checkTip(false);

  const point = await canvasPoint(page, review);
  await press("Tab");
  await checkTip(true);
  await checkFits([tooltip]);
  await shot(`${tag}-tooltip`);
  await move(point.x, point.y);
  await press("Escape");
  await checkTip(false);
  await move(1, 1);
  await move(point.x, point.y);
  await checkTip(false);
  await press("Tab");
  await checkTip(false);
  await move(1, 1);
  await move(point.x, point.y);
  await checkTip(true);
  await move(1, 1);
  await checkTip(false);

  await press("Shift+Tab", "Space");
  assert.equal(await dialog.getAttribute("aria-modal"), "true");
  assert.equal(await tooltip.count(), 0);
  assert.equal(await review.count(), 0);
  assert.equal(await liveText(), "");
  await checkFits([dialog, cancel, save]);
  await shot(`${tag}-dialog`);
  await press("Escape");
  assert.equal(await dialog.count(), 0);
  await press("Enter");
  await dialog.waitFor({ state: "attached" });
  await press("Enter");
  assert.equal(await dialog.count(), 0, "Enter should activate the initially focused Cancel");
  assert.equal(await liveText(), "");
  await click(review);
  await dialog.waitFor({ state: "attached" });
  await page.mouse.click(1, 1);
  await assertSettled(page);
  assert.equal(await dialog.count(), 0);
  assert.equal(await liveText(), "");

  await press("Enter", "Shift+Tab", "Enter");
  assert.equal(await dialog.count(), 0);
  assert.equal(await liveText(), "Changes saved", "Shift+Tab should wrap from Cancel to Save");
  await checkTip(false);
  await checkFits([toast("Changes saved")]);
  assert.equal(await dismiss.getAttribute("aria-disabled"), "false");
  await click(show);
  assert.equal(await toast("Changes saved").count(), 0);
  assert.equal(await liveText(), "Preview ready");
  const preview = toast("Preview ready");
  const firstId = await preview.getAttribute("data-nb-id");
  assert.equal(await live.getAttribute("aria-atomic"), "true");
  const firstRegion = await live.elementHandle();
  await press("Enter");
  assert.notEqual(await preview.getAttribute("data-nb-id"), firstId);
  const repeatedText = await live.textContent();
  assert.equal(await firstRegion.evaluate(el => el.isConnected), true, "Repeat retains the live region");
  await firstRegion.dispose();
  assert.equal(await liveText(), "Preview ready");
  await checkTip(false);
  await checkFits([preview]);
  await shot(`${tag}-status`);
  await button("Dark theme").evaluate(node => node.click());
  await button("Light theme").waitFor({ state: "attached" });
  assert.equal(await live.textContent(), repeatedText, "Unchanged status should not be reannounced");
  await press("Tab", "Space");
  assert.equal(await preview.count(), 0);
  assert.equal(await liveText(), "");
  assert.equal(await dismiss.getAttribute("aria-disabled"), "true");
  await click(show);
  const actions = () => page.evaluate(() => window.__nbWebHost.axActionCount);
  const beforeReview = await actions();
  await review.evaluate(node => node.click());
  await dialog.waitFor({ state: "attached" });
  assert.equal(await actions(), beforeReview + 1);
  assert.equal(await preview.count(), 0);
  assert.equal(await liveText(), "");
  await cancel.focus();
  await assertSettled(page);
  await checkFocus(cancel);
  await press("Tab");
  await checkFocus(save);
  await press("Shift+Tab");
  await checkFocus(cancel);
  await press("Escape");
  await dialog.waitFor({ state: "detached" });
  await checkFocus(review);
  await checkTip(true);

  await review.evaluate(node => node.click());
  await dialog.waitFor({ state: "attached" });
  await cancel.focus();
  await assertSettled(page);
  await checkFocus(cancel);
  await press("Enter");
  await dialog.waitFor({ state: "detached" });
  await checkFocus(review);
  await checkTip(true);
  assert.equal(await liveText(), "");

  await click(review);
  await click(cancel);

  const opener = button("Preview message");
  if (width === 960) {
    const sync = button("Sync complete");
    await checkFits([opener]);
    await opener.focus();
    await assertSettled(page);
    await press("Enter");
    await checkFits([sync]);
    const panel = role("dialog", "Sample notifications");
    assert.equal(await panel.getAttribute("aria-modal"), null);
    await checkFocus(sync);
    await press("Escape");
    assert.equal(await sync.count(), 0);
    await checkFocus(opener);
    assert.equal(await liveText(), "");

    await click(opener);
    await click(sync);
    assert.equal(await sync.count(), 0);
    assert.equal(await liveText(), "Sync complete");
    await checkFits([toast("Sync complete")]);
    await click(dismiss);
  } else {
    assert.equal(await opener.count(), 0);
  }

  await click(show);
  await click(role("tab", "Schedule"));
  await assertTabPanel(mirror, "Schedule");
  assert.equal(await preview.count(), 0);
  assert.equal(await liveText(), "");
}

async function verify(page, engine) {
  const errors = [];
  page.on("pageerror", error => errors.push(error.message));
  assert((await page.goto(url))?.ok(), "Gallery page did not load");
  await page.waitForFunction(() => window.__nbWebHost?.acceptedFrames > 0);
  const canvas = page.locator("#app");
  const mirror = page.locator("#mirror");
  const role = (kind, name) => mirror.getByRole(kind, { name, exact: true });
  const button = name => role("button", name);
  const field = name => role("textbox", name);
  const staticText = label => mirror.locator(`[aria-label="${label}"]`, { hasText: label });
  const add = button("Add one");
  const reset = button("Reset");
  const disabled = button("Disabled");
  const input = field("Display name");
  const submitted = field("Last submitted");
  const sort = button("Sort");
  const menu = mirror.getByRole("menu");
  const list = role("listbox", "Accent colors");
  const option = name => list.getByRole("option", { name, exact: true });
  const count = n => staticText(`Count: ${n}`).waitFor({ state: "attached" });
  const current = name => staticText(`Current: ${name}`).waitFor({ state: "attached" });
  const press = key => page.keyboard.press(key);
  const axPress = target => target.evaluate(node => node.click());
  const axActions = () => page.evaluate(() => window.__nbWebHost.axActionCount);
  const shot = mode => screenshots && page.screenshot({ path: join(screenshots, `${engine}-${mode}.png`) });

  await button("Dark theme").waitFor({ state: "attached" });
  const versions = await page.evaluate(() => Array.from({ length: 6 }, (_, index) =>
    window.__nbWebHost.exports.nb_wb_protocol_version(index)));
  // Index 4 is the NBAX version: Signal entries publish v7.
  assert.deepEqual(versions, [1, 1, 1, 1, 7, 1]);
  await assertTabPanel(mirror, "Basics");
  await count(0);
  await current("Iris");
  assert.equal(await reset.getAttribute("aria-disabled"), "true");
  assert.equal(await disabled.getAttribute("aria-disabled"), "true");
  assert.equal(await input.getAttribute("aria-disabled"), "false");
  assert.equal(await input.getAttribute("aria-multiline"), "false");
  assert.equal(await fieldText(input), "Ada");
  assert.equal(await submitted.getAttribute("aria-disabled"), "true");
  assert.equal(await submitted.getAttribute("aria-readonly"), "true");
  assert.equal(await fieldText(submitted), "");
  assert.equal(await option("Iris").getAttribute("aria-posinset"), "1");
  assert.equal(await option("Ocean").getAttribute("aria-posinset"), "2");
  assert.equal(await option("Ocean").getAttribute("aria-setsize"), "24");
  const light = await canvasBrightness(page);
  await shot("light");

  await canvas.focus();
  await press("Tab");
  await press("Space");
  await button("Light theme").waitFor({ state: "attached" });
  assert((await canvasBrightness(page)) < light, "theme switch did not darken the canvas");
  await shot("dark");
  await press("Tab");
  await assertSettled(page);
  await press("Tab");
  await assertSettled(page);
  await press("Tab");
  await assertSettled(page);
  const primary = await page.evaluate(() =>
    /Mac|iPhone|iPad|iPod/i.test(navigator.userAgentData?.platform || navigator.platform)
      ? "Meta" : "Control");
  await press(`${primary}+a`);
  await assertSettled(page);
  await page.keyboard.insertText("Grace");
  await fieldShows(input, "Grace");
  assert.equal(await fieldText(submitted), "", "editing alone must leave the submitted value unchanged");
  // A palette row cannot take the runtime's focus: with DOM focus on one, keys must not edit the field.
  const editor = await page.evaluateHandle(() => document.activeElement);
  await option("Ocean").focus();
  // Not Backspace: WebKit goes back in history for one nobody claims.
  await press("ArrowLeft");
  await press("Delete");
  await assertSettled(page);
  assert.equal(await fieldText(input), "Grace");
  await editor.evaluate(node => node.focus());
  await press("Enter");
  await fieldShows(submitted, "Grace");
  await press(`${primary}+a`);
  await page.keyboard.insertText("  ");
  await press("Enter");
  await assertSettled(page);
  assert.equal(await input.getAttribute("aria-invalid"), "true");
  await assertAriaReference(input, "aria-errormessage", mirror.getByText("Enter a name", { exact: true }));
  assert.equal(await fieldText(submitted), "Grace");
  await press(`${primary}+a`);
  await page.keyboard.insertText("Grace");
  await assertSettled(page);
  assert.equal(await input.getAttribute("aria-invalid"), null);
  assert.equal(await input.getAttribute("aria-errormessage"), null);
  await count(0);

  await press("Tab");
  await press("Enter");
  await menu.waitFor({ state: "attached" });
  const menuItem = name => menu.getByRole("menuitem", { name, exact: true });
  assert.equal(await menuItem("Palette order").getAttribute("aria-disabled"), "false");
  assert.equal(await menuItem("Reverse order").getAttribute("aria-disabled"), "false");
  const mostUsed = menuItem("Most used");
  assert.equal(await mostUsed.getAttribute("aria-disabled"), "true");
  const beforeDisabledItem = await axActions();
  await axPress(mostUsed);
  assert.equal(await axActions(), beforeDisabledItem);
  await press("ArrowDown");
  await press("Enter");
  await menu.waitFor({ state: "detached" });
  assert.equal(await option("Slate").getAttribute("aria-posinset"), "1");
  await current("Iris");
  await pointerClick(page, sort);
  await pointerClick(page, menuItem("Palette order"));
  await menu.waitFor({ state: "detached" });
  assert.equal(await option("Iris").getAttribute("aria-posinset"), "1");
  await pointerClick(page, option("Ocean"));
  await current("Ocean");
  const beforeAxRow = await axActions();
  await axPress(option("Iris"));
  await current("Iris");
  assert.equal(await axActions(), beforeAxRow + 1);

  await pointerClick(page, add);
  await count(1);
  await press("Space");
  await count(2);
  await press("Enter");
  await count(3);
  const beforeAxButton = await axActions();
  await axPress(add);
  await count(4);
  assert.equal(await axActions(), beforeAxButton + 1);
  await pointerClick(page, disabled);
  await axPress(disabled);
  await assertSettled(page);
  await count(4);
  assert.equal(await axActions(), beforeAxButton + 1);
  assert.equal(await reset.getAttribute("aria-disabled"), "false");
  await pointerClick(page, reset);
  await count(0);
  assert.equal(await reset.getAttribute("aria-disabled"), "true");

  const wideInput = await input.boundingBox();
  const wideList = await list.boundingBox();
  assert(wideInput.x + wideInput.width < wideList.x, "desktop panels should sit side by side");
  const narrow = { width: 390, height: 844 };
  await page.setViewportSize(narrow);
  await page.waitForFunction(({ width, height }) => {
    const canvas = document.querySelector("#app");
    return canvas.width === width * devicePixelRatio && canvas.height === height * devicePixelRatio;
  }, narrow);
  await assertSettled(page);
  const narrowField = await submitted.boundingBox();
  const narrowList = await list.boundingBox();
  assert(narrowField.y + narrowField.height < narrowList.y, "narrow palette should stack below the fields");
  assert(narrowList.x >= 0 && narrowList.x + narrowList.width <= narrow.width, "narrow palette should fit horizontally");
  assert.equal(await fieldText(submitted), "Grace");
  await button("Light theme").waitFor({ state: "attached" });
  await current("Iris");
  await shot("narrow");

  for (const height of [844, 480, 600]) {
    await verifyNarrowKeyboard(page, height);
    if (height === 480) await shot("short");
  }
  await verifyChoices(page, shot);
  await verifySchedule(page, shot);
  for (const viewport of [{ width: 320, height: 480 }, { width: 960, height: 720 }]) {
    await verifyLayers(page, viewport, shot);
  }
  await verifyRefusedFocus(page);
  assert.deepEqual(errors, []);
}

for (const engine of engines) {
  const browser = await engine.launch();
  try {
    const page = await browser.newPage({ viewport: { width: 960, height: 720 } });
    page.setDefaultTimeout(12000);
    await verify(page, engine.name());
    console.log("WEB_GALLERY_PASS", engine.name());
  } finally {
    await browser.close();
  }
}
