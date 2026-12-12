import assert from "node:assert/strict";
import { createInput } from "./nb_input_ime.mjs";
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
}

function testExtensions() {
  const { bytes, u32, f32 } = packet(32 + 3 * 48, "NBEX");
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

testPacking();
testFrame();
testExtensions();
testAccessibility();
testKeys();
testTouch();
testImeRoutes();
testWheel();
console.log("WEB_JS_UNIT_PASS");
