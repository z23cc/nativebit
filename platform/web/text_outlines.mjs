// The browser side of `web_outlines` (docs/images.md): text in SVG pictures. A browser draws the
// installed fonts but gives no outlines of them, so each letter is drawn once, large, and traced.
// Pass `startApp` a `setup` that returns `connectOutlines()`, or spreads its hooks into those it
// returns.

// What a new letter costs in units of 10 ns. The app counts it before it asks for a line.
const letterWork = 30000;
// Letters are drawn with this many pixels to the em, side by side on one canvas of a fixed size.
const em = 128, side = 1024, gap = 3;
// The most pixels for a letter, so that `letterWork` holds for any glyph, and the most numbers that
// are kept of all outlines, which is more than one file can ask for.
const area = 24000, keptNumbers = 1 << 21;

const generic = /^(serif|sans-serif|monospace|cursive|fantasy|system-ui)$/i;
const system = /^(ui-sans-serif|-apple-system|BlinkMacSystemFont)$/i;
// These scripts join their letters, which only the font can do. A word of them is drawn as one.
const joined = /^[\p{sc=Arab}\p{sc=Syrc}\p{sc=Mong}\p{sc=Nko}\u0640]/u;
const mirrored = /\p{Bidi_M}/u;

function familyOf(name) {
  if (generic.test(name)) return name;
  if (system.test(name)) return "system-ui";
  return `"${name.replace(/["\\\p{Cc}]/gu, "")}"`;
}

// The borders of what is drawn in a part of `pixels`, as loops of points between them. Null for a
// glyph with colors of its own: the text is drawn in #f0f.
let next = new Int32Array(0);
function trace(pixels, x0, y0, w, h) {
  if (next.length < 2 * w * h) next = new Int32Array(2 * w * h).fill(-1);
  const alpha = (x, y) => pixels[(y0 + y) * side + x0 + x] >>> 24;
  const starts = [], loops = [];
  let colored = false;
  // Every piece of a border goes from one edge of the grid to another. Edge 2i leads from pixel i
  // to the right and 2i + 1 down.
  const link = (from, to) => { next[from] = to; starts.push(from); };
  for (let y = 0; y + 1 < h; y++) {
    let i = (y0 + y) * side + x0, a = 0, d = 0;
    for (let x = -1; x + 1 < w; x++, i++) {
      const pixel = pixels[i], b = pixel >>> 31, c = pixels[i + side] >>> 31;
      if (pixel >>> 24 > 200 && (pixel & 0xc0c0c0) !== 0xc000c0) colored = true;
      if (a !== b || b !== c || c !== d) {
        const top = 2 * (y * w + x), left = top + 1, right = top + 3, bottom = top + 2 * w;
        if (a && !d) link(b ? c ? bottom : right : top, left);
        if (b && !a) link(c ? d ? left : bottom : right, top);
        if (c && !b) link(d ? a ? top : left : bottom, right);
        if (d && !c) link(a ? b ? right : top : left, bottom);
      }
      a = b;
      d = c;
    }
  }
  for (const start of starts) {
    const loop = [];
    for (let edge = start; next[edge] >= 0;) {
      const x = (edge >> 1) % w, y = (edge >> 1) / w | 0, down = edge & 1;
      const a = alpha(x, y), t = (127.5 - a) / (alpha(x + 1 - down, y + down) - a);
      loop.push([x + (1 - down) * t, y + down * t]);
      const to = next[edge];
      next[edge] = -1;
      edge = to;
    }
    if (loop.length > 2) loops.push(loop);
  }
  return colored ? null : loops;
}

const minus = ([x, y], [u, v]) => [x - u, y - v];
const cross = ([x, y], [u, v]) => x * v - y * u;

