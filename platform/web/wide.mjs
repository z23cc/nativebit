// Opt in before the canvas acquires its first context.
function context(canvas) {
  for (const colorType of ["float16", "unorm8"]) {
    try {
      const target = canvas.getContext("2d", { colorSpace: "display-p3", colorType });
      if (target) return target;
    } catch { /* A browser can reject an unknown format. */ }
  }
  return canvas.getContext("2d");
}

function sample(h) {
  const e = h >> 10 & 31, m = h & 1023;
  return (h >> 15 ? -1 : 1) * (e ? (1024 + m) * 2 ** (e - 25) : m / 16777216);
}

const encode = x => 255 * (x <= .0031308 ? 12.92*x : 1.055*x**(1/2.4) - .055);
const p3 = ctx => ctx.getContextAttributes?.().colorSpace === "display-p3";

function render(ctx, data) {
  const { width, height } = ctx.canvas;
  const space = p3(ctx);
  const out = ctx.createImageData(width, height, { colorSpace: space ? "display-p3" : "srgb" });
  const pixels = out.data;
  for (let i = 0; i < pixels.length; i += 4) {
    const a = sample(data[i+3]);
    if (!a) continue;
    const r = sample(data[i])/a, g = sample(data[i+1])/a, b = sample(data[i+2])/a;
    const y = Math.max(1, .2126*r + .7152*g + .0722*b);
    pixels[i] = encode((space ? .822462*r + .177538*g : r)/y);
    pixels[i+1] = encode((space ? .033194*r + .966806*g : g)/y);
    pixels[i+2] = encode((space ? .017083*r + .072397*g + .91052*b : b)/y);
    pixels[i+3] = 255*a;
  }
  ctx.putImageData(out, 0, 0);
}

function imports(output, main, make, install) {
  const gamut = globalThis.matchMedia?.("(color-gamut: p3)");
  const hdr = globalThis.matchMedia?.("(dynamic-range: high)");
  let enabled = false;
  return {
    wide_probe(mode, i) {
      enabled = !!mode && p3(output) && p3(main);
      if (i === 0) return +enabled;
      if (i === 1 && gamut) return +gamut.matches;
      if (i === 5 && hdr) return +hdr.matches;
      return -1;
    },
    wide_upload(w, h, packed) {
      if (!(w > 0 && h > 0 && w*h <= 16777216 && packed.length === w*h*4)) return 0n;
      try {
        const data = new Uint16Array(packed.length);
        for (let i = 0; i < data.length; i++) data[i] = packed.charCodeAt(i);
        const canvas = make(w, h);
        const ctx = enabled ? context(canvas) : canvas.getContext("2d");
        render(ctx, data);
        return install({ canvas, data });
      } catch { return 0n; }
    },
  };
}

export const wide = { context, imports };
