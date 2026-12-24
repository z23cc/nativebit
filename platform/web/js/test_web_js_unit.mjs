import "./test_zones.mjs";
import "./test_families.mjs";
import "./test_clipboard.mjs";
import "./test_gamepad.mjs";
import "./test_pointer_lock.mjs";
import "./test_window.mjs";
import assert from "node:assert/strict";
import { setImmediate as nextTick } from "node:timers/promises";
import { createMirror, readMirrorTree } from "./nb_aria_mirror.mjs";
import { readBlurs, reuseBlurs } from "./nb_backdrop_blur.mjs";
import { boxFill } from "./nb_box_fill.mjs";
import { drawStrokes, sameStrokes } from "./nb_strokes.mjs";
import { createRenderer } from "./nb_canvas_renderer.mjs";
import { createInput } from "./nb_input_ime.mjs";
import { createShaper } from "./nb_text_shaper.mjs";
import { startApp, pastePng } from "./nb_web_host.mjs";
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
  assert.equal(commands[2].scale, 1.5);
  for (const [bits, zoom] of [[0x4000, 2], [0x3e00, 1.5], [0x0400, 2 ** -14], [0x7bff, 65504]]) {
    u16(shape + 30, bits);
    const [, , zoomed] = decodeFrame(bytes).commands;
    assert.equal(zoomed.scale, 1.5 * zoom);
    assert.equal(zoomed.words[7] & 0xffff, 0x2400);
  }
  for (const bits of [1, 0x3ff, 0x7c00, 0x7e00, 0x8000, 0xc000, 0xffff]) {
    u16(shape + 30, bits);
    assert.throws(() => decodeFrame(bytes), RangeError);
  }
  u16(shape + 30, 0);
  u16(4, 2);
  assert.throws(() => decodeFrame(bytes), { name: "RangeError", submitResult: 4 });
}

const faceBold = 3, faceItalic = 4, faceMono = 8, colored = 16, noWrap = 16, ellipsis = 32;

// The words of `StyledText::packed`. A run is [start, end, face, scale, color].
function packedStyle(flags, limit = 0, runs = [], spacing = 0) {
  const words = [flags, limit];
  const bits = value => new Uint32Array(Float32Array.of(value).buffer)[0];
  if (flags & 64) words.push(bits(spacing));
  for (const [start, end, face, scale = 1, color, gap = spacing] of runs) {
    words.push(start, end, face | (color === undefined ? 0 : colored),
      bits(scale), color ?? 0);
    if (flags & 64) words.push(bits(gap * scale));
  }
  return packBytesU16(new Uint8Array(Uint32Array.from(words).buffer));
}

function packedColors(...ranges) {
  return packedStyle(faceMono, 0, ranges.map(([start, end, color]) =>
    [start, end, faceMono, 1, color]));
}

function withTextCanvas(test) {
  const graphemes = new Intl.Segmenter(undefined, { granularity: "grapheme" });
  const paints = [], tints = [];
  let measuredUnits = 0;
  class TextCanvas {
    constructor(width, height) {
      Object.assign(this, { width, height });
    }

    context = {
      globalAlpha: 1,
      measureText(text) {
        measuredUnits += text.length;
        const size = Number.parseFloat(this.font.match(/[\d.]+(?=px)/)[0]);
        const advance = size * (this.font.includes("px monospace") ? 1 : 0.8) *
          (/\b700 /.test(this.font) ? 1.25 : 1);
        const width = [...graphemes.segment(text)].length * advance;
        return {
          width, fontBoundingBoxAscent: 8, fontBoundingBoxDescent: 2,
          actualBoundingBoxLeft: 0, actualBoundingBoxRight: width,
          actualBoundingBoxAscent: 8, actualBoundingBoxDescent: 2,
        };
      },
      canvas: this,
      createLinearGradient(x0, y0, x1, y1) {
        const stops = [];
        return { x0, y0, x1, y1, stops, addColorStop: (offset, color) => stops.push({ offset, color }) };
      },
      matrix: [1, 0, 0, 1, 0, 0],
      transform(...matrix) { this.matrix = matrix; },
      fillText(text, x) {
        const [scale, , , , left] = this.matrix;
        paints.push({ text, x: left + x * scale, scale, font: this.font, direction: this.direction,
          style: this.fillStyle });
      },
      drawImage(...args) {
        if (args.length === 9) this.blitAlphas.push(this.globalAlpha);
      },
      reset() { this.globalAlpha = 1; },
      blitAlphas: [],
      clearRect() {},
      clip() {},
      fillRect() {
        if (this.globalCompositeOperation === "source-in") tints.push(this.fillStyle);
      },
      save() {},
      restore() { this.matrix = [1, 0, 0, 1, 0, 0]; },
    };

    getContext() { return this.context; }
  }
  const canvasGlobals = { OffscreenCanvas: TextCanvas, Path2D: class { rect() {} } };
  const previous = Object.keys(canvasGlobals).map(name =>
    [name, Object.getOwnPropertyDescriptor(globalThis, name)]);
  Object.assign(globalThis, canvasGlobals);
  try {
    const shaper = createShaper();
    const canvas = new TextCanvas(1, 1);
    let staging;
    canvas.context.drawImage = source => { staging = source; };
    const renderer = createRenderer(canvas, shaper);
    let frameId = 0;
    function submit(shape, lines, tint, opacity = 65535, scale = 1) {
      const { bytes, u16, u32, f32 } = packet(shape ? 96 : 64, "NBFP");
      u16(6, 1);
      u32(8, ++frameId);
      u32(16, 160);
      u32(20, 100);
      f32(24, scale);
      u32(28, Number(Boolean(shape)));
      u32(36, 64);
      u32(40, bytes.length);
      u32(44, bytes.length);
      if (shape) [3, shape, 0, lines, 0, 0, tint, opacity].forEach((word, i) =>
        u32(64 + i * 4, word));
      paints.length = 0;
      if (staging) staging.context.blitAlphas.length = 0;
      const status = renderer.imports.submit_frame_ext(packBytesU16(bytes), bytes.length, "", 0);
      return { status, paints: paints.slice(), alphas: staging?.context.blitAlphas.slice() };
    }
    test(shaper, submit, () => measuredUnits, tints);
  } finally {
    for (const [name, descriptor] of previous) {
      if (descriptor) Object.defineProperty(globalThis, name, descriptor);
      else delete globalThis[name];
    }
  }
}

function testCodeShapeMetrics() {
  withTextCanvas((shaper, submit) => {
    const { shape_styled, shape_paragraph, shape_read_metrics_u16, shape_caret_x,
      shape_utf16_for_x, shape_glyph_utf16_for_x, release_shape } = shaper.imports;
    shaper.setFontFamily(1, "Custom UI Font");
    const text = "ab👩‍💻cd";
    const unstyled = shape_styled(text, 10, 30, 1, packedStyle(faceMono), 0);
    const styled = shape_styled(text, 10, 30, 1, packedColors([1, 8, 0x80332211]), 0);
    const paragraph = shape_paragraph(text, 10, 30, 1);
    const metrics = shape_read_metrics_u16(unstyled);
    assert.ok(metrics.length > 0);
    assert.equal(shape_read_metrics_u16(styled), metrics);
    const bytes = unpackU16Bytes(metrics, metrics.length * 2);
    const view = new DataView(bytes.buffer, bytes.byteOffset, bytes.byteLength);
    assert.deepEqual([view.getFloat32(0, true), view.getFloat32(4, true),
      view.getInt32(8, true)], [30, 20, 2]);
    assert.equal(bytes.length, 12 + 2 * 48);
    assert.deepEqual([12, 60].map(offset =>
      [0, 4, 44].map(field => view.getInt32(offset + field, true))), [[0, 7, 0], [7, 2, 0]]);
    for (const id of [unstyled, styled]) {
      assert.equal(shape_caret_x(id, 0, 4), 20);
      assert.equal(shape_caret_x(id, 0, 7), 30);
      assert.equal(shape_utf16_for_x(id, 0, 28), 7);
      assert.equal(shape_glyph_utf16_for_x(id, 0, 25), 2);
      assert.equal(shape_utf16_for_x(id, 1, 10), 8);
    }
    assert.equal(shape_caret_x(paragraph, 0, 7), 24);
    const drawn = submit(unstyled, 2, 0xff665544);
    assert.equal(drawn.status, 0);
    assert.deepEqual(drawn.paints.map(({ font }) => font), ["10px monospace", "10px monospace"]);
    release_shape(unstyled, 1);
    assert.equal(shape_read_metrics_u16(unstyled), metrics);
    assert.equal(submit(0).status, 0);
    assert.equal(shape_read_metrics_u16(unstyled), "");
    assert.equal(submit(unstyled, 2, 0xff665544).status, 3);
  });
}

// Paints as [text, how far right of the first one, style].
function placed(paints) {
  return paints.map(({ text, x, style }) => [text, x - paints[0].x, style]);
}

function testCodeShapeColors() {
  withTextCanvas((shaper, submit) => {
    const { shape_styled, shape_read_metrics_u16, shape_line_spans_u16 } = shaper.imports;
    const tint = 0xc0665544;
    const span = 0x80332211;
    const defaultColor = `rgba(68, 85, 102, ${192 / 255})`;
    const spanColor = `rgba(17, 34, 51, ${128 / 255})`;
    const shape = color => shape_styled("ab👩‍💻cd", 10, 30, 1, packedColors([1, 8, color]), 0);
    const opacity = 32768;
    const first = submit(shape(span), 2, tint, opacity);
    assert.equal(first.status, 0);
    const lines = paints => [placed(paints.slice(0, 2)), placed(paints.slice(2))];
    assert.deepEqual(lines(first.paints), [[["a", 0, defaultColor], ["b👩‍💻", 10, spanColor]],
      [["c", 0, spanColor], ["d", 10, defaultColor]]]);
    assert.deepEqual(first.alphas, [opacity / 65535, opacity / 65535]);

    const cached = submit(shape(span), 2, tint);
    assert.equal(cached.status, 0);
    assert.deepEqual(cached.paints, []);
    assert.deepEqual(cached.alphas, [1, 1]);
    const retinted = submit(shape(span), 2, 0xff665544);
    assert.equal(retinted.status, 0);
    const opaque = "rgba(68, 85, 102, 1)";
    assert.deepEqual(retinted.paints.map(({ style }) => style), [opaque, spanColor, spanColor, opaque]);
    const recolored = submit(shape(0xff332211), 2, tint);
    assert.equal(recolored.status, 0);
    assert.deepEqual(recolored.paints.map(({ style }) => style),
      [defaultColor, "rgba(17, 34, 51, 1)", "rgba(17, 34, 51, 1)", defaultColor]);
    const moved = shape_styled("ab👩‍💻cd", 10, 30, 1, packedColors([2, 8, span]), 0);
    const movedSpan = submit(moved, 2, tint);
    assert.equal(movedSpan.status, 0);
    assert.deepEqual(lines(movedSpan.paints)[0], [["ab", 0, defaultColor], ["👩‍💻", 20, spanColor]]);
    const scaled = submit(shape(span), 2, tint, 65535, 2);
    assert.equal(scaled.status, 0);
    // The font has the size the text was measured at, and the canvas scales it.
    const fonts = paints => paints.map(({ font, scale }) => [font.split(",")[0], scale]);
    assert.deepEqual(fonts(scaled.paints), Array(4).fill(["10px monospace", 2]));
    assert.deepEqual(lines(scaled.paints)[0], [["a", 0, defaultColor], ["b👩‍💻", 20, spanColor]]);

    // Zoom 2 at scale 1 is the text of scale 2: its rasters are already there, and the opacity
    // beside it is still read alone.
    const zoomed = submit(shape(span), 2, tint, 0x40000000 + opacity);
    assert.equal(zoomed.status, 0);
    assert.deepEqual(zoomed.paints, []);
    assert.deepEqual(zoomed.alphas, [opacity / 65535, opacity / 65535]);
    const larger = submit(shape(span), 2, tint, 0x42000000 + 65535, 2);
    assert.deepEqual(fonts(larger.paints), Array(4).fill(["10px monospace", 6]));
    assert.deepEqual(lines(larger.paints)[0], [["a", 0, defaultColor], ["b👩‍💻", 60, spanColor]]);
    const hidden = submit(shape(span), 2, tint, 0x44000000);
    assert.equal(hidden.status, 0);
    assert.deepEqual([hidden.paints, hidden.alphas], [[], []]);

    const cluster = "a👩‍💻b";
    const clusterShape = shape_styled(cluster, 10, -1, 1,
      packedColors([0, 3, span], [3, 7, tint]), 0);
    const clusterPaint = submit(clusterShape, 1, tint);
    assert.equal(clusterPaint.status, 0);
    assert.deepEqual(placed(clusterPaint.paints),
      [["a👩‍💻", 0, spanColor], ["b", 20, defaultColor]]);

    // Joined letters are drawn together, once for each color, and a space ends the word.
    const arabic = submit(shape_styled("سلام ab", 10, -1, 1, packedColors([1, 2, span]), 0), 1, tint);
    assert.deepEqual(placed(arabic.paints).filter(([text]) => text !== "ab"),
      [["سلام ", 0, defaultColor], ["سلام ", 0, spanColor], ["سلام ", 0, defaultColor]]);
    // A mark of direction that turns nothing leaves the colors; one that turns the text does not.
    const marked = mark => submit(
      shape_styled(`ab${mark}cd`, 10, -1, 1, packedColors([0, 2, span]), 0), 1, tint).paints.length;
    assert.deepEqual([marked("\u200e"), marked("\u202b")], [2, 1]);

    // A right-to-left line: the first word is on the right, and each direction is drawn by itself.
    const mixed = shape_styled("אב cd🙂", 10, -1, 1, packedColors([0, 2, span]), 0);
    const drawn = submit(mixed, 1, tint, opacity);
    assert.equal(drawn.status, 0);
    assert.deepEqual(drawn.paints.map(({ text, direction }) => [text, direction]),
      [["אב", "rtl"], [" ", "rtl"], ["cd", "ltr"], ["🙂", "rtl"]]);
    assert.deepEqual(placed(drawn.paints.slice(0, 2)), [["אב", 0, spanColor], [" ", -10, defaultColor]]);
    assert.equal(drawn.paints[2].style, "rgb(96, 96, 96)", "a piece without colors goes through a mask");
    // The mask is in the grey of the tint, and serves every tint of that grey.
    const plain = shape_styled("plain", 10, -1, 1, 0, 0);
    assert.deepEqual([0xff000000, 0xff202020, 0xffffffff, 0xfff1f5f9, 0xff101010].map(color =>
      submit(plain, 1, color).paints.map(({ style }) => style)),
    [["rgb(0, 0, 0)"], [], ["rgb(224, 224, 224)"], [], []]);
    const spans = shape_line_spans_u16(mixed, 0, 0, 4);
    const floats = new Float32Array(unpackU16Bytes(spans, spans.length * 2).buffer);
    assert.deepEqual([...floats], [10, 20, 30, 60]);

    // Numbers keep their order inside right-to-left text, and stay on its left.
    const digits = shape_styled("ab אב 1.5 cd", 10, -1, 1, packedStyle(faceMono), 0);
    assert.deepEqual([...shaper.get(digits).lines[0].pieces].sort((a, b) => a.x - b.x)
      .map(({ text }) => text), ["ab ", "1.5", "אב ", " cd"]);

    // A link in the default font has a color and no face of its own.
    const link = shape_styled("ab אב cd", 10, -1, 1, packedStyle(0, 0, [[0, 2, 0, 1, span]]), 0);
    assert.deepEqual(shaper.get(link).lines[0].pieces.map(({ text }) => text),
      ["ab ", "אב", " cd"]);

    // Recoloring shares the lines, and only those of an equal font epoch.
    const next = shape_styled("ab👩‍💻cd", 10, 30, 1, packedColors([1, 8, tint]), moved);
    assert.notEqual(next, moved);
    assert.equal(shaper.get(next).lines, shaper.get(moved).lines);
    assert.equal(shape_read_metrics_u16(next), shape_read_metrics_u16(moved));
    assert.deepEqual(placed(submit(next, 2, 0xff665544).paints.slice(0, 2)),
      [["a", 0, opaque], ["b👩‍💻", 10, defaultColor]]);
    const later = shape_styled("ab👩‍💻cd", 10, 30, 2, packedColors([1, 8, tint]), moved);
    assert.notEqual(shaper.get(later).lines, shaper.get(moved).lines);
  });
}

function testStyledPieces() {
  withTextCanvas((shaper, submit) => {
    const { shape_styled, shape_paragraph, shape_read_metrics_u16, shape_caret_x,
      shape_utf16_for_x, shape_line_spans_u16 } = shaper.imports;
    // The engine emits a zero-spacing override for the Arabic stretch.
    const joined = shape_styled("aسلامb", 10, -1, 1,
      packedStyle(64, 0, [[1, 5, 0, 1, undefined, 0]], 2));
    assert.deepEqual(submit(joined, 1, 0xff000000).paints.map(p => p.text), ["a", "سلام", "b"]);
    const tracked = packedStyle(64, 0, [[1, 3, 0, 1, undefined, 4]], 2);
    const spaced = shape_styled("aé👩‍💻", 10, -1, 1, tracked);
    assert.deepEqual(shaper.get(spaced).lines[0].pieces.map(p => p.text), ["a", "é", "👩‍💻"]);
    assert.deepEqual([0, 1, 3, 8].map(i => shape_caret_x(spaced, 0, i)), [0, 10, 22, 32]);
    assert.equal(shape_utf16_for_x(spaced, 0, 21), 3);
    const rtl = shape_styled("אב", 10, -1, 1, packedStyle(64, 0, [], 2));
    assert.deepEqual([0, 1, 2].map(i => shape_caret_x(rtl, 0, i)), [20, 10, 0]);
    const narrow = shape_styled("abc", 10, 19, 1, packedStyle(64, 0, [], 2));
    assert.deepEqual(shaper.get(narrow).lines.map(l => l.width), [10, 10, 10]);
    const cut = shape_styled("abc", 10, 20, 1, packedStyle(64 | noWrap | ellipsis, 0, [], 2));
    assert.equal(shaper.get(cut).lines[0].width, 20);
    assert.equal(shaper.get(cut).lines[0].length, 1);
    // "ab" plain, "cd" bold at twice the size, "ef" italic.
    const id = shape_styled("abcdef", 10, -1, 1,
      packedStyle(0, 0, [[2, 4, faceBold, 2], [4, 6, faceItalic]]), 0);
    const [line] = shaper.get(id).lines;
    assert.equal(line.width, 16 + 40 + 16);
    assert.deepEqual(submit(id, 1, 0xff000000).paints.map(({ font }) => font), [
      "10px system-ui, sans-serif", "700 20px system-ui, sans-serif",
      "italic 10px system-ui, sans-serif"]);
    assert.deepEqual([0, 2, 3, 4, 6].map(at => shape_caret_x(id, 0, at)), [0, 16, 36, 56, 72]);
    assert.equal(shape_utf16_for_x(id, 0, 37), 3);
    const spans = shape_line_spans_u16(id, 0, 1, 5);
    assert.deepEqual([...new Float32Array(unpackU16Bytes(spans, spans.length * 2).buffer)], [8, 64]);

    // A line break looks at the width of every piece.
    const wrapped = shape_styled("ab cd ef", 10, 45, 1, packedStyle(0, 0, [[3, 5, faceBold]]), 0);
    assert.deepEqual(shaper.get(wrapped).lines.map(({ start, length }) => [start, length]),
      [[0, 6], [6, 2]]);

    const same = shape_styled("ab cd", 10, 20, 1, packedStyle(0), 0);
    assert.equal(shape_read_metrics_u16(same),
      shape_read_metrics_u16(shape_paragraph("ab cd", 10, 20, 1)));
  });

  withTextCanvas((shaper, submit, _, tints) => {
    const { shape_styled, shape_caret_x, shape_utf16_for_x, shape_glyph_utf16_for_x } = shaper.imports;
    const box = 32, gap = 64, tint = 0xff665544;
    const inline = [1, 2, box, 1, undefined, 30];
    const row = shape_styled("pIq", 10, -1, 1, packedStyle(gap, 0, [inline]));
    assert.equal(shaper.get(row).lines[0].width, 46);
    assert.deepEqual([1, 2].map(i => shape_caret_x(row, 0, i)), [8, 38]);
    assert.deepEqual([22, 24].map(x => shape_utf16_for_x(row, 0, x)), [1, 2]);
    for (let x = 8.5; x < 38; x++) assert.equal(shape_glyph_utf16_for_x(row, 0, x), 1);
    assert.deepEqual(submit(row, 1, tint).paints.map(p => p.text), ["p", "q"]);
    const alone = shape_styled("I", 10, -1, 1, packedStyle(gap, 0, [[0, 1, box, 1, undefined, 30]]));
    const [only] = shaper.get(alone).lines;
    assert.equal(only.ascent + only.descent + only.leading, 10);
    // No number is no width, and without a spacing word the letter stays one.
    for (const [flags, spacing, width] of [[gap, NaN, 0], [gap, Infinity, 0], [0, undefined, 8]]) {
      const odd = shape_styled("I", 10, -1, 1, packedStyle(flags, 0, [[0, 1, box, 1, undefined, spacing]]));
      assert.equal(shaper.get(odd).lines[0].width, width);
    }
    const dots = shape_styled("aIbc", 10, 48, 1, packedStyle(gap | faceMono | noWrap | ellipsis,
      0, [[0, 1, 0, 1, 0xff332211], inline]));
    tints.length = 0;
    const last = submit(dots, 1, tint).paints.at(-1);
    assert.deepEqual([last.text, last.font, ...tints], ["…", "10px monospace", "rgba(68, 85, 102, 1)"]);
  });
}