// Long lines in the place of many short ones: each is as long as all points on its way are near.
function simplify(loop) {
  const out = [], n = loop.length, near = 0.12;
  for (let from = 0, to; from < n; from = to) {
    const [x, y] = loop[from];
    let low = -Infinity, high = Infinity, u = 0, v = 0;
    out.push(loop[from]);
    for (to = from + 1; to <= n; to++) {
      const dx = loop[to % n][0] - x, dy = loop[to % n][1] - y, far = Math.sqrt(dx * dx + dy * dy);
      if (far <= near) continue;
      if (!u && !v) u = dx, v = dy;
      const turn = Math.atan2(u * dy - v * dx, u * dx + v * dy), room = Math.asin(near / far);
      if (turn < low || turn > high) break;
      low = Math.max(low, turn - room);
      high = Math.min(high, turn + room);
    }
    to = Math.max(from + 1, to - 1);
  }
  return out;
}

// The pixels cut each corner off. A short line between two long ones is such a cut.
function sharpen(loop) {
  const n = loop.length, out = [];
  const way = i => minus(loop[(i + 1) % n], loop[(i + n) % n]);
  for (let i = 0; i < n; i++) {
    const before = way(i - 1), cut = way(i), after = way(i + 1), long = Math.hypot(...before);
    const t = cross(cut, after) / cross(before, after), [x, y] = loop[i];
    const isCut = n > 4 && Math.hypot(...cut) < 1.6 && long > 4 && Math.hypot(...after) > 4 && t > 0 && t * long < 2;
    out.push(isCut ? [x + before[0] * t, y + before[1] * t] : [x, y]);
    if (isCut) i++;
  }
  return out;
}

// Path commands of nb_outline.h: lines that meet at a small angle become a curve.
function commands(loops, point) {
  const out = [0];
  const add = (...numbers) => { out[0]++; out.push(...numbers); };
  for (const loop of loops) {
    const p = sharpen(simplify(loop)), n = p.length;
    if (n < 3) continue;
    const middle = i => point((p[i][0] + p[(i + 1) % n][0]) / 2, (p[i][1] + p[(i + 1) % n][1]) / 2);
    add(0, ...middle(n - 1));
    for (let i = 0; i < n; i++) {
      const a = minus(p[i], p[(i + n - 1) % n]), b = minus(p[(i + 1) % n], p[i]);
      const turn = Math.abs(Math.atan2(cross(a, b), a[0] * b[0] + a[1] * b[1]));
      if (turn < 0.5) add(2, ...point(...p[i]), ...middle(i));
      else add(1, ...point(...p[i])), add(1, ...middle(i));
    }
    add(4);
  }
  return out;
}

