import assert from "node:assert/strict";
import { createInput } from "./nb_input_ime.mjs";
import { startApp } from "./nb_web_host.mjs";
import { decodeAx, decodeExt, decodeFrame, keyCode, modifiers, packBytesU16, unpackU16Bytes } from "./nb_wire.mjs";

function packet(length, magic) {
  const bytes = new Uint8Array(length);
  const view = new DataView(bytes.buffer);
  bytes.set(new TextEncoder().encode(magic));
  view.setUint16(4, 1, true);
  return {
    bytes,
    u16: (offset, value) => view.setUint16(offset, value, true),
    u32: (offset, value) => view.setUint32(offset, value, true),
    f32: (offset, value) => view.setFloat32(offset, value, true),
  };
}

function testPacking() {
  assert.equal(packBytesU16(new Uint8Array()), "");
  assert.deepEqual(unpackU16Bytes("", 0), new Uint8Array());
  const sample = Uint8Array.of(0, 0xd8, 0xff, 0x12, 0xa5);
  const packed = packBytesU16(sample);
  assert.deepEqual(Array.from({ length: packed.length }, (_, i) => packed.charCodeAt(i)),
    [0xd800, 0x12ff, 0x00a5], "packing preserves lone surrogates and pads the odd byte");
  assert.deepEqual(unpackU16Bytes(packed, sample.length), sample);

  const storage = Uint8Array.from({ length: 262_147 }, (_, i) => i % 251);
  const bulk = storage.subarray(1, -1);
  assert.deepEqual(unpackU16Bytes(packBytesU16(bulk), bulk.length), bulk,
    "large, unaligned byte views survive chunked packing");
}

function testFrame() {
  const quadOffset = 64 + 4 * 32;
  const { bytes, u16, u32, f32 } = packet(quadOffset + 64, "NBFP");
  u16(6, 1);
  u32(8, 42);
  u32(12, 0xff22aa99);
  u32(16, 1280);
  u32(20, 960);
  f32(24, 1.5);
  u32(28, 4);
  u32(32, 1);
  u32(36, 64);
  u32(40, quadOffset);
  u32(44, bytes.length);

  const clip = 64;
  [3.25, -6.5, 100, 80].forEach((value, i) => f32(clip + 4 + i * 4, value));
  u32(clip + 20, 0);
  const range = clip + 32;
  [2, 0, 1].forEach((word, i) => u32(range + i * 4, word));
  const shape = range + 32;
  [3, 88, 2, 5].forEach((word, i) => u32(shape + i * 4, word));
  f32(shape + 16, -3.5);
  f32(shape + 20, 9.25);
  u32(shape + 24, 0xff010203);
  u16(shape + 28, 0x2400);
  u32(shape + 32, 1);

  [1, 2, 40, 30, 3, 4, 5, 6].forEach((value, i) => f32(quadOffset + i * 4, value));
  u32(quadOffset + 32, 0xf0a1b2c3);
  u32(quadOffset + 36, 0x90405060);
  f32(quadOffset + 40, 1.25);
  f32(quadOffset + 44, 2.5);
  u32(quadOffset + 48, 0x80112233);
  f32(quadOffset + 52, -7.5);
  f32(quadOffset + 56, 8.25);

  const { width, height, id, scale, clear, commands, quads } = decodeFrame(bytes);
  assert.deepEqual([width, height, id, scale, clear], [1280, 960, 42, 1.5, 0xff22aa99]);
  assert.deepEqual(commands.map(command => command.tag), [0, 2, 3, 1]);
  assert.deepEqual(Array.from(commands[0].floats.slice(1, 5)), [3.25, -6.5, 100, 80]);
  assert.deepEqual(Array.from(commands[1].words.slice(1, 3)), [0, 1]);
  assert.deepEqual(Array.from(commands[2].words.slice(1, 4)), [88, 2, 5]);
  assert.deepEqual(Array.from(commands[2].floats.slice(4, 6)), [-3.5, 9.25]);
  assert.deepEqual(Array.from(commands[2].words.slice(6, 8)), [0xff010203, 0x2400]);
  assert.equal(quads.length, 1);
  const { x, y, w, h, radii, fill, border, borderWidth, blur, shadow, dx, dy } = quads[0];
  assert.deepEqual([x, y, w, h, ...radii, fill, border, borderWidth, blur, shadow, dx, dy],
    [1, 2, 40, 30, 3, 4, 5, 6, 0xf0a1b2c3, 0x90405060, 1.25, 2.5, 0x80112233, 8.25, -7.5]);
  assert.throws(() => decodeFrame(bytes.subarray(0, -1)), RangeError);
  u16(4, 2);
  assert.throws(() => decodeFrame(bytes), { name: "RangeError", submitResult: 4 });
}

