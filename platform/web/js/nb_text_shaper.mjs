import { packBytesU16 } from "./nb_wire.mjs";

const graphemes = new Intl.Segmenter(undefined, { granularity: "grapheme" });
const words = new Intl.Segmenter(undefined, { granularity: "word" });
const fallbackFamily = "system-ui, sans-serif";
// What a line leaves out: nothing, some text, or some text with a "…" in its place.
const whole = 0, hidden = 1, dotted = 2;
// Bits of a run's face.
const runColored = 16, runBox = 32, baseBits = 0xff000f;
const plainStyle = { flags: 0, limit: 0, fonts: [], colors: [] };
const noParts = new Map();
// Marks that can turn the order of text that has only left-to-right letters.
const turnsText = /[\u061c\u200f\u202b\u202e\u2067]/;
const joiner = "[\\p{Script=Arabic}\\p{Script=Syriac}\\p{Script=Mongolian}\\p{Script=Nko}" +
  "\\p{Script=Mandaic}\\p{Script=Phags_Pa}\\p{Script=Adlam}\\u0640\\u200d]";
const joinsNext = new RegExp(joiner + "$", "u"), joinsLast = new RegExp("^" + joiner, "u");

// Every unit a letter of a right-to-left script can start with, and a few others.
const mayReadRtl = /[\u0590-\u08ff\ufb1d-\ufefc\ud802\ud803\ud83a\ud83b]/;
// The digits of Arabic belong to its script and still run left to right.
const digit = "(?![\\p{Script=Nko}\\p{Script=Adlam}])\\p{N}";
const arabicLetter = `(?!${digit})[\\p{Script=Arabic}\\p{Script=Syriac}\\p{Script=Thaana}\\u061b\\u061f]`;
const rtlLetter = `(?:${arabicLetter}|(?!${digit})[\\p{Script=Hebrew}\\p{Script=Nko}\\p{Script=Adlam}])`;
const number = `(?:${digit})+(?:[.,:/\\u060c\\u066b\\u066c](?:${digit})+)*`;
const sign = "[#$%\\u00a2-\\u00a5\\u00b0\\u066a\\u2030-\\u2034\\u20a0-\\u20cf]";
const arabicEnd = new RegExp(`${arabicLetter}\\p{M}*$`, "u");
const rtlStart = new RegExp(`^${rtlLetter}`, "u");
const letterStart = /^\p{L}/u;
const arabicDigit = /[\u0660-\u0669]/;
const numbers = new RegExp(number, "gu");
const strongText = new RegExp(`(?:${rtlLetter}\\p{M}*)+|(?:(?!${rtlLetter})\\p{L}\\p{M}*)+|` +
  `${sign}*${number}(?:[+\\-]${number})*${sign}*`, "gu");

