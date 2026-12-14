import { packBytesU16 } from "./nb_wire.mjs";

const graphemes = new Intl.Segmenter(undefined, { granularity: "grapheme" });
const words = new Intl.Segmenter(undefined, { granularity: "word" });
const fallbackFamily = "system-ui, sans-serif";
const rtlScript = /[\p{Script=Arabic}\p{Script=Hebrew}\p{Script=Syriac}\p{Script=Thaana}\p{Script=Nko}\p{Script=Adlam}]/u;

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

export function configureText(ctx, size, family, direction) {
  ctx.font = `${size}px ${family}`;
  ctx.textAlign = "left";
  ctx.textBaseline = "alphabetic";
  ctx.direction = direction;
}

function* wrap(text, maxWidth, ctx) {
  if (!(maxWidth > 0) || ctx.measureText(text).width <= maxWidth) {
    yield text;
    return;
  }
  const boundaries = [...graphemes.segment(text)].map(part => part.index);
  boundaries.push(text.length);
  const wordEnds = new Set();
  for (const { index, segment } of words.segment(text)) {
    wordEnds.add(index + segment.length);
  }

  for (let first = 0; first < boundaries.length - 1;) {
    const last = boundaries.length - 1;
    const start = boundaries[first];
    const fits = end => ctx.measureText(text.slice(start, boundaries[end])).width <= maxWidth;
    let lo = first + 1;
    let hi = Math.min(last, lo + 1);
    while (hi < last && fits(hi)) {
      lo = hi;
      hi = Math.min(last, first + 2 * (hi - first));
    }
    while (lo < hi) {
      const mid = Math.ceil((lo + hi) / 2);
      if (fits(mid)) lo = mid;
      else hi = mid - 1;
    }
    let end = lo;
    if (end < last) {
      for (let i = end; i > first; --i) {
        if (wordEnds.has(boundaries[i])) {
          end = i;
          break;
        }
      }
    }
    yield text.slice(start, boundaries[end]);
    first = end;
  }
}