function testExtensions() {
  const { bytes, u16, u32, f32 } = packet(32 + 3 * 48, "NBEX");
  u32(8, 42);
  u32(12, 7);
  u32(16, 17);
  u32(20, 3);
  u32(24, bytes.length);
  const clip = 32;
  u32(clip + 4, 1);
  [1, 2, 64, 24, 2.5, 3.5, 4.5, 5.5].forEach((value, i) => f32(clip + 8 + i * 4, value));
  const icon = clip + 48;
  [1, 2, 99, 0xff3f2f1f, 0x9800].forEach((word, i) => u32(icon + i * 4, word));
  const surface = icon + 48;
  [2, 3, 23, 51, 0x9801, 1].forEach((word, i) => u32(surface + i * 4, word));
  const { id, caps, epoch, entries } = decodeExt(bytes);
  assert.deepEqual([id, caps, epoch], [42, 7, 17]);
  assert.deepEqual(entries.map(({ ordinal, kind }) => [ordinal, kind]), [[0, 1], [1, 2], [2, 3]]);
  assert.deepEqual(Array.from(entries[0].f.slice(0, 8)), [1, 2, 64, 24, 2.5, 3.5, 4.5, 5.5]);
  assert.deepEqual(Array.from(entries[1].p.slice(0, 3)), [99, 0xff3f2f1f, 0x9800]);
  assert.deepEqual(Array.from(entries[2].p.slice(0, 4)), [23, 51, 0x9801, 1]);
  assert.throws(() => decodeExt(bytes.subarray(0, -1)), RangeError);
  u16(4, 2);
  assert.throws(() => decodeExt(bytes), { name: "RangeError", submitResult: 4 });
}

function testAccessibility() {
  const label = "编🚀";
  const value = "a\u0000好𝄞";
  const stringPool = 32 + 4 * 72;
  const { bytes, u16, u32, f32 } = packet(stringPool + 2 * (label.length + value.length), "NBAX");
  u16(6, 32);
  u32(8, 42);
  u32(12, 1);
  u32(16, 4);
  u32(20, stringPool);
  u32(24, bytes.length);
  u32(28, 0xc000000b);
  const pool = label + value;
  for (let i = 0; i < pool.length; i++) u16(stringPool + 2 * i, pool.charCodeAt(i));

  function node(index, { role, flags, rowIndex = -1, rowCount = -1, total = 0 }) {
    const start = 32 + index * 72;
    u32(start, 0x90123456 + index);
    u32(start + 4, 0xfedcba98);
    u32(start + 8, index === 0 ? -1 : 0);
    u32(start + 12, role);
    [-2.5, 1.25, 67, 14].forEach((point, i) => f32(start + 16 + i * 4, point));
    u32(start + 56, flags);
    u32(start + 60, rowIndex);
    u32(start + 64, rowCount);
    u32(start + 68, total);
    return start;
  }

  node(0, { role: 6, flags: 1, rowCount: 100_000 });
  const field = node(1, { role: 4, flags: 0x1b, total: value.length });
  u32(field + 36, label.length);
  u32(field + 40, 2 * label.length);
  u32(field + 44, value.length);
  u32(field + 48, 3);
  u32(field + 52, 2);
  node(2, { role: 7, flags: 0x21, rowIndex: 790, total: value.length });
  node(3, { role: 4, flags: 0x39, total: 40_000 });
  const { rev, nodes } = decodeAx(bytes);
  assert.equal(rev, 11, "truncation flags are outside the revision");
  assert.deepEqual(nodes.map(({ parent, role, mode }) => [parent, role, mode]),
    [[-1, 6, 0], [0, 4, 1], [0, 7, 2], [0, 4, 3]]);
  const { lo, hi, x, y, w, h, label: actualLabel, value: actualValue, flags, selStart, selLen, totalCU } = nodes[1];
  assert.deepEqual([lo, hi, x, y, w, h], [0x90123457, 0xfedcba98, -2.5, 1.25, 67, 14]);
  assert.deepEqual([actualLabel, actualValue, flags & 15, selStart, selLen, totalCU],
    [label, value, 11, 3, 2, value.length]);
  assert.equal(nodes[0].rowCount, 100_000);
  assert.equal(nodes[2].rowIndex, 790);
  assert.equal(nodes[3].totalCU, 40_000);

  u32(field + 36, 0x80000000);
  assert.throws(() => decodeAx(bytes), RangeError, "label must fit in the string pool");
}

