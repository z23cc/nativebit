// Text has one way into a field, whoever gave the field the focus: the pointer and the keys of the
// canvas, or a screen reader, which puts the DOM focus on the mirrored field. Real keys and frames.
import assert from "node:assert/strict";
import { execFileSync } from "node:child_process";
import { once } from "node:events";
import { readFile } from "node:fs/promises";
import { createServer } from "node:http";
import { fileURLToPath } from "node:url";
import { engines } from "./engines.mjs";

const root = new URL("../../", import.meta.url);
execFileSync("moon", ["build", "--target", "wasm-gc", "--release", "--strip", "tests/typing_web"],
  { cwd: fileURLToPath(root), stdio: "inherit" });
const wasm = await readFile(new URL("_build/wasm-gc/release/build/z23cc/nativebit_tests/typing_web/typing_web.wasm", root));
const only = process.env.TYPING_CASE;

const style = "position:absolute;top:0;width:480px;height:700px;";
const html = `<!doctype html><body style="margin:0">${["a", "b"].map((id, i) => `
  <canvas id="${id}" style="${style}left:${i * 500}px"></canvas>
  <div id="${id}-mirror" style="${style}left:${i * 500}px;opacity:0;pointer-events:none;overflow:hidden"></div>`).join("")}
  <input id="page" style="position:absolute;top:710px">`;
const server = createServer(async (req, res) => {
  if (req.url === "/page_input.mjs" || req.url === "/fonts.mjs" || req.url === "/spelling.mjs") return res.writeHead(200, { "Content-Type": "text/javascript" })
    .end(await readFile(new URL("platform/web" + req.url, root)));
  if (req.url === "/typing.wasm") return res.writeHead(200, { "Content-Type": "application/wasm" }).end(wasm);
  if (/^\/nb_[a-z_]+\.mjs$/.test(req.url)) {
    const file = await readFile(new URL("platform/web/js" + req.url, root));
    return res.writeHead(200, { "Content-Type": "text/javascript" }).end(file);
  }
  res.writeHead(req.url === "/" ? 200 : 404, { "Content-Type": "text/html" }).end(html);
});

async function open(browser, mode, rich) {
  const forceTextarea = mode === "textarea", phone = mode === "phone";
  const page = await browser.newPage({ viewport: { width: 1000, height: 760 }, hasTouch: phone,
    ...(phone ? { userAgent: "Mozilla/5.0 (Linux; Android 15; Pixel) Mobile" } : {}) });
  if (browser.browserType().name() === "chromium") {
    await page.context().grantPermissions(["clipboard-read", "clipboard-write"]);
  }
  const errors = [];
  page.on("pageerror", error => errors.push(error.message));
  await page.addInitScript(phone => {
    // The keys Playwright and the browser take stay those of this machine, so its platform does too.
    if (phone) Object.defineProperty(Navigator.prototype, "userAgentData", { value: undefined });
    // `hold` keeps the next frame back, so what happens before it does not depend on the machine.
    const raf = window.requestAnimationFrame.bind(window);
    window.requestAnimationFrame = fn => raf(function tick(now) {
      if (window.hold) raf(tick);
      else fn(now);
    });
  }, phone);
  await page.goto("http://127.0.0.1:" + server.address().port);
  await page.evaluate(async ({forceTextarea,rich}) => {
    const { startApp, pastePng } = await import("/nb_web_host.mjs");
    const { connectPage } = await import("/page_input.mjs");
    const { connectFonts } = await import("/fonts.mjs");
    const { connectSpelling } = await import("/spelling.mjs");
    window.apps = {};
    window.words = [];
    for (const id of ["a", "b"]) {
      let wake, shaper;
      const handle = await startApp(document.getElementById(id), document.getElementById(id + "-mirror"),
        "/typing.wasm", { pastePng, forceTextarea, initArgs: [rich && id === "a"], setup: context => {
          ({ wake, shaper } = context);
          return connectSpelling(context, {
            setup: c => connectPage(c, {setup:connectFonts}),
            check: async (text, lang, signal) => {
              words.push([id, text, lang]);
              if (text === "Ada") return new Promise(resolve => {
                signal.onabort = () => { window.cancelled = true; resolve([]); };
              });
              return [[-1,3], [0,90000], [0,3]];
            },
            suggest: word => ["bad\nline", word === "ada" ? "Ada" : word === "teh" ? "the" : "?"],
            learn: word => { window.learned = word; },
          });
        } });
      apps[id] = { app: handle.exports, wake, handle, shaper };
    }
  }, {forceTextarea,rich});
  const settle = async () => {
    await page.evaluate(() => { window.hold = false; });
    await page.waitForFunction(() => new Promise(done => requestAnimationFrame(() =>
      requestAnimationFrame(() => done(!apps.a.handle.pendingFrame && !apps.b.handle.pendingFrame)))));
  };
  const node = (label, app = "a") => page.locator(`#${app}-mirror [data-nb-id][aria-label="${label}"]:is([role], input)`).first();
  const text = async label => node(label).evaluate(el => el.value ?? el.textContent);
  const press = async (...keys) => {
    for (const key of keys) {
      await page.keyboard.press(key);
      await settle();
    }
  };
  // What has the DOM focus, and what an assistive technology knows of it.
  const focused = () => page.evaluate(() => {
    const el = document.activeElement;
    return el.dataset.nbId ? `${el.getAttribute("role") ?? el.type} ${el.getAttribute("aria-label")}` : el.id || el.nodeName;
  });
  const point = (x, y) => phone ? page.touchscreen.tap(x, y) : page.mouse.click(x, y);
  const enter = async (label, how, app = "a") => {
    if (how === "reader") await node(label, app).focus();
    else {
      const box = await node(label, app).boundingBox();
      await point(box.x + box.width / 2, box.y + box.height / 2);
    }
    await settle();
  };
  const arrange = async kind => {
    await page.evaluate(kind => { apps.a.app.arrange(kind); apps.a.wake(); }, kind);
    await settle();
  };
  const read = what => page.evaluate(what => apps.a.app[what](), what);
  const hold = () => page.evaluate(() => { window.hold = true; });
  await settle();
  return { page, errors, settle, node, text, press, focused, enter, arrange, read, hold, point };
}