// Where Chromium breaks the lines of a page: the classes of UAX 14 as far as they differ there, with Blink's own
// for ASCII. The first row that matches a character is its class, and the "#" in it are the rows, from the
// first to the last, that a line may start with after it. test_web_line_breaks.mjs compares every pair.
const quote = 16, closing = 21, opening = 22;
const breakRows = [
  [/[0-9A-Za-z@_^`]/, "..................##..##..##."],
  [/[#&=>*~]/, "..#...........#...##..##..##."],
  [/</, "..................##..##..##."],
  [/\//, "...............#..##..#######"],
  [/\|/, "..#...........##.###..#######"],
  [/[}!]/, "..#...........##..##..#######"],
  [/[)\],.:;\u060c]/, "..#...........##..##..######."],
  [/\?/, "###.#...####..##..##..#######"],
  [/-/, "###.#...##.#####.###..#######"],
  [/%/, "..#...........##..##..######."],
  [/\$/, "...............#..##..####.#."],
  [/[+\\]/, "..#...........##..##..####.#."],
  [/"/, "..#...........#.............."],
  [/'/, "............................."],
  [/[([{]/, "............................."],
  [/[\u00a1\u00bf\u201c]|(?![\u3008-\uff62])\p{Ps}/u, "............................."],
  [/(?!\u201d)[\p{Pi}\p{Pf}\u2060]/u, "............................."],
  [/[\u00a0\u2007\u2011\u202f]/, "............................."],
  [/\u00b4/, "...........................#."],
  [/[\u2014\u2e3a]/, "###......###..##..#...#######"],
  [/[\p{Zs}\u00ad\u0964\u0965\u2010\u2012\u2013\u2027\u2056]/u, "###......###..##.###..#######"],
  [/[\p{Pe}\u061b\u061f\u06d4\u2024-\u2026\u203c\u203d\u2047-\u2049\u201d\u3001\u3002\u3005\u303b\u303c\u309b-\u309e\u30fb\u30fd\u30fe\uff01\uff0c\uff0e\uff1a\uff1b\uff1f\uff61\uff64\uff65]/u,
    "###......###..##..##..#######"],
  [/\p{Ps}/u, "............................."],
  [/[\u301c\u30a0\p{RI}]/u, "###......###..##..##..#######"],
  [/[\u00a2\u00b0\u2030-\u2037\u2103\u2109\uff05\uffe0]/, ".........###..##..##..######."],
  [/[\p{Sc}\u00b1\u2116\u2212]/u, ".........###..##..##..####.#."],
  // Without the emoji that UAX 14 takes for letters, as U+2705.
  [/[\p{sc=Han}\p{sc=Hiragana}\p{sc=Katakana}\p{sc=Hangul}\u3000-\ua4cf\uff00-\uffef\u231a\u231b\u23f0-\u23f3\u2600-\u2603\u2614\u2615\u2618\u261a-\u261f\u2639-\u263b\u2668\u267f\u26bd-\u26c8\u26cd\u26cf-\u26d1\u26d3\u26d4\u26d8\u26d9\u26dc\u26df-\u26e1\u26ea\u26f1-\u26f5\u26f7-\u26fa\u26fd-\u2704\u2708-\u270d\u2764]|(?![\u{1f39c}\u{1f39d}\u{1f3b5}\u{1f3b6}\u{1f3bc}\u{1f4a0}\u{1f4a2}\u{1f4a4}\u{1f4af}\u{1f4b1}\u{1f4b2}\u{1f500}-\u{1f506}\u{1f517}-\u{1f524}\u{1f532}-\u{1f549}\u{1f5d4}-\u{1f5db}\u{1f5f4}-\u{1f5f9}\u{1f650}-\u{1f67f}\u{1f700}-\u{1f7d4}\u{1f800}-\u{1f8ff}])[\u{1f000}-\u{1f0ff}\u{1f200}-\u{1f9ff}\u{1fa70}-\u{1faff}]/u,
    "###.......##..##..##..##.####"],
  [/\ufffc/, "###.#...####..##..###.#####.#"],
  [/(?:)/, "..................##..##..##."],
];
const breakClasses = new Map();
function breakClass(character) {
  if (!breakClasses.has(character)) {
    breakClasses.set(character, breakRows.findIndex(([characters]) => characters.test(character)));
  }
  return breakClasses.get(character);
}
const lastCharacter = /([^\p{M}\u200d])[\p{M}\u200d]*$/u;
const wide = /(?!\p{RI})[\u1100-\u115f\u2e80-\ua4cf\uac00-\ud7a3\uf900-\ufaff\ufe30-\ufe6f\uff01-\uffe6\p{Emoji_Presentation}]/u;
// Scripts without blanks between their words.
const unspaced = /[\p{sc=Thai}\p{sc=Lao}\p{sc=Khmer}\p{sc=Myanmar}]/u;
// The blanks that hang past the end of their line, as on the desktops. Those without a break do not.
const blanks = new Set(" \t\v\f\r\u1680\u2000\u2001\u2002\u2003\u2004\u2005\u2006\u2008\u2009\u200a\u200b\u2028\u2029\u205f\u3000");

// Where the blanks at the end of `text` start.
function solidEnd(text) {
  let end = text.length;
  while (end > 0 && blanks.has(text[end - 1])) --end;
  return end;
}

// Asked at the edges of the characters a reader sees.
export function mayBreak(text, at) {
  const [last = "", before = ""] = lastCharacter.exec(text.slice(Math.max(0, at - 16), at)) ?? [];
  const next = String.fromCodePoint(text.codePointAt(at));
  if (blanks.has(next)) return false;
  if (/[ \t\u200b]/.test(before)) return true;
  if (unspaced.test(before) && unspaced.test(next)) return true;
  const previous = () => lastCharacter.exec(text.slice(Math.max(0, at - 32), at - last.length))?.[1] ?? "";
  let from = breakClass(before), to = breakClass(next);
  // A minus sign holds its number, a hyphen does not.
  if (before === "-" && /(?![\uff10-\uff19])\p{Nd}/u.test(next)) {
    return /\d/.test(next) && /[0-9A-Za-z]/.test(previous());
  }
  // Between two wide characters a quotation mark opens or closes, elsewhere nothing breaks beside it.
  if (from === quote && /\p{Pf}/u.test(before) && wide.test(previous()) && wide.test(next)) from = closing;
  if (to === quote && /\p{Pi}/u.test(next) && wide.test(before) && wide.test(text.slice(at + 1, at + 3))) {
    return from !== opening;
  }
  return breakRows[from][1][to] === "#";
}

function readsRtl(text) {
  const firstLetter = mayReadRtl.test(text) && text.match(/\p{Letter}/u)?.[0];
  return Boolean(firstLetter) && rtlStart.test(firstLetter);
}

export function makeCanvas(width, height) {
  if (typeof OffscreenCanvas === "function") return new OffscreenCanvas(width, height);
  const canvas = document.createElement("canvas");
  canvas.width = width;
  canvas.height = height;
  return canvas;
}

// A box of the canvas, which is all of it if not given, in the units `ctx` draws in. In a turned
// group it is the whole units around it.
export function userBox(ctx, box = { x: 0, y: 0, w: ctx.canvas.width, h: ctx.canvas.height }) {
  const matrix = ctx.getTransform();
  if (matrix.isIdentity) return box;
  const { a, b, c, d, e, f } = matrix.inverse(), { x, y, w, h } = box;
  return {
    x: Math.floor(a * x + c * y + e + Math.min(0, a * w) + Math.min(0, c * h)) - 1,
    y: Math.floor(b * x + d * y + f + Math.min(0, b * w) + Math.min(0, d * h)) - 1,
    w: Math.ceil(Math.abs(a * w) + Math.abs(c * h)) + 3,
    h: Math.ceil(Math.abs(b * w) + Math.abs(d * h)) + 3,
  };
}

export function configureText(ctx, { style, size, family }, direction) {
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

// The index of `offset` in the sorted `edges`.
function edgeIndex(edges, offset) {
  let lo = 0;
  let hi = edges.length - 1;
  while (lo < hi) {
    const mid = (lo + hi) >> 1;
    if (edges[mid] < offset) lo = mid + 1;
    else hi = mid;
  }
  return lo;
}

// Characters that never share a grapheme cluster with another of them, "\r\n" aside.
function standsAlone(unit) {
  return unit < 0x300 || (unit >= 0x5d0 && unit <= 0x5ea) || (unit >= 0x621 && unit <= 0x64a) ||
    (unit >= 0x3400 && unit <= 0x9fff);
}

// Every split of text goes through this: it moves an offset inside a grapheme cluster to its end,
// so a cluster belongs to what covers its first UTF-16 unit.
function clusterEnds(text) {
  let segments;
  return offset => {
    if (offset <= 0 || offset >= text.length) return offset;
    const before = text.charCodeAt(offset - 1);
    if (before !== 13 && standsAlone(before) && standsAlone(text.charCodeAt(offset))) return offset;
    segments ??= graphemes.segment(text);
    const { index, segment } = segments.containing(offset - 1);
    return index + segment.length;
  };
}

// Canvas gives prefix widths but no visual runs, so lines are drawn in pieces of one direction.
// Returns [end, level] stretches: odd levels run right to left. This is UAX #9 without explicit
// embeddings, which are left to the canvas, and without its rule for paired brackets.
function directionLevels(text, base) {
  if ((!base && !mayReadRtl.test(text)) || /\p{Bidi_Control}/u.test(text)) return [[text.length, base]];
  const levels = [];
  let from = 0;
  const push = (to, level) => {
    if (to === from) return;
    from = to;
    if (levels.at(-1)?.[1] === level) levels.pop();
    levels.push([to, level]);
  };
  // Text without a direction takes the one on both of its sides, or else that of the line.
  let side = base;
  const place = (start, end, next, level) => {
    push(start, next === side ? next || base * 2 : base);
    push(end, level);
    side = next;
  };
  let letters = base;
  let arabic = false;
  for (const { index, 0: part } of text.matchAll(strongText)) {
    if (rtlStart.test(part) || letterStart.test(part)) {
      letters = Number(rtlStart.test(part));
      arabic = arabicEnd.test(part);
      place(index, index + part.length, letters, letters || base * 2);
    } else if (arabic || arabicDigit.test(part)) {
      // Only European numbers include their signs.
      for (const { index: at, 0: value } of part.matchAll(numbers)) {
        place(index + at, index + at + value.length, 1, 2);
      }
    } else {
      place(index, index + part.length, letters, letters || base ? 2 : 0);
    }
  }
  push(text.length, base);
  return levels;
}

// Sorted color and caret boundaries can share the same block convention.
// Keep whole graphemes together and avoid remeasuring an unbounded prefix.
function codeAdvance(ctx, line, clusterEnd) {
  const block = 128;
  let base = 0, width = 0;
  return offset => {
    if (offset === line.text.length) return line.width;
    while (offset > base + block) {
      const end = clusterEnd(base + block);
      width += ctx.measureText(line.text.slice(base, end)).width;
      base = end;
    }
    return Math.min(line.width, width + ctx.measureText(line.text.slice(base, offset)).width);
  };
}

// Whether drawing the text on both sides of a cut on its own could change its glyphs.
function tied(before, after) {
  return (joinsNext.test(before) && joinsLast.test(after)) ||
    (/\p{M}$/u.test(before) && /^[\p{L}\p{M}]/u.test(after));
}

// The parts a piece with colors of its own is drawn in, or null when it takes none: each is a list
// of [end, color] and starts where the one before ends. A null color is that of the whole text.
// Text is cut where its color changes, so a glyph keeps its color wherever it leans, but joined
// letters stay in one part.
function pieceParts({ text, start, width, direction }, colors, first) {
  if (colors[first].start >= start + text.length || width <= 0) return null;
  const clusterEnd = clusterEnds(text);
  const spans = [];
  let at = 0;
  const push = (end, color) => {
    if (end <= at) return;
    if (spans.at(-1)?.[1] === color) spans.at(-1)[0] = end;
    else spans.push([end, color]);
    at = end;
  };
  for (let i = first; i < colors.length && colors[i].start < start + text.length; ++i) {
    push(clusterEnd(colors[i].start - start), null);
    push(clusterEnd(Math.min(text.length, colors[i].end - start)), colors[i].color);
  }
  push(text.length, null);
  // The order of glyphs that marks of direction ask for is known only when they change none.
  if (spans.length > 1 && /\p{Bidi_Control}/u.test(text) &&
      (direction === "rtl" || mayReadRtl.test(text) || turnsText.test(text))) return null;
  if (spans.length === 1 && spans[0][1] === null) return null;
  const parts = [];
  let joined = false;
  for (const span of spans) {
    if (joined) parts.at(-1).push(span);
    else parts.push([span]);
    joined = tied(text.slice(Math.max(0, span[0] - 2), span[0]), text.slice(span[0], span[0] + 2));
  }
  return { parts, key: spans.join() };
}

// Where the parts of a piece lie, in points, when `ctx` has its font: `[text, x, width, stretches]`
// with `[from, to, color]` for each color, as shares of the width.
export function placeParts(ctx, piece, parts) {
  const { text, direction } = piece;
  const [[, color]] = parts[0];
  if (parts.length === 1 && parts[0].length === 1) return [[text, 0, 1, [[0, 1, color]]]];
  const rtl = direction === "rtl";
  const { width } = ctx.measureText(text);
  const advance = codeAdvance(ctx, { text, width }, clusterEnds(text));
  let from = 0, low = 0;
  return parts.map(part => {
    const edges = [low, ...part.map(([end]) => advance(end))];
    const to = part.at(-1)[0], high = edges.at(-1), content = text.slice(from, to);
    // Kerning with the glyph before a cut moves what follows. There is none next to a space.
    const kerned = !rtl && from > 0 && !/\s/.test(text.slice(from - 1, from + 1));
    const x = rtl ? width - high : kerned ? high - ctx.measureText(content).width : low;
    const share = edge => high > low ? (edge - low) / (high - low) : 0;
    const stretches = part.map(([, color], i) => rtl ? [1 - share(edges[i + 1]), 1 - share(edges[i]), color]
      : [share(edges[i]), share(edges[i + 1]), color]);
    const placed = [content, x, high - low, rtl ? stretches.reverse() : stretches];
    from = to;
    low = high;
    return placed;
  });
}

function paintParts(lines, colors) {
  if (!colors.length) return noParts;
  const parts = new Map();
  let first = 0;
  for (const { pieces } of lines) {
    for (const piece of pieces) {
      // The "…" of a cut line has no text of its own and takes the last color before it.
      const at = piece.length ? piece.start : piece.start - 1;
      while (colors[first]?.end <= at) ++first;
      if (first === colors.length) return parts;
      const { color } = colors[first];
      const own = piece.length ? pieceParts(piece, colors, first)
        : colors[first].start <= at ? { parts: [[[piece.text.length, color]]], key: String(color) } : null;
      if (own) parts.set(piece, own);
    }
  }
  return parts;
}

// `style` holds the words of `StyledText::packed`.
function unpackStyle(style) {
  const units = new Uint16Array(style.length);
  for (let i = 0; i < units.length; ++i) units[i] = style.charCodeAt(i);
  const u32 = new Uint32Array(units.buffer);
  const f32 = new Float32Array(units.buffer);
  const [flags, limit] = u32;
  const colors = [];
  const fonts = [];
  const extra = (flags >> 6) & 1;
  // Without a spacing word a run is no box, and one that is no number counts as 0.
  const faceBits = extra ? baseBits | runBox : baseBits;
  const spacingAt = i => extra && Number.isFinite(f32[i]) ? f32[i] : 0;
  const spacing = spacingAt(2);
  for (let i = 2 + extra; i + 5 + extra <= u32.length; i += 5 + extra) {
    const gap = spacingAt(i + 5);
    const start = u32[i], end = u32[i + 1], face = u32[i + 2], scale = f32[i + 3];
    if (face & runColored) colors.push({ start, end, color: u32[i + 4] });
    if ((face & faceBits) !== (flags & baseBits) || scale !== 1 || gap !== spacing) {
      fonts.push({ start, end, face: `${face & faceBits}:${scale}:${gap}` });
    }
  }
  return { flags, limit, fonts, colors, spacing };
}

function packFloats(values) {
  return packBytesU16(new Uint8Array(Float32Array.from(values).buffer));
}

function packMetrics(width, height, lines) {
  const view = new DataView(new ArrayBuffer(12 + lines.length * 48));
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
    view.setInt32(offset, line.cut, true);
    offset += 4;
  }
  return packBytesU16(new Uint8Array(view.buffer));
}

export function createShaper() {
  const ctx = makeCanvas(1, 1).getContext("2d");
  const shapes = new Map();
  const released = new Set();
  const families = new Map();
  const app = {};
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

  function shape(text, size, maxWidth, epoch, style = "", reuse = 0) {
    epoch >>>= 0;
    if (!Number.isFinite(size) || size <= 0 || nextId > 0xffffffff) return 0;
    latestEpoch = Math.max(latestEpoch, epoch);
    const unpacked = style ? unpackStyle(style) : plainStyle;
    const old = get(reuse);
    const { lines, metrics } = old?.epoch === epoch ? old
      : layout(text, size, maxWidth, epoch, unpacked);
    const id = nextId++;
    shapes.set(id, { epoch, lines, metrics, parts: paintParts(lines, unpacked.colors) });
    return id;
  }

  // A negative `maxWidth` has no limit, and 0 is the narrowest box: one cluster on each line.
  function layout(text, size, maxWidth, epoch, { flags, limit, fonts, spacing = 0 }) {
    const ui = familyAt(epoch);
    const faces = new Map();
    const faceOf = (bits, scale, gap = spacing) => {
      const weight = bits & 3;
      return { gap, box: Boolean(bits & runBox), size: size * scale, family: bits & 8 ? "monospace" :
        app.resolve?.(bits >>> 16, 400 + weight * 100, (bits >> 2) & 1) ?? ui,
        style: `${bits & 4 ? "italic " : ""}${weight ? `${400 + weight * 100} ` : ""}` };
    };
    const baseFace = faceOf(flags & baseBits, 1);
    for (const { face } of fonts) {
      if (!faces.has(face)) faces.set(face, faceOf(...face.split(":").map(Number)));
    }
    // Setting the font of a canvas costs more than measuring a word in it.
    let currentFace, currentLevel;
    const metricsOf = (face, level, content) => {
      if (face !== currentFace || level !== currentLevel) {
        configureText(ctx, face, level & 1 ? "rtl" : "ltr");
        currentFace = face;
        currentLevel = level;
      }
      return ctx.measureText(content);
    };
    const pieceOf = (face, level, content, at, length) => {
      const m = metricsOf(face, level, content);
      const width = face.box ? face.gap : content && face.gap ? Math.max(0, m.width + face.gap) : m.width;
      const shift = level & 1 ? width - m.width : 0;
      return { face, shift, box: face.box, size: face.size, style: face.style, family: face.family,
        text: content, start: at, length, direction: level & 1 ? "rtl" : "ltr", level, x: 0,
        width, ascent: m.fontBoundingBoxAscent ?? face.size * 0.8,
        descent: m.fontBoundingBoxDescent ?? face.size * 0.2,
        // An inline box has no ink to draw, but all of its width is there to hit.
        ...(face.box ? { left: 0, top: 0, right: width, bottom: 0 }
          : { left: shift - m.actualBoundingBoxLeft, top: -m.actualBoundingBoxAscent,
            right: shift + m.actualBoundingBoxRight, bottom: m.actualBoundingBoxDescent }) };
    };

    const ellipsis = flags & 32;
    const wraps = maxWidth >= 0 && !(flags & 16);
    const lines = [];
    let start = 0;
    let height = 0;
    let width = 0;
    let font = 0;
    const add = (from, length, cut, pieces) => {
      // A field that does not wrap scrolls to a caret behind its blanks, by the width of its text.
      const line = wraps ? placed(pieces, height, from, length, cut, hanging(pieces, metricsOf), maxWidth)
        : placed(pieces, height, from, length, cut, 0, Infinity);
      lines.push(line);
      width = Math.max(width, line.width);
      height += line.ascent + line.descent + line.leading;
    };

    // The stretches of one font and direction in a hard line. There is always one.
    const runsOf = (hardLine, base) => {
      const { length } = hardLine;
      const levels = directionLevels(hardLine, base);
      while (fonts[font]?.end <= start) ++font;
      if (!spacing && levels.length === 1 && !(fonts[font]?.start < start + Math.max(length, 1))) {
        return [{ start: 0, end: length, face: baseFace, level: levels[0][1] }];
      }
      const clusterEnd = clusterEnds(hardLine);
      const runs = [];
      let level = 0;
      let from = 0;
      do {
        while (fonts[font]?.end <= start + from) ++font;
        while (levels[level]?.[0] <= from) ++level;
        const own = fonts[font]?.start <= start + from ? fonts[font] : undefined;
        const face = own ? faces.get(own.face) : baseFace;
        const order = levels[level]?.[1] ?? base;
        const fontEnd = (own ? own.end : fonts[font]?.start ?? Infinity) - start;
        const end = clusterEnd(Math.min(length, face.gap ? from + 1 : fontEnd, levels[level]?.[0] ?? length));
        const last = runs.at(-1);
        if (!face.gap && last?.face === face && last.level === order) last.end = end;
        else runs.push({ start: from, end, face, level: order });
        from = end;
      } while (from < length);
      return runs;
    };

    const breakLine = (hardLine, base, runs, more) => {
      const { length } = hardLine;
      let edges, wordEnds;
      let firstRun = 0;
      const wholeRun = run =>
        run.piece ??= pieceOf(run.face, run.level, hardLine.slice(run.start, run.end),
          start + run.start, run.end - run.start);
      const part = (run, level, from, to) =>
        level === run.level && from === run.start && to === run.end ? wholeRun(run)
          : pieceOf(run.face, level, hardLine.slice(from, to), start + from, to - from);

      const piecesOf = (from, to, dots) => {
        const pieces = [];
        // Blanks at the end of a line stay at its reading end.
        const solid = runs.length > 1 ? from + solidEnd(hardLine.slice(from, to)) : to;
        let { face } = runs[firstRun];
        for (let i = firstRun; i < runs.length && runs[i].start < to; ++i) {
          const run = runs[i];
          const a = Math.max(from, run.start);
          const b = Math.min(to, run.end);
          const mid = run.level === base ? b : Math.min(b, Math.max(a, solid));
          if (mid > a) pieces.push(part(run, run.level, a, mid));
          if (b > mid) pieces.push(part(run, base, mid, b));
          ({ face } = run);
        }
        // After an inline box the "…" is that of the paragraph.
        if (face.box) face = baseFace;
        if (dots || !pieces.length) pieces.push(pieceOf(face, base, dots ? "…" : "", start + to, 0));
        return pieces;
      };
      const widthOf = pieces => pieces.reduce((sum, piece) => sum + piece.width, 0);

      // The last cluster edge up to which the text from `from` fits. One cluster always does.
      const fit = from => {
        let room = maxWidth;
        let at = from;
        for (let i = firstRun; i < runs.length; ++i) {
          const run = runs[i];
          if (at === run.start && wholeRun(run).width <= room) {
            room -= run.piece.width;
            at = run.end;
            continue;
          }
          edges ??= clusterEdges(hardLine);
          if (run.face.gap) return at === from ? run.end : at;
          const first = edgeIndex(edges, at);
          const upTo = edge => metricsOf(run.face, run.level, hardLine.slice(at, edges[edge])).width;
          const last = longest(first + (at === from), edgeIndex(edges, run.end),
            edge => upTo(edge) <= room);
          if (edges[last] < run.end) return edges[last];
          room -= upTo(last);
          at = run.end;
        }
        return length;
      };
      const softEnd = from => {
        const most = fit(from);
        if (most === length) return most;
        let last = edgeIndex(edges, most);
        while (edges[last] < length && blanks.has(hardLine[edges[last + 1] - 1])) ++last;
        const end = edges[last];
        if (end === length) return end;
        wordEnds ??= new Set(Array.from(words.segment(hardLine),
          ({ index, segment }) => index + segment.length));
        let split;
        for (let i = last; edges[i] > from; --i) {
          if (!mayBreak(hardLine, edges[i])) continue;
          if (wordEnds.has(edges[i])) return edges[i];
          // Within a word that fits on no line, but not before the comma after it.
          split ??= edges[i];
        }
        return split ?? end;
      };
      // The longest start that fits with a "…" in its own font, or without one when it never does.
      const shorten = from => {
        const most = maxWidth >= 0 ? fit(from) : length;
        edges ??= clusterEdges(hardLine);
        for (let i = edgeIndex(edges, most); ; --i) {
          const to = from + hardLine.slice(from, edges[i]).trimEnd().length;
          const pieces = piecesOf(from, to, true);
          if (maxWidth < 0 || widthOf(pieces) <= maxWidth) return [to, dotted, pieces];
          if (i === 0 || edges[i - 1] <= from) return [most, hidden, piecesOf(from, most)];
        }
      };

      for (let from = 0; ;) {
        while (firstRun + 1 < runs.length && runs[firstRun].end <= from) ++firstRun;
        const end = wraps ? softEnd(from) : length;
        const last = lines.length + 1 === limit;
        const hides = last && (end < length || more);
        const overflows = ellipsis && !wraps && maxWidth >= 0 &&
          widthOf(piecesOf(0, hardLine.trimEnd().length)) > maxWidth;
        const [to, cut, pieces] = ellipsis && (hides || overflows) ? shorten(from)
          : [end, hides ? hidden : whole, piecesOf(from, end)];
        add(start + from, to - from, cut, pieces);
        if (last || end === length) return;
        from = end;
      }
    };

    for (const hardLine of text.split("\n")) {
      const { length } = hardLine;
      const base = flags & 256 ? 1 : flags & 128 ? 0 : Number(readsRtl(hardLine));
      const runs = runsOf(hardLine, base);
      const more = lines.length + 1 === limit && start + length + 1 < text.length;
      const [run] = runs;
      // Most text is one run on one line, and needs one measurement.
      if (runs.length === 1 && !more) {
        run.piece = pieceOf(run.face, run.level, hardLine, start, length);
      }
      if (run.piece && (maxWidth < 0 || run.piece.width <= maxWidth)) {
        add(start, length, whole, [run.piece]);
      } else {
        breakLine(hardLine, base, runs, more);
      }
      if (lines.length === limit) break;
      start += length + 1;
    }
    return { lines, metrics: packMetrics(width, height, lines) };
  }

  // How wide the blanks at the end of a line are.
  function hanging(pieces, metricsOf) {
    let hang = 0;
    for (let i = pieces.length - 1; i >= 0; --i) {
      const { face, level, text, width } = pieces[i], solid = solidEnd(text);
      if (solid === text.length && solid) break;
      if (solid) return hang + width - metricsOf(face, level, text.slice(0, solid)).width;
      hang += width;
    }
    return hang;
  }

  // Puts the pieces of a line in visual order on one baseline. The blanks at its end lie `hang` beyond
  // its width, or before 0 when it reads from the right. Its carets stay within `room`.
  function placed(pieces, y, start, length, cut, hang, room) {
    const before = hang && pieces.at(-1).level ? hang : 0;
    if (pieces.length === 1 && !before) {
      const [{ width, ascent, descent, left, top, right, bottom }] = pieces;
      return { start, length, cut, width: width - hang, ascent, descent, leading: 0, baseline: y + ascent,
        left, top, right, bottom, pieces, room: Math.max(width - hang, room) };
    }
    const order = [...pieces];
    for (let level = 2; level > 0; --level) {
      for (let i = 0; i < order.length; ++i) {
        const from = i;
        while (order[i]?.level >= level) ++i;
        for (let a = from, b = i - 1; a < b; ++a, --b) [order[a], order[b]] = [order[b], order[a]];
      }
    }
    let end = 0 - before;
    for (const piece of order) {
      piece.x = end;
      end += piece.width;
    }
    const width = end + before - hang;
    const most = pick => pieces.reduce((max, piece) => Math.max(max, pick(piece)), -Infinity);
    const ascent = most(p => p.ascent);
    return { start, length, cut, width, ascent, descent: most(p => p.descent), leading: 0,
      baseline: y + ascent, left: -most(p => -p.x - p.left), top: -most(p => -p.top),
      right: most(p => p.x + p.right), bottom: most(p => p.bottom), pieces,
      room: Math.max(width, room) };
  }

  function get(id) {
    return shapes.get(id >>> 0);
  }

  // Canvas exposes run widths but no glyph indices. Prefix advances approximate
  // caret positions in ligatures.
  function cellsOf(line) {
    let out = cells.get(line);
    if (out) return out;
    out = [];
    for (const piece of line.pieces) {
      if (!piece.length) continue;
      const { text, start, width, direction, x } = piece;
      configureText(ctx, piece, direction);
      const advance = piece.family === "monospace" ? codeAdvance(ctx, piece, clusterEnds(text))
        : offset => ctx.measureText(text.slice(0, offset)).width;
      const place = at => x + (direction === "rtl" ? width - at : at);
      let from = place(0);
      for (const { index, segment } of graphemes.segment(text)) {
        const end = index + segment.length;
        const to = place(end === text.length ? width : advance(end));
        out.push({ start: start + index, end: start + end, from, to, piece, segment });
        from = to;
      }
    }
    cells.set(line, out);
    return out;
  }

  // The caret before a cluster is at the edge that cluster starts from. It stays inside the box when
  // that cluster is a blank that hangs out of it.
  function shape_caret_x(id, index, utf16) {
    const line = get(id)?.lines[index];
    if (!line) return NaN;
    const all = cellsOf(line);
    const x = all.find(cell => utf16 < cell.end)?.from ?? all.at(-1)?.to ?? 0;
    return Math.max(0, Math.min(x, line.room));
  }

  // The offset whose caret is nearest to `x`.
  function shape_utf16_for_x(id, index, x) {
    const line = get(id)?.lines[index];
    if (!line || !Number.isFinite(x)) return -1;
    const all = cellsOf(line);
    const last = all.at(-1);
    let offset = line.start;
    let nearest = Infinity;
    const look = (at, edge) => {
      if (Math.abs(edge - x) < nearest) {
        nearest = Math.abs(edge - x);
        offset = at;
      }
    };
    for (const cell of all) look(cell.start, cell.from);
    if (last) look(last.end, last.to);
    return offset;
  }

  function shape_glyph_utf16_for_x(id, index, x) {
    const line = get(id)?.lines[index];
    if (!line || !Number.isFinite(x) || x < line.left || x >= line.right) return -1;
    const all = cellsOf(line);
    if (all.length && !all[0].ink) {
      for (const cell of all) {
        configureText(ctx, cell.piece, cell.piece.direction);
        const metric = ctx.measureText(cell.segment);
        const origin = Math.min(cell.from, cell.to) + cell.piece.shift;
        cell.ink = cell.piece.box ? { origin, left: cell.piece.x, right: cell.piece.x + cell.piece.width }
          : { origin, left: origin - metric.actualBoundingBoxLeft,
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
    set appFamily(resolve) { app.resolve = resolve; },
    get appFamily() { return app.resolve; },
    get, cellsOf,
    accept,
    get epoch() { return latestEpoch; },
  };
}