function testAccessibilityVersions() {
  const v1 = axSnapshot({ version: 1 });
  const v2 = axSnapshot({ version: 2 });
  const v3 = axSnapshot({ version: 3 });
  const unsupported = { name: "RangeError", submitResult: 4 };
  assert.equal(decodeAx(v1).version, 1);
  assert.equal(decodeAx(v2, 2).version, 2);
  assert.throws(() => decodeAx(v2), unsupported);
  assert.throws(() => decodeAx(v2, 1), unsupported);
  assert.throws(() => decodeAx(v1, 2), unsupported);
  assert.throws(() => decodeAx(v3, 2), unsupported);
  assert.throws(() => decodeAx(v3, 3), unsupported);

  const decodeNode = (version, role, flags) =>
    decodeAx(axSnapshot({ version, nodes: [{ role, flags }] }), version).nodes[0];
  for (let role = 1; role <= 14; role++) {
    assert.equal(decodeNode(2, role, 0x3f).role, role);
    if (role <= 10) {
      assert.equal(decodeNode(1, role, 0x3f).flags, 0x3f);
    } else {
      assert.throws(() => decodeNode(1, role, 0), /invalid NBAX node/);
    }
  }
  assert.throws(() => decodeNode(1, 0, 0), /invalid NBAX node/);
  assert.throws(() => decodeNode(2, 0, 0), /invalid NBAX node/);
  assert.throws(() => decodeNode(2, 15, 0), /invalid NBAX node/);
  assert.throws(() => decodeNode(1, 10, 0x40), /invalid NBAX geometry or flags/);
  assert.throws(() => decodeNode(2, 11, 0x80), /invalid NBAX geometry or flags/);
  for (const role of [1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 12]) {
    assert.throws(() => decodeNode(2, role, 0x40), /invalid NBAX geometry or flags/);
  }
  for (const role of [11, 13, 14]) {
    assert.equal(decodeNode(2, role, 0x7f).flags, 0x7f);
  }
  assert.deepEqual(decodeAx(axSnapshot({ version: 2, nodes: [] }), 2).nodes, []);
}

function testKeys() {
  const table = {
    Enter: 36, Tab: 48, Space: 49, Backspace: 51, Escape: 53, NumpadEnter: 76,
    F1: 122, F2: 120, F3: 99, F4: 118, F5: 96, F6: 97, F7: 98, F8: 100,
    F9: 101, F10: 109, F11: 103, F12: 111,
    Home: 115, PageUp: 116, Delete: 117, End: 119, PageDown: 121,
    ArrowLeft: 123, ArrowRight: 124, ArrowDown: 125, ArrowUp: 126,
  };
  for (const [code, expected] of Object.entries(table)) assert.equal(keyCode(code), expected, code);
  assert.equal(keyCode("Unidentified"), -1);
  const modifierKeys = ["shiftKey", "ctrlKey", "altKey", "metaKey"];
  for (let mask = 0; mask < 16; mask++) {
    const event = Object.fromEntries(modifierKeys.map((key, i) => [key, Boolean(mask & (1 << i))]));
    assert.equal(modifiers(event), mask, "physical modifiers must pass through unchanged");
  }
}

class InputTarget extends EventTarget {
  style = {};
  dataset = {};
  value = "";

  focus() { this.ownerDocument.activeElement = this; }
  blur() { this.ownerDocument.activeElement = null; }
  remove() { this.removed = true; }
  setAttribute() {}
  removeAttribute() {}
  setSelectionRange(start, end) {
    this.selectionStart = start;
    this.selectionEnd = end;
  }
  getBoundingClientRect() { return { left: 30, top: 40, width: 200, height: 200 }; }
}

class TestEditContext extends EventTarget {
  text = "";
  selectionStart = 0;
  selectionEnd = 0;

  updateText(start, end, text) {
    this.text = this.text.slice(0, start) + text + this.text.slice(end);
  }
  updateSelection(start, end) {
    this.selectionStart = start;
    this.selectionEnd = end;
  }
  updateControlBounds() {}
  updateSelectionBounds() {}
  updateCharacterBounds() {}
}

function inputFixture({ hasEditContext = true, forceTextarea = false } = {}) {
  const events = [];
  const push = (name, ...args) => events.push([name.replace(/^nb_wb_push_/, ""), ...args]);
  const createElement = tag => {
    assert.equal(tag, "textarea");
    return Object.assign(new InputTarget(), { ownerDocument: document });
  };
  const body = { appendChild() {} };
  const document = {
    body,
    createElement,
    defaultView: {
      EditContext: hasEditContext ? TestEditContext : undefined,
      DOMRect: class {
        constructor(x, y, width, height) { Object.assign(this, { x, y, width, height }); }
      },
      navigator: { platform: "MacIntel", userAgent: "Macintosh" },
    },
  };
  const canvas = Object.assign(new InputTarget(), { ownerDocument: document, parentNode: body });
  const input = createInput(canvas, push, { forceTextarea });
  return { canvas, document, events, input };
}

function dispatch(target, type, fields = {}) {
  return target.dispatchEvent(Object.assign(new Event(type, { cancelable: true }), fields));
}

function touch(canvas, type, clientX, clientY) {
  dispatch(canvas, type, {
    pointerType: "touch", pointerId: 4, isPrimary: true, button: 0,
    clientX, clientY, shiftKey: true,
  });
}

function assertHoverClear(events, finalPhase) {
  const pointers = events.filter(([name]) => name === "pointer");
  const [end, clear] = pointers.slice(-2);
  assert.equal(end[3], finalPhase);
  assert.equal(events[events.indexOf(end) + 1], clear, "hover clear immediately follows touch release/cancel");
  assert.deepEqual(clear, ["pointer", -1, -1, 1, end[4], end[5], end[6]]);
}