function unpackSpans(packed) {
  const spans = [];
  const u32 = i => (packed.charCodeAt(i) | (packed.charCodeAt(i + 1) << 16)) >>> 0;
  for (let i = 0; i + 6 <= packed.length; i += 6) {
    spans.push({ start: u32(i), end: u32(i + 2), color: u32(i + 4) });
  }
  return spans;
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

function linePaintRanges(ctx, line, spans, first) {
  const { text, start, width, direction } = line;
  const end = start + text.length;
  if (spans[first].start >= end || width <= 0) return [];
  const rtl = direction === "rtl";
  // Canvas gives us prefix widths but no visual runs for mixed-direction text.
  if (/\p{Bidi_Control}/u.test(text) || (rtl
    ? /\p{Number}/u.test(text) || text.match(/\p{Letter}/gu)?.some(letter => !rtlScript.test(letter))
    : rtlScript.test(text))) return [];

  const segments = graphemes.segment(text);
  const advance = codeAdvance(ctx, line, segments);
  const fractionAt = offset => {
    if (offset <= start) return 0;
    if (offset >= end) return 1;
    // The color at a cluster's first UTF-16 unit applies to the whole cluster.
    const { index, segment } = segments.containing(offset - start - 1);
    return advance(index + segment.length) / width;
  };
  const ranges = [];
  let previous = 0;
  for (let i = first; i < spans.length && spans[i].start < end; ++i) {
    const span = spans[i];
    const from = Math.max(previous, fractionAt(span.start));
    const to = fractionAt(span.end);
    if (to <= from) continue;
    ranges.push(Object.freeze(rtl ? [1 - to, 1 - from, span.color] : [from, to, span.color]));
    previous = to;
  }
  return rtl ? ranges.reverse() : ranges;
}

function packMetrics(width, height, lines) {
  const view = new DataView(new ArrayBuffer(12 + lines.length * 44));
  view.setFloat32(0, width, true);
  view.setFloat32(4, height, true);
  view.setInt32(8, lines.length, true);
  let offset = 12;
  for (const line of lines) {
    view.setInt32(offset, line.start, true);
    view.setInt32(offset + 4, line.text.length, true);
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
  const carets = new WeakMap();
  const glyphs = new WeakMap();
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

  function shape_paragraph(text, size, maxWidth, epoch) {
    epoch >>>= 0;
    let nearestEpoch = -1;
    let family = fallbackFamily;
    for (const [key, value] of families) {
      if (key <= epoch && key > nearestEpoch) {
        nearestEpoch = key;
        family = `${JSON.stringify(value)}, ${fallbackFamily}`;
      }
    }
    return shapeParagraph(text, size, maxWidth, epoch, family, []);
  }

  function shape_code(text, size, maxWidth, epoch, packedSpans) {
    return shapeParagraph(text, size, maxWidth, epoch >>> 0, "monospace", unpackSpans(packedSpans));
  }

  function shapeParagraph(text, size, maxWidth, epoch, family, spans) {
    if (!Number.isFinite(size) || size <= 0 || nextId > 0xffffffff) return 0;
    latestEpoch = Math.max(latestEpoch, epoch);
    const lines = [];
    let firstSpan = 0;
    let start = 0;
    let height = 0;
    let width = 0;
    for (const hardLine of text.split("\n")) {
      const direction = textDirection(hardLine);
      configureText(ctx, size, family, direction);
      for (const line of wrap(hardLine, maxWidth, ctx)) {
        const m = ctx.measureText(line);
        const ascent = m.fontBoundingBoxAscent ?? size * 0.8;
        const descent = m.fontBoundingBoxDescent ?? size * 0.2;
        const leading = 0;
        const baseline = height + ascent;
        const metrics = { text: line, start, direction, width: m.width,
          ascent, descent, leading, baseline,
          left: -m.actualBoundingBoxLeft, top: -m.actualBoundingBoxAscent,
          right: m.actualBoundingBoxRight, bottom: m.actualBoundingBoxDescent };
        while (spans[firstSpan]?.end <= start) ++firstSpan;
        if (firstSpan < spans.length) {
          const ranges = linePaintRanges(ctx, metrics, spans, firstSpan);
          if (ranges.length) metrics.paintRanges = Object.freeze(ranges);
        }
        lines.push(Object.freeze(metrics));
        width = Math.max(width, m.width);
        height += ascent + descent + leading;
        start += line.length;
      }
      start++;
    }

    const id = nextId++;
    shapes.set(id, Object.freeze({ epoch, size, family, lines: Object.freeze(lines),
      metrics: packMetrics(width, height, lines) }));
    return id;
  }

  function get(id) {
    return shapes.get(id >>> 0);
  }

  function lineFor(id, index) {
    const shape = get(id);
    const line = shape?.lines[index];
    return line ? { shape, line } : null;
  }

  // Canvas exposes run widths but no glyph indices. Prefix advances approximate
  // caret positions in ligatures and mixed-direction runs.
  function caretStops(shape, line) {
    let stops = carets.get(line);
    if (stops) return stops;
    configureText(ctx, shape.size, shape.family, line.direction);
    const fromStart = x => line.direction === "rtl" ? line.width - x : x;
    stops = [{ offset: 0, x: fromStart(0) }];
    const segments = graphemes.segment(line.text);
    const advance = shape.family === "monospace" ? codeAdvance(ctx, line, segments)
      : offset => ctx.measureText(line.text.slice(0, offset)).width;
    for (const { index, segment } of segments) {
      const offset = index + segment.length;
      stops.push({ offset, x: fromStart(advance(offset)) });
    }
    carets.set(line, stops);
    return stops;
  }

  function shape_caret_x(id, index, utf16) {
    const record = lineFor(id, index);
    if (!record) return NaN;
    const { shape, line } = record;
    const stops = caretStops(shape, line);
    for (let i = 1; i < stops.length; ++i) {
      if (utf16 < line.start + stops[i].offset) return stops[i - 1].x;
    }
    return stops.at(-1).x;
  }

  function shape_utf16_for_x(id, index, x) {
    const record = lineFor(id, index);
    if (!record || !Number.isFinite(x)) return -1;
    const { shape, line } = record;
    const stops = caretStops(shape, line);
    let nearest = stops[0];
    for (const stop of stops) {
      if (Math.abs(stop.x - x) < Math.abs(nearest.x - x)) nearest = stop;
    }
    return line.start + nearest.offset;
  }

  function shape_glyph_utf16_for_x(id, index, x) {
    const record = lineFor(id, index);
    if (!record || !Number.isFinite(x)) return -1;
    const { shape, line } = record;
    if (x < line.left || x >= line.right) return -1;
    let spans = glyphs.get(line);
    if (!spans) {
      const stops = caretStops(shape, line);
      configureText(ctx, shape.size, shape.family, line.direction);
      spans = [];
      for (let i = 1; i < stops.length; ++i) {
        const prev = stops[i - 1];
        const next = stops[i];
        const metric = ctx.measureText(line.text.slice(prev.offset, next.offset));
        const origin = Math.min(prev.x, next.x);
        spans.push({ offset: prev.offset, left: origin - metric.actualBoundingBoxLeft,
          right: origin + metric.actualBoundingBoxRight, origin });
      }
      glyphs.set(line, spans);
    }
    let hit;
    for (const span of spans) {
      if (x >= span.left && x < span.right &&
          (!hit || Math.abs(span.origin - x) < Math.abs(hit.origin - x))) hit = span;
    }
    return hit ? line.start + hit.offset : -1;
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
      shape_paragraph,
      shape_code,
      shape_read_metrics_u16: id => get(id)?.metrics ?? "",
      shape_caret_x,
      shape_utf16_for_x,
      shape_glyph_utf16_for_x,
      release_shape,
    },
    setFontFamily,
    get,
    accept,
    get epoch() { return latestEpoch; },
  };
}
