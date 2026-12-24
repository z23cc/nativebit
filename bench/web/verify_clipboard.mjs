// Who gets a paste on a page with two canvases and fields of its own. Real keys and the real clipboard:
// where the browser sends the event is what this is about.
import assert from "node:assert/strict";
import { once } from "node:events";
import { readFile } from "node:fs/promises";
import { createServer } from "node:http";
import { engines } from "./engines.mjs";

const js = new URL("../../platform/web/js/", import.meta.url);
const server = createServer(async (req, res) => {
  if (/^\/nb_[a-z_]+\.mjs$/.test(req.url)) {
    return res.writeHead(200, { "Content-Type": "text/javascript" }).end(await readFile(new URL("." + req.url, js)));
  }
  if (req.url !== "/") return res.writeHead(404).end();
  res.writeHead(200, { "Content-Type": "text/html" }).end(`<!doctype html>
    <p id="words">words of the page</p><input id="field">
    <canvas id="a" width="200" height="80"></canvas><canvas id="b" width="200" height="80"></canvas>`);
});

async function run(browser, forceTextarea) {
  const page = await browser.newPage();
  const errors = [];
  page.on("pageerror", error => errors.push(error.message));
  await page.goto("http://127.0.0.1:" + server.address().port);
  const editContext = await page.evaluate(async forceTextarea => {
    const { createInput } = await import("/nb_input_ime.mjs");
    const state = window.state = { pastes: [], prevented: null };
    window.inputs = {};
    for (const id of ["a", "b"]) {
      const input = window.inputs[id] = createInput(document.getElementById(id), (name, text) => {
        if (name === "nb_wb_push_paste") state.pastes.push([id, text]);
      }, { forceTextarea });
      input.imports.sync_ime_model(1, 1, 0, "", 0, 0);
    }
    window.addEventListener("paste", event => { state.prevented = event.defaultPrevented; });
    return Boolean(inputs.a.editContext);
  }, forceTextarea);
  const paste = async () => {
    await page.evaluate(() => { state.pastes = []; state.prevented = null; });
    await page.keyboard.press("ControlOrMeta+v");
    await page.waitForFunction(() => state.prevented !== null);
    return page.evaluate(() => [state.pastes, state.prevented]);
  };
  const field = page.locator("#field");
  const text = "real 贴📋";
  await field.fill(text);
  await field.press("ControlOrMeta+a");
  await field.press("ControlOrMeta+x");
  assert.equal(await field.inputValue(), "", "a field of the page cuts its own text");

  await page.click("#a");
  assert.deepEqual(await paste(), [[["a", text]], true], "a canvas after a field of the page");
  await page.click("#b");
  assert.deepEqual(await paste(), [[["b", text]], true], "only the canvas with the focus");
  await page.locator("#words").selectText();
  await page.evaluate(() => inputs.a.focus());
  assert.deepEqual(await paste(), [[["a", text]], true], "a canvas while text of the page is selected");

  await field.focus();
  assert.deepEqual(await paste(), [[], false], "a field of the page keeps its paste");
  assert.equal(await field.inputValue(), text);
  await page.evaluate(() => document.activeElement.blur());
  assert.deepEqual(await paste(), [[], false], "a paste into the page is not for a canvas");

  await page.evaluate(() => { inputs.a.dispose(); document.getElementById("a").tabIndex = 0; });
  await page.focus("#a");
  assert.deepEqual(await paste(), [[], false], "a disposed canvas takes no paste");
  await page.click("#b");
  assert.deepEqual(await paste(), [[["b", text]], true], "the other canvas still does");
  assert.deepEqual(errors, []);
  await page.close();
  return editContext;
}

server.listen(0, "127.0.0.1");
await once(server, "listening");
try {
  for (const engine of engines) {
    const browser = await engine.launch();
    try {
      const modes = [await run(browser, false), await run(browser, true)];
      assert.deepEqual(modes, [engine.name() === "chromium", false], "the ways of input that were checked");
      console.log("WEB_CLIPBOARD_PASS", engine.name());
    } finally {
      await browser.close();
    }
  }
} finally {
  server.close();
}