function testTouch() {
  const { canvas, events, input } = inputFixture();
  try {
    touch(canvas, "pointerdown", 48, 65);
    assert.deepEqual(events[0].slice(0, 6), ["pointer", 18, 25, 0, 0, 1]);
    touch(canvas, "pointerup", 48, 65);
    assertHoverClear(events, 2);
    assert.equal(events.some(([name]) => name === "scroll"), false);

    events.length = 0;
    touch(canvas, "pointerdown", 48, 90);
    touch(canvas, "pointercancel", 48, 90);
    assertHoverClear(events, 3);

    events.length = 0;
    touch(canvas, "pointerdown", 48, 90);
    touch(canvas, "pointermove", 48, 58);
    touch(canvas, "pointermove", 48, 45);
    touch(canvas, "pointerup", 48, 45);
    const cancel = events.findIndex(event => event[0] === "pointer" && event[3] === 3);
    assert(cancel > 0 && cancel < events.findIndex(event => event[0] === "scroll"),
      "crossing touch slop cancels the press before scrolling");
    const scroll = events.filter(([name]) => name === "scroll");
    assert.deepEqual(scroll.map(event => event[6]), [2, 3, 3, 4]);
    assert(scroll.every(event => event[5] === 1), "touch phases must be precise");
    assert(scroll.some(event => event[4] > 0), "upward touch drag must scroll down");
    assert.deepEqual(events.at(-1).slice(0, 4), ["pointer", -1, -1, 1]);

    input.imports.sync_ime_model(1, 1, 0, "seed", 4, 0, -1, 0);
    events.length = 0;
    touch(canvas, "pointerdown", 48, 90);
    touch(canvas, "pointermove", 48, 87);
    assert.equal(events.length, 0, "an undecided touch must not transfer edit focus");
    touch(canvas, "pointerup", 48, 87);
    assert.deepEqual(events.map(e => e[3]), [0, 2, 1]);
    assert.equal(events[0][6], events[1][6]);
    assertHoverClear(events, 2);

    events.length = 0;
    touch(canvas, "pointerdown", 48, 90);
    touch(canvas, "pointercancel", 48, 90);
    assert.deepEqual(events.map(e => e.slice(0, 4)), [["pointer", -1, -1, 1]]);
  } finally {
    input.dispose();
  }
}

function testWheel() {
  const { canvas, events, input } = inputFixture();
  let rectReads = 0;
  canvas.getBoundingClientRect = () => {
    rectReads++;
    return { left: 30, top: 40, width: 320, height: 240 };
  };
  try {
    const wheel = { clientX: 50, clientY: 80, deltaX: 0.5, deltaY: -1.25 };
    assert.equal(dispatch(canvas, "wheel", { ...wheel, deltaMode: 0, ctrlKey: true }), true);
    assert.deepEqual(events, []);
    assert.equal(rectReads, 0);

    const cases = [
      [0, 0.5, -1.25, 1],
      [1, 16, -40, 0],
      [2, 160, -300, 0],
    ];
    const readsPerEvent = [];
    for (const [deltaMode, dx, dy, precise] of cases) {
      rectReads = 0;
      assert.equal(dispatch(canvas, "wheel", { ...wheel, deltaMode }), false);
      assert.deepEqual(events.splice(0), [["scroll", 20, 40, dx, dy, precise, 0, 0, 0]]);
      readsPerEvent.push(rectReads);
    }
    assert.deepEqual(readsPerEvent, [1, 1, 1], "each wheel event reads the canvas rect once");
  } finally {
    input.dispose();
  }
}

function testImeRoutes() {
  const routes = [
    { options: {}, useEditContext: true },
    { options: { forceTextarea: true }, useEditContext: false, cdpCommit: true },
    { options: { hasEditContext: false }, useEditContext: false },
  ];
  for (const { options, useEditContext, cdpCommit } of routes) {
    const { canvas, document, events, input } = inputFixture(options);
    try {
      assert.equal(Boolean(input.editContext), useEditContext);
      const focusTarget = useEditContext ? canvas : input.textarea;
      input.imports.sync_ime_model(1, 1, 0, "seed", 4, 0, -1, 0);
      input.focus();
      assert.equal(document.activeElement, focusTarget);
      if (useEditContext) {
        assert.equal(canvas.editContext, input.editContext);
        dispatch(input.editContext, "compositionstart");
        dispatch(input.editContext, "textupdate", {
          updateRangeStart: 4, updateRangeEnd: 4, text: "ni", selectionStart: 6, selectionEnd: 6,
        });
      } else {
        dispatch(input.textarea, "compositionstart");
        dispatch(input.textarea, "compositionupdate", { data: "ni" });
      }
      assert.deepEqual(events.filter(([name]) => name.startsWith("ime_")).map(event => event.slice(0, 2)),
        [["ime_marked", "ni"]], "composition reaches Wasm through exactly one route");

      dispatch(canvas, "wheel", { clientX: 50, clientY: 80, deltaX: 0, deltaY: 20, deltaMode: 0 });
      assert.equal(events.at(-1)[0], "scroll", "scrolling forwards while composition is active");
      if (useEditContext) {
        dispatch(input.editContext, "textupdate", {
          updateRangeStart: 4, updateRangeEnd: 6, text: "你", selectionStart: 5, selectionEnd: 5,
        });
        dispatch(input.editContext, "compositionend");
      } else if (cdpCommit) {
        const fields = { data: "你", inputType: "insertText", isComposing: false };
        dispatch(input.textarea, "beforeinput", fields);
        dispatch(input.textarea, "input", fields);
      } else {
        dispatch(input.textarea, "compositionend", { data: "你" });
        dispatch(input.textarea, "input", { data: "你", inputType: "insertFromComposition" });
      }
      assert.deepEqual(events.filter(([name]) => name === "ime_commit"), [["ime_commit", "你"]],
        "the composition's committed text is sent once");

      dispatch(focusTarget, "paste", {
        clipboardData: { getData: mime => mime === "text/plain" ? "贴📋" : "" },
      });
      assert.deepEqual(events.filter(([name]) => name === "paste"), [["paste", "贴📋"]]);

      dispatch(focusTarget, "keydown", { code: "ArrowLeft", key: "ArrowLeft", ctrlKey: true });
      assert.deepEqual(events.at(-1).slice(0, 5), ["key", 123, 2, 0, 0]);
    } finally {
      input.dispose();
    }
  }
}

