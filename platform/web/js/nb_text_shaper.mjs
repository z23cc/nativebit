import { packBytesU16 } from "./nb_wire.mjs";

const graphemes = new Intl.Segmenter(undefined, { granularity: "grapheme" });
const words = new Intl.Segmenter(undefined, { granularity: "word" });
const fallbackFamily = "system-ui, sans-serif";
const rtlLetter = "[\\p{Script=Arabic}\\p{Script=Hebrew}\\p{Script=Syriac}\\p{Script=Thaana}\\p{Script=Nko}\\p{Script=Adlam}]";
const rtlScript = new RegExp(rtlLetter, "u");
const strongText = new RegExp(`(?:${rtlLetter}\\p{M}*)+|(?:(?!${rtlLetter})\\p{L}\\p{M}*)+|\\p{N}+(?:[.,:/]\\p{N}+)*`, "gu");

function textDirection(text) {
  const firstLetter = text.match(/\p{Letter}/u)?.[0];
  return firstLetter && rtlScript.test(firstLetter) ? "rtl" : "ltr";
}

export function makeCanvas(width, height) {
  if (typeof OffscreenCanvas === "function") return new OffscreenCanvas(width, height);
  const canvas = document.createElement("canvas");
  canvas.width = width;
  canvas.height = height;
  return canvas;
}

export function configureText(ctx, size, { style, family }, direction) {
  ctx.font = `${style}${size}px ${family}`;
  ctx.textAlign = "left";
  ctx.textBaseline = "alphabetic";
  ctx.direction = direction;
}

// The largest index in [lo, last] that `fits`. `lo` does.
function longest(lo, last, fits) {
  let step = 1;
  let hi = Math.min(last, lo + step);
  while (hi < last && fits(hi)) {
    lo = hi;
    step *= 2;
    hi = Math.min(last, lo + step);
  }
  while (lo < hi) {
    const mid = Math.ceil((lo + hi) / 2);
    if (fits(mid)) lo = mid;
    else hi = mid - 1;
  }
  return lo;
}

function clusterEdges(text) {
  const edges = [...graphemes.segment(text)].map(part => part.index);
  edges.push(text.length);
  return edges;
}

// Yields where each soft line of `text` ends.
function* wrap(text, maxWidth, measure) {
  if (!(maxWidth > 0) || measure(0, text.length) <= maxWidth) {
    yield text.length;
    return;
  }
  const edges = clusterEdges(text);
  const wordEnds = new Set();
  for (const { index, segment } of words.segment(text)) {
    wordEnds.add(index + segment.length);
  }
  const last = edges.length - 1;
  for (let first = 0; first < last;) {
    let end = longest(first + 1, last, i => measure(edges[first], edges[i]) <= maxWidth);
    if (end < last) {
      for (let i = end; i > first; --i) {
        if (wordEnds.has(edges[i])) {
          end = i;
          break;
        }
      }
    }
    yield edges[end];
    first = end;
  }
}

// Canvas gives prefix widths but no visual runs, so styled lines are drawn in pieces of one
// direction. Returns [end, level] stretches: odd levels run right to left, as in UAX #9. Explicit
// embeddings are left to the canvas.
function directionLevels(text, start, direction) {
  const base = direction === "rtl" ? 1 : 0;
  const levels = [];
  let from = 0;
  const push = (to, level) => {
    if (to === from) return;
    from = to;
    if (levels.at(-1)?.[1] === level) levels.pop();
    levels.push([start + to, level]);
  };
  if (rtlScript.test(text) && !/\p{Bidi_Control}/u.test(text)) {
    let last = base;
    for (const { index, 0: part } of text.matchAll(strongText)) {
      const digits = /^\p{N}/u.test(part);
      const next = digits ? last : Number(rtlScript.test(part));
      const own = next || base * 2;
      push(index, next === last ? own : base);
      push(index + part.length, digits && (last || base) ? 2 : own);
      last = next;
    }
  }
  push(text.length, base);
  return levels;
}

// Sorted color and caret boundaries can share the same block convention.
// Keep whole graphemes together and avoid remeasuring an unbounded prefix.
function codeAdvance(ctx, line, segments) {
  const block = 128;
  let base = 0, width = 0;
  return offset => {
    if (offset === line.text.length) return line.width;
    while (offset > base + block) {
      const { index, segment } = segments.containing(base + block - 1);
      const end = index + segment.length;
      width += ctx.measureText(line.text.slice(base, end)).width;
      base = end;
    }
    return Math.min(line.width, width + ctx.measureText(line.text.slice(base, offset)).width);
  };
}

