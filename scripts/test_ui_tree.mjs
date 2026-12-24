import assert from "node:assert/strict";
import { once } from "node:events";
import { readFile } from "node:fs/promises";
import { createServer } from "node:http";
import { setTimeout as delay } from "node:timers/promises";
import { packBytesU16 } from "../platform/web/js/nb_wire.mjs";
import { withChromePage } from "./chrome_page.mjs";
import { readTree } from "./ui_tree.mjs";

function snapshot(revision, nodes) {
  const pool = 32 + nodes.length * 72;
  const length = pool + 2 * nodes.reduce((sum, { label }) => sum + label.length, 0);
  const bytes = new Uint8Array(length);
  const view = new DataView(bytes.buffer);
  const word = (offset, value) => view.setUint32(offset, value, true);
  bytes.set([0x4e, 0x42, 0x41, 0x58]);
  view.setUint16(4, 7, true);
  view.setUint16(6, 32, true);
  word(12, nodes.findIndex(({ flags }) => flags & 2));
  word(16, nodes.length);
  word(20, pool);
  word(24, length);
  word(28, revision);
  let labelOffset = pool;
  nodes.forEach(({
    lo, hi = 0, parent = -1, role, flags, label,
    bounds = [0, 0, 0, 0], selection = [0, 0], totalCU = 0, relation = -1,
  }, index) => {
    const at = 32 + index * 72;
    [lo, hi, parent, role].forEach((value, i) => word(at + i * 4, value));
    bounds.forEach((value, i) => view.setFloat32(at + 16 + i * 4, value, true));
    word(at + 32, labelOffset - pool);
    word(at + 36, label.length);
    word(at + 48, selection[0]);
    word(at + 52, selection[1]);
    word(at + 56, flags);
    word(at + 60, relation);
    word(at + 68, totalCU);
    for (let i = 0; i < label.length; i++, labelOffset += 2) {
      view.setUint16(labelOffset, label.charCodeAt(i), true);
    }
  });
  return [packBytesU16(bytes), length];
}

const chrome = process.argv[2] ?? process.env.CHROME_PATH;
assert(chrome, "Pass the Chrome executable or set CHROME_PATH");
const modules = new Map(await Promise.all(["nb_aria_mirror.mjs", "nb_wire.mjs", "nb_strokes.mjs", "nb_input_ime.mjs"].map(async name => [
  "/js/" + name, await readFile(new URL("../platform/web/js/" + name, import.meta.url)),
])));
const server = createServer((request, response) => {
  if (request.url === "/") {
    response.writeHead(200, { "Content-Type": "text/html; charset=utf-8" });
    response.end('<!doctype html><canvas id="app" tabindex="0"></canvas><div id="mirror"></div>');
  } else if (modules.has(request.url)) {
    response.writeHead(200, { "Content-Type": "text/javascript" });
    response.end(modules.get(request.url));
  } else {
    response.writeHead(404).end();
  }
});
server.listen(0, "127.0.0.1");
await once(server, "listening");