class HostTarget extends InputTarget {
  listeners = new Map();

  addEventListener(type, listener, options) {
    super.addEventListener(type, listener, options);
    const listeners = this.listeners.get(type) ?? new Set();
    listeners.add(listener);
    this.listeners.set(type, listeners);
  }

  removeEventListener(type, listener, options) {
    super.removeEventListener(type, listener, options);
    this.listeners.get(type)?.delete(listener);
  }

  listenerCount(type) {
    return this.listeners.get(type)?.size ?? 0;
  }
}

class AxTarget extends HostTarget {
  children = [];
  attributes = new Map();
  parentElement = null;

  get firstElementChild() { return this.children[0] ?? null; }

  get nextElementSibling() {
    const siblings = this.parentElement?.children;
    return siblings?.[siblings.indexOf(this) + 1] ?? null;
  }

  insertBefore(node, before) {
    if (node === before) return;
    node.remove();
    const index = before === null ? this.children.length : this.children.indexOf(before);
    assert(index >= 0);
    this.children.splice(index, 0, node);
    node.parentElement = this;
  }

  remove() {
    if (!this.parentElement) return;
    const { children } = this.parentElement;
    children.splice(children.indexOf(this), 1);
    this.parentElement = null;
  }

  appendChild(child) { return child; }
  closest(selector) {
    assert.equal(selector, "[data-nb-id]");
    return this.dataset.nbId ? this : null;
  }
  setAttribute(name, value) { this.attributes.set(name, String(value)); }
  getAttribute(name) { return this.attributes.get(name) ?? null; }
  removeAttribute(name) { this.attributes.delete(name); }
}

function axSnapshot({ version = 1, revision = 1, nodes = [{ role: 2, flags: 5 }] } = {}) {
  const { bytes, u16, u32 } = packet(32 + nodes.length * 72, "NBAX");
  u16(4, version);
  u16(6, 32);
  u32(12, nodes.findIndex(({ flags }) => flags & 2));
  u32(16, nodes.length);
  u32(20, bytes.length);
  u32(24, bytes.length);
  u32(28, revision);
  nodes.forEach(({ role, flags, parent = -1 }, index) => {
    const offset = 32 + index * 72;
    u32(offset, index + 1);
    u32(offset + 8, parent);
    u32(offset + 12, role);
    u32(offset + 56, flags);
    u32(offset + 68, (flags & 0x20) ? 1 : 0);
  });
  return bytes;
}

function publishAx(host, bytes) {
  host.publish_ax_snapshot(packBytesU16(bytes), bytes.length);
}

