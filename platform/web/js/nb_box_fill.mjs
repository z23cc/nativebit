// Draws an NBEX fill entry with Canvas 2D. The formulas are in WEB_ABI.md, "Box fills".
import { makeCanvas, userBox } from "./nb_text_shaper.mjs";

const channel = (rgba, i) => (rgba >>> (8 * i)) & 255;
const straight = rgba => [0, 1, 2, 3].map(i => channel(rgba, i));
const css = ([r, g, b, a]) => `rgba(${r}, ${g}, ${b}, ${a / 255})`;

// A straight colour between two, interpolated with premultiplied alpha.
function mix(from, to, t) {
  const alpha = from[3] + t * (to[3] - from[3]);
  if (!(alpha > 0)) return [0, 0, 0, 0];
  const color = [0, 1, 2].map(i => (from[i] * from[3] * (1 - t) + to[i] * to[3] * t) / alpha);
  return [...color, alpha];
}

// How far, in premultiplied channels, interpolating straight colours is off halfway.
function error(from, to) {
  const exact = mix(from, to, 0.5);
  return Math.max(...[0, 1, 2].map(i =>
    Math.abs(exact[i] - (from[i] + to[i]) / 2) * exact[3] / 255));
}

// Adds the stops of a canvas gradient that runs from `low` to `high`. Canvas interpolates straight
// colours, so a segment whose alpha changes is split until the difference cannot be seen.
function addStops(gradient, stops, low, high) {
  const place = t => Math.min(1, Math.max(0, (t - low) / (high - low)));
  const add = (t, color) => gradient.addColorStop(place(t), css(color));
  function segment(a, from, b, to, depth) {
    if (depth < 6 && error(from, to) > 0.4) {
      const middle = (a + b) / 2, color = mix(from, to, 0.5);
      segment(a, from, middle, color, depth + 1);
      segment(middle, color, b, to, depth + 1);
    } else {
      add(a, from);
      add(b, to);
    }
  }
  // Its first stop also colours what lies before `low`.
  add(low, low > stops[0][0] ? colorAt(stops, low) : straight(stops[0][1]));
  for (let i = 1; i < stops.length; ++i) {
    const [a, first] = stops[i - 1], [b, last] = stops[i];
    if (b < low || a > high) continue;
    let from = straight(first), to = straight(last);
    if (a === b) {
      add(a, from);
      add(b, to);
      continue;
    }
    // A clear end has no colour of its own.
    if (!from[3]) from = [...to.slice(0, 3), 0];
    if (!to[3]) to = [...from.slice(0, 3), 0];
    const start = Math.max(a, low), end = Math.min(b, high), at = t => mix(from, to, (t - a) / (b - a));
    segment(start, start === a ? from : at(start), end, end === b ? to : at(end), 0);
  }
  add(high, colorAt(stops, high));
}

function colorAt(stops, t) {
  let i = stops.length - 1;
  while (i >= 0 && stops[i][0] > t) --i;
  if (i < 0) return straight(stops[0][1]);
  if (i === stops.length - 1) return straight(stops[i][1]);
  const [a, from] = stops[i], [b, to] = stops[i + 1];
  return mix(straight(from), straight(to), (t - a) / (b - a));
}

// The places a canvas gradient runs between, none before `least`. It has to have a length. A jump
// at either end gets room beyond it, because WebKit colours what lies before a jump at the very
// start with the far side of it.
function range(stops, least = -Infinity) {
  const [[first], [second]] = stops, [[before], [last]] = stops.slice(-2);
  const room = last - first || 1;
  const low = Math.max(least, first === second ? first - room : first);
  const high = Math.max(least, before === last ? last + room : last);
  return high > low ? [low, high] : [low, low + 1];
}

