import { kernel, blurRows, drawBlur, fillWithBlur, readBlurs, reuseBlurs } from "./nb_backdrop_blur.mjs";
import { fillPath } from "./nb_box_fill.mjs";
import { drawStrokes, sameStrokes } from "./nb_strokes.mjs";
import { surface_nearest, decodeExt, decodeFrame, unpackU16Bytes } from "./nb_wire.mjs";
import { configureText, makeCanvas, placeParts, userBox } from "./nb_text_shaper.mjs";

const accepted = 0;
const retry = 1;
const needFull = 2;
const needReshape = 3;
const unsupportedFeature = 4;
const needIconRefresh = 5;
const pushClip = 0;
const popClip = 1;
const drawQuadRange = 2;
const drawShape = 3;
const roundedClip = 1;
const iconQuad = 2;
const surfaceQuad = 3;
const blurredQuad = 5;
const turnedGroup = 8;
const effectGroup = 10;
const noBlurs = Object.freeze([]);
const pageSize = 1024;
const mayHaveColorEmoji = /[\p{Extended_Pictographic}\p{Emoji_Presentation}\u20e3]/u;

function cssColor(rgba, alpha = (rgba >>> 24) / 255) {
  return `rgba(${rgba & 255}, ${(rgba >>> 8) & 255}, ${(rgba >>> 16) & 255}, ${alpha})`;
}

const clearInk = "transparent";

// A browser draws text heavier the lighter its colour is, in a few steps. A mask is in the grey of a
// step, so that text cut from it has the weight of text drawn in the colour. The steps are those of
// CoreGraphics in WebKit and of Skia elsewhere, which takes two bits of a channel.
const isWebKit = /^Apple/.test(globalThis.navigator?.vendor);
const linear = value => ((value / 255 + 0.055) / 1.055) ** 2.4;
const greySteps = isWebKit ? [0, 100, 165, 208, 241] : [0, 96, 160, 224];

// The grey for the average of some colours.
function inkGrey(...colors) {
  const total = colors.reduce((sum, rgba) => sum + (rgba >>> 24), 0) || 1;
  const [r, g, b] = [0, 8, 16].map(shift =>
    colors.reduce((sum, rgba) => sum + ((rgba >>> shift) & 255) * (rgba >>> 24), 0) / total);
  if (isWebKit) {
    const light = 0.2126 * linear(r) + 0.7152 * linear(g) + 0.0722 * linear(b);
    return greySteps.findLast(grey => !grey || light >= linear(grey));
  }
  const [red, green, blue] = [r, g, b].map(value => ((value >>> 6) * 73) >>> 1);
  return greySteps[(54 * red + 183 * green + 19 * blue) >>> 13];
}

const greyColor = grey => `rgb(${grey}, ${grey}, ${grey})`;

// Draws the glyphs of a piece of text from the origin (x, y): in the CSS color `base`, and in
// colors of their own the parts that have them, unless `own` is false.
function drawPiece(target, piece, colored, scale, x, y, base, own = true) {
  const { shift = 0 } = piece;
  // The canvas scales the text, not the font: system fonts space their glyphs differently at
  // another size, and text has to be as wide as it was measured.
  const draw = (text, at, style) => {
    target.save();
    target.fillStyle = style;
    target.transform(scale, 0, 0, scale, x, y);
    target.fillText(text, at, 0);
    target.restore();
  };
  // WebKit goes on drawing an emoji with the pixels it first had in a font, at whatever scale that
  // was. A name that no font has makes it another font.
  const family = scale !== 1 && mayHaveColorEmoji.test(piece.text) ? `${piece.family}, "x${scale}"` : piece.family;
  configureText(target, { ...piece, family }, piece.direction);
  if (!colored) {
    draw(piece.text, shift, base);
    return;
  }
  colored.placed ??= placeParts(target, piece, colored.parts);
  const css = color => color === null ? base : own ? cssColor(color) : clearInk;
  for (const [text, at, width, stretches] of colored.placed) {
    const left = x + (shift + at) * scale, extent = width * scale;
    for (const [from, to, color] of stretches) {
      const style = css(color);
      if (style === clearInk) continue;
      if (stretches.length === 1) {
        draw(text, shift + at, style);
        continue;
      }
      // Joined letters keep their shapes only when they are drawn together, so each color shows
      // between its advances. WebKit drops marks from text that is filled with a gradient.
      const reach = target.canvas.width + target.canvas.height + extent;
      const start = from > 0 ? Math.round(left + from * extent) : left - reach;
      const end = to < 1 ? Math.round(left + to * extent) : left + reach;
      target.save();
      target.clip(pathFor(start, y - reach, end - start, 2 * reach, []));
      draw(text, shift + at, style);
      target.restore();
    }
  }
}

// What the pixels of a piece's raster depend on besides its colors, for the key of every cache.
function rasterKey(epoch, scale, { piece, left, top, w, h }) {
  const { style, family, size, direction, text, shift = 0 } = piece;
  return JSON.stringify([epoch, style, family, size, direction, text, shift, scale, left, top, w, h]);
}

function intersect(a, b) {
  const x = Math.max(a.x, b.x), y = Math.max(a.y, b.y);
  return { x, y, w: Math.min(a.x + a.w, b.x + b.w) - x, h: Math.min(a.y + a.h, b.y + b.h) - y };
}

function createAtlas(pageLimit) {
  const entries = new Map();
  const pages = [];
  let clock = 0;

  function reserve(page, width, height) {
    const w = width + 2;
    const h = height + 2;
    let { x, y, rowHeight } = page;
    if (x + w > pageSize) {
      x = 0;
      y += rowHeight;
      rowHeight = 0;
    }
    if (y + h > pageSize) return null;
    Object.assign(page, { x: x + w, y, rowHeight: Math.max(h, rowHeight), used: ++clock });
    return { page, x: x + 1, y: y + 1, w: width, h: height };
  }

  function insert(key, width, height, paint) {
    if (!fitsAtlas({ w: width, h: height })) return null;
    let entry;
    for (const page of pages) {
      entry = reserve(page, width, height);
      if (entry) break;
    }
    if (!entry) {
      let page;
      if (pages.length < pageLimit) {
        const canvas = makeCanvas(pageSize, pageSize);
        page = { canvas, ctx: canvas.getContext("2d"), keys: [] };
        pages.push(page);
      } else {
        page = pages.reduce((oldest, item) => item.used < oldest.used ? item : oldest);
        for (const oldKey of page.keys) entries.delete(oldKey);
        page.keys.length = 0;
        page.ctx.clearRect(0, 0, pageSize, pageSize);
      }
      Object.assign(page, { x: 0, y: 0, rowHeight: 0 });
      entry = reserve(page, width, height);
    }
    paint(entry.page.ctx, entry.x, entry.y);
    entry.page.keys.push(key);
    entries.set(key, entry);
    return entry;
  }

  function get(key) {
    const entry = entries.get(key);
    if (entry) entry.page.used = ++clock;
    return entry;
  }

  return { get, insert, contexts: () => pages.map(page => page.ctx) };
}