async function withWebHostFixture(test, {
  initResult = 0, protocolVersions = [1, 1, 1, 1, 1, 1], initialAx = axSnapshot(),
} = {}) {
  const canvas = Object.assign(new HostTarget(), { tabIndex: -1, getContext: () => ({}) });
  Object.assign(canvas.style, { touchAction: "pan-y", cursor: "crosshair" });
  const mirror = new AxTarget();
  const fonts = new HostTarget(), faces = [];
  fonts[Symbol.iterator] = () => faces.values();
  const { promise: fontReady, resolve: finishFonts } = Promise.withResolvers();
  fonts.ready = fontReady;

  const view = new HostTarget(), frames = new Map(), cancelled = [], observers = [], queries = [];
  let nextFrame = 0;
  Object.assign(view, {
    devicePixelRatio: 2,
    EditContext: TestEditContext,
    DOMRect: class {
      constructor(x, y, width, height) { Object.assign(this, { x, y, width, height }); }
    },
    navigator: { platform: "MacIntel", userAgent: "Macintosh", clipboard: {} },
    fetch: async () => ({ ok: true, arrayBuffer: async () => new ArrayBuffer(0) }),
    requestAnimationFrame(callback) {
      const id = ++nextFrame;
      frames.set(id, callback);
      return id;
    },
    cancelAnimationFrame(id) {
      cancelled.push(id);
      frames.delete(id);
    },
    ResizeObserver: class {
      observe(target) {
        assert.equal(target, canvas);
        this.disconnects = 0;
        observers.push(this);
      }
      disconnect() { this.disconnects++; }
    },
    matchMedia(query) {
      const target = Object.assign(new HostTarget(), { query, matches: false });
      queries.push(target);
      return target;
    },
  });
  const document = {
    defaultView: view,
    fonts,
    createElement(tag) {
      if (tag === "canvas") return { getContext: () => ({}) };
      assert.equal(tag, "div");
      return new AxTarget();
    },
    createTextNode: data => ({ data }),
  };
  canvas.ownerDocument = document;

  const sessions = [], handles = [], setFontFamilyCalls = [];
  const { compile, instantiate } = WebAssembly;
  const previousDocument = Object.getOwnPropertyDescriptor(globalThis, "document");
  globalThis.document = document;
  WebAssembly.compile = async () => ({});
  WebAssembly.instantiate = async (_module, { host }) => {
    const calls = [];
    const record = name => (...args) => calls.push([name, ...args]);
    const session = { host, calls, initCaps: [] };
    sessions.push(session);
    return {
      exports: {
        nb_wb_protocol_version: index => protocolVersions[index],
        nb_wb_init(_width, _height, _dpr, _primaryMod, caps) {
          session.initCaps.push(caps);
          host.set_cursor(1);
          publishAx(host, initialAx);
          return initResult;
        },
        nb_wb_needs_frame: () => 1,
        nb_wb_step(now) { calls.push(["step", now]); return 0; },
        nb_wb_dispose: record("dispose"),
        nb_wb_push_ax_action: record("ax_action"),
        nb_wb_push_paste: record("paste"),
        nb_wb_font_ready: record("font_ready"),
        nb_wb_debug_stat: () => 0,
      },
    };
  };
  async function start() {
    const handle = await startApp(canvas, mirror, "workbench.wasm", {
      debugGlobal: "__testHost",
      setup({ shaper }) {
        const { setFontFamily } = shaper;
        shaper.setFontFamily = (...args) => {
          setFontFamilyCalls.push(args);
          setFontFamily(...args);
        };
      },
    });
    handles.push(handle);
    return handle;
  }
  try {
    await test({
      start, sessions, canvas, document, mirror, view, frames, cancelled, observers, queries,
      fonts, faces, finishFonts, setFontFamilyCalls,
    });
  } finally {
    for (const handle of handles) handle.dispose();
    Object.assign(WebAssembly, { compile, instantiate });
    if (previousDocument) Object.defineProperty(globalThis, "document", previousDocument);
    else delete globalThis.document;
  }
}

function assertInputRestored(canvas, view) {
  assert.equal(canvas.editContext, null);
  assert.equal(canvas.tabIndex, -1);
  assert.equal(canvas.style.touchAction, "pan-y");
  assert.equal(canvas.style.cursor, "crosshair");
  assert.equal(canvas.listenerCount("paste"), 0);
  assert.equal(view.listenerCount("resize"), 0);
  assert.equal(view.listenerCount("scroll"), 0);
}

function assertMirrorDisposed(mirror) {
  assert.equal(mirror.firstElementChild, null);
  for (const type of ["click", "focusin", "input"]) assert.equal(mirror.listenerCount(type), 0);
}

function clickAx(mirror, button) {
  const click = new Event("click");
  Object.defineProperty(click, "target", { value: button });
  mirror.dispatchEvent(click);
}

async function testWebHostNbaxV2() {
  const nodes = [
    { role: 11, flags: 0x45 },
    { role: 12, flags: 1 },
    { role: 13, flags: 5, parent: 1 },
    { role: 14, flags: 0x44 },
    { role: 11, flags: 1 },
  ];
  const initialAx = axSnapshot({ version: 2, nodes });
  await withWebHostFixture(async ({ start, sessions, mirror, view }) => {
    view.navigator.maxTouchPoints = 1;
    const handle = await start();
    const [{ host, calls, initCaps }] = sessions;
    assert.deepEqual(initCaps, [32 | 64 | 2048]);
    const [checkbox, group, toggle, readOnly] = mirror.children;
    const radio = group.firstElementChild;
    const attrs = element => [element.getAttribute("role"), element.getAttribute("aria-checked")];
    assert.deepEqual([checkbox, group, radio, toggle, readOnly].map(attrs), [
      ["checkbox", "true"], ["radiogroup", null], ["radio", "false"], ["switch", "true"], ["checkbox", "false"],
    ]);
    assert.equal(toggle.getAttribute("aria-disabled"), "true");

    assert.throws(() => publishAx(host, axSnapshot()), /unsupported packet version/);
    clickAx(mirror, toggle);
    clickAx(mirror, readOnly);
    assert.deepEqual(calls, [], "disabled nodes and nodes without PRESS cannot invoke");
    clickAx(mirror, checkbox);
    assert.deepEqual(calls, [["ax_action", 1, 1, 1, 0, ""]]);
    assert.equal(handle.axActionCount, 1);

    publishAx(host, axSnapshot({ version: 2, revision: 2, nodes: [
      { role: 11, flags: 5 },
      nodes[1],
      { role: 13, flags: 0x45, parent: 1 },
      { role: 2, flags: 5 },
      nodes[4],
    ] }));
    assert.equal(mirror.firstElementChild, checkbox);
    assert.equal(group.firstElementChild, radio);
    assert.equal(mirror.children[2], toggle);
    assert.deepEqual([checkbox, radio, toggle].map(attrs),
      [["checkbox", "false"], ["radio", "true"], ["button", null]]);

    publishAx(host, axSnapshot({ version: 2, revision: 3, nodes: [] }));
    assert.deepEqual(mirror.children, []);
  }, { protocolVersions: [1, 1, 1, 1, 2, 1], initialAx });
}