function testEllipsis() {
  withTextCanvas((shaper, submit) => {
    const { shape_styled, shape_caret_x, shape_utf16_for_x } = shaper.imports;
    const lines = (text, width, flags, limit) =>
      shaper.get(shape_styled(text, 10, width, 1, packedStyle(flags, limit), 0)).lines
        .map(({ start, length, pieces }) => [start, length, pieces.map(p => p.text).join("")]);
    // Every character is 8 wide, and the blank before the "…" goes.
    assert.deepEqual(lines("abc def", 40, noWrap | ellipsis), [[0, 3, "abc…"]]);
    assert.deepEqual(lines("abc def", 56, noWrap | ellipsis), [[0, 7, "abc def"]]);
    assert.deepEqual(lines("abcdef\nab", 32, noWrap | ellipsis), [[0, 3, "abc…"], [7, 2, "ab"]]);
    assert.deepEqual(lines("abc def ghi", 40, ellipsis, 2), [[0, 4, "abc "], [4, 3, "def…"]]);
    assert.deepEqual(lines("abc\ndef", 80, ellipsis, 1), [[0, 3, "abc…"]]);
    assert.deepEqual(lines("abc\ndef", 80, 0, 1), [[0, 3, "abc"]]);
    assert.deepEqual(lines("a👩‍💻b", 16, noWrap | ellipsis), [[0, 1, "a…"]]);
    const id = shape_styled("abcdef", 10, 32, 1,
      packedStyle(noWrap | ellipsis, 0, [[2, 6, 0, 1, 0xff332211]]), 0);
    assert.equal(shape_utf16_for_x(id, 0, 1000), 3);
    assert.equal(shape_caret_x(id, 0, 3), 24);
    assert.equal(submit(id, 1, 0xff000000).paints[1].style, "rgba(17, 34, 51, 1)");
  });
}

function testCutLines() {
  withTextCanvas(shaper => {
    const { shape_styled, shape_paragraph } = shaper.imports;
    const lines = (text, width, flags, limit, runs) =>
      shaper.get(shape_styled(text, 10, width, 1, packedStyle(flags, limit, runs), 0)).lines
        .map(({ length, cut, pieces }) => [length, cut, pieces.map(p => p.text).join("")]);
    // 0 is a whole line, 1 one that hides text and 2 one with a "…" for it.
    assert.deepEqual(lines("abc", 80, ellipsis, 1), [[3, 0, "abc"]]);
    assert.deepEqual(lines("abc\n", 80, ellipsis, 1), [[3, 0, "abc"]]);
    assert.deepEqual(lines("abc\n\n", 80, ellipsis, 1), [[3, 2, "abc…"]]);
    assert.deepEqual(lines("abc\r\ndef", 80, ellipsis, 1), [[3, 2, "abc…"]]);
    assert.deepEqual(lines("abc\r\ndef", 80, 0, 1), [[4, 1, "abc\r"]]);
    assert.deepEqual(lines("\nabc", 80, ellipsis, 1), [[0, 2, "…"]]);
    assert.deepEqual(lines("\nabc", 4, ellipsis, 1), [[0, 1, ""]]);
    // A "…" without room for a character beside it is left out, and one character stays.
    for (const width of [0, 4, 12]) {
      assert.deepEqual(lines("abc", width, noWrap | ellipsis), [[1, 1, "a"]]);
      assert.deepEqual(lines("abc", width, ellipsis, 1), [[1, 1, "a"]]);
      assert.deepEqual(lines("abc", width, 0, 1), [[1, 1, "a"]]);
    }
    assert.deepEqual(lines("a👩‍💻b", 0, 0), [[1, 0, "a"], [5, 0, "👩‍💻"], [1, 0, "b"]]);
    assert.equal(shaper.get(shape_paragraph("abc", 10, 0, 1)).lines.length, 3);
    assert.equal(shaper.get(shape_paragraph("abc", 10, -1, 1)).lines.length, 1);
    // The "…" is as large as the "b" before it: 8 + 16 + 16 does not fit where 8 + 8 does.
    const large = [[1, 6, 0, 2]];
    assert.deepEqual(lines("abcdef", 39, noWrap | ellipsis, 0, large), [[1, 2, "a…"]]);
    assert.deepEqual(lines("abcdef", 40, noWrap | ellipsis, 0, large), [[2, 2, "ab…"]]);
    assert.deepEqual(lines("abcdef", 17, noWrap | ellipsis, 0, [[0, 3, 0, 2]]), [[1, 1, "a"]]);

    const rtl = shape_styled("אבג דהו", 10, 40, 1, packedStyle(noWrap | ellipsis), 0);
    const [{ pieces }] = shaper.get(rtl).lines;
    assert.deepEqual(pieces.map(({ text, x }) => [text, x]), [["אבג", 8], ["…", 0]]);
  });
}

function spansOf(imports, id, start, end) {
  const spans = imports.shape_line_spans_u16(id, 0, start, end);
  return [...new Float32Array(unpackU16Bytes(spans, spans.length * 2).buffer)];
}

function testDirections() {
  withTextCanvas(shaper => {
    const { imports } = shaper;
    const { shape_styled, shape_paragraph, shape_caret_x, shape_utf16_for_x } = imports;
    const mono = text => shape_styled(text, 10, -1, 1, packedStyle(faceMono), 0);
    const order = text => [...shaper.get(mono(text)).lines[0].pieces]
      .sort((a, b) => a.x - b.x).map(piece => piece.text);

    for (const text of ["File 42 שלום", "File 42 مرحبا"]) {
      for (const flag of [128, 256]) {
        const id = shape_styled(text, 14, -1, 1, packedStyle(flag), 0);
        const latin = spansOf(imports, id, 0, 1), other = spansOf(imports, id, 8, 9);
        assert.equal(latin[0] > other[0], flag === 256);
        assert.equal(Math.fround(shape_caret_x(id, 0, 1)), latin[1]);
        assert.equal(Math.fround(shape_caret_x(id, 0, 9)), other[0]);
      }
    }
    const digits = shape_styled("42", 14, -1, 1, packedStyle(256), 0);
    assert.ok(shape_caret_x(digits, 0, 0) < shape_caret_x(digits, 0, 1));

    // A click puts the caret where it is drawn nearest to the pointer.
    for (const text of ["aאבג", "אבגa", "ab אבג cd", "אב 12 גד", "a مرحبا١٢٣ b"]) {
      const id = mono(text);
      const carets = Array.from({ length: text.length + 1 }, (_, at) => shape_caret_x(id, 0, at));
      for (let x = -5; x <= text.length * 10 + 5; x += 1.5) {
        assert.equal(Math.abs(shape_caret_x(id, 0, shape_utf16_for_x(id, 0, x)) - x),
          Math.min(...carets.map(caret => Math.abs(caret - x))), `${text} at ${x}`);
      }
    }
    // A selected character is covered where it is drawn, in plain text too.
    assert.deepEqual(spansOf(imports, mono("aאבג"), 1, 2), [30, 40]);
    assert.deepEqual(spansOf(imports, mono("aאבג"), 0, 2), [0, 10, 30, 40]);
    assert.deepEqual(spansOf(imports, shape_paragraph("aאבג", 10, -1, 1), 1, 2), [24, 32]);

    assert.deepEqual(order("a مرحبا١٢٣ b"), ["a ", "١٢٣", "مرحبا", " b"]);
    assert.deepEqual(order("a ١٢٣ אב"), ["a ", " אב", "١٢٣"]);
    // Signs stay with a number after Hebrew and not after Arabic.
    assert.deepEqual(order("אב 10%"), ["10%", "אב "]);
    assert.deepEqual(order("אב 5-3"), ["5-3", "אב "]);
    assert.deepEqual(order("مر 5-3"), ["3", "-", "5", "مر "]);
    // The letter next to the number decides, not the first one of its word.
    assert.deepEqual(order("مرג 1%"), ["1%", "مرג "]);
    assert.deepEqual(order("אבمر 1%"), ["%", "1", "אבمر "]);
    // The blank at the end of a line is behind its last word in reading direction.
    const wrapped = shape_styled("ab אב גד", 10, 60, 1, packedStyle(faceMono), 0);
    assert.deepEqual(shaper.get(wrapped).lines[0].pieces.map(({ text, x }) => [text, x]),
      [["ab ", 0], ["אב", 30], [" ", 50]]);
  });
}

// bench/web/render.mjs has all the cases, with the fonts of the browsers.
function testBlanksAtTheEnd() {
  withTextCanvas((shaper, submit, measuredUnits) => {
    const { shape_styled, shape_caret_x } = shaper.imports;
    const shape = (text, width) => shape_styled(text, 10, width, 1, packedStyle(faceMono), 0);
    const lines = (text, width) => shaper.get(shape(text, width)).lines.map(({ start, length, width, pieces }) =>
      [start, length, width, pieces[0].x]);
    assert.deepEqual(lines("ab   cd", 25), [[0, 5, 20, 0], [5, 2, 20, 0]]);
    assert.deepEqual(lines("ab   \ncd ", 100), [[0, 5, 20, 0], [6, 3, 20, 0]]);
    assert.deepEqual(lines("אב   גד", 25), [[0, 5, 20, -30], [5, 2, 20, 0]]);
    assert.deepEqual(lines("     ", 25), [[0, 5, 0, 0]]);
    assert.deepEqual(lines("ab   ", -1), [[0, 5, 50, 0]]);
    // A mark on a blank is ink.
    assert.deepEqual(lines("ab \u0301cd", 25), [[0, 2, 20, 0], [2, 2, 10, 0], [4, 2, 20, 0]]);
    const id = shape("ab   cd", 25);
    assert.deepEqual([2, 3, 5].map(at => shape_caret_x(id, 0, at)), [20, 25, 25]);
    // Only a line that ends in a blank is measured once more, without it.
    const units = () => {
      const before = measuredUnits();
      shape("ab cd ", 100);
      return measuredUnits() - before;
    };
    assert.equal(units(), 6 + 5);
  });
}

function testClusterSplits() {
  withTextCanvas((shaper, submit) => {
    const { shape_styled, shape_caret_x, shape_utf16_for_x } = shaper.imports;
    // Both ends of the bold run are inside the cluster, which starts before it.
    const pieces = (text, ...runs) =>
      shaper.get(shape_styled(text, 10, -1, 1, packedStyle(0, 0, runs), 0)).lines[0].pieces
        .map(({ text, style }) => [text, style]);
    assert.deepEqual(pieces("A👩‍💻B", [1, 3, faceBold]), [["A", ""], ["👩‍💻", "700 "], ["B", ""]]);
    assert.deepEqual(pieces("A👩‍💻B", [2, 7, faceBold]), [["A👩‍💻", ""], ["B", "700 "]]);
    assert.deepEqual(pieces("e\u0301x", [1, 2, faceBold]), [["e\u0301x", ""]]);
    const id = shape_styled("A👩‍💻B", 10, -1, 1, packedStyle(0, 0, [[1, 3, faceBold]]), 0);
    for (let x = 0; x < 30; ++x) {
      assert.ok([0, 1, 6, 7].includes(shape_utf16_for_x(id, 0, x)), `offset at ${x}`);
    }
    assert.equal(shape_caret_x(id, 0, 3), 8);
    // Both halves of this color are surrogates.
    const color = shape_styled("a", 10, -1, 1, packedStyle(0, 0, [[0, 1, 0, 1, 0xdc00d800]]), 0);
    assert.equal(submit(color, 1, 0xff000000).paints[0].style, `rgba(0, 216, 0, ${220 / 255})`);
  });
}

function testShapeCost() {
  withTextCanvas((shaper, submit, measuredUnits) => {
    const { shape_styled, shape_paragraph } = shaper.imports;
    const unitsOf = run => {
      const before = measuredUnits();
      run();
      return measuredUnits() - before;
    };
    const label = "abc def";
    assert.equal(unitsOf(() => shape_paragraph(label, 10, 100, 1)), label.length);
    assert.equal(unitsOf(() => shape_styled(label, 10, 100, 1, packedStyle(0), 0)), label.length);
    // Every pair of letters is a run of its own, and each is measured about once.
    const mixed = "aאבג".repeat(1000);
    const units = unitsOf(() => shape_styled(mixed, 10, 800, 1, packedStyle(faceMono), 0));
    assert.ok(units < mixed.length * 1.5, `measured ${units} units of ${mixed.length}`);
  });
}

function testLongCodeShapeMeasurement() {
  withTextCanvas((shaper, submit, measuredUnits) => {
    const { shape_styled, shape_caret_x, shape_utf16_for_x } = shaper.imports;
    const text = "0123456789".repeat(100);
    const colors = [];
    for (let i = 0; i < text.length; i += 2) colors.push([i, i + 1, 0xff332211]);
    const shape = shape_styled(text, 1, -1, 1, packedColors(...colors), 0);
    const frame = submit(shape, 1, 0xff665544);
    const nearEnd = text.length - 2;
    assert.equal(frame.status, 0);
    assert.deepEqual(placed(frame.paints).slice(nearEnd),
      [["8", nearEnd, "rgba(17, 34, 51, 1)"], ["9", nearEnd + 1, "rgba(68, 85, 102, 1)"]]);
    assert.equal(shape_caret_x(shape, 0, nearEnd), nearEnd);
    assert.equal(shape_utf16_for_x(shape, 0, nearEnd), nearEnd);
    const units = measuredUnits();
    assert.ok(units < text.length * 200, `Canvas measured ${units} UTF-16 units for ${text.length} digits`);
  });
}

function testExtensions() {
  const { bytes, u16, u32, f32 } = packet(32 + 3 * 48, "NBEX");
  u32(8, 42);
  u32(12, 7);
  u32(16, 17);
  u32(20, 3);
  u32(24, bytes.length);
  const visual = packet(80 + 3 * 32, "NBEX");
  visual.u16(6, 3);
  visual.u32(12, 8192 | 4);
  visual.u32(20, 1);
  visual.u32(24, visual.bytes.length);
  visual.u32(36, 3);
  visual.u32(40, 23);
  visual.u32(44, 51);
  visual.u32(48, 65535);
  const decode = records => {
    const command = { tag: 2, words: [2,0,1] };
    records.forEach(([op,kind,s],i) => {
      visual.u32(84+i*32,op);
      visual.u32(88+i*32,kind);
      visual.f32(100+i*32,s);
    });
    decodeExt(visual.bytes, null, {commands:[command]});
    return command;
  };
  const smooth=[2,0,.5], tone=[9,1,-2], invert=[3,7,.25];
  const command = decode([smooth,tone,invert]);
  assert.deepEqual(command.tone, [-2,1]);
  assert.deepEqual(command.ops, [[7,.25,0,0,0]]);
  for (const bad of [[smooth,invert,tone],[smooth,tone,tone],[tone,smooth,invert]]) {
    assert.throws(() => decode(bad), RangeError);
  }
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
  // A repeated surface and its bit go together.
  for (const [caps, fit, ok] of [[39, 0x102, true], [39, 2, true], [7, 2, false], [39, 1, false], [39, 3, false], [39, 0x202, true], [39, 0x402, false]]) {
    u32(12, caps);
    u32(surface + 20, fit);
    if (ok) assert.equal(decodeExt(bytes).entries[2].p[3], fit);
    else assert.throws(() => decodeExt(bytes), RangeError);
  }
  u16(4, 2);
  assert.throws(() => decodeExt(bytes), { name: "RangeError", submitResult: 4 });
}

function testBoxFill() {
  const red = 0xff0000ff, blue = 0xffff0000;
  function side(shape, numbers, count = 2) {
    const { bytes, u32, f32 } = packet(80 + count * 8, "NBEX");
    u32(12, 8);
    u32(20, 1);
    u32(24, bytes.length);
    u32(28, count);
    u32(36, 4);
    u32(40, count << 8 | shape);
    numbers.forEach((v, i) => f32(48 + 4 * i, v));
    for (let i = 0; i < count; ++i) {
      f32(80 + 8 * i, i);
      u32(84 + 8 * i, i ? blue : red);
    }
    return bytes;
  }
  const cases = [[0.5, 1 / 32, 0], [0, 2, -4, 0.125, 0.25], [-0.25, 3, 4], [0, 2, 6]];
  const fills = cases.map((numbers, shape) => {
    const { entries, caps } = decodeExt(side(shape, numbers));
    assert.equal(caps, 8);
    assert.deepEqual(entries[0].fill, { shape, numbers: [...numbers, 0, 0].slice(0, 5),
      stops: [[0, red], [1, blue]], onBorder: false });
    return entries[0].fill;
  });
  // A broken fill is refused for good: the window sends the flat box instead of the same bytes.
  const reject = (bytes, submitResult = 4) =>
    assert.throws(() => decodeExt(bytes), { name: "RangeError", submitResult });
  const badWord = (source, at, word, submitResult) => {
    const bytes = source.slice();
    new DataView(bytes.buffer).setUint32(at, word, true);
    reject(bytes, submitResult);
  };
  const linear = side(0, cases[0]);
  for (let n = 0; n < linear.length; ++n) reject(linear.subarray(0, n), 2);
  for (const [at, word] of [[12, 0], [24, 95], [24, 97], [28, 0], [28, 3], [28, 0xffffffff]])
    badWord(linear, at, word, 2);
  for (const [at, word] of [
    [40, 0x204], [44, 1], [44, 3], [52, 0], [60, 1], [64, 1],
    [68, 1], [72, 1], [76, 1], [88, 0xbf800000],
  ]) badWord(linear, at, word);
  const radial = side(1, cases[1]);
  for (const at of [48, 52, 56, 60, 64, 80, 88]) {
    for (const word of [0x7fc00000, 0x7f800000, 0xff800000]) badWord(radial, at, word);
  }
  for (const at of [60, 64]) for (const word of [0, 0xbf800000]) badWord(radial, at, word);
  for (const n of [1, 9]) reject(side(0, cases[0], n));
  badWord(side(0, cases[0], 3), 40, 0x200);
  reject(side(3, cases[3], 3));
  reject(side(3, [0, 7, 6]));
  reject(side(3, [0, 0, 6]));
  for (const [at, word] of [[80, 0x80000001], [80, 0x3f000000], [88, 0x3f000000], [88, 0x40000000]])
    badWord(side(3, cases[3]), at, word);
  const empty = packet(32, "NBEX");
  empty.u32(24, 32);
  empty.u32(12, 8);
  reject(empty.bytes, 2);

  // A fill on a border needs 16. Without it, as for a decoder that knows only boxes, it is broken.
  badWord(linear, 68, 1);
  const ink = side(0, cases[0]);
  new DataView(ink.buffer).setUint32(12, 24, true);
  assert.equal(decodeExt(ink).entries[0].fill.onBorder, false);
  badWord(ink, 68, 2);
  badWord(ink, 12, 16, 2);
  badWord(ink, 12, 152);
  new DataView(ink.buffer).setUint32(68, 1, true);
  assert.equal(decodeExt(ink).entries[0].fill.onBorder, true);

  withTextCanvas(() => {
    const ctx = new OffscreenCanvas(64, 64).getContext("2d");
    const box = { x: 4, y: 10, w: 32, h: 20 };
    const { style } = boxFill(ctx, box, fills[0]);
    assert.deepEqual([style.x0, style.y0, style.x1, style.y1], [4, 20, 36, 20]);
    assert.deepEqual(style.stops[0], { offset: 0, color: "rgba(255, 0, 0, 1)" });
    assert.deepEqual(style.stops.at(-1), { offset: 1, color: "rgba(0, 0, 255, 1)" });
    assert.equal(boxFill(ctx, box, { ...fills[0], stops: [[0, 255], [1, 0]] }), null);
    const fade = boxFill(ctx, box, { ...fills[0], stops: [[0, 255], [1, blue]] });
    assert(fade.style.stops.some(({ color }) => color === "rgba(0, 0, 255, 0)"));
  });
}

