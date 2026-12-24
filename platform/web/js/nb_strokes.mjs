// Reads and draws an NBEX stroke entry with Canvas 2D. The rules are in WEB_ABI.md, "Strokes".
export const maxEntryStrokes = 65536;
export const maxFrameStrokes = 262144;

// A number a stroke may have; false for NaN.
const ok = v => v >= -1e9 && v <= 1e9;

// The strokes of an entry, or null when it breaks a rule. `first` is the byte its records begin at.
// The records stay in two views of one copy: sixteen words each. `room` is how many the frame may still have.
export function readStrokes(bytes, first, p, f, room = maxFrameStrokes) {
  const count = p[0], place = f.slice(2, 6);
  if (!(count >= 1 && count <= Math.min(maxEntryStrokes, room) && first + 64 * count <= bytes.length && place.every(ok) &&
      place[2] > 0 && place[3] > 0 && p[6] <= 65535) || p[7] || p[8] || p[9]) return null;
  const { buffer } = Uint8Array.from(bytes.subarray(first, first + 64 * count));
  const words = new Uint32Array(buffer), floats = new Float32Array(buffer);
  for (let at = 0; at < words.length; at += 16) {
    for (let k = 0; k < 13; ++k) if (!ok(floats[at + k])) return null;
    const start = floats[at + 8], end = floats[at + 9];
    const dash = floats[at + 10], gap = floats[at + 11], phase = floats[at + 12];
    const dashes = dash === 0 && gap === 0 && phase === 0 ||
      dash > 0 && gap > 0 && phase >= 0 && phase <= Math.fround(dash + gap) && start === end;
    const ends = words[at + 14];
    if (!(start >= 0 && end >= 0 && dashes) || ends > 4 || words[at + 15]) return null;
    if (ends === 4 && (dash > 0 || start !== end)) return null;
  }
  return { count, place, opacity: p[6] / 65535, words, floats };
}

export function sameStrokes(a, b) {
  return a.count === b.count && a.opacity === b.opacity && a.place.every((v, i) => v === b.place[i]) &&
    a.words.every((v, i) => v === b.words[i]);
}

// Calls `at(t, x, y)` for each cut of a cubic into straight pieces, as WEB_ABI.md has them.
function cuts([x0, y0, x1, y1, x2, y2, x3, y3], width, at) {
  const bend = Math.max(Math.hypot(x0 - 2 * x1 + x2, y0 - 2 * y1 + y2), Math.hypot(x1 - 2 * x2 + x3, y1 - 2 * y2 + y3));
  const steps = bend < 0.01 ? 1 : Math.min(128, Math.ceil(Math.sqrt(3 * (bend + width))));
  for (let i = 0; i <= steps; ++i) {
    const t = i / steps, u = 1 - t;
    at(t, u * u * u * x0 + 3 * u * t * (u * x1 + t * x2) + t * t * t * x3,
      u * u * u * y0 + 3 * u * t * (u * y1 + t * y2) + t * t * t * y3);
  }
}

// The outline of a stroke whose width changes from `w0` to `w1`: canvas has no such stroke.
function taper(ctx, points, w0, w1) {
  const [x0, y0, x1, y1, x2, y2, x3, y3] = points, back = [];
  cuts(points, Math.max(w0, w1), (t, x, y) => {
    const u = 1 - t, half = (w0 * u + w1 * t) / 2;
    let dx = u * u * (x1 - x0) + 2 * u * t * (x2 - x1) + t * t * (x3 - x2);
    let dy = u * u * (y1 - y0) + 2 * u * t * (y2 - y1) + t * t * (y3 - y2);
    if (Math.hypot(dx, dy) < 1e-4) [dx, dy] = t < 0.5 ? [x2 - x0, y2 - y0] : [x3 - x1, y3 - y1];
    if (Math.hypot(dx, dy) < 1e-4) [dx, dy] = [x3 - x0, y3 - y0];
    const k = half / (Math.hypot(dx, dy) || 1);
    if (t) ctx.lineTo(x - dy * k, y + dx * k);
    else ctx.moveTo(x - dy * k, y + dx * k);
    back.push([x + dy * k, y - dx * k]);
  });
  while (back.length) ctx.lineTo(...back.pop());
  ctx.closePath();
}