export function connectOutlines({ shaper } = {}) {
  function resolve(name, weight, italic) {
    return /^nb-app-[0-9]+$/.test(name)
      ? shaper?.appFamily?.(+name.slice(7), weight, italic) ?? "system-ui" : name;
  }
  const letters = new Intl.Segmenter(undefined, { granularity: "grapheme" });
  const outlines = new Map(), fonts = document.fonts;
  let host = null, line = null, ink = null, kept = 0, stale = false;
  const loading = () => { stale = true; };
  fonts.addEventListener("loading", loading);

  function start() {
    host = document.createElement("div");
    host.ariaHidden = "true";
    // Smoothing of the system makes letters bold, and only this property of the canvas turns it off.
    host.style.cssText = "all:initial;position:fixed;left:0;top:0;visibility:hidden;pointer-events:none;" +
      "contain:strict;width:1px;height:1px;-webkit-font-smoothing:antialiased";
    // The styles of the page stay outside.
    const inside = host.attachShadow({ mode: "closed" });
    line = document.createElement("div");
    line.style.cssText = "position:absolute;width:max-content;white-space:pre;" +
      "text-rendering:geometricPrecision;text-spacing-trim:space-all";
    const canvas = Object.assign(document.createElement("canvas"), { width: side, height: side });
    inside.append(line, canvas);
    document.documentElement.append(host);
    ink = canvas.getContext("2d", { willReadFrequently: true });
    if (ink) Object.assign(ink, { textRendering: "geometricPrecision", textAlign: "left", fillStyle: "#f0f" });
  }

  function measure(font, text) {
    ink.font = font;
    return ink.measureText(text);
  }

  // A missing family leaves the width to the next one in the list, whichever that is.
  function installed(name) {
    const family = familyOf(name), sample = "mwi0\u2708";
    return family[0] !== '"' || ["serif", "monospace"].some(other =>
      measure(`64px ${family}, ${other}`, sample).width !== measure(`64px ${other}`, sample).width);
  }

  // Where the browser puts the letters, from left to right, and which of them are drawn as one.
  function place(text, spans, rtl) {
    // WebKit answers for a letter in whole pixels, so the line is laid out large.
    const all = [], pieces = [], range = document.createRange(), grow = 1000 / Math.max(...spans.map(s => s.size));
    for (const span of spans) {
      let count = 0;
      for (const { segment, index } of letters.segment(text.slice(span.from, span.to))) {
        // To find a letter WebKit measures its element from the start, more than once.
        if (count++ % 64 === 0) {
          const piece = document.createElement("span");
          piece.style.font = span.large;
          piece.style.fontSize = `${span.size * grow}px`;
          piece.style.fontVariantLigatures = "none";
          pieces.push([piece, ""]);
        }
        const piece = pieces.at(-1);
        all.push({ span, at: span.from + index, text: segment, piece, start: piece[1].length, x: 0, rtl: false });
        piece[1] += segment;
      }
    }
    for (const [piece, part] of pieces) piece.textContent = part;
    line.style.direction = rtl ? "rtl" : "ltr";
    line.replaceChildren(...pieces.map(piece => piece[0]));
    const { left, width } = line.getBoundingClientRect();
    let word = null;
    for (const letter of all) {
      const node = letter.piece[0].firstChild, part = letter.text;
      range.setStart(node, letter.start);
      range.setEnd(node, letter.start + part.length);
      letter.x = (range.getBoundingClientRect().left - left) / grow;
      if (!joined.test(part)) {
        word = null;
      } else if (word?.span !== letter.span) {
        word = letter;
      } else {
        // All of the word goes to its first letter from the left.
        const whole = word.text + part;
        letter.text = "";
        if (letter.x < word.x) {
          word.text = "";
          word = letter;
        }
        word.text = whole;
      }
    }
    all.forEach((letter, i) => {
      if (!mirrored.test(letter.text)) return;
      const after = all[i + 1], before = all[i - 1];
      letter.rtl = after ? after.x < letter.x : before ? before.x > letter.x : rtl;
    });
    return { width: width / grow, all: all.sort((a, b) => a.x - b.x) };
  }

  const key = ({ span, rtl, text }) => `${span.flags & 4}/${span.font}\n${rtl ? "\u200f" : ""}${text}`;

  // Trace the letters that are new.
  function draw(all) {
    let cells = [], x = 0, y = 0, high = 0;
    const flush = () => {
      if (!cells.length) return;
      const pixels = new Uint32Array(ink.getImageData(0, 0, side, y + high).data.buffer);
      for (const { name, x, y, w, h, left, up, scale } of cells) {
        const loops = trace(pixels, x, y, w, h);
        const path = commands(loops ?? [], (u, v) => [(u + 0.5 - left) / scale, (v + 0.5 - up) / scale]);
        Object.assign(outlines.get(name), { colored: loops ? 0 : 1, path });
        kept += path.length;
      }
      cells = [];
      x = y = high = 0;
      ink.clearRect(0, 0, side, side);
    };
    for (const letter of all) {
      const name = key(letter), { font, large, size, flags } = letter.span;
      if (outlines.has(name)) continue;
      ink.direction = letter.rtl ? "rtl" : "ltr";
      const usual = measure(large, letter.text).width * size / 1000, box = measure(font, letter.text);
      // Letters of the system font take more space in a small size.
      outlines.set(name, { colored: 0, path: [0], more: box.width - usual });
      const up = box.actualBoundingBoxAscent, down = box.actualBoundingBoxDescent;
      // WebKit measures upright letters where it slants them itself.
      const lean = flags & 1 ? 0.3 * Math.max(up, down) : 0, left = box.actualBoundingBoxLeft + lean;
      const wide = left + box.actualBoundingBoxRight + lean, tall = up + down;
      // Printed text is examined at printer resolution. Screen glyphs keep their own cache.
      const density = flags & 4 ? 5 : 1;
      const scale = Math.min(em * density / size, (side - 3 * gap) / Math.max(wide, tall),
        density * Math.sqrt(area * letter.text.length / wide / tall));
      if (!(wide > 0 && tall > 0 && scale > 0 && scale < Infinity)) continue;
      const w = Math.ceil(wide * scale) + 2 * gap, h = Math.ceil(tall * scale) + 2 * gap;
      if (x + w > side) {
        y += high;
        x = high = 0;
      }
      if (y + h > side) flush();
      // Browsers put glyphs on whole pixels.
      const cell = { name, x, y, w, h, left: gap + Math.round(left * scale), up: gap + Math.round(up * scale), scale };
      ink.setTransform(scale, 0, 0, scale, x + cell.left, y + cell.up);
      ink.fillText(letter.text, 0, 0);
      ink.resetTransform();
      cells.push(cell);
      x += w;
      high = Math.max(high, h);
    }
    flush();
  }

  return {
    imports: {
      // As nb_outline.h describes it, with numbers as f32 in two code units.
      text_outline(text, families, packed, rtl) {
        if (!host) start();
        if (!ink) return "";
        if (!text) return installed(resolve(families, 400, 0)) ? pack([letterWork]) : "";
        // A letter may have come from another font than the one that loads.
        if (stale || kept > keptNumbers) outlines.clear(), kept = 0;
        stale = fonts.status === "loading";
        const numbers = unpack(packed), spans = [];
        const largest = numbers.reduce((most, v, i) => i % 5 === 2 ? Math.max(most, v) : most, 0);
        const zoom = largest < 8 || largest > 512 ? 64 / largest : 1;
        for (let i = 0, from = 0, start = 0; i < numbers.length; i += 5) {
          const [to, end, points, weight, flags] = numbers.slice(i, i + 5), size = points * zoom;
          const style = `${flags & 1 ? "italic " : ""}${weight} `;
          const family = `px ${familyOf(resolve(families.slice(start, end), weight, flags & 1))}, serif`;
          spans.push({ from, to, size, flags, large: `${style}1000${family}`, font: style + size + family });
          from = to;
          start = end;
        }
        const { width, all } = place(text, spans, rtl), out = [0];
        for (const { size, large } of spans) {
          const box = measure(large, "x"), k = size / 1000, x = box.actualBoundingBoxAscent * k;
          // A browser tells no more than the first three. The others are what most fonts have.
          out.push(box.fontBoundingBoxAscent * k, box.fontBoundingBoxDescent * k, x,
            0.1 * size, x / 2, 0.05 * size, 0.14 * size, 0.45 * size);
        }
        out.forEach((v, i) => { out[i] = v / zoom; });
        draw(all);
        out.push(all.length);
        let shift = 0;
        for (const letter of all) {
          const { colored, path, more } = outlines.get(key(letter));
          out.push(letter.at, (letter.x + shift) / zoom, 0, colored, path[0]);
          shift += more;
          for (let i = 1; i < path.length;) {
            const op = path[i++];
            out.push(op);
            for (let n = op > 2 ? 0 : op === 2 ? 4 : 2; n > 0; n--) out.push(path[i++] / zoom);
          }
        }
        out[0] = (width + shift) / zoom;
        return pack(out);
      },
    },
    dispose() {
      fonts.removeEventListener("loading", loading);
      host?.remove();
      outlines.clear();
    },
  };
}

function unpack(packed) {
  const units = Uint16Array.from({ length: packed.length }, (_, i) => packed.charCodeAt(i));
  return Array.from(new Float32Array(units.buffer));
}

function pack(numbers) {
  const units = new Uint16Array(Float32Array.from(numbers).buffer);
  let packed = "";
  for (let i = 0; i < units.length; i += 8192) packed += String.fromCharCode.apply(null, units.subarray(i, i + 8192));
  return packed;
}