async function testWebHostNbaxV1() {
  await withWebHostFixture(async ({ start, sessions, mirror, view, frames }) => {
    view.navigator.maxTouchPoints = 1;
    const handle = await start();
    const [{ host, initCaps }] = sessions;
    assert.deepEqual(initCaps, [32 | 64]);
    assert.equal(mirror.firstElementChild.getAttribute("role"), "button");
    assert.throws(() => publishAx(host, axSnapshot({ version: 2 })), /unsupported packet version/);

    handle.exports.nb_wb_step = () => -2;
    const [[id, callback]] = frames;
    frames.delete(id);
    assert.throws(() => callback(16), { message: "NBAX v2 roles used without nbax_v2 opt-in" });
    assert.equal(handle.disposed, true);
  });
}

async function testWebHostDisposeAndRestart() {
  await withWebHostFixture(async fixture => {
    const { start, sessions, canvas, mirror, view, frames, cancelled, observers, queries,
      fonts, faces, finishFonts, setFontFamilyCalls } = fixture;
    const old = await start();
    assert.equal(view.__testHost, old);
    assert.equal(old.pendingFrame, true);
    assert(canvas.editContext instanceof TestEditContext);
    assert.deepEqual([canvas.tabIndex, canvas.style.touchAction, canvas.style.cursor], [0, "none", "text"]);
    const oldButton = mirror.firstElementChild;
    assert(oldButton);
    assert.equal(observers.length, 1);
    const scale = queries.find(target => target.query === "(resolution: 2dppx)");
    assert.equal(scale.listenerCount("change"), 1);
    assert.equal(fonts.listenerCount("loading"), 1);
    assert.equal(frames.size, 1);
    const [[id, callback]] = frames;
    faces.push({ status: "loaded", family: "LateFont" });
    dispatch(fonts, "loading");

    old.dispose();
    old.dispose();
    assert.equal(old.disposed, true);
    assert.equal(old.pendingFrame, false);
    assert.deepEqual(cancelled, [id]);
    assert.equal(frames.size, 0);
    callback(16);
    assert.equal(observers[0].disconnects, 1);
    assert.equal(scale.listenerCount("change"), 0);
    assert.equal(fonts.listenerCount("loading"), 0);
    assert.equal(Object.hasOwn(view, "__testHost"), false);
    assertInputRestored(canvas, view);
    assertMirrorDisposed(mirror);
    clickAx(mirror, oldButton);
    finishFonts();
    await fonts.ready;
    assert.deepEqual(setFontFamilyCalls, []);
    assert.deepEqual(sessions[0].calls, [["dispose"]], "no late step, font notification, or AX action");
    assert.equal(frames.size, 0);

    const current = await start();
    assert.notEqual(current, old);
    assert.equal(view.__testHost, current);
    assert.notEqual(mirror.firstElementChild, oldButton);
    clickAx(mirror, mirror.firstElementChild);
    assert.equal(current.axActionCount, 1);
    assert.deepEqual(sessions[1].calls, [["ax_action", 1, 1, 1, 0, ""]]);

    const foreign = {};
    Object.defineProperty(view, "__testHost", { value: foreign });
    current.dispose();
    assert.equal(view.__testHost, foreign, "dispose preserves a global owned by someone else");
  });
}

async function testPasteAcrossWebHostRestart() {
  await withWebHostFixture(async ({ start, sessions, canvas, document, view }) => {
    const { promise, resolve } = Promise.withResolvers();
    let reads = 0;
    view.navigator.clipboard.readText = () => { reads++; return promise; };
    const old = await start();
    sessions[0].host.sync_ime_model(1, 1, 0, "", 0, 0);
    canvas.focus();
    assert.equal(dispatch(canvas, "paste"), false, "the active editor handled the paste event");
    assert.equal(reads, 1);
    canvas.blur();
    assert.equal(document.activeElement, null);
    old.dispose();
    old.dispose();

    await start();
    sessions[1].host.sync_ime_model(1, 1, 0, "", 0, 0);
    canvas.focus();
    resolve("old clipboard text");
    await promise;
    assert.deepEqual(sessions.map(({ calls }) => calls.filter(([name]) => name === "paste")), [[], []]);
  });
}