function testBackdropBlur() {
  const bits = v => new Uint32Array(new Float32Array([v]).buffer)[0];
  // The box of `backdrop_blur_test.mbt`, 640 by 480.
  const words = (changes = {}) => Object.assign([bits(12), 64, 60, 208, 176, 0x80000004, 0x40ffffff, 7, 9, 0], changes);
  const packet = (...entries) => {
    const u32 = new Uint32Array(8 + 12 * entries.length);
    u32.set([0x5845424e, 1, 1, 64, 0, entries.length, u32.byteLength]);
    entries.forEach((p, i) => u32.set([i, 5, ...p], 8 + 12 * i));
    return decodeExt(new Uint8Array(u32.buffer)).entries;
  };
  const read = (...entries) => readBlurs(packet(...entries), 640, 480, 0xff000000);
  assert.deepEqual(read(words()), [{ sigma: 12, step: 4, x: 64, y: 60, w: 208, h: 176,
    tint: 0x40ffffff, opacity: 0x8000 / 65535, key: "9:7", left: 64, top: 60, cols: 52, rows: 44 }]);
  assert.equal(readBlurs(packet(words()), 640, 480, 0xfe000000), null);
  assert.equal(read(words({ 0: bits(2) })).length, 1);
  assert.equal(read(words({ 0: bits(1.9) })), null);
  for (const change of [{ 0: 0 }, { 0: bits(-1) }, { 0: bits(NaN) }, { 0: bits(33) }, { 0: bits(129), 5: 16 },
    { 1: 65 }, { 2: 62 }, { 3: 0 }, { 4: 0 }, { 3: 577 }, { 4: 421 }, { 1: 0xfffffffc }, { 5: 0 }, { 5: 3 },
    { 5: 32 }, { 9: 1 }]) assert.equal(read(words(change)), null, JSON.stringify(change));
  assert.equal(read(...Array(4).fill(words())).length, 4);
  assert.equal(read(...Array(5).fill(words())), null);
  const whole = { 0: bits(40), 1: 0, 2: 0, 3: 640, 4: 480, 5: 16 };
  assert.equal(read(words(whole), words(whole)).length, 2);
  assert.equal(read(words(whole), words(whole), words()), null);
  // So large a source that it is read in larger texels, and still from no pixel outside it. With a
  // small deviation those would blur too much, and with a wide one they never are too many.
  const texels = (sigma, step) => {
    const source = words({ 0: bits(sigma), 1: 4 * step, 2: 4 * step, 3: 3841 - 4 * step, 4: 2161 - 4 * step, 5: step });
    const [{ step: size, x, y, w, h, left, top, cols, rows }] = readBlurs(packet(source), 3841, 2161, 0xffffffff);
    assert.deepEqual([x, y, w, h], source.slice(1, 5));
    return size && [size, left, top, cols, rows];
  };
  assert.deepEqual(texels(9, 4), [8, 16, 16, 479, 269]);
  assert.deepEqual(texels(4, 1), [8, 0, 0, 481, 271]);
  for (const [sigma, step] of [[0.5, 1], [1, 1], [3.9, 1], [3.9, 2]]) assert.equal(texels(sigma, step), 0);

  // What was blurred holds for the very same blur and no other.
  const blur = { key: "a", sigma: 4, step: 1, x: 0, y: 0, w: 100, h: 100, tint: 1 }, kept = [{ blur, ctx: "it" }];
  assert.deepEqual(reuseBlurs([{ ...blur, tint: 2 }], kept), [{ blur: { ...blur, tint: 2 }, ctx: "it" }]);
  for (const change of [{ key: "b" }, { sigma: 5 }, { step: 2 }, { x: 1 }, { y: 1 }, { w: 99 }, { h: 99 }]) {
    assert.deepEqual(reuseBlurs([{ ...blur, ...change }], kept), [undefined]);
  }
}

function testStrokes() {
  const blue = 0xffff0000, bits = v => new Uint32Array(new Float32Array([v]).buffer)[0];
  // The packet of `stroke_test.mbt`: a dashed curve, and the arrow head it runs into.
  const records = [
    [...[10, 20, 50, 20, 50, 80, 90, 80, 2, 2, 4, 3, 1].map(bits), blue, 0, 0],
    [...[90, 80, 93, 80, 96, 80, 99, 80, 8, 0, 0, 0, 0].map(bits), blue, 0, 0],
  ];
  function side(records, place = [0, 0, 1, 1], opacity = 65535) {
    const words = new Uint32Array(20 + 16 * records.length);
    words.set([0x5845424e, 1, 1, 256, 0, 1, words.byteLength, 8 * records.length, 0, 7,
      records.length, 0, ...place.map(bits), opacity]);
    words.set(records.flat(), 20);
    return words;
  }
  const decode = words => decodeExt(new Uint8Array(words.buffer));
  const { entries, caps } = decode(side(records));
  assert.equal(caps, 256);
  const { strokes } = entries[0];
  assert.deepEqual([strokes.count, strokes.opacity, ...strokes.place], [2, 1, 0, 0, 1, 1]);
  assert.deepEqual(Array.from(strokes.words), records.flat());
  // As `bad_strokes` of `stroke_test.mbt`.
  for (const [at, word] of [
    [10, 0], [10, 1], [10, 3], [10, 65537], [10, 0xffffffff], [11, 1], [12, 0x7fc00000], [13, 0x7f800000],
    [14, 0], [15, 0xbf800000], [14, 0x7f800000], [16, 65536], [17, 1], [18, 1], [19, 1],
    [20, 0x7fc00000], [27, 0xff800000], [23, 0x501502f9], [28, 0xbf800000], [29, 0x7f800000],
    [30, 0xbf800000], [30, 0], [31, 0xbf800000], [31, 0], [32, 0xbf800000], [32, 0x41200000],
    [32, 0x7fc00000], [29, 0x40800000], [34, 4], [50, 4], [34, 5], [35, 1],
  ]) {
    const words = side(records);
    words[at] = word;
    assert.throws(() => decode(words), { name: "RangeError", submitResult: 4 }, `word ${at} = ${word}`);
  }
  for (const [at, word] of [[3, 0], [7, 15], [7, 17]]) {
    const words = side(records);
    words[at] = word;
    assert.throws(() => decode(words), { name: "RangeError", submitResult: 2 });
  }
  // Bytes that are a part of a larger buffer, as those of Node.
  const loose = Buffer.concat([Buffer.alloc(20), Buffer.from(side(records).buffer)]).subarray(20);
  assert.deepEqual(Array.from(decodeExt(loose).entries[0].strokes.words), records.flat());
  // So many strokes in all entries of a frame, and not one more.
  const filled = last => {
    const counts = [65536, 65536, 65536, 65536 - 1, last], n = counts.reduce((a, b) => a + b);
    const words = new Uint32Array(8 + 12 * counts.length + 16 * n);
    words.set([0x5845424e, 1, 1, 256, 0, counts.length, words.byteLength, 8 * n]);
    let first = 0;
    counts.forEach((count, i) => {
      words.set([i, 7, count, first, ...[0, 0, 1, 1].map(bits), 65535], 8 + 12 * i);
      first += 8 * count;
    });
    for (let at = 8 + 12 * counts.length; at < words.length; at += 16) words.set(records[1], at);
    return words;
  };
  assert.equal(decode(filled(1)).entries.length, 5);
  assert.throws(() => decode(filled(2)), { name: "RangeError", submitResult: 4 });
  const moved = side(records);
  moved[23] = bits(21);
  assert(sameStrokes(strokes, decode(side(records)).entries[0].strokes));
  assert(!sameStrokes(strokes, decode(moved).entries[0].strokes));

  function calls(records, ...place) {
    const log = [], ctx = new Proxy({}, {
      get: (_, name) => name === "canvas" ? { width: 200, height: 200 } : (...args) => { log.push([name, ...args]); },
      set: (_, name, value) => { log.push([name, value]); return true; },
    });
    drawStrokes(ctx, decode(side(records, ...place)).entries[0].strokes, color => color);
    return name => log.filter(([key]) => key === name).map(([, ...args]) => args);
  }
  const plain = (x, color = blue, width = 2, ends = 0) =>
    [...[x, 0, x + 3, 0, x + 6, 0, x + 9, 0, width, width, 0, 0, 0].map(bits), color, ends, 0];
  // One path for a run, and one subpath where a stroke goes on from the one before.
  let made = calls([plain(0, blue, 2, 2), plain(9, blue, 2, 1), plain(40), plain(60, 0xff0000ff), plain(80, 0xff0000ff, 3)]);
  assert.deepEqual([made("stroke").length, made("moveTo").length], [3, 4]);
  assert.equal(calls([plain(0, 0x80ff0000), plain(40, 0x80ff0000)])("stroke").length, 2);
  assert.equal(calls([plain(0), plain(40)], [0, 0, 1, 1], 30000)("stroke").length, 2);
  // Round ends are a path of their own.
  made = calls([plain(0), plain(40, blue, 2, 4), plain(60, blue, 2, 4)]);
  assert.deepEqual([made("stroke").length, made("lineCap")], [2, [["butt"], ["round"]]]);
  // Never thinner than a pixel, and scaled by the smaller side.
  assert.deepEqual(calls([plain(1)], [5, 7, 0.25, 0.5])("lineWidth"), [[1]]);
  made = calls([plain(1)], [5, 7, 4, 3]);
  assert.deepEqual([made("lineWidth"), made("moveTo")], [[[6]], [[9, 7]]]);
  made = calls(records, [0, 0, 2, 2]);
  assert.deepEqual([made("setLineDash"), made("lineDashOffset")], [[[[8, 6]], [[]]], [[2]]]);
  assert.deepEqual([made("moveTo").at(-1), made("lineTo")], [[180, 168], [[198, 160], [198, 160], [180, 152]]]);
  // Lengths of dashes are units, whichever way the line runs. In one piece or two, the ink is the same.
  const rule = (from, to, phase) =>
    [...[from, 20, from + (to - from) / 3, 20, to - (to - from) / 3, 20, to, 20, 4, 4, 6, 4, phase].map(bits), blue, 0, 0];
  const ink = records => {
    const made = calls(records, [0, 0, 2, 1]), on = new Set();
    assert.equal(made("setLineDash").length, 0);
    const from = made("moveTo"), to = made("lineTo");
    assert.equal(from.length, to.length);
    from.forEach(([x], i) => { for (let at = Math.round(x); at < Math.round(to[i][0]); ++at) on.add(at); });
    return [...on].sort((a, b) => a - b);
  };
  const whole = ink([rule(0, 40, 0)]);
  assert.deepEqual(whole, Array.from({ length: 80 }, (_, x) => x).filter(x => x % 20 < 12));
  assert.deepEqual(ink([rule(0, 15, 0), rule(15, 40, 5)]), whole);
  // Of a very long line only the dashes in view are gone through, and they are the same ones.
  const seen = ink([rule(-1e7, 1e7, 0)]).filter(x => x >= 0 && x < 200);
  assert.deepEqual(seen, Array.from({ length: 200 }, (_, x) => x).filter(x => x % 20 < 12));
  assert(calls([rule(-1e7, 1e7, 0)], [0, 0, 2, 1])("lineTo").length < 20);
  assert.equal(calls([rule(-1e7, 1e7, 0)], [0, 500, 2, 1])("lineTo").length, 0);
  // Dashes shorter than a pixel are a paler line.
  made = calls(records, [0, 0, 0.125, 0.125]);
  assert.deepEqual([made("setLineDash").length, made("globalAlpha")[0]], [1, [4 / 7]]);
}

function testAccessibility() {
  const label = "编🚀";
  const value = "a\u0000好𝄞";
  const stringPool = 32 + 4 * 72;
  const { bytes, u16, u32, f32 } = packet(stringPool + 2 * (label.length + value.length), "NBAX");
  u16(4,7);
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
  node(2, { role: 7, flags: 0x21, rowIndex: 790, rowCount: 100000, total: value.length });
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
  for (const version of [0,1,2,3,4,5,6,8]) {
    assert.throws(() => decodeAx(axSnapshot({version})), RangeError);
    assert.throws(() => decodeAx(axSnapshot(),version), RangeError);
  }
  assert.deepEqual(decodeAx(axSnapshot({nodes:[]})).nodes,[]);
}

function testAccessibilityV3RoleFlags() {
  const decodeNode = (role, flags, version = 7) =>
    decodeAx(axSnapshot({ version, nodes: [{ role, flags }] }), version).nodes[0];
  const invalidNode = /invalid NBAX node/;
  const invalidFlags = /invalid NBAX geometry or flags/;
  assert.throws(() => decodeNode(0, 0), invalidNode);
  assert.throws(() => decodeNode(46,0),invalidNode);
  const flagsByRole = [
    [0x800, [3,4,11,13,14,18]],
    [0x40, [11, 13, 14]],
    [0x80, [16, 20]],
    [0x100, [18]],
    [0x200, [11, 12, 13, 14, 16, 18]],
    [0x400, [20]],
    [0x40000, [3]],
  ];
  for (let role = 1; role <= 20; role++) {
    assert.equal(decodeNode(role, 0x3f).role, role);

    for (const [bit, allowed] of flagsByRole) {
      for (const enabled of [0, 1]) {
        const flags = bit | enabled;
        const message = `v3 role ${role}, flags 0x${flags.toString(16)}`;
        if (allowed.includes(role) && (enabled || (bit !== 0x200 && bit !== 0x400))) {
          assert.equal(decodeNode(role, flags).flags, flags, message);
        } else {
          assert.throws(() => decodeNode(role, flags), invalidFlags, message);
        }
      }
    }
  }
}

function testAccessibilityTabAndComboRelations(version) {
  const decodeNodes = nodes => decodeAx(axSnapshot({ version, nodes }), version).nodes;
  for (const [role, ownerRole, ownerFlag, otherRole, otherFlag] of [
    [17, 16, 0x80, 18, 0x100],
    [19, 18, 0x100, 16, 0x80],
  ]) {
    const owner = { role: ownerRole, flags: 1 | ownerFlag, rowIndex: 3, rowCount: 5 };
    const child = { role, flags: 1 };
    const coords = ({ rowIndex, relation }) => [rowIndex, relation];
    assert.deepEqual(decodeNodes([owner, { ...child, rowIndex: 0 }]).map(coords),
      [[3, -1], [-1, 0]]);
    assert.deepEqual(decodeNodes([child]).map(coords), [[-1, -1]]);
    for (const [nodes, reason] of [
      [[{ ...child, rowIndex: 0 }], "self"],
      [[{ ...child, rowIndex: 1 }, owner], "later owner"],
      [[owner, { ...child, rowIndex: 2 }], "out of bounds"],
      [[owner, { ...child, rowIndex: -2 }], "negative index"],
      [[{ role: otherRole, flags: 1 | otherFlag }, { ...child, rowIndex: 0 }], "wrong owner role"],
      [[{ ...owner, flags: 1 }, { ...child, rowIndex: 0 }], "missing owner flag"],
    ]) {
      assert.throws(() => decodeNodes(nodes), { message: "invalid NBAX relation" }, `role ${role}: ${reason}`);
    }
  }
}

function testAccessibilityV4VersionsAndFlags() {
  const decodeNode = (role, flags, { version = 7, focused } = {}) =>
    decodeAx(axSnapshot({ version, focused, nodes: [{ role, flags }] }), version).nodes[0];
  const invalidNode = /invalid NBAX node/;
  const invalidFlags = /invalid NBAX geometry or flags/;
  for (const role of [0, 46]) assert.throws(() => decodeNode(role, 0), invalidNode);
  assert.equal(decodeNode(20, 0x485).flags, 0x485);
  assert.throws(() => decodeNode(20, 0x801), invalidFlags);
  for (const role of [21, 22, 23]) {
    for (const enabled of [0, 1]) {
      assert.equal(decodeNode(role, enabled).flags, enabled);
      for (const bits of [2, 4, 8, 0x10, 0x20, 0x30, 0x40, 0x80, 0x100, 0x200, 0x400, 0x800]) {
        const flags = enabled | bits;
        assert.throws(() => decodeNode(role, flags), invalidFlags, `role ${role}, flags 0x${flags.toString(16)}`);
      }
    }
    assert.throws(() => decodeNode(role, 1, { focused: 0 }), invalidFlags);
  }
}

function testAccessibilityV4TooltipRelations() {
  const decodeNodes = nodes => decodeAx(axSnapshot({ version: 7, nodes }), 7).nodes;
  const tooltip = { role: 21, flags: 1, label: "詳細 🛈" };
  const status = { role: 22, flags: 1, label: "Ready" };
  const coords = ({ rowIndex, relation }) => [rowIndex, relation];
  assert.deepEqual(coords(decodeNodes([tooltip])[0]), [-1, -1]);
  for (let role = 1; role <= 20; role++) {
    const nodes = decodeNodes([{ role, flags: 0 }, { ...tooltip, rowIndex: 0 }]);
    assert.deepEqual(coords(nodes[1]), [-1, 0], `tooltip owner role ${role}`);
  }
  const owner = { role: 20, flags: 0x485 };
  const linked = { ...tooltip, rowIndex: 0 };
  const nodes = decodeNodes([owner, linked, { ...linked, label: "" }, status, { ...status, label: "" }]);
  assert.deepEqual(nodes.slice(1).map(({ role, rowIndex, relation, label }) => [role, rowIndex, relation, label]), [
    [21, -1, 0, tooltip.label], [21, -1, 0, ""], [22, -1, -1, status.label], [22, -1, -1, ""],
  ]);

  for (const [invalid, reason] of [
    [[owner, { ...tooltip, rowIndex: 1 }], "self"],
    [[{ ...tooltip, rowIndex: 1 }, owner], "later owner"],
    [[owner, { ...tooltip, rowIndex: 2 }], "out of bounds"],
    [[owner, { ...tooltip, rowIndex: -2 }], "negative index"],
    ...[21, 22, 23].map(role => [[{ role, flags: 1 }, linked], `owner role ${role}`]),
  ]) {
    assert.throws(() => decodeNodes(invalid), { message: "invalid NBAX relation" }, reason);
  }
}

// Role, allowed flags, least and greatest row_index: the table scripts/check_wire_abi_parity.py
// holds against the C and MoonBit validators.
const v6Rules = [
  [25, 0x1c237, -1, -1], [26, 0x277, -1, -1], [27, 0x337, -1, -1], [28, 0x223b, 0, 10000],
  [29, 0x031, -1, 10000], [30, 0x001, -1, -1], [31, 0x001, -1, -1], [32, 0x001, -1, -1],
  [33, 0x001, -1, -1], [34, 0x001, 1, 0x7fffffff], [35, 0x233, -1, -1], [36, 0x17b7, 1, 0x7fffffff],
];