function linear(ctx, cx, cy, [f0, gx, gy], stops) {
  const [low, high] = range(stops);
  const square = gx * gx + gy * gy;
  const [a, b] = [low, high].map(t => (t - f0) / square);
  const gradient = ctx.createLinearGradient(cx + a * gx, cy + a * gy, cx + b * gx, cy + b * gy);
  addStops(gradient, stops, low, high);
  return { style: gradient };
}

function radial(ctx, cx, cy, [f0, x, y, kx, ky], stops) {
  const [low, high] = range(stops, f0);
  // Canvas radii are circles, so an ellipse is a circle under a transform.
  const round = kx === ky, k = round ? kx : 1;
  const [ox, oy] = round ? [cx + x, cy + y] : [0, 0];
  const gradient = ctx.createRadialGradient(ox, oy, (low - f0) / k, ox, oy, (high - f0) / k);
  addStops(gradient, stops, low, high);
  return { style: gradient, matrix: round ? null : new DOMMatrix([1 / kx, 0, 0, 1 / ky, cx + x, cy + y]) };
}

function conic(ctx, cx, cy, [f0, x, y], stops) {
  const gradient = ctx.createConicGradient((-0.25 - f0) * 2 * Math.PI, cx + x, cy + y);
  addStops(gradient, stops, 0, 1);
  return { style: gradient };
}

// The stripes have one value along each line x + y, and the pixel centres of a page lie on
// integer ones. One texel for each, sheared over the box, gives every pixel its exact colour.
function stripes(ctx, cx, cy, { x, y, w, h }, [f0, width, period], [[, back], [, line]]) {
  const seen = userBox(ctx);
  const left = Math.max(seen.x, Math.floor(x)), top = Math.max(seen.y, Math.floor(y));
  const right = Math.min(seen.x + seen.w, Math.ceil(x + w)), bottom = Math.min(seen.y + seen.h, Math.ceil(y + h));
  if (right <= left || bottom <= top) return null;
  const length = right - left + bottom - top;
  const strip = makeCanvas(length, 1), target = strip.getContext("2d");
  const image = target.createImageData(length, 1);
  const from = straight(back), to = straight(line);
  const covered = u => {
    const k = Math.floor(u / period);
    return k * width + Math.min(u - k * period, width);
  };
  for (let i = 0; i < length; ++i) {
    const u = f0 + (left + top + i + 1 - cx - cy) * Math.SQRT1_2;
    image.data.set(mix(from, to, Math.min(1, covered(u + 0.5) - covered(u - 0.5))), 4 * i);
  }
  target.putImageData(image, 0, 0);
  const pattern = ctx.createPattern(strip, "repeat");
  pattern.setTransform(new DOMMatrix([1, 0, -1, 1, left + top + 0.5, 0]));
  return { style: pattern };
}

const shapes = [linear, radial, conic];

// What to fill the box `q` with, in canvas coordinates: a style, and for an ellipse the matrix it
// is laid out under. `null` when nothing of it can show. Its places are counted from `cx`, `cy`.
export function boxFill(ctx, q, { shape, numbers, stops }, cx = q.x + q.w / 2, cy = q.y + q.h / 2) {
  if (stops.every(([, rgba]) => !(rgba >>> 24))) return null;
  return shape === 3 ? stripes(ctx, cx, cy, q, numbers, stops) : shapes[shape](ctx, cx, cy, numbers, stops);
}

// Fills `path`, which lies in the box `q`.
export function fillPath(ctx, path, q, fill, { rule = "nonzero", cx, cy } = {}) {
  const paint = boxFill(ctx, q, fill, cx, cy);
  if (!paint) return;
  const { style, matrix } = paint;
  ctx.save();
  ctx.fillStyle = style;
  if (matrix) {
    const local = new Path2D();
    local.addPath(path, matrix.inverse());
    ctx.transform(matrix.a, 0, 0, matrix.d, matrix.e, matrix.f);
    ctx.fill(local, rule);
  } else ctx.fill(path, rule);
  ctx.restore();
}