// The dashes of a stroke one by one, for a scale that is not the same both ways: they are lengths in units, and
// canvas measures its own in pixels. Those outside `seen` are passed over at once.
function dashes(ctx, points, width, sx, sy, dash, gap, phase, seen) {
  const period = dash + gap;
  // The units before the piece at hand, and how far the last dash has come.
  let gone = 0, inked = -1, last;
  cuts(points, width, (t, x, y) => {
    if (last) {
      const [px, py] = last, dx = x - px, dy = y - py, long = Math.hypot(dx / sx, dy / sy);
      let from = 0, to = 1;
      for (const [p, d, low, size] of [[px, dx || 1e-9, seen.x, seen.w], [py, dy || 1e-9, seen.y, seen.h]]) {
        const a = (low - width - p) / d, b = (low + size + width - p) / d;
        [from, to] = [Math.max(from, Math.min(a, b)), Math.min(to, Math.max(a, b))];
      }
      const first = Math.floor((gone + from * long + phase) / period);
      const count = from < to ? Math.ceil((to - from) * long / period) + 1 : 0;
      for (let n = 0; n < count; ++n) {
        const start = (first + n) * period - phase - gone;
        const a = Math.max(start, 0) / long, b = Math.min(start + dash, long) / long;
        if (!(a < b)) continue;
        if (a > 0 || inked !== gone) ctx.moveTo(px + dx * a, py + dy * a);
        ctx.lineTo(px + dx * b, py + dy * b);
        inked = gone + b * long;
      }
      gone += long;
    }
    last = [x, y];
  });
}

// Strokes of one colour, width and kind of end in a row are one path. Only opaque ones: where two translucent
// strokes cross, the crossing is darker, and one path would paint it once.
export function drawStrokes(ctx, { place: [ox, oy, sx, sy], opacity, words, floats }, cssColor,
    seen = { x: 0, y: 0, w: ctx.canvas.width, h: ctx.canvas.height }) {
  const unit = Math.min(sx, sy);
  ctx.save();
  ctx.lineJoin = "round";
  ctx.beginPath();
  let color = -1, width = 0, cap = "butt", open = false;
  const flush = () => {
    if (open) ctx.stroke();
    ctx.beginPath();
    open = false;
  };
  for (let at = 0; at < words.length; at += 16) {
    const points = new Array(8);
    for (let k = 0; k < 8; k += 2) {
      points[k] = ox + floats[at + k] * sx;
      points[k + 1] = oy + floats[at + k + 1] * sy;
    }
    const [x0, y0, x1, y1, x2, y2, x3, y3] = points;
    const ink = words[at + 13], w0 = floats[at + 8], w1 = floats[at + 9], dash = floats[at + 10] * unit;
    const wide = Math.max(1, w0 * unit), alone = dash > 0 || (ink >>> 24) * opacity < 255;
    const ends = words[at + 14] === 4 ? "round" : "butt";
    if (alone || w0 !== w1 || ink !== color || wide !== width || ends !== cap) flush();
    let alpha = opacity, own = false;
    if (dash > 0) {
      // Dashes too short to be seen are a paler line, and thousands of them would be slow.
      const period = dash + floats[at + 11] * unit;
      if (period < 1) alpha *= dash / period;
      else if (sx !== sy) own = true;
      else {
        ctx.setLineDash([dash, period - dash]);
        ctx.lineDashOffset = floats[at + 12] * unit;
      }
    }
    ctx.globalAlpha = alpha;
    if (w0 !== w1) {
      ctx.fillStyle = cssColor(ink);
      taper(ctx, points, w0 * unit, w1 * unit);
      ctx.fill();
      ctx.beginPath();
      continue;
    }
    if (!open) {
      ctx.strokeStyle = cssColor(ink);
      ctx.lineWidth = wide;
      ctx.lineCap = ends;
    }
    if (own) dashes(ctx, points, wide, sx, sy, floats[at + 10], floats[at + 11], floats[at + 12], seen);
    else {
      if (!open || !(words[at + 14] & 1)) ctx.moveTo(x0, y0);
      // WebKit draws no ends on a curve without a length: a dot is a line too short to see.
      if (ends === "round" && points.every((v, k) => v === points[k % 2])) ctx.lineTo(x0 + 0.01, y0);
      else ctx.bezierCurveTo(x1, y1, x2, y2, x3, y3);
    }
    open = true;
    [color, width, cap] = [ink, wide, ends];
    if (alone) {
      flush();
      color = -1;
      if (dash > 0 && !own) ctx.setLineDash([]);
    }
  }
  flush();
  ctx.restore();
}
