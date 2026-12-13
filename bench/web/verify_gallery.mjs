import assert from "node:assert/strict";
import { mkdir } from "node:fs/promises";
import { join } from "node:path";
import { chromium, webkit } from "playwright";

const url = process.argv[2];
assert(url, "usage: node bench/web/verify_gallery.mjs <url>");
const screenshots = process.env.GALLERY_SCREENSHOTS;
if (screenshots) await mkdir(screenshots, { recursive: true });

async function pointerClick(page, target) {
  const box = await target.boundingBox();
  assert(box?.width > 0 && box.height > 0, "missing canvas hit target");
  const point = { x: box.x + box.width / 2, y: box.y + box.height / 2 };
  const onCanvas = await page.evaluate(({ x, y }) =>
    document.elementFromPoint(x, y) === document.querySelector("#app"), point);
  assert(onCanvas, "pointer must hit the canvas");
  await page.mouse.click(point.x, point.y);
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
  // Tab through Theme, Add one and Display name to Sort. Opening the menu
  // proves Sort received focus; Escape restores it before the next Tab.
  for (let tab = 0; tab < 4; tab++) {
    await press("Tab");
    await assertSettled(page);
  }
  await press("Enter");
  await menu.waitFor({ state: "attached" });
  await press("Escape");
  await menu.waitFor({ state: "detached" });
  await press("Tab");
  await assertSettled(page);

  // NBAX v1 publishes row positions, without an active-descendant attribute.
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
  await count(0);
  await current("Iris");
  assert.equal(await reset.getAttribute("aria-disabled"), "true");
  assert.equal(await disabled.getAttribute("aria-disabled"), "true");
  assert.equal(await input.getAttribute("aria-disabled"), "false");
  assert.equal(await input.getAttribute("aria-multiline"), "false");
  assert.equal(await input.textContent(), "Ada");
  assert.equal(await submitted.getAttribute("aria-disabled"), "true");
  assert.equal(await submitted.getAttribute("contenteditable"), "false");
  assert.equal(await submitted.textContent(), "");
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
  const primary = await page.evaluate(() =>
    /Mac|iPhone|iPad|iPod/i.test(navigator.userAgentData?.platform || navigator.platform)
      ? "Meta" : "Control");
  await press(`${primary}+a`);
  await assertSettled(page);
  await page.keyboard.insertText("Grace");
  await input.filter({ hasText: /^Grace$/ }).waitFor({ state: "attached" });
  assert.equal(await submitted.textContent(), "", "editing alone must leave the submitted value unchanged");
  await press("Enter");
  await submitted.filter({ hasText: /^Grace$/ }).waitFor({ state: "attached" });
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
  assert.equal(await submitted.textContent(), "Grace");
  await button("Light theme").waitFor({ state: "attached" });
  await current("Iris");
  await shot("narrow");

  for (const height of [844, 600]) await verifyNarrowKeyboard(page, height);
  assert.deepEqual(errors, []);
}

for (const engine of [webkit, chromium]) {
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
