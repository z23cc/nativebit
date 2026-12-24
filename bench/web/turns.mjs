// Draws the pictures of `platform/common/tests/turn_cases.inc` turned and holds them against their shapes, counted
// point by point, as `turn_pixels.h` does for the native hosts. A canvas blends the colours as they are written and
// not their light, so the points do too.

// The steps of every case: { name, steps: [[op, ...numbers]] }.
export function turnCases(source) {
  const cases = [];
  for (const [, op, words] of source.matchAll(/^([A-Z]+)\((.*)\)$/gm)) {
    if (op === "CASE") cases.push({ name: JSON.parse(words), steps: [] });
    else cases.at(-1).steps.push([op, ...words.split(",").map(Number)]);
  }
  return cases;
}

// Runs in the browser. Answers what failed, what was measured and, if `shown`, the pictures as data URLs by name.
export async function checkTurns({ cases, shown = false }) {
  const { createRenderer, inspectFrames } = await import("/platform/web/js/nb_canvas_renderer.mjs");
  const { createShaper } = await import("/platform/web/js/nb_text_shaper.mjs");
  const { packBytesU16 } = await import("/platform/web/js/nb_wire.mjs");
  const size = 96, points = 5, white = 0xffffffff, black = 0xff000000, middle = size / 2;
  const all = [-1000, -1000, 2000, 2000];
  const failures = [], pictures = {};
  const check = (ok, what) => { if (!ok) failures.push(what); };
  const bits = value => new Uint32Array(new Float32Array([value]).buffer)[0];
  const pack = words => packBytesU16(new Uint8Array(words.buffer));

  const canvas = document.createElement("canvas"), shaper = createShaper();
  const { damage } = inspectFrames(canvas), painter = createRenderer(canvas, shaper);
  const read = () => canvas.getContext("2d").getImageData(0, 0, size, size).data;
  const icon = painter.imports.register_r8_icon(24, 16, "\uffff".repeat(24 * 16 / 2), 24 * 16, 1);
  const generation = painter.imports.surface_device(), surface = painter.imports.surface_create(16, 16);
  const quarters = Uint32Array.from({ length: 256 }, (_, i) =>
    i >> 4 < 8 ? (i % 16 < 8 ? 0xffff0000 : 0xff00ff00) : i % 16 < 8 ? 0xff0000ff : 0xffffff00);
  check(painter.imports.surface_upload(surface, generation, 0, 0, 16, 16, pack(quarters)) === 1, "surface upload");
  const paragraph = shaper.imports.shape_paragraph("Turned\nFg8%W", 17, -1, 1);

  // From flat pixels to the window, [a, b, c, d, e, f] as a canvas has them.
  function turned(around, [degrees, skew, x, y]) {
    const angle = degrees * Math.PI / 180, k = Math.tan(skew * Math.PI / 180);
    const exact = degrees % 90 === 0 ? Math.round : v => v;
    const c = exact(Math.cos(angle)), s = exact(Math.sin(angle));
    const own = [c, s, k * c - s, k * s + c];
    own.push(x - x * own[0] - y * own[2], y - x * own[1] - y * own[3]);
    const [a, b, d, e, f, g] = around;
    return [0, 2, 4].flatMap(i => [own[i] * a + own[i + 1] * d + (i === 4 ? f : 0),
      own[i] * b + own[i + 1] * e + (i === 4 ? g : 0)]);
  }
  const upright = [1, 0, 0, 1, 0, 0];
  function back([a, b, c, d, e, f], x, y) {
    const area = a * d - b * c;
    return [((x - e) * d - (y - f) * c) / area, ((y - f) * a - (x - e) * b) / area];
  }

  // A renderer keeps a blur for its key, so every frame has another.
  let blurKey = 0;
  // One frame of `steps` in a group turned as `outer` says, or in none, cut by a round clip and a plain one.
  function draw(steps, outer, clear = white, change = () => {}) {
    const commands = [], quads = [], entries = [], records = [];
    let caps = 0;
    const entry = (kind, cap, words) => {
      caps |= cap;
      entries.push([kind, commands.length, ...words, ...Array(10 - words.length).fill(0)]);
    };
    const clip = ([x, y, w, h], radius = 0) => {
      if (radius) entry(1, 1, [x, y, w, h, radius, radius, radius, radius].map(bits));
      commands.push([0, x, y, w, h]);
    };
    const open = (matrix, flat) => {
      entry(8, 512, [...matrix, ...flat].map(bits));
      clip([0, 0, size, size]);
    };
    const quad = ([x, y, w, h], radius, fill, more = []) => {
      const words = [...[x, y, w, h, radius, radius, radius, radius].map(bits), fill, ...more];
      commands.push([2, quads.push([...words, ...Array(16 - words.length).fill(0)]) - 1, 1]);
    };
    clip([2, 2, size - 4, size - 4], 30);
    clip([9, 9, size - 18, size - 18]);
    const at = [outer ? turned(upright, outer) : upright];
    if (outer) open(at[0], all);
    for (const [op, ...v] of steps) {
      if (op === "BOX") quad(v, v[4], v[5], [v[7], ...[v[6], v[9]].map(bits), v[8], ...[v[11], v[10]].map(bits)]);
      else if (op === "CLIP") { at.push(at.at(-1)); clip(v, v[4]); }
      else if (op === "TURN") { at.push(turned(at.at(-1), v)); open(at.at(-1), v.slice(4)); }
      else if (op === "POP") { at.pop(); commands.push([1]); }
      else if (op === "GRADIENT" || op === "STRIPES") {
        const numbers = op === "GRADIENT" ? [0.5, 1 / v[2]] : [0, 3, 8];
        entry(4, 8, [2 << 8 | (op === "GRADIENT" ? 0 : 3), records.length / 2, ...numbers.map(bits)]);
        records.push(bits(0), v[5], bits(1), v[6]);
        quad(v, v[4], v[5]);
      } else if (op === "LINE") {
        entry(7, 256, [1, records.length / 2, 0, 0, bits(1), bits(1), 65535]);
        for (let i = 0; i < 8; ++i) records.push(bits(v[i % 2] + (v[2 + i % 2] - v[i % 2]) * (i >> 1) / 3));
        records.push(...[v[4], v[4], 0, 0, 0].map(bits), v[5], v[6] ? 4 : 0, 0);
        quad([0, 0, size, size], 0, 0);
      } else if (op === "ICON") { entry(2, 2, [icon, v[4], 65535]); quad(v, 0, 0); }
      else if (op === "PICTURE") { entry(3, 4, [surface, generation, 65535]); quad(v, v[4], 0); }
      else if (op === "TEXT") commands.push([3, paragraph, 0, 2, bits(v[0]), bits(v[1]), white, 65535]);
      else if (op === "BLUR") { entry(5, 64, [bits(v[5]), ...v.slice(0, 4), 0xffff0001, 0, ++blurKey]); quad(v, v[4], 0); }
    }
    for (let i = outer ? 0 : 1; i < 3; ++i) commands.push([1]);
    change(entries, commands);
    const start = 64 + 32 * commands.length;
    const base = new Uint32Array(start / 4 + 16 * quads.length);
    base.set([0x5046424e, 0x10001, 1, clear, size, size, bits(1), commands.length, quads.length, 64, start,
      base.byteLength]);
    commands.forEach((command, i) => base.set(command, 16 + 8 * i));
    base.set(quads.flat(), start / 4);
    const extra = new Uint32Array(8 + 12 * entries.length + records.length);
    extra.set([0x5845424e, 1, 1, caps, caps & 2 ? 1 : 0, entries.length, extra.byteLength, records.length / 2]);
    entries.forEach((words, i) => extra.set([words[1], words[0], ...words.slice(2)], 8 + 12 * i));
    extra.set(records, 8 + 12 * entries.length);
    return painter.imports.submit_frame_ext(pack(base), base.byteLength, pack(extra), extra.byteLength);
  }

  // How far (x, y) is outside a box, less than nothing inside it.
  function away([left, top, w, h], radius, x, y) {
    const dx = Math.abs(x - left - w / 2) - w / 2 + radius, dy = Math.abs(y - top - h / 2) - h / 2 + radius;
    return Math.min(Math.max(dx, dy), 0) + Math.hypot(Math.max(dx, 0), Math.max(dy, 0)) - radius;
  }
  // The part of a normal distribution over `v`, within 2e-7.
  function tail(v) {
    const t = 1 / (1 + 0.3275911 * Math.abs(v) / Math.SQRT2);
    const over = t * (0.254829592 + t * (-0.284496736 + t * (1.421413741 + t * (-1.453152027 + t * 1.061405429)))) *
      Math.exp(-v * v / 2) / 2;
    return v < 0 ? 1 - over : over;
  }
  const over = (on, color, part = 1) => {
    const alpha = part * (color >>> 24) / 255;
    for (let c = 0; c < 3; ++c) on[c] += ((color >>> 8 * c & 255) / 255 - on[c]) * alpha;
  };

  // What the point (x, y) of the window shows on white.
  function point(steps, outer, x, y) {
    const on = [1, 1, 1], at = [outer ? turned(upright, outer) : upright];
    const seen = [away([2, 2, size - 4, size - 4], 30, x, y) < 0 && away([9, 9, size - 18, size - 18], 0, x, y) < 0];
    let p = back(at[0], x, y);
    for (const [op, ...v] of steps) {
      if (op === "POP") { at.pop(); seen.pop(); p = back(at.at(-1), x, y); }
      else if (op === "CLIP") { at.push(at.at(-1)); seen.push(seen.at(-1) && away(v, v[4], ...p) < 0); }
      else if (op === "TURN") {
        at.push(turned(at.at(-1), v));
        p = back(at.at(-1), x, y);
        seen.push(seen.at(-1) && away(v.slice(4), 0, ...p) < 0);
      } else if (!seen.at(-1)) continue;
      else if (op === "BOX") {
        const far = away(v, v[4], ...p);
        if (far < 0) over(on, far < -v[6] ? v[5] : v[7]);
        else {
          const from = away(v, v[4], p[0] - v[10], p[1] - v[11]);
          over(on, v[8], v[9] ? tail(from / v[9]) : Number(from < 0));
        }
      } else if (op === "LINE") {
        const dx = v[2] - v[0], dy = v[3] - v[1], long = Math.hypot(dx, dy);
        const along = ((p[0] - v[0]) * dx + (p[1] - v[1]) * dy) / long;
        const across = ((p[1] - v[1]) * dx - (p[0] - v[0]) * dy) / long;
        const past = Math.max(-along, along - long, 0);
        if (v[6] ? Math.hypot(across, past) < v[4] / 2 : !past && Math.abs(across) < v[4] / 2) over(on, v[5]);
      } else if (away(v, op === "ICON" ? 0 : v[4], ...p) < 0) {
        const u = (p[0] - v[0]) / v[2], w = (p[1] - v[1]) / v[3];
        if (op === "ICON") over(on, v[4]);
        else if (op === "STRIPES") {
          const along = (p[0] - v[0] - v[2] / 2 + p[1] - v[1] - v[3] / 2) / Math.SQRT2;
          over(on, along - 8 * Math.floor(along / 8) < 3 ? v[6] : v[5]);
        } else if (op === "GRADIENT") {
          for (let c = 0; c < 3; ++c) {
            const from = v[5] >>> 8 * c & 255, to = v[6] >>> 8 * c & 255;
            on[c] = (from + (to - from) * u) / 255;
          }
        } else {
          // Between the middles of the two texels at the seam.
          const right = Math.min(Math.max(16 * u - 7.5, 0), 1), low = Math.min(Math.max(16 * w - 7.5, 0), 1);
          on[0] = (1 - low) * (1 - right) + low * right;
          on[1] = right;
          on[2] = low * (1 - right);
        }
      }
    }
    return on;
  }

  // A canvas without a GPU does not smooth the edges of a clip, so one pixel may be far off.
  const measured = [], limits = { most: 0.7, mean: 0.009 };
  function compare(name, steps, outer, image) {
    let most = 0, mean = 0, where;
    for (let y = 0; y < size; ++y) for (let x = 0; x < size; ++x) {
      const want = [0, 0, 0];
      for (let i = 0; i < points ** 2; ++i) {
        const on = point(steps, outer, x + (i % points + 0.5) / points, y + (Math.floor(i / points) + 0.5) / points);
        for (let c = 0; c < 3; ++c) want[c] += on[c] / points ** 2;
      }
      const off = Math.max(...want.map((v, c) => Math.abs(v - image[(y * size + x) * 4 + c] / 255)));
      mean += off / size ** 2;
      if (off > most) [most, where] = [off, [x, y]];
    }
    measured.push([name, most, mean]);
    check(most <= limits.most && mean <= limits.mean,
      `${name} is off by ${most.toFixed(3)} at ${where} and ${mean.toFixed(4)} on average`);
  }

  // The pixels of `image` turned back by quarters against `straight`. A canvas without a GPU smooths an edge along
  // x and one along y differently, so a few of its pixels differ.
  function compareQuarter(name, image, straight, n) {
    const last = size - 1, [level, most] = name === "text" ? [0, 0] : [32, 40];
    let apart = 0;
    for (let y = 0; y < size; ++y) for (let x = 0; x < size; ++x) {
      const [fx, fy] = [[last - y, x], [last - x, last - y], [y, last - x]][n - 1];
      const from = (fy * size + fx) * 4, to = (y * size + x) * 4;
      apart += [0, 1, 2, 3].some(c => Math.abs(image[from + c] - straight[to + c]) > level);
    }
    measured.push([`${name} by ${90 * n}`, apart]);
    check(apart <= most, `${apart} pixels of ${name} by ${90 * n} are not the upright ones`);
  }

  // A browser draws the glyphs anew at every angle, so the ink of each block of 8 pixels has to be what the upright
  // text has there, not each pixel.
  function compareText(name, outer, image, straight) {
    const matrix = turned(upright, outer), at = (x, y) => straight[(y * size + x) * 4] / 255 || 0;
    let most = 0, ink = 0;
    for (let top = 16; top < size - 16; top += 8) for (let left = 16; left < size - 16; left += 8) {
      let apart = 0;
      for (let y = top; y < top + 8; ++y) for (let x = left; x < left + 8; ++x) {
        const p = back(matrix, x + 0.5, y + 0.5).map(v => v - 0.5), [fx, fy] = p.map(Math.floor);
        const u = p[0] - fx, v = p[1] - fy;
        const want = (at(fx, fy) * (1 - u) + at(fx + 1, fy) * u) * (1 - v) +
          (at(fx, fy + 1) * (1 - u) + at(fx + 1, fy + 1) * u) * v;
        ink += want;
        apart += (image[(y * size + x) * 4] / 255 - want) / 64;
      }
      most = Math.max(most, Math.abs(apart));
    }
    measured.push([name, most, ink]);
    check(most <= 0.02 && ink > 100, `${name} is off by ${most.toFixed(3)} with ${ink.toFixed(0)} of ink`);
  }

  const text = { name: "text", steps: [["TEXT", 20, 28]] };
  const stripes = { name: "stripes", steps: [["STRIPES", 20, 24, 52, 40, 9, 0xff2040c0, 0xffffffff]] };
  for (const { name, steps } of [...cases, stripes, text]) {
    const clear = name === "text" ? black : white;
    check(draw(steps, null, clear) === 0, `${name} upright was refused`);
    const straight = read();
    if (name !== "text") compare(name, steps, null, straight);
    if (shown) pictures[`${name} 0`] = canvas.toDataURL();
    for (const [i, view] of [[90, 0], [180, 0], [270, 0], [30, 0], [-75, 0], [200, 25]].entries()) {
      const outer = [...view, middle, middle], label = `${name} ${view.join(" ")}`;
      check(draw(steps, outer, clear) === 0, `${label} was refused`);
      const image = read();
      if (i < 3) compareQuarter(name, image, straight, i + 1);
      else if (name === "text") compareText(label, outer, image, straight);
      else compare(label, steps, outer, image);
      if (shown) pictures[label] = canvas.toDataURL();
    }
  }

  // What breaks a rule is refused for good and leaves the picture.
  const refused = 4, box = [["BOX", 20, 30, 50, 20, 4, 0xff2040c0, 0, 0, 0, 0, 0, 0]], tilt = [30, 0, middle, middle];
  const half = [180, 0, middle, middle, 0, 0, size, size];
  const same = (a, b) => a.every((value, i) => value === b[i]);
  check(draw(box, tilt) === 0, "a turned box was refused");
  const kept = read();
  for (const [slot, value] of [[0, NaN], [1, 1], [0, 0], [4, Infinity], [8, -1], [3, 100]]) {
    check(draw(box, tilt, white, entries => { entries.at(-1)[2 + slot] = bits(value); }) === refused,
      `a turn with ${value} in ${slot} was not refused`);
  }
  check(draw(box, tilt, white, entries => { entries.at(-1)[1]++; }) === refused, "a turn on a box was not refused");
  const nested = n => [...Array(n).fill(["TURN", ...half]), ...box, ...Array(n).fill(["POP", 0])];
  check(draw(nested(5), null) === refused, "five turns in one another were not refused");
  const blur = ["BLUR", 20, 20, 40, 40, 0, 3];
  check(draw([["TURN", ...half], blur, ["POP", 0]], null) === refused, "a blur in a turned group was not refused");
  check(same(read(), kept), "a refused frame changed the picture");
  check(draw(nested(4), null) === 0, "four turns in one another were refused");

  // An upright frame is the same before a turned one and after it, and next to a group.
  check(draw(box, null) === 0, "an upright box was refused");
  const alone = read();
  check(draw(box, tilt) === 0 && damage.last.kind === "full", "a turned frame was painted in part");
  check(draw(box, null) === 0 && same(read(), alone), "a turned frame changed the next one");
  const corner = ["BOX", 12, 12, 5, 5, 0, white, 0, 0, 0, 0, 0, 0];
  check(draw([["TURN", ...half], corner, ["POP", 0], ...box], null) === 0 && same(read(), alone),
    "a turned group changed what follows it");
  check(draw([...box, blur], null) === 0, "a blur was refused");
  const blurred = read();
  check(!same(blurred, alone), "a blur shows nothing");
  check(draw([["TURN", ...half], corner, ["POP", 0], ...box, blur], null) === 0 && same(read(), blurred),
    "a turned group changed the blur after it");
  painter.dispose();
  return { failures, measured, pictures };
}