try {
  await withChromePage(chrome, async call => {
    const page = {
      async evaluate(fn, ...args) {
        const { result, exceptionDetails } = await call("Runtime.evaluate", {
          expression: `(${fn})(...${JSON.stringify(args)})`,
          awaitPromise: true,
          returnByValue: true,
        });
        if (exceptionDetails) {
          throw new Error(exceptionDetails.exception?.description ?? exceptionDetails.text);
        }
        return result.value;
      },
    };
    await call("Emulation.setDeviceMetricsOverride", {
      width: 800, height: 600, deviceScaleFactor: 2, mobile: false,
    });
    await call("Page.navigate", { url: `http://127.0.0.1:${server.address().port}/` });
    const deadline = Date.now() + 5000;
    while (!await page.evaluate(() => Boolean(document.querySelector("#mirror")))) {
      assert(Date.now() < deadline, "Chrome fixture did not load");
      await delay(25);
    }
    assert.equal(await page.evaluate(async () => {
      const { createMirror, readMirrorTree } = await import("/js/nb_aria_mirror.mjs");
      const { createInput } = await import("/js/nb_input_ime.mjs");
      const container = document.querySelector("#mirror");
      const bridge = createMirror(container, createInput(document.createElement("canvas"), () => {}));
      bridge.negotiate(7);
      globalThis.fixture = { bridge, container, read: () => readMirrorTree(container) };
      return fixture.read();
    }), null);
    await assert.rejects(readTree(page), /no accepted snapshot/);

    const publish = (revision, nodes) => page.evaluate((packed, length) =>
      fixture.bridge.publish_ax_snapshot(packed, length), ...snapshot(revision, nodes));
    const value = "A😀B";
    const editor = {
      lo: 0xfffffff0, hi: 0x80000002, parent: 0, role: 4, flags: 0x3b,
      label: "Editor", bounds: [58.5, 41.25, 95.5, 20], selection: [1, 2], totalCU: value.length,
    };
    const root = { lo: 1, role: 1, flags: 1, label: "Form", bounds: [43, 29, 200, 100] };
    const checkbox = { lo: 2, parent: 0, role: 11, flags: 0x45, label: "Pin" };
    const combo = { lo: 3, parent: 0, role: 18, flags: 0x101, label: "Mode" };
    const popup = { lo: 4, parent: 0, role: 19, flags: 1, label: "Modes", relation: 3 };
    const option = { lo: 5, parent: 4, role: 20, relation: 0, flags: 0x481, label: "Compact" };
    const status = { lo: 6, role: 22, flags: 1, label: "Ready" };
    const nodes = [root, editor, checkbox, combo, popup, option, status];
    const editorId = "2147483650:4294967280";
    await page.evaluate((lo, hi, value) => fixture.bridge.ax_stage_value(1, lo, hi, value),
      editor.lo, editor.hi, value);
    await publish(1, nodes);

    assert.deepEqual(await page.evaluate(id => {
      document.querySelector("#app").focus();
      const editor = fixture.container.querySelector(`[data-nb-id="${id}"]`);
      editor.style.left = "500px";
      editor.setAttribute("aria-label", "DOM edit");
      editor.firstChild.data = "DOM text";
      return [document.activeElement.id, window.devicePixelRatio, editor.dataset.nbId];
    }, editorId), ["app", 2, editorId]);
    const tree = await readTree(page);
    assert.deepEqual(await page.evaluate(() => fixture.read()), tree);
    assert.equal(tree.revision, 1);
    assert.equal(tree.focused, editorId);
    assert.deepEqual(tree.nodes.map(({ id, parent, role }) => [id, parent, role]), [
      ["0:1", null, "group"], [editorId, "0:1", "textbox"], ["0:2", "0:1", "checkbox"],
      ["0:3", "0:1", "combobox"], ["0:4", "0:1", "listbox"], ["0:5", "0:4", "option"],
      ["0:6", null, "status"],
    ]);
    assert.deepEqual(tree.nodes[1], {
      id: editorId, parent: "0:1", role: "textbox", label: "Editor", value,
      focused: true, disabled: false, bounds: { x: 58.5, y: 41.25, width: 95.5, height: 20 },
      selection: [1, 3], actions: ["setValue", "focus"], editable: true, multiline: true,
    });
    assert.equal(tree.nodes[1].value.slice(...tree.nodes[1].selection), "😀");
    assert.equal(tree.nodes[2].checked, true);
    assert.deepEqual(tree.nodes[2].actions, ["press"]);
    assert.equal(tree.nodes[3].expanded, true);
    assert.equal(tree.nodes[5].selected, true);
    assert.equal(tree.nodes[5].active, true);

    await page.evaluate(() => {
      const copy = fixture.read();
      copy.revision = 99;
      copy.nodes[1].bounds.x = -1;
      copy.nodes[1].selection[0] = 0;
      copy.nodes.pop();
    });
    assert.deepEqual(await readTree(page), tree);
    await assert.rejects(publish(2, [{ ...root, label: "Rejected" }, ...nodes.slice(1)]),
      /NBAX value unavailable for 2147483650:4294967280/);
    assert.deepEqual(await page.evaluate(() => fixture.read()), tree);
    assert.deepEqual(await readTree(page), tree);

    await publish(2, [root, { ...checkbox, flags: 4 }, { ...editor, flags: 0x29 }, combo, popup, option, status]);
    const next = await readTree(page);
    assert.equal(next.revision, 2);
    assert.equal(next.focused, null);
    assert.deepEqual(next.nodes[2], { ...tree.nodes[1], focused: false });
    assert.deepEqual(next.nodes[1], { ...tree.nodes[2], disabled: true, checked: false, actions: [] });

    assert.equal(await page.evaluate(() => {
      fixture.bridge.dispose();
      return fixture.read();
    }), null);
    await assert.rejects(readTree(page), /no accepted snapshot/);
  });
  console.log("UI_TREE_PASS");
} finally {
  await new Promise((resolve, reject) => server.close(error => error ? reject(error) : resolve()));
}
