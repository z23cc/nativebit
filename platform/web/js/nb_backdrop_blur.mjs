// Blurs what lies behind a panel, NBEX kind 5 (WEB_ABI.md, "Backdrop blur"), with Canvas 2D.
// WebKit has no `ctx.filter`, and sums of translucent `drawImage` calls round to 16 steps off in
// Chromium. So the averages are drawn, and the few texels that are left are blurred in JavaScript.
import { makeCanvas } from "./nb_text_shaper.mjs";

const maxBlurs = 4, maxTexels = 160000;

// Reads the entries of one packet, whose viewport is `width` by `height` and cleared to `clear`;
// null for a broken one.
export function readBlurs(entries, width, height, clear) {
  let pixels = 0;
  const blurs = [];
  for (const { kind, p, f } of entries) {
    if (kind !== 5) continue;
    const [sigma] = f, [, x, y, w, h, last, tint, low, high] = p, step = last & 0xffff;
    pixels += w * h;
    if (!(sigma > 0 && sigma <= 128 && sigma <= 8 * step) || step > 1 && 2 * sigma < step ||
        ![1, 2, 4, 8, 16].includes(step) || clear >>> 24 !== 255 ||
        !w || !h || x + w > width || y + h > height || x % step || y % step || p[9] ||
        blurs.length === maxBlurs || pixels > 2 * width * height) return null;
    blurs.push({ sigma, x, y, w, h, tint, opacity: (last >>> 16) / 65535, key: `${high}:${low}`,
      ...texelsOf(sigma, step, x, y, w, h) });
  }
  return blurs;
}

// The texels a source is averaged to, `cols` by `rows` from (`left`, `top`). Every one costs time
// here, so a very large source gets larger ones, as long as averaging and stretching them blurs no
// more than `sigma`. Past that, `step` is 0: there is no blur.
function texelsOf(sigma, step, x, y, w, h) {
  for (;; step *= 2) {
    const left = Math.floor(x / step), top = Math.floor(y / step);
    const cols = Math.ceil((x + w) / step) - left, rows = Math.ceil((y + h) / step) - top;
    if (cols * rows <= maxTexels) return { step, left: left * step, top: top * step, cols, rows };
    if (sigma < step) return { step: 0 };
  }
}

// What `kept` has of each blur, undefined where it has nothing. Only the very same blur will do.
export function reuseBlurs(blurs, kept) {
  return blurs.map(blur => {
    const old = kept.find(old => ["key", "sigma", "step", "x", "y", "w", "h"].every(name => old.blur[name] === blur[name]));
    return old && { ...old, blur };
  });
}

export function kernel(sigma, step) {
  // The averages and the stretch blur too: a box as wide as a texel, and a triangle twice as wide.
  const variance = (sigma / step) ** 2 - (step > 1 ? (1 - 1 / step ** 2) / 12 + 1 / 6 : 0);
  const half = [];
  for (let i = 0; i <= Math.ceil(3 * Math.sqrt(variance)); ++i) half.push(Math.exp(-i * i / (2 * variance)));
  const sum = half.reduce((a, b) => a + 2 * b, -half[0]);
  return Float32Array.from(half, v => v / sum);
}

// Blurs the rows of one channel and turns them into columns. Channels apart and nothing but
// Float32Array make this up to four times as fast in WebKit.
export function blurRows(from, w, h, half) {
  const reach = half.length - 1, to = new Float32Array(w * h), line = new Float32Array(w + 2 * reach);
  for (let y = 0; y < h; ++y) {
    const row = from.subarray(y * w, (y + 1) * w);
    line.fill(row[0], 0, reach);
    line.set(row, reach);
    line.fill(row[w - 1], reach + w);
    for (let x = 0; x < w; ++x) {
      let sum = line[x + reach] * half[0];
      for (let i = 1; i <= reach; ++i) sum += (line[x + reach - i] + line[x + reach + i]) * half[i];
      to[x * h + y] = sum;
    }
  }
  return to;
}

