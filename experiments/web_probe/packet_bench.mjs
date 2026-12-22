import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { gzipSync } from "node:zlib";

const FRAME_COUNT = 1000;
const WARMUP = 100;
const builtinStrings = { builtins: ["js-string"], importedStringConstants: "_" };

function wasmSectionCount(bytes, sectionId) {
  let cursor = 8;
  function readVarUint() {
    let value = 0;
    for (let shift = 0; shift < 35; shift += 7) {
      assert(cursor < bytes.length);
      const byte = bytes[cursor++];
      value += (byte & 127) * 2 ** shift;
      if (!(byte & 128)) return value;
    }
    throw new Error("Malformed Wasm section size");
  }
  while (cursor < bytes.length) {
    const id = bytes[cursor++];
    const size = readVarUint();
    if (id === sectionId) return readVarUint();
    cursor += size;
  }
  return 0;
}

function load(path, options) {
  const bytes = readFileSync(path);
  const module = new WebAssembly.Module(bytes, options);
  return {
    exports: new WebAssembly.Instance(module).exports,
    bytes: bytes.length,
    gzip: gzipSync(bytes, { level: 9 }).length,
    defined_funcs: wasmSectionCount(bytes, 3),
    imports: wasmSectionCount(bytes, 2),
    host_imports: WebAssembly.Module.imports(module).length,
  };
}

function scalar(e) {
  const length = e.packet_len();
  assert.equal(length % 4, 0);
  const bytes = new Uint8Array(length);
  const view = new DataView(bytes.buffer);
  for (let offset = 0; offset < length; offset += 4) {
    view.setInt32(offset, e.packet_u32(offset / 4), true);
  }
  return bytes;
}

function bulk(e) {
  const packed = e.packet_string();
  const bytes = new Uint8Array(packed.length * 2);
  const view = new DataView(bytes.buffer);
  for (let i = 0; i < packed.length; i++) {
    view.setUint16(i * 2, packed.charCodeAt(i), true);
  }
  return bytes;
}

function linear(e) {
  const packed = BigInt.asUintN(64, e.packet_ptr_len());
  const pointer = Number(packed >> 32n);
  const length = Number(packed & 0xffff_ffffn);
  return new Uint8Array(e.memory.buffer, pointer, length);
}

function validate(bytes, frame, firstId) {
  const view = new DataView(bytes.buffer, bytes.byteOffset, bytes.byteLength);
  assert.equal(view.getUint32(0, true), 0x5046424e);
  assert.equal(view.getUint16(4, true), 1);
  assert.equal(view.getUint32(8, true), firstId + frame);
  const commands = view.getUint32(28, true);
  const quads = view.getUint32(32, true);
  assert(quads > 0 && commands > 0);
  assert.equal(view.getUint32(36, true), 64);
  assert.equal(view.getUint32(40, true), 64 + commands * 32);
  assert.equal(view.getUint32(44, true), bytes.length);
  assert.equal(bytes.length, 64 + commands * 32 + quads * 64);
}

function elapsed(read, e) {
  const start = performance.now();
  const bytes = read(e);
  return [bytes, (performance.now() - start) * 1000];
}

function stats(values) {
  const sorted = values.toSorted((a, b) => a - b);
  const middle = Math.floor(sorted.length / 2);
  return [
    sorted[0],
    (sorted[Math.ceil(sorted.length / 2) - 1] + sorted[middle]) / 2,
    sorted[Math.ceil(sorted.length * 0.95) - 1],
    sorted.at(-1),
  ];
}

const [gcPath, linearPath] = process.argv.slice(2);
for (const frames of [WARMUP, FRAME_COUNT]) {
  const gc = load(gcPath, builtinStrings);
  const wasm = load(linearPath);
  assert.equal(gc.host_imports, 0);
  assert.equal(wasm.host_imports, 0);
  const timings = [[], [], []];
  const sizes = [];
  const callCounts = [];
  let firstId;
  let grows = 0;

  for (let frame = 0; frame < frames; frame++) {
    const oldBuffer = wasm.exports.memory.buffer;
    assert.equal(gc.exports.probe_scroll(frame), 100_000);
    assert.equal(wasm.exports.probe_scroll(frame), 100_000);
    if (wasm.exports.memory.buffer !== oldBuffer) {
      assert.equal(oldBuffer.byteLength, 0);
      grows++;
    }

    // Alternate read order to reduce cache bias.
    let a, b;
    if (frame % 2 === 0) {
      a = elapsed(scalar, gc.exports);
      b = elapsed(bulk, gc.exports);
    } else {
      b = elapsed(bulk, gc.exports);
      a = elapsed(scalar, gc.exports);
    }
    const c = elapsed(linear, wasm.exports);
    firstId ??= new DataView(a[0].buffer).getUint32(8, true);
    validate(a[0], frame, firstId);
    assert.deepEqual(b[0], a[0], "GC bulk changed NBFP bytes");
    assert.deepEqual(c[0], a[0], "linear view changed NBFP bytes");

    sizes.push(a[0].length);
    callCounts.push(1 + a[0].length / 4);
    [a, b, c].forEach((sample, i) => timings[i].push(sample[1]));
  }

  if (frames === FRAME_COUNT) {
    assert(grows > 0, "expected to exercise memory.grow detachment");
    const rows = ["scalar / wasm-gc", "bulk / wasm-gc", "view / wasm"].map((path, i) => {
      const { bytes, gzip, defined_funcs, imports, host_imports } = i < 2 ? gc : wasm;
      const [, median, p95, max] = stats(timings[i]);
      const [callsMin, callsMedian, callsP95, callsMax] = i === 0 ? stats(callCounts) : [1, 1, 1, 1];
      return {
        path, bytes, gzip, defined_funcs, imports, host_imports,
        callsMin, callsMedian, callsP95, callsMax,
        median_us: median.toFixed(3), p95_us: p95.toFixed(3), max_us: max.toFixed(3),
      };
    });
    console.log(`P-WEB-1 ${process.version} ${frames} frames (after ${WARMUP} warmup), NBFP B [min, median, p95, max]=${stats(sizes)}; memory.grow detachments=${grows}`);
    console.table(rows);
  }
}