const fitsAtlas = ({ w, h }) => w + 2 <= pageSize && h + 2 <= pageSize;

function blit(ctx, entry, x, y, w = entry.w, h = entry.h) {
  ctx.drawImage(entry.page.canvas, entry.x, entry.y, entry.w, entry.h, x, y, w, h);
}

function writeClampedImage(ctx, canvas, x, y) {
  const { width, height } = canvas;
  ctx.drawImage(canvas, x, y);
  // Canvas interpolates against neighboring atlas pixels when it scales a crop.
  // Duplicate the edge texels to preserve clamp-to-edge sampling.
  for (const [sx, dx] of [[0, x - 1], [width - 1, x + width]]) {
    ctx.drawImage(canvas, sx, 0, 1, height, dx, y, 1, height);
    ctx.drawImage(canvas, sx, 0, 1, 1, dx, y - 1, 1, 1);
    ctx.drawImage(canvas, sx, height - 1, 1, 1, dx, y + height, 1, 1);
  }
  ctx.drawImage(canvas, 0, 0, width, 1, x, y - 1, width, 1);
  ctx.drawImage(canvas, 0, height - 1, width, 1, x, y + height, width, 1);
}

function pathFor(x, y, w, h, radii) {
  const path = new Path2D();
  if (w > 0 && h > 0) {
    if (radii.some(radius => radius > 0)) {
      path.roundRect(x, y, w, h, radii.map(radius => Math.max(0, radius)));
    } else {
      path.rect(x, y, w, h);
    }
  }
  return path;
}

// `paint` is the fill of an NBEX entry, which takes the place of the quad's colour or its border's,
// or the result of `drawBlur`.
function drawQuad(ctx, q, patch, paint, layer) {
  const { x, y, w, h, radii, fill, border, shadow, dx, dy, blur } = q;
  if (w <= 0 || h <= 0) return;
  const inset = Math.max(0, q.borderWidth);
  if (!layer && !paint && !(shadow >>> 24) && inset === 0) {
    if (!(fill >>> 24)) return;
    // Keep subpixel edges on the original antialiased path.
    if (Number.isInteger(x) && Number.isInteger(y) && Number.isInteger(w) && Number.isInteger(h) &&
        !radii.some(radius => radius > 0)) {
      ctx.fillStyle = cssColor(fill);
      if (patch) {
        const l = Math.max(x, patch.x), t = Math.max(y, patch.y);
        ctx.fillRect(l, t, Math.min(x + w, patch.x + patch.w) - l, Math.min(y + h, patch.y + patch.h) - t);
      } else ctx.fillRect(x, y, w, h);
      return;
    }
  }
  const path = q.path ?? pathFor;
  const body = path(x, y, w, h, radii);
  const inner = inset === 0 ? body : path(x + inset, y + inset, w - 2 * inset, h - 2 * inset,
    radii.map(radius => Math.max(0, radius - inset)));
  if (shadow >>> 24) {
    const inside = layer?.p[1];
    const grow = inside ? -layer.f[0] - inset : layer?.f[0] ?? 0;
    const left = x - grow, top = y - grow, width = w + 2 * grow, height = h + 2 * grow;
    const caster = path(left, top, width, height, radii.map(r => r > 0 ? r + grow : 0));
    ctx.save();
    if (inside) {
      ctx.clip(inner);
      // The exterior casts the shadow. Keep the far edges beyond the blur kernel.
      const pad = Math.abs(dx) + Math.abs(dy) + Math.abs(grow) + 4 * blur + 1;
      caster.rect(x - pad, y - pad, w + 2 * pad, h + 2 * pad);
    } else {
      const exterior = new Path2D(body);
      const seen = userBox(ctx);
      exterior.rect(seen.x, seen.y, seen.w, seen.h);
      ctx.clip(exterior, "evenodd");
    }
    ctx.fillStyle = cssColor(shadow);
    if (blur > 0) {
      const { a, b, c, d, e, f } = ctx.getTransform();
      const offset = Math.ceil(ctx.canvas.width - a * x - c * y - e +
        (Math.abs(a) + Math.abs(c)) * (w + h + Math.abs(dx) + Math.abs(dy) + Math.abs(grow) + 4 * blur + 1));
      ctx.setTransform(a, b, c, d, e + offset, f);
      ctx.shadowColor = cssColor(shadow);
      ctx.shadowOffsetX = a * dx + c * dy - offset;
      ctx.shadowOffsetY = b * dx + d * dy;
      ctx.shadowBlur = 2 * blur;
      ctx.fillStyle = "#000";
    } else ctx.translate(dx, dy);
    ctx.fill(caster, "evenodd");
    ctx.restore();
  }
  if (layer) return;
  if (inset > 0 && (paint?.onBorder || border >>> 24)) {
    const ring = new Path2D(body);
    ring.addPath(inner);
    if (paint?.onBorder) {
      fillPath(ctx, ring, q, paint, { rule: "evenodd" });
    } else {
      ctx.fillStyle = cssColor(border);
      ctx.fill(ring, "evenodd");
    }
  }
  if (paint?.blur) {
    fillWithBlur(ctx, inner, q, paint, cssColor);
  } else if (paint && !paint.onBorder) {
    fillPath(ctx, inner, q, paint);
  } else if (fill >>> 24) {
    ctx.fillStyle = cssColor(fill);
    ctx.fill(inner);
  }
}

// Use the same pixel footprint for damage and atlas blits. Oversize runs
// bypass the atlas and can have browser-dependent ink outside that box.
function* inkPieces({ words, floats, scale }, shape) {
  const x = Math.round(floats[4]);
  for (let i = words[2]; i < words[2] + words[3]; ++i) {
    const line = shape.lines[i];
    const y = Math.round(floats[5] + line.baseline * scale);
    for (const piece of line.pieces) {
      if (!(piece.right > piece.left && piece.bottom > piece.top)) continue;
      const left = Math.floor(piece.left * scale) - 2;
      const top = Math.floor(piece.top * scale) - 2;
      yield { piece, x: x + Math.round(piece.x * scale), y, left, top,
        w: Math.ceil(piece.right * scale) + 2 - left, h: Math.ceil(piece.bottom * scale) + 2 - top };
    }
  }
}

