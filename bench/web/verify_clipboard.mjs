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
    const state = window.state = { pastes: [], clips: [], prevented: null };
    window.inputs = {};
    for (const id of ["a", "b"]) {
      const input = window.inputs[id] = createInput(document.getElementById(id), (name, text, ...more) => {
        if (name === "nb_wb_push_paste") state.pastes.push([id, text]);
        if (name === "nb_wb_push_clip") state.clips.push([id, text, ...more]);
        // The tier of a key that the field with the focus takes for the clipboard.
        return name === "nb_wb_push_key" ? 3 : undefined;
      }, { forceTextarea, takesClip: () => id === "b" });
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

  // Formatted text, as `write_html` has it for its own reader. It arrives once and unchanged.
  const html = `<p data-nativebit="whole">a <strong>${forceTextarea}</strong></p><ul><li><input type="checkbox" checked disabled>b</li></ul>`;
  const words = "a " + forceTextarea;
  await page.evaluate(([text, html]) => {
    const { b } = inputs;
    document.getElementById("b").parentNode.addEventListener("keydown", event => {
      if (event.key === "c") b.imports.clipboard_write(text, html);
    }, { capture: true });
  }, [words, html]);
  await page.keyboard.press("ControlOrMeta+c");
  const press = async keys => {
    if (!isChromium || process.platform !== "darwin" || !keys.includes("Shift")) return page.keyboard.press(keys);
    // On macOS the Edit menu of Chrome sends this command for the key. Playwright sends the key alone.
    const client = await page.context().newCDPSession(page);
    const key = { modifiers: 4 + 8, key: "v", code: "KeyV", windowsVirtualKeyCode: 86 };
    await client.send("Input.dispatchKeyEvent", { ...key, type: "rawKeyDown", commands: ["pasteAndMatchStyle"] });
    await client.send("Input.dispatchKeyEvent", { ...key, type: "keyUp" });
  };
  const pasteClip = async keys => {
    await page.evaluate(() => { state.pastes = []; state.clips = []; });
    await press(keys);
    await page.waitForFunction(() => state.clips.length + state.pastes.length > 0);
    // A second one would come from the browser's own event or from the read that stands in for it.
    await page.waitForTimeout(200);
    return page.evaluate(() => [state.pastes, state.clips]);
  };
  const isChromium = browser.browserType().name() === "chromium";
  await page.evaluate(() => {
    document.addEventListener("paste", event => { state.hasHtml = event.clipboardData.types.includes("text/html"); }, true);
  });
  const [plain, clips] = await pasteClip("ControlOrMeta+v");
  assert.equal(plain.length + clips.length, 1, "one paste");
  assert.deepEqual([...plain, ...clips][0].slice(0, 2), ["b", words]);
  // The clipboard of a WebKit without a window may have text alone.
  if (isChromium || await page.evaluate(() => state.hasHtml)) {
    assert.ok(clips[0]?.[2].includes(html), "the HTML is as it was written");
    assert.equal(clips[0][3], 0);
  }
  // WebKit has no event for this one and lets no test read the clipboard.
  if (isChromium) {
    assert.deepEqual(await pasteClip("ControlOrMeta+Shift+v"), [[], [["b", words, "", 1]]], "without formatting");
  }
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
