// Runs in the browser against the same packed submit interface as the Wasm host.
export async function checkRender(scale) {
  const { createRenderer } = await import("/platform/web/js/nb_canvas_renderer.mjs");
  const { createShaper } = await import("/platform/web/js/nb_text_shaper.mjs");
  const { packBytesU16 } = await import("/platform/web/js/nb_wire.mjs");
  function check(ok, reason) {
    if (!ok) throw new Error(`DPR ${scale}: ${reason}`);
  }

  const canvas = document.createElement("canvas");
  const shaper = createShaper();
  const renderer = createRenderer(canvas, shaper);
  const text = "中文排版测试中文排版测试\n\ne\u0301 👩‍💻\nשלום\n";
  const id = shaper.imports.shape_paragraph(text, 18, 96, 1);
  const { lines } = shaper.get(id);
  const segments = new Intl.Segmenter(undefined, { granularity: "grapheme" });
  const boundaries = new Set(Array.from(segments.segment(text), part => part.index));
  boundaries.add(text.length);
  let cursor = 0;
  for (const [i, line] of lines.entries()) {
    check(line.start === cursor && text.startsWith(line.text, cursor), "lost text at " + cursor);
    check(line.width <= 96 && boundaries.has(cursor), "bad wrap at " + cursor);
    const end = cursor + line.text.length;
    for (const offset of [cursor, end]) {
      const x = shaper.imports.shape_caret_x(id, i, offset);
      check(shaper.imports.shape_utf16_for_x(id, i, x) === offset, "caret mismatch at " + offset);
    }
    cursor = end + Number(text[end] === "\n");
  }
  check(cursor === text.length && lines.length >= 6 && lines.at(-1).text === "" &&
    lines.at(-2).direction === "rtl" && lines.at(-4).text === "", "hard/soft breaks or RTL direction");

  const icon = renderer.imports.register_r8_icon(2, 1, "\u00ff", 2, 1);
  const surface = document.createElement("canvas");
  surface.width = surface.height = 8;
  const source = surface.getContext("2d");
  source.fillStyle = "#0f0";
  source.fillRect(0, 0, 8, 8);
  renderer.registerSurface(1, 1, surface, 1);

  // Each entry is a little-endian u32 unless explicitly encoded as an f32.
  const bits = n => new Uint32Array(new Float32Array([n * scale]).buffer)[0];
  const quad = (x, y, w, h, color, radius = 0) => [
    ...[x, y, w, h, radius, radius, radius, radius].map(bits), color, 0, 0, 0, 0, 0, 0, 0,
  ];
  const blue = 0xffff0000, red = 0xff0000ff;
  const quads = [
    quad(0, 0, 64, 64, blue),
    // Transparent center with a red border and a hard shadow down and right.
    [...quad(72, 8, 32, 32, 0, 8).slice(0, 9), red, bits(4), 0, blue, bits(8), bits(4), 0],
    [...quad(128, 8, 32, 32, 0).slice(0, 11), bits(3), blue, bits(6), 0, 0],
    quad(176, 8, 32, 32, 0),
    quad(216, 8, 32, 32, 0, 12),
  ];
  const commands = [
    [0, 8 * scale, 8 * scale, 48 * scale, 48 * scale],
    [2, 0, 1], [1], [2, 1, 2], [2, 3, 1], [2, 4, 1],
    [3, id, 0, lines.length, bits(8), bits(64), 0xff000000, 65535],
  ];
  const extensions = [
    [0, 1, ...[8, 8, 48, 48, 20, 0, 0, 0].map(bits)],
    [4, 2, icon, red, 65535],
    [5, 3, 1, 1, 65535, 0],
  ];
  const offset = 64 + commands.length * 32;
  const base = new Uint32Array(offset / 4 + quads.length * 16);
  base.set([0x5046424e, 0x10001, 1, 0, 256 * scale, 320 * scale, bits(1),
    commands.length, quads.length, 64, offset, base.byteLength]);
  commands.forEach((cmd, i) => base.set(cmd, 16 + i * 8));
  base.set(quads.flat(), offset / 4);
  const ext = new Uint32Array(8 + extensions.length * 12);
  ext.set([0x5845424e, 1, 1, 7, 1, extensions.length, ext.byteLength]);
  extensions.forEach((entry, i) => ext.set(entry, 8 + i * 12));
  const pack = words => packBytesU16(new Uint8Array(words.buffer));
  const submit = () => renderer.imports.submit_frame_ext(pack(base), base.byteLength, pack(ext), ext.byteLength);
  check(submit() === 0, "submit failed");
  const output = canvas.getContext("2d");
  const read = () => output.getImageData(0, 0, canvas.width, canvas.height).data;
  const data = read();
  const pixels = new Uint32Array(data.buffer);
  const pixel = (x, y) => pixels[y * scale * canvas.width + x * scale];
  for (const [x, y, expected] of [
    [4, 32, 0], [10, 10, 0], [54, 10, blue], [32, 32, blue],
    [88, 10, red], [88, 24, 0], [88, 44, blue], [88, 50, 0],
    [144, 24, 0], [180, 24, red], [204, 24, 0], [217, 9, 0], [232, 24, 0xff00ff00],
  ]) check(pixel(x, y) === expected, `pixel (${x},${y}) = ${pixel(x, y).toString(16)}`);
  const near = pixel(144, 42) >>> 24, far = pixel(144, 49) >>> 24;
  check(near > far && far > 0, `blurred shadow alpha ${near}/${far}`);

  // Sample inside each line, avoiding cross-engine differences at glyph edges.
  for (const line of lines) {
    const y = Math.round((64 + line.baseline) * scale);
    const start = (y - Math.floor(line.ascent * scale * 0.8)) * canvas.width;
    const ink = pixels.subarray(start, y * canvas.width).some(p => p >>> 24);
    check(ink === Boolean(line.text), "unexpected ink at UTF-16 offset " + line.start);
  }
  check(submit() === 0 && read().every((v, i) => v === data[i]), "atlas replay changed pixels");
}