// Where to copy the `size` pixels from `at` on the canvas of their texels: `[from, length, to]`. A
// texel at either end that covers fewer than `step` of them gets those as often as they fit. The
// rest of it stays transparent and `getImageData` divides by what is not, so it is their mean.
function pieces(at, size, step) {
  const end = at + size, origin = Math.floor(at / step) * step, all = [[at, size, at - origin]];
  const after = end % step, before = (step - at % step) % step;
  for (let n = 1; n < 16; ++n) {
    if (after && after <= size && (n + 1) * after <= step) all.push([end - after, after, end - origin + (n - 1) * after]);
    if (before && before <= size && (n + 1) * before <= step) all.push([at, before, at - origin - n * before]);
  }
  return all;
}

// Blurs what `source` holds by now: `{ blur, ctx }` with the texels. `ctx` is null when there is no
// blur: the page drew an image of another origin on the source, or the browser has no canvas or
// memory left. Such a panel is flat, and a frame with it as good as any.
export function drawBlur(source, blur) {
  try {
    return { blur, ctx: blur.step ? drawTexels(source, blur) : null };
  } catch {
    return { blur, ctx: null };
  }
}

function drawTexels(source, { sigma, step, x, y, w, h, cols, rows }) {
  let from = source, at = [x, y, w, h], ctx;
  const next = (width, height, options) => {
    ctx = makeCanvas(width, height).getContext("2d", options);
    return [0, 0, width, height];
  };
  if (w !== cols * step || h !== rows * step) {
    const all = next(cols * step, rows * step);
    for (const [sy, sh, dy] of pieces(y, h, step)) {
      for (const [sx, sw, dx] of pieces(x, w, step)) ctx.drawImage(source, sx, sy, sw, sh, dx, dy, sw, sh);
    }
    [from, at] = [ctx.canvas, all];
  }
  let left = step;
  do {
    left = Math.max(1, left / 2);
    // Only the last one is read. Said of the others too, it would bring the source to the CPU.
    const all = next(cols * left, rows * left, { willReadFrequently: left === 1 });
    ctx.drawImage(from, ...at, ...all);
    [from, at] = [ctx.canvas, all];
  } while (left > 1);
  const image = ctx.getImageData(0, 0, cols, rows);
  const half = kernel(sigma, step), { data } = image, plane = new Float32Array(cols * rows);
  for (let c = 0; c < 3; ++c) {
    for (let i = 0; i < plane.length; ++i) plane[i] = data[4 * i + c];
    const texels = blurRows(blurRows(plane, cols, rows, half), rows, cols, half);
    for (let i = 0; i < plane.length; ++i) data[4 * i + c] = texels[i];
  }
  for (let i = 3; i < data.length; i += 4) data[i] = 255;
  // WebKit stretches the last column of a canvas made for reading wrong at some widths.
  next(cols, rows);
  ctx.putImageData(image, 0, 0);
  return ctx.isContextLost?.() ? null : ctx;
}

// Where `count` texels from `low` lie in the `size` pixels from `at`. Past the source its last
// texels go on: the outer half of one, as Chromium mixes the next one into the inner half.
function spans(at, size, low, count, step) {
  const high = low + count * step, all = [[0, count, low, count * step]];
  if (at < low) all.push([0, 0.5, at, low - at]);
  if (at + size > high) all.push([count - 0.5, 0.5, high, at + size - high]);
  return all;
}

// Fills `path` inside the box of `q` with the blur and the tint over it. Two layers with these
// opacities make what the two together make at `opacity`.
export function fillWithBlur(target, path, q, { blur, ctx }, cssColor) {
  const { left, top, cols, rows, step, tint, opacity } = blur, over = opacity * (tint >>> 24) / 255;
  target.save();
  target.clip(path);
  if (over < 1) {
    target.globalAlpha = (opacity - over) / (1 - over);
    for (const [sy, sh, y, h] of spans(q.y, q.h, top, rows, step)) {
      for (const [sx, sw, x, w] of spans(q.x, q.w, left, cols, step)) target.drawImage(ctx.canvas, sx, sy, sw, sh, x, y, w, h);
    }
  }
  target.globalAlpha = 1;
  target.fillStyle = cssColor(tint, over);
  target.fillRect(q.x, q.y, q.w, q.h);
  target.restore();
}