async function testWebHostStartupFailureCleanup() {
  const failures = [
    [{ initResult: 1 }, /initial submit returned 1/],
    [{ protocolVersions: [1, 1, 1, 1, 3, 1] }, /unsupported protocol 4$/],
  ];
  for (const index of [0, 1, 2, 3, 5]) {
    const protocolVersions = [1, 1, 1, 1, 1, 1];
    protocolVersions[index] = 2;
    failures.push([{ protocolVersions }, { message: `unsupported protocol ${index}` }]);
  }
  for (const [options, message] of failures) {
    await withWebHostFixture(async ({ start, sessions, canvas, mirror, view, frames, fonts, observers, queries }) => {
      await assert.rejects(start(), message);
      assert.deepEqual(sessions[0].calls, [["dispose"]]);
      if (options.protocolVersions) assert.deepEqual(sessions[0].initCaps, []);
      assert.equal(Object.hasOwn(view, "__testHost"), false);
      assert.equal(frames.size, 0);
      assert.equal(observers.length, 0);
      assert.equal(queries.some(query => query.listenerCount("change") > 0), false);
      assert.equal(fonts.listenerCount("loading"), 0);
      assertInputRestored(canvas, view);
      assertMirrorDisposed(mirror);
    }, options);
  }
}

async function testWebHostDisposeDuringStep() {
  await withWebHostFixture(async ({ start, sessions, canvas, mirror, view, frames }) => {
    const old = await start();
    const oldButton = mirror.firstElementChild;
    assert(oldButton);
    const { calls } = sessions[0];
    let stepping = false;
    let duringStep;
    old.exports.nb_wb_dispose = () => {
      calls.push(["dispose", stepping]);
      return stepping ? -1 : 0;
    };
    old.exports.nb_wb_step = now => {
      stepping = true;
      try {
        calls.push(["step", now]);
        old.dispose();
        const disposedImmediately = old.disposed;
        old.dispose();
        clickAx(mirror, oldButton);
        duringStep = {
          disposedImmediately,
          mirrorIntact: mirror.firstElementChild === oldButton,
          pendingFrame: old.pendingFrame,
          queuedFrames: frames.size,
          calls: [...calls],
        };
        return 1;
      } finally {
        stepping = false;
      }
    };

    const [[id, callback]] = frames;
    frames.delete(id);
    callback(16);
    assert.deepEqual(duringStep, {
      disposedImmediately: true,
      mirrorIntact: true,
      pendingFrame: false,
      queuedFrames: 0,
      calls: [["step", 16]],
    }, "dispose stops input and frames immediately but leaves teardown until Wasm returns");
    assert.deepEqual(calls, [["step", 16], ["dispose", false]]);
    assert.equal(old.pendingFrame, false);
    assert.equal(frames.size, 0, "a disposed step cannot schedule another frame even if Wasm requests one");
    assert.equal(Object.hasOwn(view, "__testHost"), false);
    assertInputRestored(canvas, view);
    assertMirrorDisposed(mirror);

    const current = await start();
    assert.equal(view.__testHost, current);
    assert.notEqual(current, old);
    clickAx(mirror, mirror.firstElementChild);
    assert.equal(current.axActionCount, 1);
  });
}

async function testWebHostDebugGlobalCollisionCleanup() {
  await withWebHostFixture(async ({ start, sessions, canvas, mirror, view, frames, fonts, observers, queries }) => {
    canvas.editContext = null;
    const descriptor = { value: {}, configurable: false, enumerable: true, writable: false };
    Object.defineProperty(view, "__testHost", descriptor);

    await assert.rejects(start());
    assert.deepEqual(Object.getOwnPropertyDescriptor(view, "__testHost"), descriptor);
    for (const { calls } of sessions) {
      assert.deepEqual(calls, [["dispose"]], "a failed start must release any Wasm instance it created");
    }
    assert.equal(frames.size, 0);
    for (const observer of observers) assert.equal(observer.disconnects, 1);
    assertInputRestored(canvas, view);
    assertMirrorDisposed(mirror);
    for (const target of [canvas, mirror, view, fonts, ...queries]) {
      for (const [type, listeners] of target.listeners) {
        assert.equal(listeners.size, 0, `a failed start left a ${type} listener`);
      }
    }
  });
}

testPacking();
testFrame();
testExtensions();
testAccessibility();
testAccessibilityVersions();
testKeys();
testTouch();
testImeRoutes();
testWheel();
await testWebHostNbaxV1();
await testWebHostNbaxV2();
await testWebHostDisposeAndRestart();
await testPasteAcrossWebHostRestart();
await testWebHostStartupFailureCleanup();
await testWebHostDisposeDuringStep();
await testWebHostDebugGlobalCollisionCleanup();
console.log("WEB_JS_UNIT_PASS");