const cases = {
  async "spelling in the rich editor"({page,node,settle,press,read},how,{phone}) {
    if (phone || how !== "pointer") return;
    await page.waitForFunction(() => words.length);
    await settle();
    assert.deepEqual(await page.evaluate(() => words), [["a","teh cat",""]]);
    assert.equal(await page.locator('[spellcheck="true"]').count(), 0);
    const box = await node("Notes").boundingBox();
    await page.mouse.click(box.x + 23, box.y + box.height / 2, {button:"right"});
    await page.locator('#a-mirror [aria-label="the"]').waitFor({state:"attached"});
    await press("Enter");
    assert.match(await read("notes"),/the cat/);
  },
  async "spelling on an ordinary field"({page,node,settle,press,text,arrange},how,{area,phone}) {
    if (phone) return;
    const enabled = () => node("Name").evaluate(el => el.getAttribute("spellcheck") === "true");
    assert.equal(await enabled(), false);
    assert.equal(await page.evaluate(() => { const ok = apps.a.app.spell(); apps.a.wake(); return ok; }), 1);
    await page.waitForFunction(() => words.length);
    await settle();
    assert.equal(await enabled(), area);
    assert.equal(await page.locator('[spellcheck="true"]').count(), area ? 1 : 0);
    assert.deepEqual(await page.evaluate(() => words), [["a","ada",""]]);
    const box = await node("Name").boundingBox();
    await page.mouse.click(box.x + 14, box.y + box.height / 2, {button:"right"});
    await page.locator('#a-mirror [aria-label="Ada"]').waitFor({state:"attached"});
    if (how === "reader") {
      await press("ArrowDown","ArrowDown","Enter");
      assert.equal(await page.evaluate(() => window.learned), "ada");
      assert.equal(await text("Name"), "ada");
    } else {
      await press("Enter");
      assert.equal(await text("Name"), "Ada");
      await page.waitForFunction(() => words.length === 2);
      await arrange(4);
      await page.waitForFunction(() => window.cancelled);
      await arrange(0);
      assert.equal(await enabled(), false);
    }
  },
  async "file drop on row"({page, node}, how, {phone}) {
    if (how !== "pointer" || phone) return;
    const box = await node("Row 1").boundingBox();
    assert.deepEqual(await page.evaluate(async box => {
      const {app,handle} = apps.a;
      const send = (type, mime = "text/plain", text) => {
        const dataTransfer = new DataTransfer();
        if (!text) dataTransfer.items.add(new File(["row"], "row.txt", {type: mime}));
        dataTransfer.setData("text/plain", text ?? "ignored");
        if (mime === "text/uri-list") dataTransfer.setData(mime, "https://example.org/page");
        const e = new DragEvent(type, {dataTransfer, cancelable:true,
          clientX: box.x + box.width / 2, clientY: box.y + box.height / 2});
        // Synthetic transfers ignore dropEffect outside a system drag. Record the request.
        let effect;
        Object.defineProperty(e.dataTransfer, "dropEffect", {set: v => { effect = v; }});
        document.querySelector("#a").dispatchEvent(e);
        return effect;
      };
      const refused = send("dragenter", "image/png");
      const accepted = send("dragenter");
      send("dragover");
      send("dragleave");
      send("dragenter");
      send("drop");
      const result = app.picked();
      const key = result.split(" ").at(-1);
      const file = handle.takePasteFile(key);
      send("dragenter","text/plain","一句话");
      send("drop","text/plain","一句话");
      const sentence = app.picked();
      send("dragenter","text/uri-list","caption");
      send("drop","text/uri-list","caption");
      return [refused,accepted,result.slice(0,-key.length),file?.name,await file?.text(),!!handle.takePasteFile(key),sentence,app.picked()];
    },box), ["none","copy","enter over over leave enter over drop ","row.txt","row",false,"text over 一句话","text over https://example.org/page"]);
  },
  async "file picker gesture and one-use files"({ page, enter, press, read }, how, {phone}) {
    if (how !== "pointer" || phone) return;
    const mode = value => page.evaluate(v => apps.a.app.pick(v), value);
    const wait = () => page.waitForFunction(() => apps.a.app.picked());
    await page.evaluate(() => {
      window.gestures = [];
      window.showOpenFilePicker = options => {
        gestures.push([navigator.userActivation.isActive, options.multiple, options.types[0].accept["application/octet-stream"][0]]);
        return Promise.resolve([new File(["hi"], "a.txt", {type: "text/plain"}), new File(["x"], "b.txt")]);
      };
    });
    await mode(2);
    await enter("Row 1", how);
    await wait();
    const first = await read("picked");
    assert.match(first, /^a\.txt:2:text\/plain:paste:\d+;b\.txt:1::paste:\d+;$/);
    assert.equal(await page.evaluate(async key => {
      const h = apps.a.handle;
      const file = h.takePasteFile(key);
      return !h.takePasteFile(key) && await file.text();
    }, first.match(/paste:\d+/)[0]), "hi");
    await mode(1);
    await press("Enter");
    await wait();
    assert.deepEqual(await page.evaluate(() => gestures), [[true,true,".txt"],[true,false,".txt"]]);
    await page.evaluate(() => { window.showOpenFilePicker = undefined; });
    await mode(1);
    const chooser = page.waitForEvent("filechooser");
    await enter("Row 1", how);
    await (await chooser).setFiles({ name: "ok.txt", mimeType: "text/plain", buffer: Buffer.from("OK") });
    await wait();
    assert.match(await read("picked"), /^ok\.txt:2:text\/plain:paste:\d+;$/);
    await mode(1);
    const fromKey = page.waitForEvent("filechooser");
    await press("Enter");
    await (await fromKey).setFiles({ name: "key.txt", mimeType: "text/plain", buffer: Buffer.from("K") });
    await wait();
    assert.match(await read("picked"), /^key\.txt:1:text\/plain:paste:\d+;$/);
    await page.evaluate(() => {
      window.showDirectoryPicker = async () => ({kind:"directory", async *values() {
        yield new File(["y"], "a.TXT");
        yield new File(["x"], "b.jpg");
      }});
      window.showSaveFilePicker = async ({suggestedName}) => ({
        name: suggestedName,
        async createWritable() {
          return {
            write(bytes) { window.bytes = [...bytes]; if (window.failSave) throw Error("partial"); },
            close() { window.closedFile = true; },
            abort() { window.aborted = true; },
          };
        },
      });
    });
    await mode(4); await enter("Row 1", how); await wait();
    assert.match(await read("picked"), /^a\.TXT:1::paste:\d+;$/);
    await mode(3); await enter("Row 1", how); await wait();
    assert.equal(await read("picked"), "saved");
    assert.deepEqual(await page.evaluate(() => [window.bytes,window.closedFile]), [[97,98,99],true]);
    await page.evaluate(() => { window.failSave = true; window.closedFile = false; });
    await mode(3); await enter("Row 1", how); await wait();
    assert.equal(await read("picked"), "failed");
    assert.deepEqual(await page.evaluate(() => [window.aborted,window.closedFile]), [true,false]);
    await page.evaluate(() => { window.showSaveFilePicker = undefined; });
    const download = page.waitForEvent("download");
    await mode(3); await enter("Row 1", how); await wait();
    const saved = await download;
    assert.equal(saved.suggestedFilename(), "example.txt");
    assert.equal(await readFile(await saved.path(), "utf8"), "abc");
    await page.evaluate(() => {
      HTMLInputElement.prototype.click = function() {
        window.dispatchEvent(new Event("focus"));
        window.dispatchEvent(new Event("focus"));
      };
    });
    await mode(1); await enter("Row 1", how); await wait();
    assert.equal(await read("picked"), "cancel");
  },
  async "OpenType variants retain their own shaped widths"({ page }) {
    const data = (await readFile(new URL("apps/catalog/fonts/Flex.woff2", root))).toString("latin1");
    for (let index = 0; index < 5; ++index) {
      await page.evaluate(([bytes, i]) => apps.a.app.variant(bytes, i), [data, index]);
      await page.waitForFunction(() => apps.a.app.font_status() !== "pending");
      assert.equal(await page.evaluate(() => apps.a.app.font_status()), "nb-app-" + (index + 1));
    }
    for (const [slot, delta] of [[6, -4], [7, 4]]) {
      const bytes = Buffer.from(data, "latin1");
      bytes.writeUInt32BE(bytes.readUInt32BE(16) + delta, 16);
      await page.evaluate(file => apps.a.app.variant(file, 0), bytes.toString("latin1"));
      await page.waitForFunction(() => apps.a.app.font_status() !== "pending");
      assert.equal(await page.evaluate(() => apps.a.app.font_status()), "nb-app-" + slot);
    }
    const widths = await page.evaluate(() => {
      const { shaper, handle } = apps.a;
      return [1, 2, 3, 4, 5].map(slot => {
        const style = String.fromCharCode(0, slot, 0, 0);
        const id = shaper.imports.shape_styled("Flex fi 12", 24, -1, handle.stat(1), style, 0);
        return shaper.get(id).lines[0].width;
      });
    });
    const [plain, narrow, wide, clamped, split] = widths;
    assert.ok(narrow < plain && plain < wide, JSON.stringify(widths));
    assert.equal(narrow, clamped);
    assert.notEqual(plain, split);
  },

  async "private fonts publish one epoch after all faces succeed"({ page, settle }) {
    const read = async name => (await readFile(new URL("apps/catalog/fonts/" + name + (name === "Regular" ? ".woff" : ".ttf"), root))).toString("latin1");
    const regular = await read("Regular"), bold = await read("Bold");
    const state = () => page.evaluate(() => [apps.a.handle.stat(1), apps.b.handle.stat(1), document.fonts.size]);
    const initial = await state();
    const register = async (file, high = 700) => {
      const immediate = await page.evaluate(([regular, file, high]) => {
        apps.a.app.register(regular, file, high);
        return apps.a.app.font_status();
      }, [regular, file, high]);
      await page.waitForFunction(() => apps.a.app.font_status() !== "pending");
      return [immediate, await page.evaluate(() => apps.a.app.font_status())];
    };
    for (const bad of ["", "bad!", bold.slice(0, 50), bold.slice(0, -32)])
      assert.deepEqual(await register(bad), ["invalid", "invalid"]);
    for (const bad of ["wOFF", "wOF2", "ttcf"])
      assert.deepEqual(await register(bad), ["unsupported", "unsupported"]);
    assert.deepEqual(await register(bold, 800), ["pending", "invalid"]);
    assert.deepEqual(await state(), initial);
    assert.deepEqual(await register(bold), ["pending", "nb-app-1"]);
    await settle();
    assert.deepEqual(await state(), [initial[0] + 1, initial[1], initial[2] + 2]);
    assert.equal(await page.evaluate(() => {
      const { shaper, handle } = apps.a, regular = shaper.appFamily(1), bold = shaper.appFamily(1, 700);
      const words = Uint32Array.of(65536, 0, 1, 2, 65539, 0x3f800000, 0, 2, 3, 0, 0x3f800000, 0);
      const style = String.fromCharCode(...new Uint16Array(words.buffer));
      const id = shaper.imports.shape_styled("WWW", 20, -1, handle.stat(1), style, 0);
      const pieces = shaper.get(id).lines[0].pieces;
      return regular !== bold && pieces[0].family === regular && pieces[1].family === bold &&
        pieces[2].family.startsWith("system-ui") && !apps.b.shaper.appFamily(1);
    }), true);
    await page.evaluate(() => apps.a.handle.dispose());
    assert.equal((await state())[2], initial[2]);
  },

  async "keys in a row: a modifier between strokes does not cancel a shortcut"({ enter, page, settle, node, text }, how) {
    await enter("Name", how);
    for (const key of ["k", "c"]) {
      await page.keyboard.down("Control");
      await page.keyboard.press(key);
      await page.keyboard.up("Control");
    }
    await settle();
    assert.equal(await node("Sequence complete").count(), 1);
    assert.equal(await text("Name"), "ada");
  },
  // A mirrored secret has only its mask. An edit of that text is no edit of the secret.
  async "a secret takes the keys and shows its mask"({ enter, press, read, text, focused, page, hold, settle }, how, { cdp, area }) {
    await enter("PIN", how);
    assert.equal(await focused(), area ? "password PIN" : "textbox PIN");
    await press("End", "7");
    assert.equal(await read("pin"), "427");
    const shown = () => page.evaluate(() => [...document.querySelectorAll("*")].map(el =>
      `${el.value ?? ""} ${el.editContext?.text ?? ""} ${[...el.attributes].map(a => a.value).join(" ")} ${
        [...el.childNodes].map(n => n.nodeType === 3 ? n.data : "").join("")}`).join("\n") + getSelection());
    assert.equal(await text("PIN"), "•••");
    assert(!(await shown()).includes("427"), "a secret in the page");
    // What the browser holds before a frame, and what an assistive technology reads.
    await hold();
    await page.keyboard.press("8");
    assert(!/\d/.test(await page.evaluate(() => {
      const el = document.activeElement;
      return `${el.value} ${el.textContent} ${el.editContext?.text} ${getSelection()}`;
    })), "a secret in its field before the frame");
    await settle();
    assert.equal(await read("pin"), "4278");
    if (cdp) {
      const { nodes } = await cdp.send("Accessibility.getFullAXTree");
      const tree = JSON.stringify(nodes.filter(node => !node.ignored));
      assert(tree.includes("••••") && !tree.includes("4278"), "a secret in the accessibility tree");
      const { properties } = nodes.find(node => node.name?.value === "PIN" && !node.ignored);
      assert.equal(properties.find(p => p.name === "readonly").value.value, false, "a secret can be edited");
    }
    await press("Backspace");
    assert.equal(await read("pin"), "427");
    // `Select all` takes the whole mask, so the next key replaces the secret and ends the selection.
    await press("ControlOrMeta+a", "9", "1");
    assert.equal(await read("pin"), "91");
    assert.equal(await text("PIN"), "••");
    await press("ControlOrMeta+a", "Backspace");
    assert.equal(await read("pin"), "");
    assert.equal(await text("PIN"), "");
  },
  // A secret has an element of the platform, whose text comes without keys on a phone.
  async "a secret takes what comes without a key"({ enter, press, read, text, page, settle, node }, how, { cdp, area }) {
    if (!area) return;
    await enter("PIN", how);
    assert.deepEqual(await node("PIN").evaluate(el =>
      [el.type, el.readOnly, el.autocomplete, el.name, el.form, document.activeElement === el]),
      ["password", false, "off", "", null, true]);
    const is = async want => {
      await settle();
      assert.equal(await read("pin"), want);
      assert.equal(await text("PIN"), "•".repeat(want.length));
    };
    await press("End");
    await page.keyboard.insertText("7");
    await is("427");
    // The delete key of a phone.
    await page.evaluate(() => document.execCommand("delete"));
    await is("42");
    if (cdp) {
      await cdp.send("Input.imeSetComposition", { text: "8", selectionStart: 1, selectionEnd: 1 });
      await cdp.send("Input.insertText", { text: "8" });
      await is("428");
      await press("Backspace");
    }
    await press("Backspace", "Backspace");
    await page.evaluate(() => {
      const data = new DataTransfer();
      data.setData("text/plain", "95");
      document.activeElement.dispatchEvent(new ClipboardEvent("paste", { clipboardData: data, bubbles: true, cancelable: true }));
    });
    await is("95");
    // A password manager, asked by its user, fills all of it.
    const fill = value => node("PIN").evaluate((el, value) => {
      el.value = value;
      el.dispatchEvent(new Event("input", { bubbles: true }));
      return el.value;
    }, value);
    assert.equal(await fill("1234"), "••", "gone in the same task");
    await is("1234");
    // An edit of the mask is none of the secret, whether the field has the focus or not.
    await fill("•");
    await is("1234");
    await enter("Name", how);
    await fill("••7");
    await is("1234");
  },
  async "keys in a row stay in their order"({ enter, press, text, focused }, how) {
    await enter("Code", how);
    await press("End", "9", "8", "7");
    assert.equal(await text("Code"), "123987");
    assert.equal(await focused(), "textbox Code");
  },
  async "the rich editor takes keys, a line and an undo"({ enter, press, read, focused, page, settle }, how, { area }) {
    await enter("Notes", how);
    assert.equal(await focused(), "textbox Notes");
    await press("h", "i", "Enter", "y", "o");
    const typed = await read("notes");
    assert(typed.includes('"hi"') && typed.includes('"yo"'), typed);
    await press("ControlOrMeta+z");
    const undone = await read("notes");
    assert.notEqual(undone, typed);
    // The same from the menu of the browser, which has no key. An EditContext gets none of it.
    if (!area) return;
    await page.evaluate(() => document.execCommand("undo"));
    await settle();
    assert.notEqual(await read("notes"), undone);
  },
  async "a text that may not be edited holds the focus and stays"({ enter, press, text, focused, node }, how) {
    await enter("Terms", how);
    assert.equal(await focused(), "textbox Terms");
    assert.equal(await node("Terms").getAttribute("aria-readonly"), "true");
    await press("x", "Backspace", "Enter");
    assert.equal(await text("Terms"), "Fixed");
  },
  async "a character the field refuses is not in its text"({ enter, press, text }, how) {
    await enter("Digits", how);
    await press("End", "x", "8");
    assert.equal(await text("Digits"), "78");
  },
  async "the selection is the runtime's"({ enter, press, page, text }, how) {
    await enter("Name", how);
    await press("End", "Shift+ArrowLeft", "Shift+ArrowLeft");
    assert.deepEqual(await page.evaluate(() => {
      const el = document.activeElement, s = getSelection();
      return el.value === undefined ? [s.anchorNode.parentNode === el, Math.min(s.anchorOffset, s.focusOffset),
        Math.max(s.anchorOffset, s.focusOffset)] : [true, el.selectionStart, el.selectionEnd];
    }), [true, 1, 3]);
    await press("o");
    assert.equal(await text("Name"), "ao");
  },
  async "cut and paste go through the field"({ enter, press, page, text, settle }, how) {
    await enter("Name", how);
    await press("ControlOrMeta+a", "ControlOrMeta+x");
    assert.equal(await text("Name"), "");
    await page.waitForTimeout(100);
    // The key says whether the paste is one without formatting, so it comes first.
    await page.evaluate(() => {
      window.seen = [];
      for (const type of ["keydown", "paste"]) document.addEventListener(type, () => seen.push(type), true);
    });
    await press("ControlOrMeta+v");
    await settle();
    assert.equal(await text("Name"), "ada");
    assert.deepEqual(await page.evaluate(() => seen.slice(-2)), ["keydown", "paste"]);
  },
  // The format of a rich text goes out and comes back through the field, or is left behind.
  async "a rich text keeps its format, and a paste without it does not"({ enter, press, read, settle }, how, { cdp }) {
    await enter("Notes", how);
    await press("h", "i", "ControlOrMeta+a", "ControlOrMeta+b");
    const bolds = async () => ((await read("notes")).match(/bold/g) ?? []).length;
    assert.equal(await bolds(), 1);
    await press("ControlOrMeta+c", "End", "Enter", "ControlOrMeta+v");
    await settle();
    const pasted = await read("notes");
    assert.equal(pasted.match(/"hi"/g).length, 2, pasted);
    if (!cdp) return; // A WebKit without a window has no HTML on its clipboard.
    assert.equal(await bolds(), 2, pasted);
    if (process.platform !== "darwin") return;
    await press("Enter");
    // Playwright has no command for this key on macOS.
    const key = { key: "v", code: "KeyV", windowsVirtualKeyCode: 86, modifiers: 12 };
    await cdp.send("Input.dispatchKeyEvent", { ...key, type: "rawKeyDown", commands: ["pasteAndMatchStyle"] });
    await cdp.send("Input.dispatchKeyEvent", { ...key, type: "keyUp" });
    await settle();
    const bare = await read("notes");
    assert.equal(bare.match(/"hi"/g).length, 3, bare);
    assert.equal(await bolds(), 2, bare);
  },
  // The keys stay with the one input, and it names the entry they would pick.
  async "a list of a field is in reach while its text is typed"({ enter, press, read, page }, how) {
    await enter("Notes", how);
    await page.evaluate(() => {
      window.blurs = 0;
      window.held = document.activeElement;
      held.addEventListener("blur", () => blurs++);
    });
    const active = () => page.evaluate(() => {
      const el = document.getElementById(document.activeElement.getAttribute("aria-activedescendant"));
      return el && [el.getAttribute("role"), el.getAttribute("aria-label") || el.textContent];
    });
    assert.equal(await active(), null);
    await press("/");
    assert.deepEqual(await active(), ["option", "Text"]);
    await press("ArrowDown");
    assert.deepEqual(await active(), ["option", "Heading 1"]);
    await press("q", "u");
    assert.deepEqual(await active(), ["option", "Quote"]);
    await press("Enter");
    assert.equal(await active(), null);
    await press("h", "i");
    const notes = await read("notes");
    assert(notes.includes("quote") && notes.includes('"hi"') && !notes.includes("/"), notes);
    assert.deepEqual(await page.evaluate(() => [blurs, document.activeElement === held]), [0, true]);
  },
  async "a number field takes digits and steps"({ enter, press, text, focused }, how) {
    await enter("Count", how);
    assert.equal(await focused(), "spinbutton Count");
    await press("End", "2", "ArrowUp");
    assert.equal(await text("Count"), "53");
    await press("Backspace", "Enter");
    assert.equal(await text("Count"), "5");
  },
  async "a key right after the focus is for the new field"({ enter, press, page, text, settle, hold, node, read, point }, how) {
    await enter("PIN", how);
    await hold();
    if (how === "reader") await node("Name").focus();
    else {
      const box = await node("Name").boundingBox();
      await point(box.x + box.width / 2, box.y + box.height / 2);
    }
    await page.keyboard.press("End");
    await page.keyboard.type("xy");
    await settle();
    assert.deepEqual([await text("Name"), await read("pin")], ["adaxy", "42"]);
    // Tab, and a key before its frame.
    await enter("PIN", how);
    await hold();
    await page.keyboard.press("Shift+Tab");
    await page.keyboard.press("End");
    await page.keyboard.type("45");
    await settle();
    assert.deepEqual([await text("Code"), await read("pin")], ["12345", "42"]);
  },
  // The text arrives before the task that gave the focus has ended.
  async "a text in the task of the focus is for the new field"({ enter, press, page, text, settle, hold, node }, how) {
    await enter("PIN", how);
    await hold();
    const box = await node("Name").boundingBox();
    await page.evaluate(([how, x, y]) => {
      const name = document.querySelector('#a-mirror [role][aria-label="Name"]');
      if (how === "reader") name.focus();
      else {
        document.getElementById("a").dispatchEvent(new PointerEvent("pointerdown", { pointerId: 9, pointerType: "mouse",
          isPrimary: true, bubbles: true, cancelable: true, clientX: x, clientY: y }));
      }
      const el = document.activeElement;
      if (el !== name) throw new Error("the focus is still on " + (el.id || el.nodeName));
      if (el.editContext) {
        const at = el.editContext.text.length;
        el.editContext.dispatchEvent(new TextUpdateEvent("textupdate", { text: "x", updateRangeStart: at,
          updateRangeEnd: at, selectionStart: at + 1, selectionEnd: at + 1 }));
      } else document.execCommand("insertText", false, "x");
    }, [how, box.x + box.width - 60, box.y + box.height / 2]);
    await page.mouse.up();
    await settle();
    assert.equal((await text("Name")).length, 4, "one character came");
  },
  async "a field that goes before its frame takes nothing along"({ enter, page, text, settle, hold, node, read, focused, point }, how) {
    await enter("PIN", how);
    await hold();
    if (how === "reader") await node("Name").focus();
    else {
      const box = await node("Name").boundingBox();
      await point(box.x + 60, box.y + box.height / 2);
    }
    await page.evaluate(() => { apps.a.app.arrange(4); apps.a.wake(); });
    await page.keyboard.type("5");
    await settle();
    assert.equal(await node("Name").count(), 0);
    assert.deepEqual([await read("pin"), await text("Code")], ["42", "123"], "the key went to no other field");
    if (how === "pointer") assert.equal(await focused(), "a");
    await enter("Code", how);
    await page.keyboard.type("4");
    await settle();
    assert.match(await text("Code"), /4/);
  },
  // To move a node or to take it out ends its focus, and with it a composition.
  async "a field keeps the focus while others come, go and change places"({ enter, press, page, text, arrange, settle }, how, { cdp }) {
    await enter("Name", how);
    await press("End");
    await page.evaluate(() => {
      window.blurs = 0;
      window.held = document.activeElement;
      held.addEventListener("blur", () => blurs++);
    });
    let want = "ada";
    for (const kind of [1, 2, 3, 0, 3, 1]) {
      await arrange(kind);
      await press("x");
      want += "x";
      if (!cdp) continue;
      await cdp.send("Input.imeSetComposition", { text: "ni", selectionStart: 2, selectionEnd: 2 });
      await settle();
      await arrange(kind ^ 1);
      await cdp.send("Input.insertText", { text: "你" });
      await settle();
      want += "你";
    }
    assert.equal(await text("Name"), want);
    assert.deepEqual(await page.evaluate(() => [blurs, document.activeElement === held]), [0, true]);
  },
  async "Tab leaves a field to where its user came from"({ enter, press, focused, page }, how) {
    await enter("Name", how);
    await press("Tab");
    assert.equal(await focused(), how === "reader" ? "button Row 3" : "a");
    if (how === "reader") {
      // From a node that is no field the browser takes Tab, and leaves the app.
      await press("Tab");
      assert.notEqual(await page.evaluate(() => document.activeElement.closest("#a, #a-mirror")?.id), "a-mirror");
      return;
    }
    await press("Tab");
    assert.equal(await focused(), "textbox Code");
    await press("Shift+Tab");
    assert.equal(await focused(), "a");
  },
  async "the search field of a picker takes keys and picks"({ enter, press, focused, text, node }, how) {
    await enter("Fruit", how);
    if (how === "reader") await press("ArrowDown");
    assert.equal(await focused(), "textbox Search");
    await press("p", "e");
    assert.equal(await text("Search"), "pe");
    await press("Backspace", "ArrowDown", "Enter");
    assert.equal(await node("Search").count(), 0);
    assert.equal(await focused(), how === "reader" ? "combobox Fruit" : "a");
    assert.match(await text("Fruit"), /Pear|Apple/);
  },
  async "two apps on a page have a field each"({ enter, press, page, node, focused, text }, how) {
    await enter("Name", how);
    await press("End", "1");
    await enter("Name", how, "b");
    await press("End", "2");
    assert.equal(await page.evaluate(() => document.activeElement.closest("#b-mirror") !== null), true);
    assert.deepEqual([await text("Name"), await node("Name", "b").evaluate(el => el.value ?? el.textContent)], ["ada1", "ada2"]);
    await page.locator("#page").focus();
    await press("3");
    assert.equal(await focused(), "page");
    assert.equal(await text("Name"), "ada1");
  },
  // What the browser changes without a key, as a password manager does. Its undo has nothing to do
  // with it: the runtime is asked, which has none for a field of one line.
  async "a text that nobody typed replaces the whole"({ enter, press, page, text, settle, node }, how, { area }) {
    if (!area) return;
    const set = value => node("Name").evaluate((el, value) => {
      el.value = value;
      el.dispatchEvent(new Event("input", { bubbles: true }));
    }, value);
    await set("zoe");
    await settle();
    assert.equal(await text("Name"), "zoe");
    await enter("Name", how);
    await set("eve");
    await settle();
    assert.equal(await text("Name"), "eve");
    await press("End", "x");
    assert.equal(await text("Name"), "evex");
    // The undo of the browser is the undo of the field, not of the text the browser holds.
    await page.evaluate(() => document.execCommand("undo"));
    await settle();
    assert.equal(await text("Name"), "eve");
    await press("y");
    assert.equal(await text("Name"), "evey");
  },
  async "the caret of the browser is where the canvas draws it"({ enter, press, page, node }, how, { area, phone }) {
    if (!area) return;
    const before = await node("Name").boundingBox();
    await enter("Name", how);
    const caret = async () => page.evaluate(() => {
      const { paddingLeft, paddingRight, fontSize, lineHeight } = getComputedStyle(document.activeElement);
      return [parseFloat(paddingLeft), fontSize, lineHeight, parseFloat(paddingRight)];
    });
    await press("Home");
    const [start, size] = await caret();
    await press("End");
    const [end, , line, right] = await caret();
    assert.equal(size, phone ? "16px" : "0px");
    // No room for a second character on a line, and no height for a second line.
    if (phone) assert.deepEqual([line, Math.round(end + right)], ["0px", Math.round(before.width)]);
    assert(end > start + 15 && end < before.width, `${start} to ${end}`);
    assert.deepEqual(await node("Name").boundingBox(), before);
  },
};

