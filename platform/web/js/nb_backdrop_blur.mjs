// Blurs what lies behind a panel, NBEX kind 5 (WEB_ABI.md, "Backdrop blur"), with Canvas 2D.
// WebKit has no `ctx.filter`, and sums of translucent `drawImage` calls round to 16 steps off in
// Chromium. So the averages are drawn, and the few texels that are left are blurred in JavaScript.
import { makeCanvas } from "./nb_text_shaper.mjs";

const maxBlurs = 4, maxTexels = 160000;

// Reads the entries of one packet, whose viewport is `width` by `height`; null for a broken one.
export function readBlurs(entries, width, height) {
  let pixels = 0;
  const blurs = [];
  for (const { kind, p, f } of entries) {
    if (kind !== 5) continue;
    const [sigma] = f, [, x, y, w, h, last, tint, low, high] = p, step = last & 0xffff;
    pixels += w * h;
    if (!(sigma > 0 && sigma <= 128 && sigma <= 8 * step) || ![1, 2, 4, 8, 16].includes(step) ||
        !w || !h || x + w > width || y + h > height || x % step || y % step || p[9] ||
        blurs.length === maxBlurs || pixels > 2 * width * height) return null;
    blurs.push({ sigma, x, y, w, h, tint, opacity: (last >>> 16) / 65535, key: `${high}:${low}`,
      ...texelsOf(sigma, step, x, y, w, h, width, height) });
  }
  return blurs;
}

// A deviation spans two to four texels. Over a very large source it may span one, which is up to
// 15 steps off on hard edges, because every texel costs time here. The source grows to whole texels
// of that size.
function texelsOf(sigma, step, x, y, w, h, width, height) {
  while (w * h > maxTexels * step * step && sigma >= 2 * step) step *= 2;
  const left = x - x % step, top = y - y % step;
  return { step, x: left, y: top,
    w: Math.min(width, Math.ceil((x + w) / step) * step) - left,
    h: Math.min(height, Math.ceil((y + h) / step) * step) - top };
}

const samePixels = (a, b) => ["sigma", "x", "y", "w", "h"].every(name => a[name] === b[name]);

const touches = (a, b) =>
  a.x < b.x + b.w && a.y < b.y + b.h && a.x + a.w > b.x && a.y + a.h > b.y;

function union(a, b) {
  const x = Math.min(a.x, b.x), y = Math.min(a.y, b.y);
  return { x, y, w: Math.max(a.x + a.w, b.x + b.w) - x, h: Math.max(a.y + a.h, b.y + b.h) - y };
}

// Grows the damage `rect` until it covers the source of every blur it touches: the canvas shows the
// panel there and no longer what lies behind it. Those with the key they had are only drawn again.
export function growDamage(rect, blurs, kept) {
  for (let i = 0; i < blurs.length; ++i) {
    const blur = blurs[i];
    if (kept.some(old => old.blur.key === blur.key && samePixels(old.blur, blur))) continue;
    if (kept.some(old => samePixels(old.blur, blur)) && !touches(blur, rect)) continue;
    const grown = union(rect, blur);
    if (grown.w * grown.h > rect.w * rect.h) {
      rect = grown;
      i = -1;
    }
  }
  return rect;
}

// The result of the last frame for each blur, where it still holds. `rect` is what is painted now,
// null for all of it.
export function reuseBlurs(rect, blurs, kept) {
  return blurs.map(blur => {
    const old = kept.find(old => samePixels(old.blur, blur) &&
      (old.blur.key === blur.key || (rect && !touches(blur, rect))));
    return old ? { ...old, blur } : null;
  });
}

function kernel(sigma, step) {
  // The averages and the stretch blur too: a box as wide as a texel, and a triangle twice as wide.
  const variance = (sigma / step) ** 2 - (step > 1 ? (1 - 1 / step ** 2) / 12 + 1 / 6 : 0);
  const half = [];
  for (let i = 0; i <= Math.ceil(3 * Math.sqrt(variance)); ++i) half.push(Math.exp(-i * i / (2 * variance)));
  const sum = half.reduce((a, b) => a + 2 * b, -half[0]);
  return Float32Array.from(half, v => v / sum);
}

// Blurs the rows of one channel and turns them into columns. Channels apart and nothing but
// Float32Array make this up to four times as fast in WebKit.
function blurRows(from, w, h, half) {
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

// Blurs what `source` holds by now: `{ blur, ctx }` with the texels, or null when it cannot be read,
// because the page drew an image of another origin on it.
export function drawBlur(source, blur) {
  const { sigma, step } = blur;
  let { x, y, w, h } = blur, from = source, left = step, ctx;
  do {
    const k = left > 1 ? 2 : 1, canvas = makeCanvas(Math.ceil(w / k), Math.ceil(h / k));
    left /= k;
    // Only the last one is read. Said of the others too, it would bring the source to the CPU.
    ctx = canvas.getContext("2d", { willReadFrequently: left === 1 });
    ctx.drawImage(from, x, y, w, h, 0, 0, w / k, h / k);
    [from, x, y, w, h] = [canvas, 0, 0, w / k, h / k];
  } while (left > 1);
  if (ctx.isContextLost?.()) throw new DOMException("No canvas for a blur", "InvalidStateError");
  const { width, height } = from;
  let image;
  try {
    image = ctx.getImageData(0, 0, width, height);
  } catch (error) {
    if (error.name !== "SecurityError") throw error;
    return null;
  }
  const half = kernel(sigma, step), { data } = image, plane = new Float32Array(width * height);
  for (let c = 0; c < 3; ++c) {
    for (let i = 0; i < plane.length; ++i) plane[i] = data[4 * i + c];
    const texels = blurRows(blurRows(plane, width, height, half), height, width, half);
    for (let i = 0; i < plane.length; ++i) data[4 * i + c] = texels[i];
  }
  for (let i = 3; i < data.length; i += 4) data[i] = 255;
  ctx.putImageData(image, 0, 0);
  return { blur, ctx };
}

// Fills `path` with the blur and the tint over it. Two layers with these opacities make what the
// two together make at `opacity`.
export function fillWithBlur(target, path, { blur, ctx }, cssColor) {
  const { x, y, step, tint, opacity } = blur, over = opacity * (tint >>> 24) / 255;
  target.save();
  target.clip(path);
  if (over < 1) {
    const { width, height } = ctx.canvas;
    target.globalAlpha = (opacity - over) / (1 - over);
    target.drawImage(ctx.canvas, x, y, width * step, height * step);
  }
  target.globalAlpha = 1;
  target.fillStyle = cssColor(tint, over);
  target.fillRect(x, y, blur.w, blur.h);
  target.restore();
}