function piecePaintRanges(ctx, piece, colors, first) {
  const { text, start, width, direction } = piece;
  const end = start + text.length;
  if (colors[first].start >= end || width <= 0 || /\p{Bidi_Control}/u.test(text)) return [];

  configureText(ctx, piece.size, piece, direction);
  const segments = graphemes.segment(text);
  const advance = codeAdvance(ctx, piece, segments);
  const fractionAt = offset => {
    if (offset <= start) return 0;
    if (offset >= end) return 1;
    // The color at a cluster's first UTF-16 unit applies to the whole cluster.
    const { index, segment } = segments.containing(offset - start - 1);
    return advance(index + segment.length) / width;
  };
  const rtl = direction === "rtl";
  const ranges = [];
  let previous = 0;
  for (let i = first; i < colors.length && colors[i].start < end; ++i) {
    const { color } = colors[i];
    const from = Math.max(previous, fractionAt(colors[i].start));
    const to = fractionAt(colors[i].end);
    if (to <= from) continue;
    ranges.push(rtl ? [1 - to, 1 - from, color] : [from, to, color]);
    previous = to;
  }
  return rtl ? ranges.reverse() : ranges;
}

function paintRanges(ctx, lines, colors) {
  const ranges = new Map();
  let first = 0;
  for (const { pieces } of lines) {
    for (const piece of pieces) {
      // The "…" of a cut line has no text of its own and takes the last color before it.
      const at = piece.length ? piece.start : piece.start - 1;
      while (colors[first]?.end <= at) ++first;
      if (first === colors.length) return ranges;
      const own = piece.length ? piecePaintRanges(ctx, piece, colors, first)
        : colors[first].start <= at ? [[0, 1, colors[first].color]] : [];
      if (own.length) ranges.set(piece, own);
    }
  }
  return ranges;
}

function packFloats(values) {
  return packBytesU16(new Uint8Array(Float32Array.from(values).buffer));
}

function packMetrics(width, height, lines) {
  const view = new DataView(new ArrayBuffer(12 + lines.length * 44));
  view.setFloat32(0, width, true);
  view.setFloat32(4, height, true);
  view.setInt32(8, lines.length, true);
  let offset = 12;
  for (const line of lines) {
    view.setInt32(offset, line.start, true);
    view.setInt32(offset + 4, line.length, true);
    offset += 8;
    for (const value of [line.width, line.ascent, line.descent, line.leading, line.baseline,
      line.left, line.top, line.right, line.bottom]) {
      view.setFloat32(offset, value, true);
      offset += 4;
    }
  }
  return packBytesU16(new Uint8Array(view.buffer));
}