function shapeBounds(command, shape) {
  let l = Infinity, t = Infinity, r = -Infinity, b = -Infinity;
  for (const { x, y, left, top, w, h } of inkPieces(command, shape)) {
    if (!fitsAtlas({ w, h })) return null;
    l = Math.min(l, x + left);
    t = Math.min(t, y + top);
    r = Math.max(r, x + left + w);
    b = Math.max(b, y + top + h);
  }
  return l === Infinity ? { x: 0, y: 0, w: 0, h: 0 } : { x: l, y: t, w: r - l, h: b - t };
}

// Flatten ranges so moving a quad between batches doesn't invalidate its
// neighbours. Keep only scalar paint inputs, never live shaper resources.
function paintList(frame, entries, shaper, surfaceFor) {
  if (frame.commands.length + frame.quads.length > 16384) return null;
  // A fill counts by its numbers and stops: where its stops lie in the packet depends on the
  // fills before it.
  const flat = ({ shape, numbers, stops, onBorder }) => [shape, onBorder, ...numbers, ...stops.flat()];
  const items = [], clips = [];
  let clip = "", index = 0;
  for (let i = 0; i < frame.commands.length; ++i) {
    const command = frame.commands[i];
    const { tag, words } = command;
    const entry = entries[index]?.ordinal === i ? entries[index++] : null;
    // What changed in a turned group is not where its boxes say.
    if (entry?.kind === turnedGroup || entry?.kind === effectGroup) return null;
    if (tag === pushClip) {
      clips.push(clip);
      clip += "/" + (command.curve ?? 0) + ":" + words.join(",") + ":" + (entry?.p.join(",") ?? "");
    } else if (tag === popClip) {
      clip = clips.pop();
    } else if (tag === drawShape) {
      const box = shapeBounds(command, shaper.get(words[1]));
      if (!box) return null;
      const values = entry ? [...words, ...flat(entry.fill)] : words.slice();
      command.damage?.(box,values);
      items.push({ box, clip, values });
    } else {
      let paint = entry?.fill ? flat(entry.fill) : !entry || entry.strokes ? [] : entry.p;
      if (entry?.kind === surfaceQuad) {
        // A page may draw on its own surfaces at any time; every write to one of the app's counts.
        const surface = surfaceFor(paint[0], paint[1]);
        if (surface && !surface.owned) return null;
        paint = [...paint, surface?.rev, surface?.linear?.wide, ...(command.tone??[]), ...(command.ops?.flat()??[])];
      } else if (entry?.kind === blurredQuad) {
        // Not its key: `planDamage` looks at that.
        paint = paint.slice(0, 7);
      }
      for (let j = words[1]; j < words[1] + words[2]; ++j) {
        const q = frame.quads[j];
        if (q.shadow >>> 24) return null;
        const values = [tag, command.curve, q.x, q.y, q.w, q.h, ...q.radii, q.fill, q.border, q.borderWidth, ...paint];
        items.push({ box: { x: q.x, y: q.y, w: q.w, h: q.h }, clip, values, strokes: entry?.strokes });
      }
    }
  }
  return items;
}

function samePaint(a, b) {
  return a.clip === b.clip && a.values.length === b.values.length &&
    a.values.every((value, i) => value === b.values[i]) &&
    (a.strokes && b.strokes ? sameStrokes(a.strokes, b.strokes) : a.strokes === b.strokes);
}

// `drawn` says which of the `blurs` are known.
function planDamage(previous, next, blurs, drawn) {
  const { width, height, items } = next;
  const full = reason => ({ kind: "full", reason, rect: { x: 0, y: 0, w: width, h: height } });
  if (!items) return full("unbounded");
  if (!previous) return full("initial");
  if (width !== previous.width || height !== previous.height || next.scale !== previous.scale ||
      next.clear !== previous.clear || next.epoch !== previous.epoch) return full("viewport-or-resources");

  let x = width, y = height, right = 0, bottom = 0;
  function include({ box }) {
    if (box.w <= 0 || box.h <= 0) return;
    const l = Math.max(0, Math.floor(box.x) - 1), t = Math.max(0, Math.floor(box.y) - 1);
    const r = Math.min(width, Math.ceil(box.x + box.w) + 1);
    const b = Math.min(height, Math.ceil(box.y + box.h) + 1);
    if (r <= l || b <= t) return;
    x = Math.min(x, l);
    y = Math.min(y, t);
    right = Math.max(right, r);
    bottom = Math.max(bottom, b);
  }
  const old = previous.items;
  if (old.length === items.length) {
    for (let i = 0; i < items.length; ++i) {
      if (samePaint(old[i], items[i])) continue;
      include(old[i]);
      include(items[i]);
    }
  } else {
    let start = 0, a = old.length, b = items.length;
    while (start < a && start < b && samePaint(old[start], items[start])) ++start;
    while (a > start && b > start && samePaint(old[a - 1], items[b - 1])) { --a; --b; }
    for (let i = start; i < a; ++i) include(old[i]);
    for (let i = start; i < b; ++i) include(items[i]);
  }
  // The canvas shows a panel where a new blur reads what lies behind it.
  for (let i = 0; i < blurs.length; ++i) if (!drawn[i]) include({ box: blurs[i] });
  if (right <= x || bottom <= y) return { kind: "unchanged", reason: "no-damage", rect: null };
  const rect = { x, y, w: right - x, h: bottom - y };
  if (!(rect.w * rect.h <= width * height * 0.6)) return full("area");
  return { kind: "partial", reason: "changed", rect };
}

function overlaps(box, rect) {
  return box.x < rect.x + rect.w && box.y < rect.y + rect.h &&
    box.x + box.w > rect.x && box.y + box.h > rect.y;
}

const canvasOwners = new WeakMap();

// Only an explicitly armed inspector retains the complete decoded frame.
const inspections = new WeakMap();
export function inspectFrames(canvas) {
  const state = { count: 0, frame: null, damage: {
    full: 0, partial: 0, unchanged: 0, paintedPixels: 0, totalPixels: 0, last: null,
  } };
  inspections.set(canvas, state);
  return state;
}