function testAccessibilityV6Rules() {
  const accepts = (node, version = 7) => {
    try {
      decodeAx(axSnapshot({ version, nodes: [{ value: node.flags & 0x10 && !(node.flags & 0x20) ? "v" : "", ...node }] }), version);
      return true;
    } catch (error) {
      assert.match(error.message, /^invalid NBAX (node|geometry or flags)$/);
      return false;
    }
  };
  for (const [role, mask, least, greatest] of v6Rules) {
    for (let flags = 0; flags < 0x8000; flags++) {
      const valid = !(flags & ~mask) && (!(flags & 0x2608) || Boolean(flags & 1)) &&
        (role !== 36 || !(flags & 0x100) || Boolean(flags & 0x1000));
      assert.equal(accepts({ role, flags, rowIndex: greatest }), valid, `role ${role}, flags 0x${flags.toString(16)}`);
    }
    for (const rowIndex of [-0x80000000, -2, -1, 0, 1, 2, 9999, 10000, 10001, 0x7fffffff]) {
      assert.equal(accepts({ role, flags: 1, rowIndex }), rowIndex >= least && rowIndex <= greatest,
        `role ${role}, row_index ${rowIndex}`);
    }

    // Only a slider reads row_count as its small step and its large one.
    for (const [rowCount, valid] of [[0, true], [10000 | 10000 << 16, true], [10001, false], [10001 << 16, false], [-1, false]]) {
      assert.equal(accepts({ role, flags: 1, rowIndex: greatest, rowCount }), valid || role !== 28,
        `role ${role}, row_count ${rowCount}`);
    }
  }
  // Roles 1..24 keep their v5 rules, so EXPANDABLE and STEPPABLE stay illegal on them.
  for (let role = 1; role <= 24; role++) {
    for (const bit of [0, 2, 8, 0x40, 0x80, 0x100, 0x200, 0x400, 0x800, 0x1000, 0x2000]) {
      const node = { role, flags: 1 | bit };

      if (bit >= 0x1000) assert.equal(accepts(node), false);
    }
  }
  const tooltip = { role: 21, flags: 1, rowIndex: 0 };
  for (const [role, , , rowIndex] of v6Rules) {
    const { nodes } = decodeAx(axSnapshot({ version: 7, nodes: [{ role, flags: 1, rowIndex }, tooltip] }), 7);
    assert.equal(nodes[1].relation, 0);
  }
  assert.throws(() => decodeAx(axSnapshot({ version: 7, nodes: [{ role: 24, flags: 1 }, tooltip] }), 7),
    { message: "invalid NBAX relation" });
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

function inputDocument(hasEditContext) {
  const createElement = tag => {
    assert.equal(tag, "textarea");
    return Object.assign(new InputTarget(), { ownerDocument: document });
  };
  const body = { appendChild() {} };
  const document = Object.assign(new EventTarget(), {
    body,
    createElement,
    defaultView: Object.assign(new EventTarget(), {
      EditContext: hasEditContext ? TestEditContext : undefined,
      DOMRect: class {
        constructor(x, y, width, height) { Object.assign(this, { x, y, width, height }); }
      },
      navigator: { platform: "MacIntel", userAgent: "Macintosh" },
    }),
  });
  return document;
}

function inputFixture({ hasEditContext = true, forceTextarea = false, tier, takesClip } = {}) {
  const events = [];
  const push = (name, ...args) => {
    events.push([name.replace(/^nb_wb_push_/, ""), ...args]);
    return tier;
  };
  const document = inputDocument(hasEditContext);
  const canvas = Object.assign(new InputTarget(), { ownerDocument: document, parentNode: document.body });
  const input = createInput(canvas, push, { forceTextarea, takesClip });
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

function testMouseLeave() {
  const { canvas, events, input } = inputFixture();
  const mouse = (type, clientX = 55) => dispatch(canvas, type, {
    pointerType: "mouse", pointerId: 7, button: 0, clientX, clientY: 60,
  });
  const leave = ["pointer", -1, -1, 1, 0, 0, 0];
  mouse("pointermove");
  mouse("pointerleave");
  mouse("pointerleave");
  assert.deepEqual(events.splice(0), [["pointer", 25, 20, 1, 0, 0, 0], leave]);

  // Capture can postpone the DOM leave until after Up, or deliver it mid-drag.
  for (const early of [true, false]) {
    mouse("pointerdown");
    const seq = events[0][6];
    assert.ok(seq > 0);
    if (early) mouse("pointerleave");
    mouse("pointermove", 240);
    mouse("pointerup", 240);
    mouse("pointerleave");
    assert.deepEqual(events.splice(0), [
      ["pointer", 25, 20, 0, 0, 0, seq],
      ["pointer", 210, 20, 1, 0, 0, seq],
      ["pointer", 210, 20, 2, 0, 0, seq],
      leave,
    ]);
  }
  mouse("pointerdown");
  mouse("pointerleave");
  mouse("pointerenter");
  mouse("pointerup");
  assert.deepEqual(events.map(e => e[3]), [0, 2]);
  input.dispose();
}

function testWindowFocus() {
  const document = inputDocument(false);
  const view = document.defaultView;
  const events = [];
  function mount(id) {
    const canvas = Object.assign(new InputTarget(), { ownerDocument: document });
    const button = new InputTarget();
    const mirror = { contains: el => el === button };
    const input = createInput(canvas, (name, ...args) => {
      events.push([id, name.replace(/^nb_wb_push_/, ""), ...args]);
    }, { mirror, forceTextarea: true });
    return { canvas, button, input };
  }
  // Node's EventTarget lacks bubbling. Preserve the originating element on document events.
  function transfer(next) {
    const prev = document.activeElement;
    document.activeElement = next;
    for (const [type, target, relatedTarget] of [["focusout", prev, next], ["focusin", next, prev]]) {
      if (!target) continue;
      const event = Object.assign(new Event(type), { relatedTarget });
      document.dispatchEvent(Object.defineProperty(event, "target", { value: target }));
    }
  }
  const a = mount("a"), b = mount("b");
  transfer(a.canvas);
  transfer(a.input.textarea);
  transfer(a.button);
  transfer(a.canvas);
  assert.deepEqual(events.splice(0), [["a", "window_focus", 1]]);
  transfer(b.button);
  transfer(b.input.textarea);
  transfer(b.canvas);
  assert.deepEqual(events.splice(0), [["a", "window_focus", 0], ["b", "window_focus", 1]]);

  const hover = () => dispatch(b.canvas, "pointermove", { pointerType: "mouse", clientX: 35, clientY: 46 });
  const visibility = hidden => {
    document.hidden = hidden;
    dispatch(document, "visibilitychange");
  };
  hover();
  visibility(true);
  dispatch(view, "blur");
  visibility(false);
  assert.deepEqual(events.splice(0), [
    ["b", "pointer", 5, 6, 1, 0, 0, 0],
    ["b", "pointer", -1, -1, 1, 0, 0, 0],
    ["b", "window_focus", 0],
  ]);
  dispatch(view, "focus");
  hover();
  dispatch(view, "blur");
  dispatch(view, "focus");
  transfer(null);
  assert.deepEqual(events.splice(0), [
    ["b", "window_focus", 1],
    ["b", "pointer", 5, 6, 1, 0, 0, 0],
    ["b", "pointer", -1, -1, 1, 0, 0, 0],
    ["b", "window_focus", 0], ["b", "window_focus", 1], ["b", "window_focus", 0],
  ]);
  // The second tap after Done must focus the keyboard inside the trusted gesture.
  let tapping = false, settled = false;
  a.input.setFocusSync(() => {
    if (document.activeElement === a.canvas) {
      a.input.imports.sync_ime_model(1, 1, 0, "", 0, 0);
      settled = tapping && document.activeElement === a.input.textarea;
    }
    return 0;
  });
  a.canvas.focus = () => transfer(a.canvas);
  touch(a.canvas, "pointerdown", 35, 46);
  tapping = true;
  touch(a.canvas, "pointerup", 35, 46);
  tapping = false;
  assert.ok(settled);
  events.length = 0;
  a.input.dispose();
  b.input.dispose();
  transfer(a.canvas);
  assert.deepEqual(events, []);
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
    input.captureZoom();
    assert.equal(dispatch(canvas, "wheel", { ...wheel, deltaMode: 0, ctrlKey: true }), false);
    assert.deepEqual(events.splice(0).map(event => event.slice(0, 5)), [["scroll", 20, 40, 0.5, -1.25]]);
    input.captureZoom(false);
    assert.equal(dispatch(canvas, "wheel", { ...wheel, deltaMode: 0, ctrlKey: true }), true);

    for (const enabled of [false, true]) {
      input.captureZoom(enabled);
      for (const [phase, scale] of [["start", 1], ["change", 2], ["change", NaN], ["change", 3], ["end", 3]]) {
        assert.equal(dispatch(canvas, "gesture" + phase, { ...wheel, scale }), !enabled);
      }
      assert.deepEqual(events.splice(0), enabled ? [2, 1.5].map(factor =>
        ["scroll", 20, 40, 0, -100 * Math.log(factor), 1, 0, 0, 2]) : []);
    }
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

      dispatch(document, "paste", {
        clipboardData: { getData: mime => mime === "text/plain" ? "贴📋" : "" },
      });
      assert.deepEqual(events.filter(([name]) => name === "paste"), [["paste", "贴📋"]]);

      dispatch(focusTarget, "keydown", { code: "ArrowLeft", key: "ArrowLeft", ctrlKey: true });
      assert.deepEqual(events.at(-1).slice(0, 5), ["key", 123, 2, 0, 0]);
      dispatch(focusTarget, "keydown", { code: "KeyN", key: "N", ctrlKey: true });
      assert.deepEqual(events.at(-1), ["key", 45, 2, 0, 0, "n", ""]);
      dispatch(focusTarget, "keydown", {code:"KeyZ", key:"y", ctrlKey:true});
      assert.deepEqual(events.at(-1), ["key", 6, 2, 0, 0, "y", ""]);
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
  textNode = null;

  // The document sees who has the focus. The mirror's own `focusin` is up to a test.
  focus() {
    super.focus();
    const event = new Event("focusin");
    Object.defineProperty(event, "target", { value: this });
    this.ownerDocument.dispatchEvent(event);
  }

  contains(node) { return node === this || this.children.some(child => child.contains(node)); }

  get textContent() {
    return (this.textNode?.data ?? "") + this.children.map(child => child.textContent).join("");
  }

  get id() { return this.getAttribute("id") ?? ""; }
  set id(value) { this.setAttribute("id", value); }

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

  get firstChild() { return this.textNode; }
  appendChild(child) { this.textNode = child; return child; }
  replaceChildren(text) { this.textNode = text; }
  closest(selector) {
    assert.equal(selector, "[data-nb-id]");
    return this.dataset.nbId ? this : null;
  }
  setAttribute(name, value) { this.attributes.set(name, String(value)); }
  getAttribute(name) { return this.attributes.get(name) ?? null; }
  removeAttribute(name) { this.attributes.delete(name); }
}

function axSnapshot({
  version = 7, revision = 1, nodes = [{ role: 2, flags: 5 }], focused = nodes.findIndex(({ flags }) => flags & 2),
} = {}) {
  let ext = 32 + nodes.length * 72;
  const pool = ext + nodes.reduce((n,r) => n + (r.extra?.length ?? (r.role === 36 ? 8 : 0)), 0);
  const stringBytes = nodes.reduce((length, { label = "", value = "" }) => length + (label + value).length * 2, 0);
  const { bytes, u16, u32 } = packet(pool + stringBytes, "NBAX");
  u16(4, version);
  u16(6, 32);
  u32(12, focused);
  u32(16, nodes.length);
  u32(20, pool);
  u32(24, bytes.length);
  u32(28, revision);
  let stringOffset = pool;
  const string = text => {
    for (let i = 0; i < text.length; i++, stringOffset += 2) u16(stringOffset, text.charCodeAt(i));
  };
  // `value` is an inline value; its node sets the mode bit 0x10 itself.
  nodes.forEach(({ role, flags, parent = -1, lo, hi = 0, rowIndex = [7,9,16,20,43,44].includes(role) ? 0 : -1, rowCount = 0, label = "", value = "" }, index) => {
    const extra = nodes[index].extra ?? new Uint8Array(role === 36 ? 8 : 0);
    bytes.set(extra,ext);
    ext += extra.length;
    const offset = 32 + index * 72;
    u32(offset, lo ?? index + 1);
    u32(offset + 4, hi);
    u32(offset + 8, parent);
    u32(offset + 12, role);
    u32(offset + 32, stringOffset - pool);
    u32(offset + 36, label.length);
    string(label);
    if (value) u32(offset + 40, stringOffset - pool);
    u32(offset + 44, value.length);
    string(value);
    u32(offset + 56, flags);
    u32(offset + 60, rowIndex);
    u32(offset + 64, rowCount);
    u32(offset + 68, (flags & 0x20) ? 1 : value.length);
  });
  return bytes;
}

function publishAx(host, bytes) {
  host.publish_ax_snapshot(packBytesU16(bytes), bytes.length);
}

const webProtocols = [1, 1, 1, 1, 7, 1];
const nbaxCaps = 65536;

async function withWebHostFixture(test, {
  initResult = 0, protocolVersions = webProtocols, initialAx = axSnapshot(), debugStats = {},
  clipboard = {}, hasFinishCopy = false, needsFrame = true, hasInputSettled = true, inputSync,
} = {}) {
  const canvas = Object.assign(new HostTarget(), { tabIndex: -1, getContext: () => ({}) });
  Object.assign(canvas.style, { touchAction: "pan-y", cursor: "crosshair" });
  const mirror = new AxTarget();
  const fonts = new HostTarget(), faces = [];
  fonts[Symbol.iterator] = () => faces.values();
  const { promise: fontReady, resolve: finishFonts } = Promise.withResolvers();
  fonts.ready = fontReady;

  const view = new HostTarget(), frames = new Map(), cancelled = [], observers = [], queries = [];
  let nextFrame = 0, nextTimer = 0;
  const clock = { now: 0, timers: new Map() };
  Object.assign(view, {
    performance: { now: () => clock.now },
    setTimeout(callback, ms) {
      clock.timers.set(++nextTimer, { callback, at: clock.now + ms });
      return nextTimer;
    },
    clearTimeout: id => clock.timers.delete(id),
    devicePixelRatio: 2,
    EditContext: TestEditContext,
    DOMRect: class {
      constructor(x, y, width, height) { Object.assign(this, { x, y, width, height }); }
    },
    navigator: { platform: "MacIntel", userAgent: "Macintosh", clipboard },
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
  const document = Object.assign(new HostTarget(), {
    defaultView: view,
    fonts,
    createElement(tag) {
      if (tag === "canvas") return { getContext: () => ({}) };
      assert.equal(tag, "div");
      return Object.assign(new AxTarget(), { ownerDocument: this });
    },
    createTextNode(data) {
      return {
        writes: 0,
        get data() { return data; },
        set data(value) { data = value; this.writes++; },
      };
    },
  });
  canvas.ownerDocument = document;
  mirror.ownerDocument = document;

  const sessions = [], handles = [], setFontFamilyCalls = [];
  const { compile, instantiate } = WebAssembly;
  const previousDocument = Object.getOwnPropertyDescriptor(globalThis, "document");
  globalThis.document = document;
  // Keep the module opaque. WebKit can throw when reflecting WasmGC export descriptors.
  WebAssembly.compile = async () => ({});
  WebAssembly.instantiate = async (_module, { host }) => {
    const calls = [];
    const record = name => (...args) => { calls.push([name, ...args]); };
    const session = { host, calls, initCaps: [], settled: 1 };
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
        nb_wb_needs_frame: () => Number(needsFrame),
        nb_wb_step(now) { calls.push(["step", now]); return 0; },
        ...(hasInputSettled ? { nb_wb_input_settled: () => session.settled } : {}),
        nb_wb_dispose: record("dispose"),
        nb_wb_push_ax_action: record("ax_action"),
        nb_wb_push_key: record("key"),
        nb_wb_push_paste: record("paste"),
        nb_wb_push_ime_marked: record("ime_marked"),
        nb_wb_push_ime_commit: record("ime_commit"),
        nb_wb_font_ready: record("font_ready"),
        ...(hasFinishCopy ? { nb_wb_finish_copy: record("finish_copy") } : {}),
        ...(inputSync ? { nb_wb_sync_input: inputSync } : {}),
        nb_wb_debug_stat: kind => debugStats[kind] ?? 0,
      },
    };
  };
  async function start(dispose) {
    const handle = await startApp(canvas, mirror, "workbench.wasm", {
      debugGlobal: "__testHost",
      pastePng,
      setup({ shaper }) {
        const { setFontFamily } = shaper;
        shaper.setFontFamily = (...args) => {
          setFontFamilyCalls.push(args);
          setFontFamily(...args);
        };
        return { dispose };
      },
    });
    handles.push(handle);
    return handle;
  }
  try {
    await test({
      start, sessions, canvas, document, mirror, view, clock, frames, cancelled, observers, queries,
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
  assert.equal(canvas.ownerDocument.listenerCount("paste"), 0);
  assert.equal(canvas.listenerCount("contextlost"), 0);
  assert.equal(canvas.listenerCount("contextrestored"), 0);
  assert.equal(view.listenerCount("resize"), 0);
  assert.equal(view.listenerCount("scroll"), 0);
}

function assertMirrorDisposed(mirror) {
  assert.equal(mirror.firstElementChild, null);
  for (const type of ["click", "focusin", "input", "keydown"]) assert.equal(mirror.listenerCount(type), 0);
}

function clickAx(mirror, button) {
  const click = new Event("click");
  Object.defineProperty(click, "target", { value: button });
  mirror.dispatchEvent(click);
}

function dispatchAx(mirror, target, type, fields = {}) {
  const event = new Event(type, { cancelable: true });
  Object.assign(event, fields);
  // It comes to the node first, and then past the mirror.
  target.dispatchEvent(event);
  Object.defineProperty(event, "target", { value: target });
  mirror.dispatchEvent(event);
  return event;
}

// What the mirror needs of an input, without a field that has the focus.
const mirrorInput = keyDown => ({ push: assert.fail, keyDown, holds: () => false, bindMirror() {}, mirrorChanged() {} });

async function testMirrorKeyboardActivation() {
  const nodes = [
    { role: 2, flags: 5 }, { role: 11, flags: 5 }, { role: 13, flags: 5 },
    { role: 14, flags: 5 }, { role: 2, flags: 4 }, { role: 2, flags: 1 },
  ];
  await withWebHostFixture(async ({ start, sessions, mirror }) => {
    await start();
    const [{ calls }] = sessions;
    const press = (index, key, fields = {}) =>
      dispatchAx(mirror, mirror.children[index], "keydown", { key, ...fields }).defaultPrevented;
    for (const [index, key] of [[0, "Enter"], [0, " "], [1, " "], [2, " "], [3, " "]]) {
      assert(press(index, key));
      assert(press(index, key, { repeat: true }));
      assert.deepEqual(calls.splice(0), [["ax_action", 1, 1, index + 1, 0, ""]]);
    }
    for (const fields of [{ isComposing: true }, { keyCode: 229 }]) {
      assert.equal(press(0, "Enter", fields), false);
    }
    for (const [index, key] of [[0, "Tab"], [4, "Enter"], [5, " "], [5, "ArrowDown"]]) {
      assert.equal(press(index, key), false);
    }
    assert.deepEqual(calls, []);
    // Enter does not press a check box, and a chord is no activation. None of these controls has
    // the runtime's focus, so nothing else hears the key either.
    assert.equal(press(1, "Enter"), false);
    assert.equal(press(0, "Enter", { ctrlKey: true }), false);
    assert.deepEqual(calls, []);
  }, { initialAx: axSnapshot({ nodes }) });
}

async function testMirrorKeysMatchCanvas() {
  const nodes = [
    ...[16, 11, 13, 14, 25, 26, 27, 36].map(role => ({ role, flags: 0x205, rowIndex: role === 36 ? 1 : role === 16 ? 0 : -1 })),
    { role: 16, flags: 0x285 },
    ...[12, 28, 35].map(role => ({ role, flags: 0x201, rowIndex: role === 28 ? 0 : -1 })),
  ];
  // Legacy roles have no FOCUSABLE bit: a published focus says they hold it.
  const focusedNodes = [6, 8, 2].map(role => ({ role, flags: role === 2 ? 7 : 3 }));
  const keys = ["ArrowUp", "ArrowDown", "ArrowLeft", "ArrowRight", "Home", "End", "PageUp", "PageDown",
    "Escape", "Enter", "Space"].map(code => ({ code, key: code === "Space" ? " " : code }));
  keys.push({ code: "KeyJ", key: "j" }, { code: "KeyK", key: "k", metaKey: true }, { code: "ArrowDown", key: "ArrowDown", altKey: true },
    // Reload and history: the browser's, unless the app binds them.
    { code: "F5", key: "F5" }, { code: "ArrowLeft", key: "ArrowLeft", altKey: true }, { code: "Backspace", key: "Backspace" });
  await withWebHostFixture(async ({ start, sessions, canvas, mirror }) => {
    const handle = await start();
    const [{ calls }] = sessions;
    let tier;
    handle.exports.nb_wb_push_key = (...args) => {
      calls.push(["key", ...args]);
      return tier;
    };
    // Every key of a mirrored node is the canvas's key for the node `owner` names, and the browser
    // acts on it only when nothing took it.
    const check = (element, { role }, owner, skip = []) => {
      for (const fields of keys) for (const repeat of [false, true]) {
        if (skip.includes(fields.key)) continue;
        for (tier of [3, 5, 7, 8, 9]) {
          const event = { ...fields, repeat };
          const prevented = dispatchAx(mirror, element, "keydown", event).defaultPrevented;
          const sent = calls.splice(0), what = `role ${role}: ${fields.key}, tier ${tier}`;
          assert.equal(prevented, !dispatch(canvas, "keydown", event), what);
          if (fields.key !== "j") assert.equal(prevented, tier !== 7, what);
          assert.deepEqual(sent, calls.splice(0).map(call => [...call, owner, 0]), what);
          assert.equal(sent.length, 1, what);
        }
      }
      assert.equal(dispatchAx(mirror, element, "keydown", { code: "Tab", key: "Tab" }).defaultPrevented, false);
      assert.deepEqual(calls, [], "the browser keeps Tab");
    };
    for (const [index, node] of nodes.entries()) check(mirror.children[index], node, index + 1);
    let revision = 1;
    const publish = nodes => publishAx(sessions[0].host, axSnapshot({ revision: ++revision, nodes }));
    for (const node of focusedNodes) {
      publish([node]);
      check(mirror.children[0], node, 1, node.role === 2 ? ["Enter", " "] : []);
    }

    // A row, item or option holds no focus itself. Enter and Space press it by name, and its
    // other keys are for the control it belongs to, while that has the runtime's focus.
    const owned = [
      [{ role: 6, flags: 1 }, { role: 7, flags: 5, parent: 0 }],
      [{ role: 8, flags: 1 }, { role: 9, flags: 5, parent: 0 }],
      [{ role: 35, flags: 0x201 }, { role: 1, flags: 1, parent: 0 }, { role: 36, flags: 5, parent: 1, rowIndex: 1 }],
      [{ role: 18, flags: 0x305 }, { role: 19, flags: 1, rowIndex: 0 }, { role: 20, flags: 5, parent: 1 }],
      [{ role: 1, flags: 1 }, { role: 2, flags: 5, parent: 0 }],
    ];
    for (const [owner, ...rest] of owned) for (const holds of [false, true]) {
      if (holds && owner.role === 1) continue;
      const nodes = [{ ...owner, flags: owner.flags | (holds ? 2 : 0) }, ...rest, { role: 3, flags: holds ? 9 : 11 }];
      publish(nodes);
      const index = nodes.length - 2, node = nodes[index];
      let element = mirror.children[0];
      if (owner.role === 18) element = mirror.children[1];
      while (element.children[0]) element = element.children[0];
      for (const key of ["Enter", " "]) for (const repeat of [false, true]) {
        assert(dispatchAx(mirror, element, "keydown", { key, repeat }).defaultPrevented);
        assert.deepEqual(calls.splice(0), repeat ? [] : [["ax_action", 1, revision, index + 1, 0, ""]]);
      }
      if (holds) {
        check(element, node, 1, ["Enter", " "]);
        continue;
      }
      for (const fields of keys) {
        if (fields.key === "Enter" || fields.key === " ") continue;
        assert.equal(dispatchAx(mirror, element, "keydown", fields).defaultPrevented, false, fields.key);
        assert.deepEqual(calls, [], `role ${node.role}: ${fields.key} must not reach the focused text field`);
      }
    }
    // In a dialog the runtime moves the focus itself, so Enter and Space go to it for the control
    // they were pressed on. An option there is still pressed by name.
    publish([{ role: 23, flags: 1 }, { role: 2, flags: 5, parent: 0 }, { role: 3, flags: 11, parent: 0 },
      { role: 19, flags: 1, parent: 0 }, { role: 20, flags: 5, parent: 3 }]);
    const [button, , list] = mirror.children[0].children;
    tier = 7;
    for (const key of ["Enter", " "]) {
      assert.equal(dispatchAx(mirror, button, "keydown", { key }).defaultPrevented, false);
      const [[name, , , , , text, , lo, hi]] = calls.splice(0);
      assert.deepEqual([name, text, lo, hi], ["key", key === " " ? key : "", 2, 0]);
      assert(dispatchAx(mirror, list.children[0], "keydown", { key }).defaultPrevented);
      assert.deepEqual(calls.splice(0), [["ax_action", 1, revision, 5, 0, ""]]);
    }
  }, { initialAx: axSnapshot({ nodes }) });
}

// A field edited through the canvas: the browser may not edit its own copy with a key the runtime
// had no use for, and gets only the keys that edit nothing.
function testUnhandledKeysInAField() {
  for (const forceTextarea of [false, true]) {
    const { canvas, events, input } = inputFixture({ forceTextarea, tier: 7 });
    try {
      input.imports.sync_ime_model(1, 1, 0, "Grace", 5, 0, -1, 0);
      const target = forceTextarea ? input.textarea : canvas;
      // What a browser does with a key left to it.
      const edits = { Backspace: "deleteContentBackward", Delete: "deleteContentForward", Enter: "insertLineBreak" };
      const press = code => {
        const left = dispatch(target, "keydown", { code, key: code });
        if (left && forceTextarea && edits[code]) dispatch(target, "beforeinput", { inputType: edits[code] });
        if (left && !forceTextarea && code === "Backspace") {
          dispatch(input.editContext, "textupdate", { updateRangeStart: 4, updateRangeEnd: 5, text: "" });
        }
        return left;
      };
      for (const [code, left] of [["Backspace", false], ["Delete", false], ["Enter", false], ["ArrowUp", false],
        ["F5", true]]) {
        assert.equal(press(code), left, code);
        assert.deepEqual(events.splice(0).map(([name, vk]) => [name, vk]), [["key", keyCode(code)]], code);
      }
      // The same key for a mirrored node is not the field's: its browser default touches no text here.
      const event = Object.assign(new Event("keydown", { cancelable: true }), { code: "Backspace", key: "Backspace" });
      input.keyDown(event, { lo: 9, hi: 1 });
      assert.equal(event.defaultPrevented, false);
      assert.deepEqual(events.splice(0), [["key", 51, 0, 0, 0, "", "", 9, 1]]);
    } finally {
      input.dispose();
    }
  }
}

async function testMirrorTextKeys() {
  const nodes = [{ role: 3, flags: 9 }, { role: 4, flags: 9 }];
  const keys = ["Escape", "ArrowUp", "PageDown", "Enter", "a", " ", "ArrowLeft", "Home", "Backspace", "Delete"];
  await withWebHostFixture(async ({ start, sessions, mirror, document }) => {
    await start();
    const [{ host, calls }] = sessions;
    const [field, area] = mirror.children;
    const press = (target, key, fields = {}) => dispatchAx(mirror, target, "keydown", { key, ...fields }).defaultPrevented;
    // Until the runtime's focus is on a text, its keys name it, and the browser composes nothing in it.
    for (const [index, target] of [field, area].entries()) {
      for (const key of keys) {
        press(target, key);
        const [[name, , , , , , , ...id], ...more] = calls.splice(0);
        assert.deepEqual([name, id, more], ["key", [index + 1, 0], []], key);
      }
      assert.equal(press(target, "Tab"), false);
      for (const fields of [{ isComposing: true }, { keyCode: 229 }]) assert.equal(press(target, "Enter", fields), false);
      assert.deepEqual(calls, []);
    }
    // Then they are the runtime's, all of them and once.
    field.focus();
    calls.splice(0);
    host.sync_ime_model(1, 1, 0, "", 0, 0, 1, 0);
    assert.equal(document.activeElement, field);
    assert.equal(field.editContext?.text, "");
    for (const key of [...keys, "Tab"]) {
      press(field, key);
      const [[name, , , , , , , ...id], ...more] = calls.splice(0);
      assert.deepEqual([name, id, more], ["key", [], []], key);
    }
    assert(press(field, "Tab"), "the runtime moves the focus");
  }, { initialAx: axSnapshot({ nodes }) });
}

// The node of the field with the focus takes the text, whichever way the browser hands it over.
function testMirroredField() {
  for (const forceTextarea of [false, true]) {
    const { canvas, document, events, input } = inputFixture({ forceTextarea, tier: 7 });
    const make = () => Object.assign(new AxTarget(), { ownerDocument: document, textNode: { data: "" } });
    const nodes = [make(), make()], set = [];
    for (const el of nodes) el.style.cssText = "width:80px";
    input.bindMirror({
      find: lo => nodes[lo - 1] ?? null, owns: el => nodes.includes(el), setValue: (lo, hi, text) => set.push([lo, hi, text]),
    });
    const text = el => forceTextarea ? el.value : el.textNode.data;
    try {
      canvas.focus();
      input.imports.sync_ime_model(1, 1, 0, "Ada", 1, 2, 1, 0);
      const [first, second] = nodes;
      assert.equal(document.activeElement, first);
      assert.deepEqual([input.holds(first), input.holds(second), text(first)], [true, false, "Ada"]);
      const key = Object.assign(new Event("keydown", { cancelable: true }), { code: "KeyO", key: "o" });
      first.dispatchEvent(key);
      input.keyDown(key);
      assert.deepEqual(events.splice(0).map(([name]) => name), ["key"], "a key that comes by twice is sent once");
      if (forceTextarea) {
        // The browser's edit of its copy: over the selection, and one elsewhere in the text.
        first.value = "Ao";
        dispatch(first, "input", { inputType: "insertText", data: "o" });
        first.value = "Eo";
        dispatch(first, "input", { inputType: "insertReplacementText" });
      } else {
        dispatch(input.editContext, "textupdate", { updateRangeStart: 1, updateRangeEnd: 3, text: "o" });
      }
      assert.deepEqual(events.splice(0), [["ime_commit", "o"]]);
      assert.deepEqual(set, forceTextarea ? [[1, 0, "Eo"]] : []);
      // The runtime took none of it.
      input.frameSettled();
      assert.equal(forceTextarea ? first.value : input.editContext.text, "Ada");

      // A secret has no text for the browser, and leaves the style of its node as it was.
      input.imports.sync_ime_model(0, 2, 0, "\u2022\u2022", 2, 0, 2, 0);
      assert.equal(document.activeElement, second);
      assert.deepEqual([text(second), first.style.cssText], ["\u2022\u2022", "width:80px"]);
      if (forceTextarea) assert.equal(second.readOnly, true);
      assert.equal(dispatch(second, "beforeinput", { inputType: "insertText", data: "7" }), false);
      input.imports.sync_ime_model(0, 0, 0, "", 0, 0, 0, 0);
      assert.deepEqual([document.activeElement, second.style.cssText], [canvas, "width:80px"]);
      assert.deepEqual(events, []);
    } finally {
      input.dispose();
    }
  }
}

async function testMirrorFollowsRuntimeFocus() {
  const tabs = focused => [0, 1].map(index =>
    ({ role: 16, flags: 0x205 | (index === focused ? 0x82 : 0) }));
  await withWebHostFixture(async ({ start, sessions, mirror, document }) => {
    await start();
    const [{ host, calls }] = sessions;
    const [first, second] = mirror.children;
    first.focus();
    assert.deepEqual(calls.splice(0), []);
    assert(dispatchAx(mirror, first, "keydown", { key: "ArrowRight" }).defaultPrevented);
    calls.splice(0);
    publishAx(host, axSnapshot({ revision: 2, nodes: tabs(1) }));
    assert.equal(document.activeElement, second, "DOM focus goes where the arrow key moved it");
    // Focus that stays put does not pull back a reader that has gone elsewhere.
    first.focus();
    publishAx(host, axSnapshot({ revision: 3, nodes: tabs(1) }));
    assert.equal(document.activeElement, first);
    assert.deepEqual(calls, [], "following sends no SetFocus");
  }, { initialAx: axSnapshot({ nodes: tabs(0) }) });
}

async function testWebHostCheckableRoles() {
  const nodes = [
    { role: 11, flags: 0x45 },
    { role: 12, flags: 1 },
    { role: 13, flags: 5, parent: 1 },
    { role: 14, flags: 0x44 },
    { role: 11, flags: 1 },
  ];
  const initialAx = axSnapshot({ nodes });
  await withWebHostFixture(async ({ start, sessions, mirror, view }) => {
    view.navigator.maxTouchPoints = 1;
    const handle = await start();
    const [{ host, calls, initCaps }] = sessions;
    assert.deepEqual(initCaps, [32 | 64 | nbaxCaps]);
    const [checkbox, group, toggle, readOnly, live] = mirror.children;
    const radio = group.firstElementChild;
    const attrs = element => [element.getAttribute("role"), element.getAttribute("aria-checked")];
    assert.deepEqual([checkbox, group, radio, toggle, readOnly].map(attrs), [
      ["checkbox", "true"], ["radiogroup", null], ["radio", "false"], ["switch", "true"], ["checkbox", "false"],
    ]);
    assert.equal(toggle.getAttribute("aria-disabled"), "true");

    assert.equal(live.getAttribute("role"),"status");
    clickAx(mirror, toggle);
    clickAx(mirror, readOnly);
    assert.deepEqual(calls, [], "disabled nodes and nodes without PRESS cannot invoke");
    clickAx(mirror, checkbox);
    assert.deepEqual(calls, [["ax_action", 1, 1, 1, 0, ""]]);
    assert.equal(handle.axActionCount, 1);

    publishAx(host, axSnapshot({ revision: 2, nodes: [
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

    publishAx(host, axSnapshot({ revision: 3, nodes: [] }));
    assert.deepEqual(mirror.children, [live]);
  }, { initialAx });
}

// Chromium reports the removal of a focused element, so the mirror moves DOM focus out of the
// app and back while Wasm publishes the frame. The session refuses to be entered again there.
async function testWebHostFocusMovedInsideWasm() {
  let inside = false, syncs = 0;
  const enter = run => {
    if (inside) return -1;
    inside = true;
    try { return run() ?? 0; } finally { inside = false; }
  };
  let duringSync = () => {};
  await withWebHostFixture(async ({ start, sessions, canvas, document, mirror, view, frames }) => {
    view.performance = { now: () => 0 };
    const target = new HostTarget();
    document.addEventListener = target.addEventListener.bind(target);
    document.removeEventListener = target.removeEventListener.bind(target);
    document.activeElement = null;
    mirror.contains = el => mirror.children.includes(el);
    function transfer(next) {
      const prev = document.activeElement;
      document.activeElement = next;
      for (const [type, from, relatedTarget] of [["focusout", prev, next], ["focusin", next, prev]]) {
        if (!from) continue;
        const event = Object.assign(new Event(type), { relatedTarget });
        target.dispatchEvent(Object.defineProperty(event, "target", { value: from }));
      }
    }
    const handle = await start();
    const { calls } = sessions[0];
    handle.exports.nb_wb_push_window_focus = focused => {
      assert.equal(inside, false, "window focus must not enter a running session");
      calls.push(["window_focus", focused]);
    };
    transfer(canvas);
    assert.deepEqual(calls.splice(0), [["window_focus", 1]]);
    assert.equal(syncs, 1);

    function step(now, move) {
      handle.exports.nb_wb_step = () => enter(move);
      const [[id, callback]] = frames;
      frames.delete(id);
      callback(now);
    }
    // Focus that comes back within the call ends as it was: no blur cancels a press.
    step(16, () => { transfer(null); transfer(mirror.firstElementChild); });
    assert.deepEqual(calls.splice(0), [["window_focus", 1]]);
    assert.equal(syncs, 2, "the held focus syncs once Wasm returns");
    assert.equal(handle.pendingFrame, true);
    // Focus the page lost is reported, once.
    step(32, () => { transfer(null); });
    assert.deepEqual(calls.splice(0), [["window_focus", 0]]);
    // The input sync moves focus as well.
    duringSync = () => { transfer(null); transfer(canvas); duringSync = () => {}; };
    transfer(canvas);
    assert.deepEqual(calls.splice(0), [["window_focus", 1], ["window_focus", 1]]);
    assert.equal(syncs, 4);
    // An app that unmounts from a focus listener waits for the sync to return.
    transfer(null);
    calls.length = 0;
    handle.exports.nb_wb_dispose = () => { calls.push(["dispose", inside]); };
    duringSync = () => { handle.dispose(); };
    transfer(canvas);
    assert.deepEqual(calls, [["window_focus", 1], ["dispose", false]]);
  }, { inputSync: () => enter(() => { syncs++; duringSync(); }) });
}

async function testWebHostSignalInput() {
  await withWebHostFixture(async ({ start, sessions, canvas, mirror, frames }) => {
    const handle = await start();
    const [session] = sessions;
    const { host, calls, initCaps } = session;
    assert.deepEqual(initCaps, [nbaxCaps]);
    assert.equal(mirror.firstElementChild.getAttribute("role"), "button");
    for (const version of [1, 2, 3, 4, 5]) {
      assert.throws(() => publishAx(host, axSnapshot({ version })),
        { message: "unsupported packet version", submitResult: 4 });
    }

    host.sync_ime_model(0, 7, 0, "", 0, 0);
    const clipboardData = { getData: () => "hello" };
    canvas.focus();
    assert.equal(dispatch(canvas.ownerDocument, "paste", { clipboardData }), false);
    assert.deepEqual(calls, [["paste", "hello"]]);

    // The script keymap normalizes Shift+1 to the physical digit.
    handle.exports.nb_wb_push_key = (...args) => {
      calls.push(["key", ...args]);
      return args[4] === "1" ? 5 : 0;
    };
    const chord = { code: "Digit1", key: "!", metaKey: true, shiftKey: true };
    assert.equal(dispatch(canvas, "keydown", chord), false, "a handled chord prevents default");
    assert.equal(calls.at(-1)[5], "1");
    assert.equal(dispatch(canvas, "keydown", { ...chord, code: "Digit2", key: "@" }), true);

    // Tab starts a focus change. Keep typing inline until the frame settles.
    dispatch(canvas, "keydown", { code: "Tab", key: "Tab" });
    function stepAndType(now, settled, key, inline) {
      handle.exports.nb_wb_step = () => {
        session.settled = settled;
        return 0;
      };
      const [[id, callback]] = frames;
      frames.delete(id);
      callback(now);
      assert.equal(dispatch(canvas, "keydown", { code: "Key" + key.toUpperCase(), key }), !inline);
      assert.equal(calls.at(-1)[6], inline ? key : "");
    }
    stepAndType(16, 0, "a", true);
    stepAndType(32, 1, "b", false);
  });
}

async function testWebHostTabAndComboRelations() {
  const nodes = [
    { role: 15, flags: 1 },
    { role: 16, flags: 0x285, parent: 0 },
    { role: 16, flags: 0x205, parent: 0 },
    { role: 17, flags: 1, rowIndex: 1 },
    { role: 18, flags: 0x305, hi: 17 },
    { role: 19, flags: 1, rowIndex: 4 },
    { role: 20, flags: 0x485, parent: 5 },
    { role: 20, flags: 5, parent: 5 },
    { role: 11, flags: 0x45, lo: 9, hi: 23 },
  ];
  const snapshot = (revision, nodes) => axSnapshot({ revision, nodes });
  await withWebHostFixture(async ({ start, sessions, mirror }) => {
    await start();
    const [{ host }] = sessions;
    const [tabs, panel, combo, list, checkbox] = mirror.children;
    const [tab, secondTab] = tabs.children;
    const [active, option] = list.children;
    const all = [tabs, tab, secondTab, panel, combo, list, active, option, checkbox];
    const attr = (element, name) => element.getAttribute(name);
    assert.deepEqual(all.map(element => attr(element, "role")),
      ["tablist", "tab", "tab", "tabpanel", "combobox", "listbox", "option", "option", "checkbox"]);
    assert.deepEqual([tab, secondTab, active, option].map(element => attr(element, "aria-selected")),
      ["true", "false", "true", "false"]);
    assert.equal(attr(combo, "aria-expanded"), "true");
    assert.equal(attr(checkbox, "aria-checked"), "true");
    const ids = all.map(element => attr(element, "id"));
    assert.equal(new Set(ids).size, all.length);
    for (const id of ids) assert.match(id, /^nb-ax\d+-\d+-\d+$/);
    assert.equal(attr(tab, "aria-controls"), panel.id);
    assert.equal(attr(secondTab, "aria-controls"), null);
    assert.equal(attr(panel, "aria-labelledby"), tab.id);
    assert.equal(attr(combo, "aria-controls"), list.id);
    assert.equal(attr(list, "aria-labelledby"), combo.id);
    assert.equal(attr(combo, "aria-activedescendant"), active.id);

    const switched = [
      nodes[0],
      { ...nodes[1], flags: 0x205 },
      { ...nodes[2], flags: 0x285 },
      { ...nodes[3], rowIndex: 2 },
      ...nodes.slice(4),
    ];
    switched[6] = { ...nodes[6], parent: 4 };
    publishAx(host, snapshot(2, switched));
    assert.equal(tabs.children[0], tab);
    assert.equal(tabs.children[1], secondTab);
    assert.equal(mirror.children[1], panel);
    assert.deepEqual(all.map(element => attr(element, "id")), ids);
    assert.equal(attr(tab, "aria-selected"), "false");
    assert.equal(attr(tab, "aria-controls"), null);
    assert.equal(attr(secondTab, "aria-selected"), "true");
    assert.equal(attr(secondTab, "aria-controls"), panel.id);
    assert.equal(attr(panel, "aria-labelledby"), secondTab.id);
    assert.equal(attr(combo, "aria-controls"), list.id);
    assert.equal(attr(combo, "aria-activedescendant"), null);

    switched[5] = { ...nodes[5], rowIndex: -1 };
    switched[6] = nodes[6];
    publishAx(host, snapshot(3, switched));
    assert.equal(list.firstElementChild, active);
    assert.equal(attr(combo, "aria-controls"), null);
    assert.equal(attr(list, "aria-labelledby"), null);
    assert.equal(attr(combo, "aria-activedescendant"), null);
    switched[5] = nodes[5];
    publishAx(host, snapshot(4, switched));
    assert.equal(attr(combo, "aria-controls"), list.id);
    assert.equal(attr(combo, "aria-activedescendant"), active.id);

    publishAx(host, snapshot(5, [
      ...switched.slice(0, 2),
      { ...switched[2], role: 2, flags: 5 },
      { ...switched[3], rowIndex: -1 },
      { ...nodes[4], flags: 0x205 },
      { ...nodes[8], flags: 5 },
    ]));
    assert.equal(tabs.children[1], secondTab);
    assert.equal(attr(secondTab, "role"), "button");
    assert.equal(attr(secondTab, "aria-selected"), null);
    assert.equal(attr(secondTab, "aria-controls"), null);
    assert.equal(attr(panel, "aria-labelledby"), null);
    assert.equal(mirror.children[2], combo);
    assert.equal(attr(combo, "aria-expanded"), "false");
    assert.equal(attr(combo, "aria-controls"), null);
    assert.equal(attr(combo, "aria-activedescendant"), null);
    assert.equal(list.parentElement, null);
    assert.equal(mirror.children[3], checkbox);
    assert.equal(attr(checkbox, "aria-checked"), "false");
  }, { initialAx: snapshot(1, nodes) });
}

async function testWebHostTabAndComboActions() {
  const nodes = [
    { role: 15, flags: 1 },
    { role: 16, flags: 5 },
    { role: 17, flags: 1 },
    { role: 18, flags: 5, hi: 19 },
    { role: 19, flags: 1 },
    { role: 20, flags: 5 },
    ...[16, 18, 20].flatMap(role => [{ role, flags: 4 }, { role, flags: 1 }]),
  ];
  const snapshot = (revision, nodes) => axSnapshot({ revision, nodes });
  await withWebHostFixture(async ({ start, sessions, mirror }) => {
    const handle = await start();
    const [{ host, calls }] = sessions;
    const [, tab, , combo, , option, , , disabledCombo, readOnlyCombo] = mirror.children;
    const action = (kind, rev, lo, hi = 0) => ["ax_action", kind, rev, lo, hi, ""];
    const key = (target, key, altKey = false) =>
      dispatchAx(mirror, target, "keydown", { key, altKey }).defaultPrevented;

    for (const target of [tab, option]) clickAx(mirror, target);
    assert.deepEqual(calls.splice(0), [action(1, 1, 2), action(1, 1, 6)]);
    clickAx(mirror, combo);
    clickAx(mirror, combo);
    const expand = action(4, 1, 4, 19);
    assert.deepEqual(calls.splice(0), [expand, expand]);
    for (const target of mirror.children.slice(6)) clickAx(mirror, target);
    for (const target of mirror.children.slice(0, 6)) dispatchAx(mirror, target, "focusin");
    // The wire has no FOCUSABLE for a ListBox, so the runtime decides.
    assert.deepEqual(calls.splice(0), [action(2, 1, 5)]);
    assert.equal(key(disabledCombo, "ArrowDown"), false);
    assert.equal(key(readOnlyCombo, "ArrowDown"), false);
    assert.equal(key(combo, "Escape"), false);
    assert.equal(key(tab, "ArrowDown"), false);
    assert.deepEqual(calls, []);

    assert.equal(key(combo, "ArrowDown"), true);
    assert.deepEqual(calls.splice(0), [action(4, 1, 4, 19)]);

    const expanded = nodes.map((node, index) => {
      if (index === 1) return { ...node, flags: 0x201 };
      if (index === 3) return { ...node, flags: 0x305 };
      if (index === 8 || index === 9) return { ...node, flags: node.flags | 0x100 };
      return node;
    });
    publishAx(host, snapshot(2, expanded));
    clickAx(mirror, combo);
    clickAx(mirror, combo);
    clickAx(mirror, disabledCombo);
    clickAx(mirror, readOnlyCombo);
    const collapse = action(5, 2, 4, 19);
    assert.deepEqual(calls.splice(0), [collapse, collapse]);

    dispatchAx(mirror, tab, "focusin");
    dispatchAx(mirror, combo, "focusin");
    assert.deepEqual(calls.splice(0), [action(2, 2, 2), action(2, 2, 4, 19)]);

    for (const [name, vk] of [["ArrowDown", 125], ["ArrowUp", 126], ["Home", 115],
      ["End", 119], ["Enter", 36], [" ", 49]]) {
      assert.equal(key(combo, name), true);
      // Focus is still on its way, so a character travels in the key queue, as from the canvas.
      const text = name === " " ? name : "";
      assert.deepEqual(calls.splice(0), [["key", vk, 0, 0, 0, text, text, 4, 19]]);
    }
    dispatchAx(mirror, combo, "keydown", { key: "Enter", isComposing: true });
    assert.equal(key(disabledCombo, "Escape"), false);
    assert.equal(key(readOnlyCombo, "ArrowUp", true), false);
    assert.deepEqual(calls, []);
    assert.equal(key(combo, "Escape"), true);
    assert.equal(key(combo, "ArrowUp", true), true);
    assert.deepEqual(calls.splice(0), [collapse, collapse]);

    assert.equal(mirror.listenerCount("keydown"), 1);
    assert.equal(handle.axActionCount, 12);
    handle.dispose();
    assertMirrorDisposed(mirror);
    assert.equal(key(combo, "Escape"), false);
    assert.deepEqual(calls, [["dispose"]]);
  }, { initialAx: snapshot(1, nodes) });
}

async function testWebHostV6Roles() {
  const nodes = [
    { role: 25, flags: 0x205, label: "Docs" },
    { role: 26, flags: 0x245, label: "Bold" },
    { role: 27, flags: 0x305, label: "Details" },
    { role: 28, flags: 0x2219, rowIndex: 3050, rowCount: 1000, label: "Volume", value: "Volume 3 of 10" },
    { role: 29, flags: 0x11, rowIndex: 4200, label: "Upload", value: "42%" },
    { role: 30, flags: 1 }, { role: 31, flags: 1 }, { role: 32, flags: 1 }, { role: 33, flags: 1, label: "Logo" },
    { role: 34, flags: 1, rowIndex: 2, label: "Title" },
    { role: 35, flags: 0x203, label: "Files" },
    { role: 1, flags: 1, parent: 10 },
    { role: 36, flags: 0x1705, parent: 11, rowIndex: 1, label: "src" },
    { role: 36, flags: 0x85, parent: 11, rowIndex: 2, label: "main" },
  ];
  const snapshot = (revision, nodes) => axSnapshot({ revision, nodes });
  await withWebHostFixture(async ({ start, sessions, mirror }) => {
    await start();
    const [{ host, calls }] = sessions;
    const [link, toggle, disclosure, slider, progress, , , , , heading, tree] = mirror.children;
    const [folder, leaf] = tree.children[0].children;
    const attrs = (element, ...names) => names.map(name => element.getAttribute("aria-" + name));
    assert.deepEqual(mirror.children.slice(0, 11).map(element => element.getAttribute("role")),
      ["link", "button", "button", "slider", "progressbar", "separator", "toolbar", "menubar", "img", "heading", "tree"]);
    assert.deepEqual(attrs(toggle, "pressed", "checked", "expanded"), ["true", null, null]);
    assert.deepEqual(attrs(disclosure, "pressed", "expanded"), [null, "true"]);
    const range = ["valuemin", "valuemax", "valuenow", "valuetext"];
    assert.deepEqual(attrs(slider, ...range), ["0", "100", "30.5", "Volume 3 of 10"]);
    assert.deepEqual(attrs(progress, ...range), ["0", "100", "42", "42%"]);
    assert.deepEqual(attrs(heading, "level"), ["2"]);
    assert.deepEqual(attrs(folder, "level", "expanded", "selected"), ["1", "true", "false"]);
    assert.deepEqual(attrs(leaf, "level", "expanded", "selected"), ["2", null, "true"]);
    assert.deepEqual(attrs(tree, "activedescendant"), [folder.id]);

    const read = readMirrorTree(mirror).nodes;
    assert.deepEqual(read.map(node => node.actions), [
      ["press", "focus"], ["press", "focus"], ["press", "collapse", "focus"],
      ["increment", "decrement", "setRange", "focus"], [], [], [], [], [], [], ["focus"], [],
      ["press", "collapse", "focus"], ["press"],
    ]);
    assert.equal(read[1].pressed, true);
    assert.equal(read[2].expanded, true);
    assert.deepEqual([read[3].position, read[3].value, read[4].position], [30.5, "Volume 3 of 10", 42]);
    assert.equal(read[9].level, 2);
    assert.deepEqual([read[12].level, read[12].expanded, read[12].active, read[12].selected], [1, true, true, false]);
    assert.deepEqual([read[13].level, read[13].expanded, read[13].active, read[13].selected], [2, undefined, false, true]);

    const press = lo => ["ax_action", 1, 1, lo, 0, ""];
    for (const target of [link, toggle, disclosure, slider, progress, folder, leaf]) clickAx(mirror, target);
    assert.deepEqual(calls.splice(0), [1, 2, 3, 13, 14].map(press));
    const key = (target, key, fields = {}) =>
      dispatchAx(mirror, target, "keydown", { key, ...fields }).defaultPrevented;
    // Nothing to operate here, so the keys stay with the page.
    for (const target of [progress, heading]) {
      for (const name of ["ArrowDown", "Enter", " ", "Escape"]) assert.equal(key(target, name), false, name);
    }
    // A slider's position is no text to set.
    dispatchAx(mirror, slider, "input");
    assert.deepEqual(calls, []);
    for (const target of [slider, tree, folder, leaf, progress]) dispatchAx(mirror, target, "focusin");
    assert.deepEqual(calls.splice(0), [4, 11, 13].map(lo => ["ax_action", 2, 1, lo, 0, ""]));

    // The states leave with what they described, and a disabled slider answers nothing.
    publishAx(host, snapshot(2, nodes.map((node, index) =>
      index === 1 ? { ...node, role: 2, flags: 5 } :
      index === 3 ? { ...node, flags: 0x10 } :
      index === 4 ? { ...node, flags: 1, rowIndex: -1, value: "" } :
      index === 12 ? { ...node, flags: 0x205 } : node)));
    assert.deepEqual(attrs(toggle, "pressed"), [null]);
    assert.deepEqual(attrs(progress, ...range), ["0", "100", null, null]);
    assert.deepEqual(attrs(folder, "expanded"), [null]);
    assert.deepEqual(attrs(tree, "activedescendant"), [null]);
    assert.equal(key(slider, "ArrowRight"), false);
    const next = readMirrorTree(mirror).nodes;
    assert.deepEqual([next[3].actions, next[4].position], [[], null]);
    assert.deepEqual(calls, []);
  }, { initialAx: snapshot(1, nodes) });
}

async function testSearchableComboFocusAndKeys() {
  const trigger = { role: 18, flags: 0x207, label: "Fruit" };
  await withWebHostFixture(async ({ start, sessions, mirror, document }) => {
    await start();
    const [{ host, calls }] = sessions;
    const opener = mirror.firstElementChild;
    const press = (key, fields = {}) =>
      dispatchAx(mirror, document.activeElement, "keydown", { key, ...fields }).defaultPrevented;
    opener.focus();
    assert(press("ArrowDown"));
    assert.deepEqual(calls.splice(0), [["ax_action", 4, 1, 1, 0, ""]]);

    publishAx(host, axSnapshot({ revision: 2, nodes: [
      { ...trigger, flags: 0x305 },
      { role: 10, flags: 1, label: "Fruit" },
      { role: 3, flags: 11, parent: 1, label: "Search" },
      { role: 19, flags: 1, parent: 1, rowIndex: 0 },
      { role: 20, flags: 0x485, parent: 3, label: "Lime" },
    ] }));
    host.sync_ime_model(1, 1, 0, "", 0, 0, 3, 0);
    const panel = mirror.children[1], field = panel.firstElementChild;
    assert.equal(panel.getAttribute("role"), "dialog");
    assert.equal(panel.getAttribute("aria-modal"), null);
    assert.equal(field.getAttribute("role"), "textbox");
    assert.equal(document.activeElement, field);
    assert.equal(field.getAttribute("aria-readonly"), "false");
    calls.splice(0);
    // Its text comes from the browser, and its keys are the runtime's.
    for (const key of ["a", "ArrowUp", "ArrowDown", "PageUp", "PageDown", "Enter", "Tab", "Escape"]) {
      press(key);
      assert.deepEqual(calls.splice(0).map(([name, vk]) => [name, vk]), [["key", keyCode(key) < 0 ? 0x100 : keyCode(key)]], key);
    }
    host.sync_ime_model(0, 0, 0, "", 0, 0, 0, 0);
    publishAx(host, axSnapshot({ revision: 3, nodes: [trigger] }));
    assert.equal(document.activeElement, opener);
  }, { initialAx: axSnapshot({ nodes: [trigger] }) });
}

async function testTextFieldWithAList() {
  const area = { role: 4, flags: 11, label: "Notes" };
  const list = [
    { role: 10, flags: 1, label: "Insert" },
    { role: 19, flags: 1, parent: 1, rowIndex: 0, label: "Insert" },
    { role: 20, flags: 0x485, parent: 2, label: "Heading" },
  ];
  await withWebHostFixture(async ({ start, sessions, mirror, document, frames }) => {
    await start();
    const [{ host, calls }] = sessions;
    const field = mirror.firstElementChild;
    const keys = ["ArrowUp", "ArrowDown", "PageUp", "PageDown", "Enter"];
    const press = (key, fields = {}) =>
      dispatchAx(mirror, field, "keydown", { key, ...fields }).defaultPrevented;
    field.focus();
    host.sync_ime_model(1, 1, 0, "", 0, 0, 1, 0);
    // A key before the first frame would bring its text along.
    for (const callback of [...frames.values()]) callback(16);
    calls.splice(0);
    publishAx(host, axSnapshot({ revision: 2, nodes: [area, ...list] }));
    const [box] = mirror.children[1].children;
    assert.equal(document.activeElement, field);
    assert.equal(field.getAttribute("aria-controls"), box.id);
    assert.equal(field.getAttribute("aria-activedescendant"), box.firstElementChild.id);
    assert.equal(box.getAttribute("aria-label"), "Insert");
    assert.equal(box.getAttribute("aria-labelledby"), null);
    // The rows are slots. The next entry in the same one is another element for a reader.
    const shown = (revision, rowIndex, label) => {
      const [popup, options, option] = list;
      publishAx(host, axSnapshot({ revision, nodes: [area, popup, options, { ...option, rowIndex, rowCount: 9, label }] }));
      const [row, ...others] = box.children;
      assert.deepEqual([row.getAttribute("aria-label"), others], [label, []]);
      assert.equal(field.getAttribute("aria-activedescendant"), row.id);
      assert.equal(document.activeElement, field);
      return [row, row.id];
    };
    const rows = [shown(3, 8, "Quote"), shown(4, 9, "Code block"), shown(5, 9, "Code"), shown(6, 9, "Code")];
    for (const [i, same] of [[1, false], [2, false], [3, true]])
      for (const part of [0, 1]) assert.equal(rows[i][part] === rows[i - 1][part], same);
    for (const key of keys) {
      assert(press(key), key);
      assert.deepEqual(calls.splice(0), [["key", keyCode(key), 0, 0, 0, "", ""]], key);
    }
    // The input method keeps its own, and the browser hands over the text.
    assert.equal(press("Enter", { isComposing: true }), false);
    assert.equal(press("a"), false);
    assert.deepEqual(calls.splice(0).map(([name, , , , composing]) => [name, composing]), [["key", 1], ["key", 0]]);
    publishAx(host, axSnapshot({ revision: 7, nodes: [area] }));
    assert.equal(field.getAttribute("aria-activedescendant"), null);
    assert.equal(document.activeElement, field);
  }, { initialAx: axSnapshot({ nodes: [area] }) });
  const field = role => axSnapshot({ nodes: [{ role, flags: 1 }, { role: 19, flags: 1, rowIndex: 0 }] });
  for (const role of [3, 4]) assert.equal(decodeAx(field(role)).nodes[1].relation, 0);
  assert.throws(() => decodeAx(field(2)), RangeError);
}

async function testStandaloneListBox() {
  const nodes = active => [
    { role: 19, flags: 0x003, label: "Hour" },
    { role: 20, flags: active === 1 ? 0x485 : 0x005, parent: 0, label: "1" },
    { role: 20, flags: active === 2 ? 0x485 : 0x005, parent: 0, label: "2" },
    { role: 18, flags: 0x305, label: "Fruit" },
    { role: 19, flags: 1, rowIndex: 3 },
    { role: 20, flags: 0x485, parent: 4, label: "Lime" },
  ];
  await withWebHostFixture(async ({ start, sessions, mirror }) => {
    await start();
    const [{ host, calls }] = sessions;
    const [wheel, combo, popup] = mirror.children;
    const active = element => element.getAttribute("aria-activedescendant");
    assert.equal(active(wheel), wheel.children[0].id);
    assert.equal(active(combo), popup.children[0].id);
    assert.equal(active(popup), null);
    dispatchAx(mirror, wheel, "focusin");
    dispatchAx(mirror, popup, "focusin");
    assert.deepEqual(calls, [["ax_action", 2, 1, 1, 0, ""]]);
    publishAx(host, axSnapshot({ revision: 2, nodes: nodes(2) }));
    assert.equal(active(wheel), wheel.children[1].id);
    publishAx(host, axSnapshot({ revision: 3, nodes: nodes(0) }));
    assert.equal(active(wheel), null);
  }, { initialAx: axSnapshot({ nodes: nodes(1) }) });
}

async function testCompositionInAMirroredField() {
  const field = (value, lo = 1) => ({ lo, role: 3, flags: value ? 27 : 11, label: "Search", value });
  await withWebHostFixture(async ({ start, sessions, mirror, document }) => {
    await start();
    const [{ host }] = sessions;
    const el = mirror.children[0];
    el.focus();
    host.sync_ime_model(1, 1, 0, "", 0, 0, 1, 0);
    const context = el.editContext;
    dispatch(context, "compositionstart");
    context.updateText(0, 0, "ni");
    dispatch(context, "textupdate", { updateRangeStart: 0, updateRangeEnd: 0, text: "ni", selectionStart: 2, selectionEnd: 2 });
    // Frames in the middle of it leave the text of the input method and the focus alone.
    let left = 0;
    el.blur = () => left++;
    publishAx(host, axSnapshot({ revision: 2, nodes: [{ lo: 2, role: 2, flags: 5 }, field("ni")] }));
    host.sync_ime_model(1, 1, 0, "ni", 2, 0, 1, 0);
    publishAx(host, axSnapshot({ revision: 3, nodes: [field("ni")] }));
    assert.deepEqual([el.editContext, context.text, left, document.activeElement], [context, "ni", 0, el]);
    dispatch(context, "compositionend");
    host.sync_ime_model(1, 1, 0, "\u4f60", 1, 0, 1, 0);
    assert.deepEqual([context.text, el.textContent], ["\u4f60", "\u4f60"]);
  }, { initialAx: axSnapshot({ nodes: [field("")] }) });
}

async function testPopoverEscapeFromOpener() {
  const opener = { role: 2, flags: 7, label: "Open" };
  await withWebHostFixture(async ({ start, sessions, mirror, document }) => {
    await start();
    const [{ host, calls }] = sessions;
    const button = mirror.firstElementChild;
    button.focus();
    publishAx(host, axSnapshot({ revision: 2, nodes: [
      opener, { role: 10, flags: 1 }, { role: 2, flags: 5, parent: 1, label: "Inside" },
    ] }));
    assert.equal(document.activeElement, button);
    const escape = () => dispatchAx(mirror, document.activeElement, "keydown", { key: "Escape" });
    assert(escape().defaultPrevented);
    assert.deepEqual(calls.splice(0), [["key", keyCode("Escape"), 0, 0, 0, "", ""]]);
    publishAx(host, axSnapshot({ revision: 3, nodes: [opener] }));
    // Without a popover the button still passes Escape on, once.
    assert(escape().defaultPrevented);
    assert.equal(calls.splice(0).length, 1);
  }, { initialAx: axSnapshot({ nodes: [opener] }) });
}

async function testWebHostTooltipsAndDialogs() {
  const trigger = { role: 2, flags: 5, lo: 1 };
  const otherTrigger = { role: 10, flags: 1, lo: 2 };
  const tooltip = { role: 21, flags: 1, lo: 3, rowIndex: 0, label: "Open settings" };
  const secondTooltip = { ...tooltip, lo: 4, label: "Shortcut: O" };
  const status = { role: 22, flags: 1, lo: 5, label: "Saved" };
  const modal = { role: 23, flags: 1, lo: 6 };
  const snapshot = (revision, nodes) => axSnapshot({ revision, nodes });
  const initialAx = snapshot(1, [trigger, otherTrigger, tooltip, secondTooltip, status, modal]);
  await withWebHostFixture(async ({ start, sessions, mirror }) => {
    await start();
    const [{ host, calls }] = sessions;
    const [owner, otherOwner, tip, secondTip, statusNode, dialog] = mirror.children;
    const describedBy = element => element.getAttribute("aria-describedby");
    assert.deepEqual([tip, secondTip, statusNode, dialog].map(element => element.getAttribute("role")),
      ["tooltip", "tooltip", null, "dialog"]);
    assert.deepEqual([tip.textContent, secondTip.textContent, statusNode.textContent],
      [tooltip.label, secondTooltip.label, status.label]);
    assert.ok(tip.id && secondTip.id && tip.id !== secondTip.id);
    assert.equal(describedBy(owner), tip.id);
    assert.equal(describedBy(otherOwner), null);
    assert.equal(otherOwner.getAttribute("role"), "dialog");
    assert.equal(otherOwner.getAttribute("aria-modal"), null);
    assert.equal(dialog.getAttribute("aria-modal"), "true");

    for (const target of [tip, secondTip, statusNode, dialog]) {
      clickAx(mirror, target);
      dispatchAx(mirror, target, "focusin");
    }
    assert.deepEqual(calls, []);

    const nonModal = { ...modal, role: 10 };
    publishAx(host, snapshot(2, [trigger, otherTrigger, status, nonModal]));
    assert.equal(describedBy(owner), null);
    assert.equal(tip.parentElement, null);
    assert.equal(secondTip.parentElement, null);
    assert.equal(mirror.children[3], dialog);
    assert.equal(dialog.getAttribute("role"), "dialog");
    assert.equal(dialog.getAttribute("aria-modal"), null);

    publishAx(host, snapshot(3, [trigger, otherTrigger, tooltip]));
    const currentTip = mirror.children[2];
    assert.equal(describedBy(owner), currentTip.id);
    publishAx(host, snapshot(4, [trigger, otherTrigger, { ...tooltip, rowIndex: 1 }]));
    assert.equal(mirror.children[2], currentTip);
    assert.equal(describedBy(owner), null);
    assert.equal(describedBy(otherOwner), currentTip.id);

    publishAx(host, snapshot(5, [trigger, { ...otherTrigger, role: 22 }, { ...tooltip, rowIndex: -1 }]));
    assert.equal(mirror.children[1], otherOwner);
    assert.equal(otherOwner.getAttribute("role"), null);
    assert.equal(describedBy(otherOwner), null);
  }, { initialAx });
}

async function testAccessibilityV4LiveRegion() {
  await withWebHostFixture(async ({mirror}) => {
    assert.throws(() => createMirror(mirror, () => {}), /needs the input of createInput/);
    const keys = [];
    const bridge = createMirror(mirror, mirrorInput((event,node) => keys.push([event.key,node.role])));
    bridge.negotiate(7);
    const regions = () => mirror.children.filter(el => el.getAttribute("role") === "status");
    const [live] = regions();
    assert.equal(live.getAttribute("aria-live"),"polite");
    let revision = 0;
    const publish = nodes => publishAx(bridge, axSnapshot({revision:++revision,nodes}));
    const status = (lo,label,rowCount) => ({lo,label,rowCount,role:22,flags:1});
    const flush = async () => { await Promise.resolve(); await new Promise(resolve=>setTimeout(resolve,5)); };
    publish([status(1,"Log",1),status(2,"Saved",2)]);
    assert.equal(live.textContent,"");
    await flush();
    assert.equal(live.textContent,"Log\nSaved");
    publish([status(1,"Log",1),status(2,"Changed",3)]);
    await flush();
    assert.equal(live.textContent,"Changed");
    const both = [status(1,"First",4),status(2,"Second",5)];
    publish(both);
    await flush();
    assert.equal(live.textContent,"First\nSecond");
    const count = live.textNode.writes;
    for (let i=0;i<30;i++) publish(both);
    await flush();
    assert.equal(live.textNode.writes,count);
    publish([{role:23,lo:10,flags:1}]);
    publish(both);
    await flush();
    assert.equal(live.textContent,"");
    assert.deepEqual(regions(),[live]);
    publish([{role:37,lo:11,flags:0x203,rowIndex:2,rowCount:1},
      {role:39,lo:12,flags:0x405,parent:0,rowIndex:2},
      {role:42,lo:13,flags:1,parent:1,rowIndex:2,rowCount:1,label:"90",extra:new Uint8Array([1,0,0,0,1,0,0,0])}]);
    const grid = mirror.children[0], row = grid.children[0];
    assert.equal(row.children[0].textContent,"90");
    assert.equal(grid.getAttribute("aria-activedescendant"),row.id);
    for (const key of ["ArrowDown","PageDown","Home"]) dispatchAx(mirror,row,"keydown",{key});
    assert.deepEqual(keys,[["ArrowDown",37],["PageDown",37],["Home",37]]);
    bridge.dispose();
  });
}

async function testWebHostButtonAndCheckboxFocus() {
  for (const role of [2, 11]) {
    const initialAx = axSnapshot({ nodes: [{ role, flags: 1 }, { role, flags: 0 }] });
    await withWebHostFixture(async ({ start, sessions, mirror }) => {
      await start();
      for (const target of mirror.children) dispatchAx(mirror, target, "focusin");
      assert.deepEqual(sessions[0].calls, [["ax_action", 2, 1, 1, 0, ""]]);
    }, { initialAx });
  }
}

async function testWebHostSignalStepRefusal() {
  for (const result of [-1, -2, -3, -4, -5]) {
    await withWebHostFixture(async ({ start, sessions, frames, canvas, view, mirror }) => {
      const handle = await start();
      handle.exports.nb_wb_step = () => result;
      const [[id, callback]] = frames;
      frames.delete(id);
      assert.throws(() => callback(16), { message: `Signal step refused (${result})` });
      assert.equal(handle.disposed, true);
      assert.equal(frames.size, 0);
      assert.deepEqual(sessions[0].calls, [["dispose"]]);
      assertInputRestored(canvas, view);
      assertMirrorDisposed(mirror);
    });
  }
}

async function testWebHostWakesOnContextRestored() {
  await withWebHostFixture(async ({ start, canvas, frames }) => {
    const handle = await start();
    const [[id, callback]] = frames;
    frames.delete(id);
    callback(16);
    assert.equal(handle.pendingFrame, false);
    dispatch(canvas, "contextlost");
    assert.equal(handle.pendingFrame, false);
    dispatch(canvas, "contextrestored");
    assert.equal(handle.pendingFrame, true);
    assert.equal(frames.size, 1);
  });
}

async function testWebHostDisposeAndRestart() {
  await withWebHostFixture(async fixture => {
    const { start, sessions, canvas, mirror, view, frames, cancelled, observers, queries,
      fonts, faces, finishFonts, setFontFamilyCalls } = fixture;
    const old = await start();
    assert.equal(view.__testHost, old);
    assert.equal(canvas.listenerCount("contextlost"), 1);
    assert.equal(canvas.listenerCount("contextrestored"), 1);
    assert.equal(old.pendingFrame, true);
    assert(canvas.editContext instanceof TestEditContext);
    assert.deepEqual([canvas.tabIndex, canvas.style.touchAction, canvas.style.cursor], [0, "none", "text"]);
    // By `CursorKind::code`, and the arrow for a number this host does not know.
    const cursors = ["default", "text", "pointer", "crosshair", "grab", "grabbing", "ew-resize",
      "ns-resize", "nwse-resize", "nesw-resize", "col-resize", "row-resize", "not-allowed", "copy",
      "alias", "context-menu", "default"];
    assert.deepEqual(cursors.map((_, code) => {
      sessions[0].host.set_cursor(code);
      return canvas.style.cursor;
    }), cursors);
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
    assertInputRestored(canvas, view);
    assert.equal(view.__testHost, foreign, "dispose preserves a global owned by someone else");
  });
}

async function testRichClipboard() {
  // Tier 8 is a key that waits behind a frame, which the field has not taken yet.
  for (const [takes, apple, tier] of [[true, false, 3], [true, true, 3], [false, true, 3],
    [true, true, 8], [true, false, 8], [false, true, 8]]) {
    const { canvas, document, events, input } = inputFixture({ tier, takesClip: () => takes });
    const nav = document.defaultView.navigator;
    nav.vendor = apple ? "Apple Computer, Inc." : "Google Inc.";
    nav.clipboard = { readText: async () => "read" };
    input.imports.sync_ime_model(1, 1, 0, "", 0, 0);
    canvas.focus();
    const key = (type, fields) => dispatch(canvas, type, {
      code: "KeyV", key: "v", metaKey: false, ctrlKey: false, shiftKey: false, ...fields,
    });
    const paste = data => {
      const types = Object.keys(data), read = [];
      const getData = type => (read.push(type), data[type] ?? "");
      dispatch(document, "paste", { clipboardData: { types, getData } });
      assert.equal(read.includes("text/html"), takes, "HTML is read only for a field that takes it");
      return events.splice(0).filter(([name]) => name !== "key");
    };
    const both = { "text/plain": "a", "text/html": "<b>a</b>" };
    for (const [code, layout, consumed] of [
      ["Z", "Яζy", true], ["C", "сψ", true], ["X", "чχ", true], ["A", "фα", true],
      ["Y", "z", true], ["Q", "a", true], ["A", "q", false],
    ]) for (const letter of layout) {
      assert.equal(!key("keydown", { code: "Key" + code, key: letter, ctrlKey: true }), consumed, letter);
      assert.equal(events.at(-1)[5], letter.toLowerCase());
    }
    if (takes && !apple) for (const letter of ["М", "Ω"]) {
      key("keydown", { key: letter, ctrlKey: true, shiftKey: true });
      assert.deepEqual(paste(both), [["clip", "a", "<b>a</b>", 1]]);
    }
    const plain = [["paste", "a"]];
    key("keydown", { metaKey: true });
    assert.deepEqual(paste(both), takes ? [["clip", "a", "<b>a</b>", 0]] : plain);
    assert.deepEqual(paste({ "text/plain": "a" }), plain, "text alone goes the way it did");
    assert.deepEqual(paste({ "text/html": "<b>a</b>" }), takes ? [["clip", "", "<b>a</b>", 0]] : [], "HTML alone");
    assert.deepEqual(paste({ ...both, "text/html": "x".repeat(2000001) }), plain, "too much HTML");

    // Without the event's text the clipboard is asked, as before.
    await nextTick();
    assert.deepEqual(events.splice(0), takes ? [] : [["paste", "read"]]);

    // Shift leaves the formatting out. WebKit has no event for it.
    const bare = takes ? ["clip", "", "", 1] : ["paste", ""];
    const handled = !key("keydown", { metaKey: true, shiftKey: true });
    await nextTick();
    const reads = apple && (tier === 3 || takes);
    assert.equal(handled, reads);
    if (reads) {
      bare[1] = "read";
      assert.deepEqual(events.splice(0).filter(([name]) => name !== "key"), [bare]);
    } else {
      bare[1] = "a";
      assert.deepEqual(paste({ "text/plain": "a" }), [bare]);
    }
    key("keydown", { shiftKey: true, key: "V" });
    await nextTick();
    assert.deepEqual(paste({ "text/plain": "a" }), plain, "a capital V is no paste");
    input.dispose();
  }

  const { document, input } = inputFixture();
  const written = [], data = {};
  document.defaultView.navigator.clipboard = { writeText: async text => { written.push(text); } };
  input.imports.clipboard_write("a", "<b>a</b>");
  assert.deepEqual(written.splice(0), ["a"], "text for a browser that has no copy event");
  document.execCommand = () => {
    dispatch(document, "copy", { clipboardData: { setData: (type, value) => { data[type] = value; } } });
    return false;
  };
  input.imports.clipboard_write("a", "<b>a</b>");
  assert.deepEqual([written, data], [[], { "text/plain": "a", "text/html": "<b>a</b>" }]);
  input.imports.clipboard_write("b", "");
  assert.deepEqual(written, ["b"]);
  assert.equal(dispatch(document, "copy"), true, "a copy of the page is its own");
  input.dispose();

  // The app says what its focused field takes. One built before that export takes text.
  await withWebHostFixture(async ({ start, sessions, canvas, document }) => {
    const { exports } = await start();
    const [{ host, calls }] = sessions;
    exports.nb_wb_push_clip = (...args) => { calls.push(["clip", ...args]); };
    host.sync_ime_model(1, 1, 0, "", 0, 0);
    canvas.focus();
    for (const takes of [undefined, 0, 1]) {
      if (takes !== undefined) exports.nb_wb_takes_html = () => takes;
      const data = { "text/plain": "a", "text/html": "<b>a</b>" }, read = [];
      calls.length = 0;
      dispatch(document, "paste", { clipboardData: {
        types: Object.keys(data), getData: type => (read.push(type), data[type]),
      } });
      assert.deepEqual(calls.map(([name]) => name).filter(name => /clip|paste/.test(name)), [takes ? "clip" : "paste"]);
      assert.equal(read.includes("text/html"), Boolean(takes));
    }
  });
}

async function testPastePng() {
  let reads = 0;
  const file = new Blob([Uint8Array.of(137,80,78,71,13,10,26,10,255)], { type: "image/png" });
  const clipboard = { read: async () => {
    reads++;
    return [{ types: [file.type], getType: async type => type === file.type ? file : null }];
  }};
  await withWebHostFixture(async ({ start, sessions, canvas, document }) => {
    const { exports } = await start();
    const [{ host, calls }] = sessions;
    const got = [];
    exports.nb_wb_push_png = (data, size) => got.push([data, size]);
    host.sync_ime_model(1, 1, 0, "", 0, 0);
    canvas.focus();
    const paste = (...files) => dispatch(document, "paste", { clipboardData: {
      files, types: ["Files", "text/plain"], getData: () => "alt",
    } });
    paste(file);
    assert.deepEqual(calls.filter(([name]) => name === "paste"), [["paste", "alt"]]);
    exports.nb_wb_takes_png = () => 1;
    exports.nb_wb_takes_html = () => 1;
    exports.nb_wb_push_clip = (...args) => calls.push(["clip", ...args]);
    dispatch(document, "paste", { clipboardData: {
      files: [file], types: ["Files", "text/plain", "text/html"],
      getData: type => type === "text/html" ? "<b>cell</b>" : "cell",
    } });
    await nextTick();
    assert.deepEqual(calls.filter(([name]) => name === "clip"), [["clip", "cell", "<b>cell</b>", 0]]);
    assert.deepEqual(got, []);
    dispatch(document, "paste", { clipboardData: { files: [file], types: ["Files"], getData: () => "" } });
    await nextTick();
    assert.equal(got.length, 1);
    got.length = 0;
    paste(file, file);
    await nextTick();
    assert.equal(reads, 0);
    const expected = [packBytesU16(new Uint8Array(await file.arrayBuffer())), 9];
    assert.deepEqual(got, [expected]);
    let copied = false;
    paste({ type: file.type, size: 67108865, arrayBuffer() { copied = true; } });
    dispatch(document, "paste");
    await nextTick();
    assert.equal(reads, 1);
    assert.equal(copied, false);
    assert.deepEqual(got, [expected, expected]);
    paste(file);
    host.sync_ime_model(1, 2, 0, "", 0, 0);
    await nextTick();
    assert.equal(got.length, 2);
    clipboard.read = async () => [{ types: ["text/plain", "text/html", file.type], getType: async () => file }];
    clipboard.readText = async () => "cells";
    dispatch(document, "paste");
    await nextTick();
    assert.equal(got.length, 2);
    assert.deepEqual(calls.filter(([name]) => name === "paste").at(-1), ["paste", "cells"]);
  }, { clipboard });
}

async function testClipboardTransfers() {
  const writes = [], files = [], clipboard = { write: async items => { writes.push(items); } };
  await withWebHostFixture(async ({ start, sessions, canvas, document, view }) => {
    view.ClipboardItem = class { constructor(parts) { this.parts = parts; } };
    const handle = await start();
    const [{ host, calls }] = sessions;
    host.sync_ime_model(1, 1, 0, "", 0, 0);
    canvas.focus();
    const png = Uint8Array.of(137,80,78,71,13,10,26,10,255);
    const copy = () => host.copy_png(1,2,3,packBytesU16(png),png.length,"url");
    assert.equal(copy(), -1);
    assert.equal(writes.length, 1, "within user activation");
    const { parts } = writes[0][0];
    assert.deepEqual(new Uint8Array(await parts["image/png"].arrayBuffer()), png);
    assert.equal(await parts["text/plain"].text(), "url");
    clipboard.write = async () => { throw Error("refused"); };
    assert.equal(copy(), -1);
    await nextTick();
    assert.deepEqual(calls.filter(([n]) => n === "finish_copy"),
      [["finish_copy",1,2,0,3], ["finish_copy",1,2,1,3]]);
    view.ClipboardItem = undefined;
    assert.equal(copy(), 2);
    const f = { name:"é.txt", type:"text/plain", size:12, arrayBuffer() { assert.fail("eager read"); } };
    handle.exports.nb_wb_takes_png = () => 1;
    handle.exports.nb_wb_push_files = json => files.push(...JSON.parse(json));
    dispatch(document,"paste",{ clipboardData: { types:["Files"], files:[f,f] } });
    assert.deepEqual(files[0].slice(0,3), [f.name, f.type, f.size]);
    assert.notEqual(files[0][3],files[1][3]);
    assert.equal(handle.takePasteFile(files[0][3]),f);
    assert.equal(handle.takePasteFile(files[0][3]),undefined);
    handle.dispose();
    assert.equal(handle.takePasteFile(files[1][3]),undefined);
  }, { clipboard, hasFinishCopy:true });
}

async function testPasteAcrossWebHostRestart() {
  await withWebHostFixture(async ({ start, sessions, canvas, document, view }) => {
    const { promise, resolve } = Promise.withResolvers();
    let reads = 0;
    view.navigator.clipboard.readText = () => { reads++; return promise; };
    const old = await start();
    sessions[0].host.sync_ime_model(1, 1, 0, "", 0, 0);
    canvas.focus();
    assert.equal(dispatch(document, "paste"), false,"the active editor handled the paste event");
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

function deferredClipboard() {
  const writes = [];
  const clipboard = {
    writeText(text) {
      const write = Promise.withResolvers();
      writes.push({ text, ...write });
      return write.promise;
    },
  };
  return { clipboard, writes };
}

async function testWebHostCommandCopyCompletion() {
  for (const [error, code] of [
    [null, 0],
    [new DOMException("Denied", "NotAllowedError"), 1],
    [new Error("Clipboard failed"), 2],
  ]) {
    const { clipboard, writes } = deferredClipboard();
    await withWebHostFixture(async ({ start, sessions, view, frames }) => {
      const handle = await start();
      const [{ host, calls }] = sessions;
      const callsAtFrameRequest = [];
      const requestFrame = view.requestAnimationFrame.bind(view);
      view.requestAnimationFrame = callback => {
        callsAtFrameRequest.push(calls.slice());
        return requestFrame(callback);
      };

      // The ABI passes 0x1ffffffff as two signed i32 values.
      assert.equal(host.command_copy(-1, 1, "copy me", 4), -1);
      assert.equal(writes.length, 1);
      assert.equal(writes[0].text, "copy me");
      await nextTick();
      assert.deepEqual(calls, []);
      assert.deepEqual(callsAtFrameRequest, []);
      assert.equal(handle.pendingFrame, false);

      if (error) writes[0].reject(error);
      else writes[0].resolve();
      await nextTick();
      const finish = ["finish_copy", -1, 1, code, 4];
      assert.deepEqual(calls, [finish]);
      assert.deepEqual(callsAtFrameRequest, [[finish]]);
      assert.equal(handle.pendingFrame, true);
      assert.equal(frames.size, 1);
      const [[id, callback]] = frames;
      frames.delete(id);
      callback(16);
      assert.deepEqual(calls, [finish, ["step", 16]]);
      assert.equal(handle.rafCount, 1);
      assert.equal(handle.pendingFrame, false);
    }, { clipboard, hasFinishCopy: true, needsFrame: false });
  }
}

async function testWebHostCommandCopySyncFailure() {
  const clipboard = {};
  await withWebHostFixture(async ({ start, sessions, frames }) => {
    const handle = await start();
    const [{ host, calls }] = sessions;
    assert.equal(host.command_copy(1, 0, "writeText missing"), 2);

    const writes = [];
    for (const [error, code] of [
      [new DOMException("Denied", "NotAllowedError"), 1],
      [new Error("Clipboard failed"), 2],
    ]) {
      clipboard.writeText = text => {
        writes.push(text);
        throw error;
      };
      assert.equal(host.command_copy(2, 0, "writeText throws"), code);
    }
    assert.deepEqual(writes, ["writeText throws", "writeText throws"]);
    assert.equal(handle.commandCopyCount, 3);
    await nextTick();
    assert.deepEqual(calls, []);
    assert.equal(frames.size, 0);
  }, { clipboard, hasFinishCopy: true, needsFrame: false });
}

async function testWebHostCommandCopyWithoutFinish() {
  const { clipboard, writes } = deferredClipboard();
  await withWebHostFixture(async ({ start, sessions, frames }) => {
    const handle = await start();
    const [{ host, calls, initCaps }] = sessions;
    assert.equal(handle.disposed, false);
    assert.equal(initCaps.length, 1);
    assert.equal(handle.exports.nb_wb_finish_copy, undefined);
    assert.equal(typeof host.command_copy, "function");
    assert.equal(host.command_copy(1, 0, "no finish export"), 2);
    assert.deepEqual(writes, []);
    assert.equal(handle.commandCopyCount, 1);
    await nextTick();
    assert.deepEqual(calls, []);
    assert.equal(frames.size, 0);
  }, { clipboard, needsFrame: false });
}

async function testWebHostCommandCopyAfterDispose() {
  for (const remount of [false, true]) {
    const { clipboard, writes } = deferredClipboard();
    await withWebHostFixture(async ({ start, sessions, frames }) => {
      const handle = await start();
      const [{ host, calls }] = sessions;
      assert.equal(host.command_copy(-1, 1, "old session"), -1);
      assert.equal(writes.length, 1);
      handle.dispose();
      assert.equal(host.command_copy(2, 0, "disposed session"), 2);
      assert.equal(writes.length, 1);
      assert.equal(handle.commandCopyCount, 2);

      if (remount) await start();
      writes[0].resolve();
      await nextTick();
      assert.deepEqual(calls, [["dispose"]]);
      if (remount) assert.deepEqual(sessions[1].calls, []);
      assert.equal(frames.size, 0);
    }, { clipboard, hasFinishCopy: true, needsFrame: false });
  }
}

async function testWebHostCommandCopiesOutOfOrder() {
  const { clipboard, writes } = deferredClipboard();
  await withWebHostFixture(async ({ start, sessions }) => {
    const handle = await start();
    const [{ host, calls }] = sessions;
    assert.equal(handle.commandCopyCount, 0);
    assert.equal(host.command_copy(-1, 1, "first command", 1), -1);
    assert.equal(handle.commandCopyCount, 1);
    assert.equal(host.command_copy(7, 2, "second command", 2), -1);
    assert.equal(handle.commandCopyCount, 2);
    assert.equal(handle.copyCount, 0);

    host.clipboard_write("edit shortcut");
    assert.equal(handle.copyCount, 1);
    assert.equal(handle.commandCopyCount, 2);
    assert.deepEqual(writes.map(({ text }) => text), ["first command", "second command", "edit shortcut"]);

    writes[2].resolve();
    writes[1].resolve();
    await nextTick();
    assert.deepEqual(calls, [["finish_copy", 7, 2, 0, 2]]);

    writes[0].reject(new DOMException("Denied", "NotAllowedError"));
    await nextTick();
    assert.deepEqual(calls, [["finish_copy", 7, 2, 0, 2], ["finish_copy", -1, 1, 1, 1]]);
    assert.equal(handle.copyCount, 1);
    assert.equal(handle.commandCopyCount, 2);
  }, { clipboard, hasFinishCopy: true, needsFrame: false });
}

async function testWebHostStartupFailureCleanup() {
  const failures = [
    [{ hasInputSettled: false }, { message: "missing nb_wb_input_settled" }],
    [{ initResult: 1 }, { message: "initial submit returned 1" }],
    [{ initResult: -1 }, { message: "initial submit returned -1" }],
    [{ initResult: 4, debugStats: { 15: 1, 16: 1, 17: 1 } }, { message: "initial submit returned 4" }],
  ];
  for (const [index, expected] of webProtocols.entries()) {
    for (const version of [1, 2, 3, 4, 5, 6]) {
      if (version === expected) continue;
      const protocolVersions = webProtocols.with(index, version);
      failures.push([{ protocolVersions }, { message: `unsupported protocol ${index}` }]);
    }
  }
  for (const [options, message] of failures) {
    await withWebHostFixture(async ({ start, sessions, canvas, mirror, view, frames, fonts, observers, queries }) => {
      let releases = 0;
      await assert.rejects(start(() => releases++), message);
      assert.equal(releases, 1);
      assert.deepEqual(sessions[0].calls, [["dispose"]]);
      if (options.initResult === undefined) assert.deepEqual(sessions[0].initCaps, []);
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
    let stepping = false;
    const releases = [];
    const old = await start(() => releases.push(stepping));
    const oldButton = mirror.firstElementChild;
    assert(oldButton);
    const { calls } = sessions[0];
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
    assert.deepEqual(releases, [false]);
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

async function testWebHostWakesWhenReducedMotionOrTransparencyChanges() {
  await withWebHostFixture(async ({ start, sessions, frames, queries }) => {
    const handle = await start();
    const { host } = sessions[0];
    const settings = ["motion", "transparency"].map(name => {
      const found = queries.filter(query => query.listenerCount("change") > 0 && query.query.includes("reduced-" + name));
      assert.equal(found.length, 1);
      return [found[0], host["reduced_" + name]];
    });
    assert.equal(handle.pendingFrame, false);
    // An app without a blur never asks for the transparency, and sleeps on.
    dispatch(settings[1][0], "change");
    assert.equal(frames.size, 0);
    settings[1][1]();
    for (const [query, answer] of settings) for (const reduced of [true, false]) {
      query.matches = reduced;
      dispatch(query, "change");
      assert.equal(answer(), Number(reduced));
      assert.equal(frames.size, 1);
      const [[id, step]] = frames;
      frames.delete(id);
      step(16);
      assert.equal(handle.pendingFrame, false);
    }
    handle.dispose();
    for (const [query] of settings) {
      assert.equal(query.listenerCount("change"), 0);
      dispatch(query, "change");
    }
    assert.equal(frames.size, 0);
  }, { needsFrame: false });
}

async function testWebHostTimerKeepsTheEarliestDeadline() {
  await withWebHostFixture(async ({ start, sessions, clock, frames }) => {
    const handle = await start();
    const { host } = sessions[0];
    const { timers } = clock;
    host.wake_after(100);
    clock.now = 10;
    host.wake_after(40);
    clock.now = 30;
    host.wake_after(30);
    assert.deepEqual([...timers.values()].map(timer => timer.at), [50]);
    clock.now = 50;
    const [timer] = timers.values();
    timers.clear();
    assert.equal(handle.pendingFrame, false);
    timer.callback();
    assert.equal(frames.size, 1);
    host.wake_after(80);
    assert.deepEqual([...timers.values()].map(timer => timer.at), [130]);
    handle.dispose();
    assert.equal(timers.size, 0);
    host.wake_after(5);
    assert.equal(timers.size, 0);
  }, { needsFrame: false });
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
testCodeShapeMetrics();
testCodeShapeColors();
testLongCodeShapeMeasurement();
testStyledPieces();
testEllipsis();
testCutLines();
testDirections();
testBlanksAtTheEnd();
testClusterSplits();
testShapeCost();
testExtensions();
testBoxFill();
testBackdropBlur();
testStrokes();
testAccessibility();
testAccessibilityVersions();

testAccessibilityV3RoleFlags();
testAccessibilityTabAndComboRelations(7);
testAccessibilityV4VersionsAndFlags();
testAccessibilityV4TooltipRelations();
testAccessibilityV6Rules();
testKeys();
testMouseLeave();
testWindowFocus();
testTouch();
testImeRoutes();
testWheel();
await testMirrorKeyboardActivation();
await testMirrorKeysMatchCanvas();
testMirroredField();
testUnhandledKeysInAField();
await testMirrorTextKeys();
await testMirrorFollowsRuntimeFocus();
await testWebHostCheckableRoles();
await testWebHostTabAndComboRelations();
await testWebHostTabAndComboActions();
await testWebHostV6Roles();
await testSearchableComboFocusAndKeys();
await testTextFieldWithAList();
await testStandaloneListBox();
await testCompositionInAMirroredField();
await testPopoverEscapeFromOpener();
await testWebHostTooltipsAndDialogs();
await testWebHostFocusMovedInsideWasm();
await testWebHostSignalInput();
async function testAccessibilityStates() {
  const ints = (...values) => new Uint8Array(new Int32Array(values).buffer);
  await withWebHostFixture(({mirror}) => {
    const sent = [];
    const bridge = createMirror(mirror, {...mirrorInput(assert.fail), push:(...args)=>sent.push(args)});
    bridge.negotiate(7);
    const owner = {role:2,flags:0x100005,label:"Print",extra:ints(10,9)};
    const pin = {role:2,parent:0,lo:71,flags:0x200005,label:"Pin"};
    const key = {role:5,flags:1,label:"Control+P"};
    const nodes = [owner,key,pin];
    assert.throws(()=>decodeAx(axSnapshot({nodes:[{...owner,extra:ints(2,99)}]})),RangeError);
    publishAx(bridge,axSnapshot({nodes}));
    const row=mirror.children[0], action=mirror.children[2];
    assert.equal(row.getAttribute("aria-keyshortcuts"),"Control+P");
    assert.equal(row.getAttribute("aria-label"),"Print");
    assert.equal(action.tabIndex,-1);
    assert.equal(action.getAttribute("aria-label"),"Pin");
    clickAx(mirror,action);
    publishAx(bridge,axSnapshot({revision:2,nodes:[{role:2,flags:5,label:"Print"}]}));
    assert.equal(row.getAttribute("aria-keyshortcuts"),null);
    clickAx(mirror,action);
    assert.deepEqual(sent,[["nb_wb_push_ax_action",1,1,71,0,""]]);
    bridge.dispose();
  });
  for (const role of [3,4]) await withWebHostFixture(({mirror,document}) => {
    const bridge = createMirror(mirror,{...mirrorInput(assert.fail),createField:()=>document.createElement("div")});
    bridge.negotiate(7);
    const field = {role, flags:0x80001, label:"Search here", extra:ints(14,4)};
    for (const off of [13,16,-2])
      assert.throws(() => decodeAx(axSnapshot({nodes:[{...field,extra:ints(off,4)}]})),RangeError);
    publishAx(bridge,axSnapshot({nodes:[field]}));
    assert.equal(mirror.children[0].getAttribute("aria-placeholder"),"here");
    assert.equal(mirror.children[0].getAttribute("aria-label"),"Search here");
    publishAx(bridge,axSnapshot({revision:2,nodes:[{role,flags:1}]}));
    assert.equal(mirror.children[0].getAttribute("aria-placeholder"),null);
    bridge.dispose();
  });
  const range = (...values) => new Uint8Array(new Float64Array(values).buffer);
  const nodes = [
    {role:37,flags:1,rowIndex:10000,rowCount:3},
    {role:39,flags:1,parent:0,rowIndex:5000},
    {role:40,flags:1,parent:1,rowIndex:5000,rowCount:1,extra:ints(1,1,1)},
    {role:42,flags:1,parent:1,rowIndex:5000,rowCount:2,extra:ints(1,2)},
    {role:45,flags:17,value:"4.5 kg",extra:range(4.5,-5,10,0.5)},
    {role:36,flags:1,rowIndex:2,extra:ints(5000,10000)},
    {role:43,flags:0x20001,rowIndex:1,rowCount:2},
    {role:25,flags:0x4001},
    {role:7,flags:1,rowIndex:5000,rowCount:10000},
  ];
  for (const [i,patch] of [[7,{flags:0x20001}], [5,{extra:ints(1)}], [5,{extra:ints(1,2,3)}],
      [5,{extra:ints(10001,10000)}], [3,{extra:ints(0,2)}], [0,{rowIndex:4999}], [3,{rowCount:4}],
      [4,{extra:range(NaN,-5,10,0.5)}],[4,{extra:range(4.5,-5,10,Infinity)}],[4,{extra:range(4.5,11,10,0.5)}]]) {
    assert.throws(() => decodeAx(axSnapshot({nodes:nodes.with(i,{...nodes[i],...patch})})),RangeError);
  }
  await withWebHostFixture(({mirror}) => {
    const bridge = createMirror(mirror,mirrorInput(assert.fail));
    bridge.negotiate(7);
    publishAx(bridge,axSnapshot({nodes}));
    const [grid,spin,tree,check,link,row] = mirror.children;
    const [header,cell] = grid.children[0].children;
    assert.equal(grid.getAttribute("aria-rowcount"),"10000");
    assert.equal(header.getAttribute("aria-sort"),"ascending");
    assert.equal(cell.getAttribute("role"),"gridcell");
    assert.equal(cell.getAttribute("aria-colspan"),"2");
    assert.equal(spin.getAttribute("aria-valuenow"),"4.5");
    assert.equal(spin.getAttribute("aria-valuetext"),"4.5 kg");
    assert.equal(tree.getAttribute("aria-posinset"),"5000");
    assert.equal(tree.getAttribute("aria-setsize"),"10000");
    assert.equal(check.getAttribute("aria-checked"),"mixed");
    assert.equal(link.getAttribute("aria-current"),"page");
    assert.equal(row.getAttribute("aria-posinset"),"5000");
    assert.equal(row.getAttribute("aria-setsize"),"10000");
    const next = nodes.with(4,{...nodes[4],rowCount:3,extra:range(4.5,4.5,4.5,0.5)});
    next[3] = {...nodes[2],rowCount:2,extra:ints(1,1,2)};
    publishAx(bridge,axSnapshot({revision:2,nodes:next}));
    assert.equal(mirror.children[1].getAttribute("aria-valuemin"),null);
    assert.equal(mirror.children[1].getAttribute("aria-valuemax"),null);
    assert.equal(mirror.children[0].children[0].children.filter(el => el.getAttribute("aria-sort")).length,1);
    bridge.dispose();
  });
}

await testAccessibilityStates();
await testAccessibilityV4LiveRegion();
await testWebHostButtonAndCheckboxFocus();
await testWebHostSignalStepRefusal();
await testWebHostWakesOnContextRestored();
await testWebHostDisposeAndRestart();
await testRichClipboard();
await testPastePng();
await testClipboardTransfers();
await testPasteAcrossWebHostRestart();
await testWebHostCommandCopyCompletion();
await testWebHostCommandCopySyncFailure();
await testWebHostCommandCopyWithoutFinish();
await testWebHostCommandCopyAfterDispose();
await testWebHostCommandCopiesOutOfOrder();
await testWebHostStartupFailureCleanup();
await testWebHostDisposeDuringStep();
await testWebHostDebugGlobalCollisionCleanup();
await testWebHostWakesWhenReducedMotionOrTransparencyChanges();
await testWebHostTimerKeepsTheEarliestDeadline();
// The focused timeline list owns the active clip even without a combo box.
await withWebHostFixture(async ({ start, mirror }) => {
  await start();
  const all = [];
  const walk = el => { for (const child of el.children) { all.push(child); walk(child); } };
  walk(mirror);
  assert.equal(all[1].getAttribute("aria-activedescendant"), all[2].id);
  assert.ok(all[2].id);
}, { initialAx: axSnapshot({ nodes: [
  { role: 1, flags: 1 },
  { role: 19, flags: 19, parent: 0, label: "Timeline" },
  { role: 20, flags: 0x485, parent: 1, label: "Scene, Picture, selected" },
] }) });


// Keep the optional WebGL program in sync without an extra fetch during application startup.
{
  const fs = await import("node:fs");
  const read = path => fs.readFileSync(new URL(path, import.meta.url), "utf8");
  const shader = read("../../common/nb_filters.h").split("float fxChannel(")[1].split("\n)")[0];
  // FXC treats signed integer division and remainder as fatal X3556 in the WARP build.
  assert.doesNotMatch(shader, /%|\/\s*\d+\b(?!\.)/);
  const glsl = ("float fxChannel(" + shader).replaceAll(/\\\s+/g," ").replaceAll(/float([234])/g,"vec$1");
  const file = "../box_effects.mjs", source = read(file);
  if (process.argv.includes("--shader"))
    fs.writeFileSync(new URL(file,import.meta.url),source.replace(/    (SHADER|float fxChannel\(.*)/,"    "+glsl));
  else assert.ok(source.includes(glsl),"regenerate WebGL via test_web_js_unit.mjs --shader");
}

for (const tier of [0, 1]) {
  const { canvas, input, events } = inputFixture({ tier });
  for (const button of [3, 4, 5]) {
    for (const name of ["pointerdown", "pointerup", "mouseup", "auxclick"]) {
      assert.equal(dispatch(canvas, name, {
        pointerType: "mouse", pointerId: 5, button, clientX: 55, clientY: 60,
      }), button > 4 || !tier);
    }
  }
  assert.deepEqual(events.filter(e => e[0] === "pointer").map(e => [e[3], e[4]]),
    [[0, 3], [2, 3], [0, 4], [2, 4]]);
  input.dispose();
}
console.log("WEB_JS_UNIT_PASS");