export function createShaper() {
  const ctx = makeCanvas(1, 1).getContext("2d");
  const shapes = new Map();
  const released = new Set();
  const families = new Map();
  const cells = new WeakMap();
  let accepted = new Set();
  let nextId = 1;
  let latestEpoch = 0;

  function setFontFamily(epoch, family) {
    const key = epoch >>> 0;
    if ((key < latestEpoch || (key === latestEpoch && nextId > 1)) &&
        family !== families.get(key)) {
      throw new RangeError("Cannot change a font family for an epoch already used");
    }
    families.set(key, family);
  }

  function familyAt(epoch) {
    let nearestEpoch = -1;
    let family = fallbackFamily;
    for (const [key, value] of families) {
      if (key <= epoch && key > nearestEpoch) {
        nearestEpoch = key;
        family = `${JSON.stringify(value)}, ${fallbackFamily}`;
      }
    }
    return family;
  }

  // `style` holds the words of `StyledText::packed`. Plain paragraphs leave it out.
  function shape(text, size, maxWidth, epoch, style = "", reuse = 0) {
    epoch >>>= 0;
    if (!Number.isFinite(size) || size <= 0 || nextId > 0xffffffff) return 0;
    latestEpoch = Math.max(latestEpoch, epoch);
    const u32 = new Uint32Array(Uint16Array.from(style, (_, i) => style.charCodeAt(i)).buffer);
    const f32 = new Float32Array(u32.buffer);
    const colors = [];
    const fonts = [];
    for (let i = 2; i < u32.length; i += 5) {
      const [start, end, face] = u32.subarray(i);
      if (face & 16) colors.push({ start, end, color: u32[i + 4] });
      if ((face & 15) !== (u32[0] & 15) || f32[i + 3] !== 1) {
        fonts.push({ start, end, face: `${face & 15}:${f32[i + 3]}` });
      }
    }
    const old = get(reuse);
    const { lines, metrics } = old?.styled && old.epoch === epoch ? old
      : layout(text, size, maxWidth, epoch, u32, fonts);
    const id = nextId++;
    shapes.set(id, Object.freeze({ epoch, lines, metrics, styled: style !== "",
      ranges: paintRanges(ctx, lines, colors) }));
    return id;
  }

  function layout(text, size, maxWidth, epoch, [flags, limit], fonts) {
    const ui = familyAt(epoch);
    const faces = new Map();
    const faceOf = key => {
      let face = faces.get(key);
      if (!face) {
        const [bits, scale] = key.split(":").map(Number);
        const weight = bits & 3;
        face = { size: size * scale, family: bits & 8 ? "monospace" : ui,
          style: `${bits & 4 ? "italic " : ""}${weight ? `${400 + weight * 100} ` : ""}` };
        faces.set(key, face);
      }
      return face;
    };
    const base = `${flags & 15}:1`;
    const ellipsis = flags & 32;
    const styled = flags !== undefined;
    const lines = [];
    let start = 0;
    let height = 0;
    let width = 0;
    let firstFont = 0;
    for (const hardLine of text.split("\n")) {
      const hardEnd = start + hardLine.length;
      const direction = textDirection(hardLine);
      const levels = styled ? directionLevels(hardLine, start, direction)
        : [[hardEnd, Number(direction === "rtl")]];
      while (fonts[firstFont]?.end <= start) ++firstFont;

      const split = (from, to) => {
        const pieces = [];
        let font = firstFont;
        let level = 0;
        do {
          while (fonts[font]?.end <= from) ++font;
          while (levels[level]?.[0] <= from) ++level;
          const run = fonts[font];
          const inside = run?.start <= from;
          const face = faceOf(inside ? run.face : base);
          const next = Math.min(to, (inside ? run.end : run?.start) ?? to, levels[level]?.[0] ?? to);
          const last = pieces.at(-1);
          const order = levels[level]?.[1] ?? Number(direction === "rtl");
          if (last?.face === face && last.level === order) last.end = next;
          else pieces.push({ start: from, end: next, face, level: order });
          from = next;
        } while (from < to);
        return pieces;
      };
      const measured = ({ start, end, face, level }, content = text.slice(start, end)) => {
        const direction = level & 1 ? "rtl" : "ltr";
        configureText(ctx, face.size, face, direction);
        const m = ctx.measureText(content);
        return { ...face, text: content, start, length: end - start, direction, level, x: 0,
          width: m.width, ascent: m.fontBoundingBoxAscent ?? face.size * 0.8,
          descent: m.fontBoundingBoxDescent ?? face.size * 0.2,
          left: -m.actualBoundingBoxLeft, top: -m.actualBoundingBoxAscent,
          right: m.actualBoundingBoxRight, bottom: m.actualBoundingBoxDescent };
      };
      const piecesOf = (from, to, cut) => {
        const parts = split(from, to);
        const pieces = parts.map(part => measured(part));
        if (cut) {
          pieces.push(measured({ ...parts.at(-1), start: to, end: to,
            level: Number(direction === "rtl") }, "…"));
        }
        return pieces;
      };
      const measure = (from, to, cut) =>
        piecesOf(start + from, start + to, cut).reduce((sum, piece) => sum + piece.width, 0);

      let from = 0;
      for (let to of wrap(hardLine, flags & 16 ? -1 : maxWidth, measure)) {
        const last = lines.length + 1 === limit;
        const cut = ellipsis && ((last && (to < hardLine.length || hardEnd + 1 < text.length)) ||
          (flags & 16 && maxWidth >= 0 && measure(0, hardLine.trimEnd().length) > maxWidth));
        if (cut) {
          const edges = clusterEdges(hardLine.slice(from));
          let end = maxWidth >= 0
            ? longest(0, edges.length - 1, i => measure(from, from + edges[i], true) <= maxWidth)
            : edges.length - 1;
          while (end > 0 && /\s/u.test(hardLine[from + edges[end] - 1])) --end;
          to = from + edges[end];
        }
        const line = placed(piecesOf(start + from, start + to, cut), height);
        lines.push(Object.freeze({ start: start + from, length: to - from, ...line }));
        width = Math.max(width, line.width);
        height += line.ascent + line.descent + line.leading;
        from = to;
        if (last) break;
      }
      if (lines.length === limit) break;
      start = hardEnd + 1;
    }
    return { lines: Object.freeze(lines), metrics: packMetrics(width, height, lines) };
  }

  // Puts the pieces of a line in visual order on one baseline.
  function placed(pieces, y) {
    const order = [...pieces];
    for (let level = 2; level > 0; --level) {
      for (let i = 0; i < order.length; ++i) {
        const from = i;
        while (order[i]?.level >= level) ++i;
        order.splice(from, i - from, ...order.slice(from, i).reverse());
      }
    }
    let width = 0;
    for (const piece of order) {
      piece.x = width;
      width += piece.width;
    }
    const most = pick => Math.max(...pieces.map(pick));
    const ascent = most(p => p.ascent);
    return { width, ascent, descent: most(p => p.descent), leading: 0, baseline: y + ascent,
      left: -most(p => -p.x - p.left), top: -most(p => -p.top),
      right: most(p => p.x + p.right), bottom: most(p => p.bottom), pieces };
  }

  function get(id) {
    return shapes.get(id >>> 0);
  }

  // Canvas exposes run widths but no glyph indices. Prefix advances approximate
  // caret positions in ligatures and in the mixed-direction lines of plain text.
  function cellsOf(line) {
    let out = cells.get(line);
    if (out) return out;
    out = [];
    for (const piece of line.pieces) {
      if (!piece.length) continue;
      const { text, start, width, direction, x } = piece;
      configureText(ctx, piece.size, piece, direction);
      const segments = graphemes.segment(text);
      const advance = piece.family === "monospace" ? codeAdvance(ctx, piece, segments)
        : offset => ctx.measureText(text.slice(0, offset)).width;
      const place = at => x + (direction === "rtl" ? width - at : at);
      let from = place(0);
      for (const { index, segment } of segments) {
        const end = index + segment.length;
        const to = place(advance(end));
        out.push({ start: start + index, end: start + end, from, to, piece, segment });
        from = to;
      }
    }
    cells.set(line, out);
    return out;
  }

  function shape_caret_x(id, index, utf16) {
    const line = get(id)?.lines[index];
    if (!line) return NaN;
    const all = cellsOf(line);
    return all.find(cell => utf16 < cell.end)?.from ?? all.at(-1)?.to ?? 0;
  }

  function shape_utf16_for_x(id, index, x) {
    const line = get(id)?.lines[index];
    if (!line || !Number.isFinite(x)) return -1;
    let offset = line.start;
    let nearest = Infinity;
    for (const cell of cellsOf(line)) {
      for (const [at, edge] of [[cell.start, cell.from], [cell.end, cell.to]]) {
        if (Math.abs(edge - x) < nearest) {
          nearest = Math.abs(edge - x);
          offset = at;
        }
      }
    }
    return offset;
  }

  function shape_glyph_utf16_for_x(id, index, x) {
    const line = get(id)?.lines[index];
    if (!line || !Number.isFinite(x) || x < line.left || x >= line.right) return -1;
    const all = cellsOf(line);
    if (all.length && !all[0].ink) {
      for (const cell of all) {
        configureText(ctx, cell.piece.size, cell.piece, cell.piece.direction);
        const metric = ctx.measureText(cell.segment);
        const origin = Math.min(cell.from, cell.to);
        cell.ink = { origin, left: origin - metric.actualBoundingBoxLeft,
          right: origin + metric.actualBoundingBoxRight };
      }
    }
    let hit;
    for (const cell of all) {
      const { origin, left, right } = cell.ink;
      if (x >= left && x < right &&
          (!hit || Math.abs(origin - x) < Math.abs(hit.ink.origin - x))) hit = cell;
    }
    return hit ? hit.start : -1;
  }

  function shape_line_spans_u16(id, index, start, end) {
    const line = get(id)?.lines[index];
    const spans = [];
    for (const { from, to } of (line ? cellsOf(line) : [])
      .filter(cell => cell.end > start && cell.start < end)
      .sort((a, b) => Math.min(a.from, a.to) - Math.min(b.from, b.to))) {
      const left = Math.min(from, to);
      const right = Math.max(from, to);
      if (left <= spans.at(-1) + 0.01) spans[spans.length - 1] = Math.max(right, spans.at(-1));
      else spans.push(left, right);
    }
    return packFloats(spans);
  }

  function release_shape(id, epoch) {
    id >>>= 0;
    if (get(id)?.epoch !== (epoch >>> 0)) return;
    if (accepted.has(id)) released.add(id);
    else shapes.delete(id);
  }

  function accept(ids) {
    accepted = ids;
    for (const id of released) {
      if (accepted.has(id)) continue;
      shapes.delete(id);
      released.delete(id);
    }
  }

  return {
    imports: {
      shape_paragraph: (text, size, maxWidth, epoch) => shape(text, size, maxWidth, epoch),
      shape_styled: shape,
      shape_read_metrics_u16: id => get(id)?.metrics ?? "",
      shape_caret_x,
      shape_utf16_for_x,
      shape_glyph_utf16_for_x,
      shape_line_spans_u16,
      release_shape,
    },
    setFontFamily,
    get,
    accept,
    get epoch() { return latestEpoch; },
  };
}