// `wake` asks for a frame after a canvas came back from a lost context.
export function createRenderer(canvas, shaper, wake = () => {}, boxEffects, wide) {
  const context = source => wide?.context(source) ?? source.getContext("2d");
  const output = context(canvas);
  const owner = {};
  let previousPaint = null, views;
  // What `drawBlur` made of the blurs in the accepted frame.
  let keptBlurs = noBlurs;
  const staging = makeCanvas(1, 1);
  const main = context(staging), effects = boxEffects?.(makeCanvas, shaper, shapeBounds, kernel, blurRows);
  let ctx = main;
  let maskAtlas, colorAtlas, tintScratch, tintCtx, surfaceScratch, surfaceCtx;
  makeScratch();
  // Where the command being drawn can show: its clips and what is repainted, in whole pixels of its
  // group.
  let shown = null;
  const icons = new Map();
  const surfaces = new Map();
  const releasedIcons = new Set();
  let nextIconId = 1;
  // Clear of the ids a page numbers its registerSurface calls with.
  let nextSurfaceId = 0x80000000;
  let surfaceDevice = 1;
  let iconEpoch = 0;
  let acceptedIcons = new Set();
  let acceptedSurfaceRect = null;
  const timings = new Float64Array(120);
  let timingIndex = 0;
  let timingCount = 0;
  let frameCost = 0;

  function makeScratch() {
    maskAtlas = createAtlas(2);
    colorAtlas = createAtlas(4);
    tintScratch = makeCanvas(1, 1);
    tintCtx = tintScratch.getContext("2d");
    surfaceScratch = makeCanvas(1, 1);
    surfaceCtx = context(surfaceScratch);
  }

  // A canvas over a limit of the browser, or one that lost its context, swallows what is drawn on
  // it, and goes on doing so at any size.
  const isLost = target => Boolean(target.isContextLost?.());
  const scratchIsLost = () =>
    isLost(tintCtx) || isLost(surfaceCtx) || maskAtlas.contexts().some(isLost) || colorAtlas.contexts().some(isLost);

  function registerSurface(id, gen, source, rev, prepare) {
    id >>>= 0;
    gen >>>= 0;
    rev >>>= 0;
    const previous = surfaces.get(id);
    if (previous && (gen < previous.gen || (gen === previous.gen && rev < previous.rev))) return;
    previous?.linear?.release?.();
    surfaces.set(id, { gen, canvas: source, rev, prepare });
  }

  function surfaceFor(id, gen) {
    const surface = surfaces.get(id >>> 0);
    return surface?.gen === (gen >>> 0) ? surface : null;
  }

  // Runs `draw` on a surface made with surface_create; the app cannot write the page's own. It
  // answers `false` when it left the surface as it was.
  function writeSurface(id, gen, draw) {
    const surface = surfaceFor(id, gen);
    const target = surface?.owned && surface.canvas.getContext("2d");
    if (!target || draw(target) === false) return 0;
    surface.rev = surface.rev + 1 >>> 0;
    return 1;
  }

  function surface_create(w, h) {
    const source = makeCanvas(w, h);
    if (!source.getContext("2d")) return 0;
    const id = nextSurfaceId++;
    const surface = { gen: surfaceDevice, canvas: source, rev: 1, owned: true };
    surfaces.set(id, surface);
    // It comes back empty: the app has to make it again.
    source.addEventListener?.("contextrestored", () => {
      if (surfaces.get(id) !== surface) return;
      surfaces.delete(id);
      wake();
    });
    return id;
  }

  // `packed` holds w * h premultiplied BGRA8 pixels, two code units each.
  function surface_upload(id, gen, x, y, w, h, packed) {
    if (packed.length !== w * h * 2) return 0;
    return writeSurface(id, gen, target => {
      const image = target.createImageData(w, h);
      const { data } = image;
      for (let i = 0; i < data.length; i += 4) {
        const bg = packed.charCodeAt(i / 2);
        const ra = packed.charCodeAt(i / 2 + 1);
        const alpha = ra >>> 8;
        const straight = alpha && 255 / alpha;
        data[i] = (ra & 255) * straight;
        data[i + 1] = (bg >>> 8) * straight;
        data[i + 2] = (bg & 255) * straight;
        data[i + 3] = alpha;
      }
      target.putImageData(image, x, y);
    });
  }

  function surface_release(id, gen) {
    const surface = surfaceFor(id, gen);
    if (!surface?.owned) return;
    surface.linear?.release?.();
    surfaces.delete(id >>> 0);
  }

  // The canvases behind the app's surfaces lose their pixels with the context.
  function releaseOwned() {
    for (const [id, { gen }] of surfaces) surface_release(id, gen);
  }

  function restoreCanvas() {
    invalidateCanvas();
    surfaceDevice++;
    releaseOwned();
    wake();
  }

  function register_r8_icon(w, h, packed, length, epoch) {
    epoch >>>= 0;
    if (w <= 0 || h <= 0 || w * h !== length || epoch === 0 ||
        epoch < iconEpoch || nextIconId > 0xffffffff) return 0;
    let alpha;
    try {
      alpha = unpackU16Bytes(packed, length);
    } catch (error) {
      if (!(error instanceof RangeError)) throw error;
      return 0;
    }
    const id = nextIconId++;
    icons.set(id, { w, h, alpha, epoch });
    iconEpoch = epoch;
    return id;
  }

  function release_icon(id, epoch) {
    id >>>= 0;
    if (icons.get(id)?.epoch !== (epoch >>> 0)) return;
    if (acceptedIcons.has(id)) releasedIcons.add(id);
    else icons.delete(id);
  }

  function tintMask(w, h, color, drawMask) {
    sizeScratch(w, h);
    drawMask(tintCtx);
    tintCtx.globalCompositeOperation = "source-in";
    tintCtx.fillStyle = cssColor(color, 1);
    tintCtx.fillRect(0, 0, w, h);
    tintCtx.globalCompositeOperation = "source-over";
  }

  function paintIcon(id, color, opacity, q) {
    if (opacity === 0 || !(color >>> 24)) return;
    const icon = icons.get(id);
    const { w, h } = icon;
    const key = `icon:${id}:${color & 0xffffff}`;
    let colored = colorAtlas.get(key);
    if (!colored) {
      const writeMask = (target, x, y) => {
        const image = target.createImageData(w, h);
        for (let i = 0; i < icon.alpha.length; ++i) image.data[i * 4 + 3] = icon.alpha[i];
        target.putImageData(image, x, y);
      };
      const mask = maskAtlas.get(id) ?? maskAtlas.insert(id, w, h, writeMask);
      tintMask(w, h, color, target => {
        if (mask) blit(target, mask, 0, 0);
        else writeMask(target, 0, 0);
      });
      colored = colorAtlas.insert(key, w, h, (target, x, y) => writeClampedImage(target, tintScratch, x, y));
    }
    ctx.globalAlpha = opacity * (color >>> 24) / 255;
    if (colored) blit(ctx, colored, q.x, q.y, q.w, q.h);
    else ctx.drawImage(tintScratch, q.x, q.y, q.w, q.h);
    ctx.globalAlpha = 1;
  }

  function sizeScratch(w, h) {
    if (tintScratch.width !== w) tintScratch.width = w;
    if (tintScratch.height !== h) tintScratch.height = h;
    tintCtx.clearRect(0, 0, w, h);
  }

  // One piece of a line under a fill, whose places are counted from the origin of the command.
  // The scratch canvas gets the colour of every pixel first and then takes the shape of the glyphs.
  // A moving fill keeps their mask. A piece too big for the atlas is cut to what shows of it: a line
  // of text can be wider than any canvas.
  function paintFilledPiece({ floats }, { piece, x, y, left, top, w, h }, fill, key, hasOwn, draw) {
    const whole = { x: x + left, y: y + top, w, h };
    const cached = fitsAtlas(whole);
    const box = cached ? whole : intersect(whole, shown);
    if (box.w <= 0 || box.h <= 0) return;
    const grey = inkGrey(...fill.stops.map(stop => stop[1]));
    const { mask, own } = inkMasks(cached ? `${key}:${grey}` : null, box, grey,
      mayHaveColorEmoji.test(piece.text), hasOwn,
      (target, px, py, ...colors) => draw(target, px + x - box.x, py + y - box.y, ...colors));
    sizeScratch(box.w, box.h);
    const { w: width, h: height } = box;
    fillPath(tintCtx, pathFor(0, 0, width, height, []), { x: 0, y: 0, w: width, h: height }, fill,
      { cx: floats[4] - box.x, cy: floats[5] - box.y });
    tintCtx.globalCompositeOperation = "destination-in";
    blit(tintCtx, mask, 0, 0);
    tintCtx.globalCompositeOperation = "source-over";
    if (own) blit(tintCtx, own, 0, 0);
    ctx.drawImage(tintScratch, box.x, box.y);
  }

  // The glyphs in a box that take a colour, and those with colours of their own. WebKit fills an
  // emoji with a gradient too, so those are told apart by what a change of colour leaves alone.
  // Without a key nothing is kept.
  function inkMasks(key, { w, h }, grey, hasEmoji, hasOwn, draw) {
    const ownKey = `own:${key}`;
    if (key) {
      const mask = maskAtlas.get(key), own = hasEmoji || hasOwn ? colorAtlas.get(ownKey) : null;
      if (mask && own !== undefined) return { mask, own };
    }
    const paint = (color, own) => {
      const canvas = makeCanvas(w, h), target = context(canvas);
      draw(target, 0, 0, color, own);
      if (isLost(target)) throw new DOMException("No canvas for text", "InvalidStateError");
      return { canvas, target };
    };
    const keep = (atlas, name, { canvas }) => key
      ? atlas.insert(name, w, h, (target, x, y) => target.drawImage(canvas, x, y))
      : { page: { canvas }, x: 0, y: 0, w, h };
    if (!hasEmoji) {
      return { mask: keep(maskAtlas, key, paint(greyColor(grey), false)),
        own: hasOwn ? keep(colorAtlas, ownKey, paint(clearInk, true)) : null };
    }
    const far = grey < 128 ? 255 : 0;
    const near = paint(greyColor(grey), true), away = paint(greyColor(far), true);
    const [text, other] = [away, near].map(({ target }) => target.getImageData(0, 0, w, h));
    for (let i = 0; i < text.data.length; i += 4) {
      const alpha = other.data[i + 3], share = (text.data[i] - other.data[i]) / (far - grey);
      text.data[i + 3] = alpha * share;
      other.data[i + 3] = alpha * (1 - share);
    }
    away.target.putImageData(text, 0, 0);
    near.target.putImageData(other, 0, 0);
    return { mask: keep(maskAtlas, key, away), own: keep(colorAtlas, ownKey, near) };
  }

  function paintShape(command, fill) {
    const { words, scale } = command;
    const opacity = (words[7] & 0xffff) / 65535;
    if (opacity === 0) return;
    const shape = shaper.get(words[1]);
    const tint = words[6];
    for (const ink of inkPieces(command, shape)) {
      const { piece, x, y, left, top, w, h } = ink;
      const colored = shape.parts.get(piece);
      const run = rasterKey(shape.epoch, scale, ink);
      const drawText = (target, px, py, ...colors) =>
        drawPiece(target, piece, colored, scale, px, py, ...colors);

      if (fill) {
        ctx.globalAlpha = opacity;
        const key = colored ? `${run}:${colored.key}` : run;
        paintFilledPiece(command, ink, fill, key, Boolean(colored), drawText);
        continue;
      }
      if (colored) {
        const key = `code:${run}:${colored.key}:${tint}`;
        ctx.globalAlpha = opacity;
        const raster = colorAtlas.get(key) ?? colorAtlas.insert(key, w, h,
          (target, px, py) => drawText(target, px - left, py - top, cssColor(tint)));
        if (raster) blit(ctx, raster, x + left, y + top);
        else drawText(ctx, x, y, cssColor(tint));
        continue;
      }

      let raster;
      const hasEmoji = mayHaveColorEmoji.test(piece.text);
      if (hasEmoji) {
        const key = `emoji:${run}:${tint}`;
        ctx.globalAlpha = opacity;
        raster = colorAtlas.get(key) ?? colorAtlas.insert(key, w, h,
          (target, px, py) => drawText(target, px - left, py - top, cssColor(tint)));
      } else {
        const alpha = tint >>> 24;
        if (!alpha) continue;
        const key = `text:${run}:${tint & 0xffffff}`;
        ctx.globalAlpha = opacity * alpha / 255;
        raster = colorAtlas.get(key);
        if (!raster) {
          const grey = inkGrey(tint), maskKey = `${run}:${grey}`;
          const mask = maskAtlas.get(maskKey) ?? maskAtlas.insert(maskKey, w, h,
            (target, px, py) => drawText(target, px - left, py - top, greyColor(grey)));
          if (mask) {
            tintMask(w, h, tint, target => blit(target, mask, 0, 0));
            raster = colorAtlas.insert(key, w, h, (target, px, py) => target.drawImage(tintScratch, px, py));
          }
        }
      }
      if (raster) blit(ctx, raster, x + left, y + top);
      else drawText(ctx, x, y, cssColor(tint, hasEmoji ? undefined : 1));
    }
    ctx.globalAlpha = 1;
  }

  // Whether it showed a surface of the page's own.
  function paintSurface(q, entry, ops, tone) {
    const [id, gen, alpha, fit] = entry.p;
    const surface = surfaceFor(id, gen);
    let source = surface?.linear?.draw(tone) ?? surface?.canvas;
    if (!source?.width || !source.height) {
      drawQuad(ctx, q);
      return false;
    }
    if (alpha === 0) return false;
    // Multiple quads can sample one revision. Metadata queries never need its pixels.
    if (surface.prepare) {
      surface.prepare();
      surface.prepare = null;
    }
    if ((entry.p[4] || ops) && effects) source = effects.picture(surface.linear ? {canvas: source} : surface, entry, ops);
    const { x, y, w, h, fill } = q;
    const topLeft = (fit & 255) === 1, tile = (fit & 255) === 2;
    const width = topLeft ? Math.min(w, source.width) : w;
    const height = topLeft ? Math.min(h, source.height) : h;
    const srcWidth = topLeft ? width : source.width;
    const srcHeight = topLeft ? height : source.height;
    const opacity = alpha / 65535;
    const paint = (target, left, top) => {
      target.imageSmoothingEnabled = !(fit & surface_nearest);
      if (!tile) return target.drawImage(source, 0, 0, srcWidth, srcHeight, left, top, width, height);
      target.save();
      target.translate(left, top);
      target.fillStyle = target.createPattern(source, "repeat");
      target.fillRect(0, 0, w, h);
      target.restore();
    };
    ctx.save();
    ctx.clip((q.path ?? pathFor)(x, y, w, h, q.radii));
    // With hard edges and no opacity, one layer over the other is what the two make together.
    const layered = opacity === 1 && !q.radii.some(Boolean);
    if (fill >>> 24 && !layered) {
      ctx.fillStyle = cssColor(fill);
      if (width < w) ctx.fillRect(x + width, y, w - width, h);
      if (height < h) ctx.fillRect(x, y + height, width, h - height);

      // Only what shows of it is put together: a zoomed picture can be larger than any canvas.
      const l = Math.floor(Math.max(x, shown.x)), t = Math.floor(Math.max(y, shown.y));
      const backingW = Math.ceil(Math.min(x + width, shown.x + shown.w)) - l;
      const backingH = Math.ceil(Math.min(y + height, shown.y + shown.h)) - t;
      if (backingW > 0 && backingH > 0) {
        if (surfaceScratch.width !== backingW) surfaceScratch.width = backingW;
        if (surfaceScratch.height !== backingH) surfaceScratch.height = backingH;
        surfaceCtx.clearRect(0, 0, backingW, backingH);
        surfaceCtx.fillStyle = cssColor(fill, Math.min(1, (fill >>> 24) / 255 / opacity));
        surfaceCtx.fillRect(0, 0, backingW, backingH);
        paint(surfaceCtx, x - l, y - t);
        ctx.globalAlpha = opacity;
        ctx.drawImage(surfaceScratch, l, t);
      }
    } else {
      if (fill >>> 24) {
        ctx.fillStyle = cssColor(fill);
        ctx.fillRect(x, y, w, h);
      }
      ctx.globalAlpha = opacity;
      paint(ctx, x, y);
    }
    ctx.restore();
    return !surface.owned;
  }

  function validateExtensions(frame, ext) {
    if (!ext) return accepted;
    if (ext.id !== frame.id) return retry;
    // The kinds of the entries on the open clips.
    const clips = [];
    let rounded = 0, turned = 0, groups = 0, depth = 0;
    const count = (kind, by) => {
      if (kind === roundedClip) rounded += by;
      else if (kind === turnedGroup) turned += by;
      else if (kind === effectGroup) depth += by;
    };
    let entryIndex = 0;
    let inkFills = 0;
    for (let i = 0; i < frame.commands.length; ++i) {
      const { tag, words } = frame.commands[i];
      const entry = ext.entries[entryIndex]?.ordinal === i ? ext.entries[entryIndex++] : null;
      if (tag === pushClip) {
        if (entry?.kind === effectGroup && (turned || depth>=2 || ++groups > 64)) return unsupportedFeature;
        clips.push(entry?.kind);
        count(entry?.kind, 1);
        if (rounded > 8 || turned > 4) return unsupportedFeature;
      } else if (tag === popClip) count(clips.pop(), -1);
      if (!entry) continue;
      if (entry.kind === roundedClip || entry.kind === turnedGroup || entry.kind === effectGroup) {
        if (tag !== pushClip) return entry.kind === roundedClip ? retry : unsupportedFeature;
      } else if (entry.kind === blurredQuad && (turned || depth)) {
        return unsupportedFeature;
      } else if (entry.fill && tag === drawShape) {
        if (!(ext.caps & 16) || entry.fill.onBorder) return unsupportedFeature;
        inkFills++;
      } else {
        inkFills += entry.fill?.onBorder ? 1 : 0;
        const q = frame.quads[words[1]];
        if (tag !== drawQuadRange || words[2] !== 1 || q.w <= 0 || q.h <= 0)
          return entry.kind > surfaceQuad ? unsupportedFeature : retry;
      }
    }
    return entryIndex === ext.entries.length && Boolean(ext.caps & 16) === inkFills > 0 ? accepted : retry;
  }

  function preflight(frame, ext, shapeIds, iconIds) {
    for (const { tag, words } of frame.commands) {
      if (tag !== drawShape) continue;
      const shape = shaper.get(words[1]);
      if (!shape || shape.epoch !== shaper.epoch) return needReshape;
      if (words[2] + words[3] > shape.lines.length) return retry;
      shapeIds.add(words[1]);
    }
    for (const { kind, p } of ext?.entries ?? []) {
      if (kind !== iconQuad) continue;
      if (ext.epoch !== iconEpoch || icons.get(p[0])?.epoch !== ext.epoch) return needIconRefresh;
      iconIds.add(p[0]);
    }
    return accepted;
  }

  // `drawn` holds what is known of the `blurs` and gets the rest.
  function render(frame, entries, rect, partialItems, holes, blurs, drawn) {
    const { width, height, scale, quads, commands } = frame;
    if (staging.width !== width) staging.width = width;
    if (staging.height !== height) staging.height = height;
    if (partialItems) {
      ctx.save();
      // Extra staging clips change antialiasing on curved paths in Chromium.
      // Only the patch is read back. Rebuild it from clear in painter order.
      ctx.clearRect(rect.x, rect.y, rect.w, rect.h);
    } else if (typeof ctx.reset === "function") ctx.reset();
    else staging.width = width;
    ctx.fillStyle = cssColor(frame.clear);
    ctx.fillRect(rect.x, rect.y, rect.w, rect.h);
    let item = 0;
    const visible = () => !partialItems || overlaps(partialItems[item++].box, rect);
    let surfaceRect = null;
    const clips = [];
    const paths = holes?.size ? [] : null;
    shown = rect;
    let entryIndex = 0;
    const layers=[];
    let blurIndex = 0;
    for (let i = 0; i < commands.length; ++i) {
      const command = commands[i];
      const { tag, words } = command;
      const entry = entries[entryIndex]?.ordinal === i ? entries[entryIndex++] : null;
      if (tag === pushClip) {
        if (entry?.kind === effectGroup && effects) {
          const layer=effects.begin(width,height,layers.length);
          if (layer) {
            layers.push([clips.length,ctx,entry.f,command]);
            ctx=layer;
          }
        }
        ctx.save();
        if (command.mask && layers.at(-1)?.[3]!==command) ctx.clip(new Path2D());
        let round;
        if (entry?.kind === roundedClip) {
          // Canvas Path2D rounds and antialiases the edge differently from the native SDF.
          const [x, y, w, h, ...radii] = entry.f.slice(0, 8);
          round = (command.path ?? pathFor)(x, y, w, h, radii);
          ctx.clip(round);
        }
        const clip = { x: words[1] | 0, y: words[2] | 0, w: words[3] | 0, h: words[4] | 0 };
        const box = pathFor(clip.x, clip.y, clip.w, clip.h, []);
        clips.push(shown);
        if (entry?.kind === turnedGroup) {
          // Its command has a clip of the window, also in another group. Host views are never in one.
          ctx.setTransform(1, 0, 0, 1, 0, 0);
          ctx.clip(box);
          ctx.setTransform(...entry.f.slice(0, 6));
          ctx.clip(pathFor(...entry.f.slice(6), []));
          shown = userBox(ctx, intersect(rect, clip));
        } else {
          ctx.clip(box);
          shown = intersect(shown, clip);
        }
        paths?.push({ round, box });
      } else if (tag === popClip) {
        ctx.restore();
        paths?.pop();
        shown = clips.pop();
        if (clips.length === layers.at(-1)?.[0]) {
          const [,parent,box,cmd]=layers.pop();
          effects.end(parent,ctx,box,cmd);
          ctx=parent;
        }
      } else if (tag === drawShape) {
        if (visible()) {
          if (command.ink) {
            const dest = ctx;
            effects.text(dest, command, target => { ctx = target; paintShape(command, entry?.fill); }, entry?.fill);
            ctx = dest;
          } else paintShape(command, entry?.fill);
        }
      } else if (tag === drawQuadRange) {
        const q = quads[words[1]];
        const hole = holes?.get(i);
        if (hole && ctx !== main) throw new DOMException("Host view in a group", "InvalidStateError");
        if (hole) {
          // Chromium can quantize a curved clip to a binary mask. Paint the
          // accepted coverage once, then restore the original stack for siblings.
          for (let n = 0; n < paths.length; n++) ctx.restore();
          views.paint(ctx, hole);
          for (const { round, box } of paths) {
            ctx.save();
            if (round) ctx.clip(round);
            ctx.clip(box);
          }
        } else if (entry?.kind === iconQuad) {
          const [id, color, alpha] = entry.p;
          if (visible()) paintIcon(id, color, alpha / 65535, q);
        } else if (entry?.kind === surfaceQuad) {
          if (visible() && paintSurface(q, entry, command.ops, command.tone) && surfaceRect === null) {
            surfaceRect = Object.freeze({ x: q.x / scale, y: q.y / scale, w: q.w / scale, h: q.h / scale });
          }
        } else if (entry?.strokes) {
          if (visible()) drawStrokes(ctx, entry.strokes, cssColor, shown);
        } else if (entry?.kind === blurredQuad) {
          const n = blurIndex++;
          if (visible()) {
            drawn[n] ??= drawBlur(staging, blurs[n]);
            drawQuad(ctx, q, null, drawn[n].ctx ? drawn[n] : null);
          }
        } else {
          for (let j = words[1]; j < words[1] + words[2]; ++j) {
            if (visible()) drawQuad(ctx, quads[j], partialItems ? rect : null, entry?.fill, entry?.kind === 9 ? entry : null);
          }
        }
      }
    }
    if (partialItems) ctx.restore();
    return surfaceRect;
  }

  function submit_frame_ext(basePacked, baseLength, extPacked, extLength) {
    const start = performance.now();
    let frame;
    let ext;
    try {
      frame = decodeFrame(unpackU16Bytes(basePacked, baseLength));
      ext = extLength === 0 ? null : decodeExt(unpackU16Bytes(extPacked, extLength),effects,frame);
    } catch (error) {
      if (!(error instanceof RangeError)) throw error;
      return error.submitResult ?? retry;
    }
    if (frame.flags !== 1 || frame.width === 0 || frame.height === 0) return needFull;
    const extensionStatus = validateExtensions(frame, ext);
    if (extensionStatus !== accepted) return extensionStatus;
    const shapeIds = new Set();
    const iconIds = new Set();
    const status = preflight(frame, ext, shapeIds, iconIds);
    if (status !== accepted) return status;

    const { width, height, scale, clear } = frame;
    const entries = ext?.entries ?? [];
    const blurs = ext?.caps & 64 ? readBlurs(entries, width, height, clear) : noBlurs;
    if (!blurs) return unsupportedFeature;
    const items = paintList(frame, entries, shaper, surfaceFor);
    const next = { width, height, scale, clear, epoch: shaper.epoch, items };
    const intact = canvasOwners.get(canvas) === owner && canvas.width === width && canvas.height === height;
    // A ready view can replace a placeholder without changing any packet bytes.
    const holes = views?.prepare(frame);
    if (views && !holes) return needFull;
    // A key does not count what a page draws on its own surfaces.
    if (blurs.length > 0 && (keptBlurs.some(({ ctx }) => ctx && isLost(ctx)) || entries.some(({ kind, p }) =>
      kind === surfaceQuad && surfaceFor(p[0], p[1])?.owned !== true))) keptBlurs = noBlurs;
    const drawn = blurs.length > 0 ? reuseBlurs(blurs, keptBlurs) : noBlurs;
    const plan = planDamage(intact && !views ? previousPaint : null, next, blurs, drawn);
    let nextSurfaceRect = null;
    // A failed draw must never become the basis of a subsequent partial frame.
    previousPaint = null;
    try {
      if (isLost(ctx) || isLost(output)) return retry;
      if (scratchIsLost()) makeScratch();
      if (plan.rect) {
        const partial = plan.kind === "partial";
        const { x, y, w, h } = plan.rect;
        nextSurfaceRect = render(frame, entries, plan.rect, partial ? items : null, holes, blurs, drawn);
        if (isLost(ctx) || isLost(output) || scratchIsLost()) return retry;
        if (canvas.width !== width) canvas.width = width;
        if (canvas.height !== height) canvas.height = height;
        output.save();
        try {
          // "copy" also clears transparent pixels. Limit its effect to the patch.
          if (partial) output.clip(pathFor(x, y, w, h, []));
          output.globalCompositeOperation = "copy";
          output.drawImage(staging, x, y, w, h, x, y, w, h);
        } finally {
          output.restore();
        }
        if (isLost(output)) return retry;
      }
    } catch (error) {
      ctx = main;
      if (!(error instanceof DOMException)) throw error;
      return retry;
    }
    effects?.accepted?.(ext?.caps);
    views?.publish(holes, scale);
    canvasOwners.set(canvas, owner);
    if (items) previousPaint = next;
    keptBlurs = drawn;
    const inspector = inspections.get(canvas);
    if (inspector) {
      inspector.count++;
      inspector.frame = frame;
      const { damage } = inspector;
      damage[plan.kind]++;
      damage.totalPixels += width * height;
      if (plan.rect) damage.paintedPixels += plan.rect.w * plan.rect.h;
      damage.last = plan;
    }
    acceptedSurfaceRect = nextSurfaceRect;
    shaper.accept(shapeIds);
    acceptedIcons = iconIds;
    for (const id of releasedIcons) {
      if (acceptedIcons.has(id)) continue;
      icons.delete(id);
      releasedIcons.delete(id);
    }
    const cost = performance.now() - start;
    frameCost += (cost - frameCost) / 5;
    timings[timingIndex] = cost;
    timingIndex = (timingIndex + 1) % timings.length;
    timingCount = Math.min(timingCount + 1, timings.length);
    return accepted;
  }

  // The window shows a place without its picture until the app has made it again.
  const hasPixels = surface => surface?.canvas.width > 0 && surface.canvas.height > 0
    && !(surface.owned && !surface.linear && isLost(surface.canvas.getContext("2d")));

  // Draws a frame of its own size beside the window's and hands it to `read`, or answers null. The
  // next frame of the window is drawn whole.
  function capture(basePacked, baseLength, extPacked, extLength, read) {
    try {
      const frame = decodeFrame(unpackU16Bytes(basePacked, baseLength));
      const ext = extLength ? decodeExt(unpackU16Bytes(extPacked, extLength), effects, frame) : null;
      const { width, height, clear } = frame, entries = ext?.entries ?? [];
      const blurs = readBlurs(entries, width, height, clear);
      if (validateExtensions(frame, ext) !== accepted || preflight(frame, ext, new Set(), new Set()) !== accepted
        || !blurs || entries.some(({ kind, p }) => kind === surfaceQuad && !hasPixels(surfaceFor(p[0], p[1])))) return null;
      previousPaint = null;
      if (scratchIsLost()) makeScratch();
      render(frame, entries, { x: 0, y: 0, w: width, h: height }, null, null, blurs, reuseBlurs(blurs, noBlurs));
      return isLost(main) || scratchIsLost() ? null : read(staging);
    } catch (error) {
      ctx = main;
      if (!(error instanceof DOMException || error instanceof RangeError)) throw error;
      return null;
    }
  }

  // Each renderer owns its listeners, even when a replacement uses the same canvas.
  function invalidateCanvas() {
    if (canvasOwners.get(canvas) === owner) canvasOwners.delete(canvas);
    previousPaint = null;
    keptBlurs = noBlurs;
  }
  canvas.addEventListener?.("contextlost", invalidateCanvas);
  canvas.addEventListener?.("contextrestored", restoreCanvas);

  return {
    dispose() {
      effects?.dispose?.();
      releaseOwned();
      canvas.removeEventListener?.("contextlost", invalidateCanvas);
      canvas.removeEventListener?.("contextrestored", restoreCanvas);
      invalidateCanvas();
    },
    imports: {
      ...wide?.imports(output, main, makeCanvas, linear => {
        const id = nextSurfaceId++;
        surfaces.set(id, { gen: surfaceDevice, canvas: linear.canvas, linear, rev: 1, owned: true });
        return BigInt(surfaceDevice) << 32n | BigInt(id);
      }),
      register_r8_icon,
      release_icon,
      surface_is_alive: (id, gen) => surfaceFor(id, gen)?.canvas ? 1 : 0,
      surface_size_w: (id, gen) => surfaceFor(id, gen)?.canvas?.width ?? 0,
      surface_size_h: (id, gen) => surfaceFor(id, gen)?.canvas?.height ?? 0,
      surface_revision: (id, gen) => surfaceFor(id, gen)?.rev ?? 0,
      surface_create,
      surface_resize: (id, gen, w, h) => writeSurface(id, gen, ({ canvas }) => {
        canvas.width = w;
        canvas.height = h;
      }),
      surface_upload,
      surface_release,
      surface_device: () => surfaceDevice,
      frame_cost: () => frameCost,
      submit_frame_ext,
    },
    setHostViews(port) { views = port; previousPaint = null; },
    registerSurface,
    writeSurface, capture, boxEffects: effects,
    p95() {
      if (timingCount === 0) return 0;
      return timings.slice(0, timingCount).sort()[Math.ceil(timingCount * 0.95) - 1];
    },
    get surfaceRect() { return acceptedSurfaceRect; },
  };
}