server.listen(0, "127.0.0.1");
await once(server, "listening");
let failed = 0;
try {
  for (const engine of engines) {
    const browser = await engine.launch();
    try {
      for (const mode of engine.name() === "chromium" ? ["EditContext", "textarea", "phone"] : ["textarea", "phone"]) {
        const area = mode !== "EditContext", phone = mode === "phone";
        for (const [name, run] of Object.entries(cases)) {
          if (only && !name.includes(only)) continue;
          for (const how of ["reader", "pointer"]) {
            const where = `${engine.name()} ${mode} ${how}`;
            const app = await open(browser, mode, name === "spelling in the rich editor");
            app.page.setDefaultTimeout(5000);
            const cdp = engine.name() === "chromium" ? await app.page.context().newCDPSession(app.page) : null;
            try {
              await run(app, how, { area, phone, cdp });
              assert.deepEqual(app.errors, []);
            } catch (error) {
              failed++;
              console.log(`FAIL ${where}: ${name}\n     ${error.message.split("\n").filter(Boolean).slice(0, 7).join("\n     ")}`);
            }
            await app.page.close();
          }
        }
        console.log(`checked ${engine.name()} ${mode}`);
      }
    } finally {
      await browser.close();
    }
  }
} finally {
  server.close();
}
assert.equal(failed, 0, `${failed} checks of text input failed`);
console.log("WEB_TYPING_PASS");
