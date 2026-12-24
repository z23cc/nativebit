import { maxFrameStrokes, readStrokes } from "./nb_strokes.mjs";

export const surface_nearest = 0x200;

export function unpackU16Bytes(str, byteLen) {
  if (!Number.isSafeInteger(byteLen) || byteLen < 0 || str.length !== Math.ceil(byteLen / 2))
    throw new RangeError("invalid packed byte length");
  const bytes = new Uint8Array(byteLen);
  for (let i = 0; i < str.length; i++) {
    const word = str.charCodeAt(i);
    bytes[2 * i] = word;
    if (2 * i + 1 < byteLen) bytes[2 * i + 1] = word >>> 8;
  }
  return bytes;
}

export function packBytesU16(bytes) {
  const chunks = [];
  for (let offset = 0; offset < bytes.length; offset += 8192) {
    const end = Math.min(bytes.length, offset + 8192);
    const units = [];
    for (let i = offset; i < end; i += 2) units.push(bytes[i] | ((bytes[i + 1] ?? 0) << 8));
    chunks.push(String.fromCharCode(...units));
  }
  return chunks.join("");
}

function check(condition, message, submitResult = 2) {
  if (!condition) throw Object.assign(new RangeError(message), { submitResult });
}

function reader(bytes, magic, minLength, version = 1) {
  check(bytes.byteLength >= minLength, "truncated packet");
  const view = new DataView(bytes.buffer, bytes.byteOffset, bytes.byteLength);
  const u = at => view.getUint32(at, true);
  const i = at => view.getInt32(at, true);
  const f = at => view.getFloat32(at, true);
  const short = at => view.getUint16(at, true);
  check(u(0) === magic, "bad packet magic");
  check(short(4) === version, "unsupported packet version", 4);
  return { u, i, f, short };
}

function words(read, offset, count) {
  const values = new Array(count);
  for (let n = 0; n < count; ++n) values[n] = read(offset + 4 * n);
  return values;
}

// The scale of a DrawShape on top of the frame's, from the high half of its last word:
// a normal, positive binary16, or 0 for 1.
function shapeZoom(word) {
  const half = word >>> 16;
  if (half === 0) return 1;
  check(half >= 0x400 && half < 0x7c00, "invalid shape zoom");
  return 2 ** ((half >>> 10) - 15) * (1 + (half & 1023) / 1024);
}

export function decodeFrame(bytes) {
  const { u, f, short } = reader(bytes, 0x5046424e, 64);
  const count = u(28), quadCount = u(32), quadOffset = u(40);
  check(u(36) === 64 && quadOffset === 64 + count * 32 &&
    u(44) === bytes.length && bytes.length === quadOffset + 64 * quadCount, "invalid NBFP offsets");
  check(short(6) <= 1 && words(u, 48, 4).every(v => v === 0), "invalid NBFP flags");
  const width = u(16), height = u(20), scale = f(24);
  check(width <= 0x7fffffff && height <= 0x7fffffff &&
    Number.isFinite(scale) && scale > 0, "invalid viewport");
  const commands = [], quads = [];
  let depth = 0, nextQuad = 0;
  for (let n = 0; n < count; n++) {
    const at = 64 + n * 32, w = words(u, at, 8), floats = words(f, at, 8), tag = w[0];
    const command = { tag, words: w, floats };
    if (tag === 0) check(++depth <= 64 && w.slice(5).every(v => v === 0), "invalid clip");
    else if (tag === 1) check(--depth >= 0 && w.slice(1).every(v => v === 0), "invalid pop");
    else if (tag === 2) {
      check(w[1] === nextQuad && w[2] > 0 && w[1] + w[2] <= quadCount &&
        w.slice(3).every(v => v === 0), "invalid quad range");
      nextQuad += w[2];
    } else {
      check(tag === 3 && Number.isFinite(floats[4]) && Number.isFinite(floats[5]),
        "invalid draw shape");
      command.scale = scale * shapeZoom(w[7]);
    }
    commands.push(command);
  }
  check(depth === 0 && nextQuad === quadCount, "incomplete NBFP stream");
  for (let at = quadOffset; at < bytes.length; at += 64) {
    const [x,y,w,h,...radii] = words(f, at, 8);
    const borderWidth = f(at+40), blur = f(at+44), dy = f(at+52), dx = f(at+56);
    check([x,y,w,h,...radii,borderWidth,blur,dy,dx].every(Number.isFinite) && !u(at+60), "invalid quad");
    quads.push({ x,y,w,h,radii,fill:u(at+32),border:u(at+36),borderWidth,blur,shadow:u(at+48),dy,dx });
  }
  return { id:u(8), flags:short(6), clear:u(12), width,height,scale,commands,quads };
}

// The capability an entry of each kind needs. Bits 16 and 32 have no kind of their own; 128 and
// kind 6 are not read.
const kindCaps = { 1: 1, 2: 2, 3: 4, 4: 8, 5: 64, 7: 256, 8: 512, 9: 1024, 10: 2048 };
const knownCaps = 16255;
// How large the numbers of a turn may be, WEB_ABI.md, "Turned nodes".
const turnLimits = [64, 64, 64, 64, 1e9, 1e9, 2 ** 24, 2 ** 24, 2 ** 25, 2 ** 25];

export function decodeExt(bytes, effects, frame) {
  const { u, f, short } = reader(bytes, 0x5845424e, 32);
  const caps = u(12), count = u(20), stopCount = u(28), entries = [], table = 32 + count * 48;
  check((caps & ~knownCaps) === 0, "unsupported render caps", 4);
  const n = short(6);
  check(n <= 4096 && !!n === !!(caps & 8192) && (!stopCount || caps & 264) && u(24) === bytes.length && bytes.length === table + stopCount * 8 + n*32,
    "invalid NBEX length or reserved bits");
  if (n) {
    effects?.reset?.();
    let prev = -1, a = 0, b = 0, layers = 0, entry = 32;
    for (let at = bytes.length - n*32; at < bytes.length; at += 32) {
      const i = u(at), c = frame?.commands[i], start = u(at+8), end = u(at+12);
      const op=u(at+4),color=u(at+16),s = f(at+20), dx = f(at+24), dy = f(at+28);
      if (op===7) {
        while (entry<table && u(entry)<i) entry+=48;
        check(c && i>=prev && entry<table && u(entry)===i && u(entry+4)===10 && effects?.readPicture,"invalid visual record");
        at=effects.readPicture(c,i,at,u,f,bytes.length); prev=i; continue;
      }
      if (op===5) {
        while (entry<table && u(entry)<i) entry+=48;
        check(at+64<=bytes.length,"invalid visual record");
        const h=[...words(f,at+8,6),...words(f,at+40,3)];
        check(c && i>=prev && entry<table && u(entry)===i && u(entry+4)===10 &&
          u(at+32)===i && u(at+36)===6 && words(f,at+52,3).every(v=>v===0) &&
          (at+64===bytes.length || u(at+64)!==i) && h.every(v=>Math.abs(v)<=1e12) &&
          h[8]+Math.min(0,h[6])+Math.min(0,h[7])>0,"invalid visual record");
        c.plane=h;
        at+=32; prev=i; continue;
      }
      check(c && i>=prev && Math.abs(dx)<=16384 && Math.abs(dy)<=16384, "invalid visual record");
      if (op===3 || op===4 || op===9) {
        while (entry<table && u(entry)<i) entry+=48;
        const k=start, kind=u(entry+4);
        check(entry<table && u(entry)===i,"invalid visual record");
        if (op===9) {
          check(kind===3 && c.tag===2 && c.words[2]===1 && (i>prev || u(at-28)===2) &&
            k<=2 && !end && !color && Math.abs(s)<=24 && dx===0 && dy===0, "invalid exposure");
          c.tone=[s,k]; prev=i;
          continue;
        }
        if (op===4) {
          check(kind===10 && k<=1 && end<=1 && !(color||u(at+20)) && Math.abs(dx)<=16 && Math.abs(dy)<=16 &&
            f(entry+16)<=8192 && f(entry+20)<=8192 && (c.mask?c.mask.length<512 && end===c.odd:k),
            "invalid visual record");
          (c.mask??=[]).push([k,dx,dy]); c.odd=end; prev=i;
          continue;
        }
        check(!c.mask && (kind===10 || kind===3 && k<9 && !end) &&
          k<=10 && end<=15 && (k===6 ? Math.abs(s)<=360 : s>=0 && s<=(k>=9?100:k>=2&&k<=4?8:1)) &&
          (k===10 || !color && !dx && !dy) &&
          (!c.ops || c.blend===end && c.ops.length<8), "invalid visual record");
        (c.ops??=[]).push([k,s,dx,dy,color]);
        c.blend=end;
        prev=i;
        continue;
      }
      if (op===2) {
        check((c.tag===0 || c.tag===2) && i>prev && s>0 && s<=1 &&
          !(start|end|color) && dx===0 && dy===0, "invalid visual record");
        effects?.bend?.(frame,c,s);
        prev=i;
        continue;
      }
      if (i !== prev || start >= b) layers = 0;
      check(c.tag === 3 && op === 1 && start < end && s >= 0 && s <= 100 &&
        (!layers || (start === a && end === b)) &&
        ++layers <= 4, "invalid visual record");
      effects?.ink?.(c,start,end,color,s,dx,dy);
      prev = i; a = start; b = end;
    }
  }
  let previous = -1, observed = caps & 8192, nextStop = 0, strokeRoom = maxFrameStrokes;
  // The numbers and stops of a box fill, WEB_ABI.md, "Box fills". A broken one is refused for good.
  function readFill(p, floats) {
    const shape = p[0] & 255, length = p[0] >>> 8, numbers = floats.slice(2, 7), [, a, b, c, d] = numbers;
    check(shape <= 3 && length >= 2 && length <= (shape === 3 ? 2 : 8) && p[1] === nextStop &&
      nextStop + length <= stopCount && p[7] <= (caps & 16 ? 1 : 0) && !p[8] && !p[9] && (shape === 1 || (!p[5] && !p[6])) &&
      numbers.every(Number.isFinite) && [a || b, c > 0 && d > 0, true, a > 0 && a <= b][shape], "invalid box fill", 4);
    const stops = [];
    for (let i = 0; i < length; ++i) {
      const at = table + 8 * nextStop++, offset = f(at);
      check(shape === 3 ? offset === i : Number.isFinite(offset) && (!i || offset >= stops[i - 1][0]),
        "invalid colour stop", 4);
      stops.push([offset, u(at + 4)]);
    }
    return { shape, numbers, stops, onBorder: p[7] === 1 };
  }
  for (let at = 32; at < table; at += 48) {
    const ordinal = u(at), kind = u(at+4), p = words(u, at+8, 10), floats = words(f, at+8, 10);
    check(ordinal > previous, "invalid NBEX ordinal");
    previous = ordinal;
    check(kindCaps[kind], "unsupported NBEX kind", 4);
    observed |= kindCaps[kind];
    if (kind === 4) {
      entries.push({ ordinal, kind, p, f:floats, fill:readFill(p, floats) });
      continue;
    }
    if (kind === 7) {
      const strokes = p[1] === nextStop && nextStop + 8 * p[0] <= stopCount ?
        readStrokes(bytes, table + 8 * nextStop, p, floats, strokeRoom) : null;
      check(strokes, "invalid strokes", 4);
      nextStop += 8 * strokes.count;
      strokeRoom -= strokes.count;
      entries.push({ ordinal, kind, p, f:floats, strokes });
      continue;
    }
    if (kind === 1) {
      const radii = floats.slice(4, 8);
      check(floats.slice(0,8).every(Number.isFinite) && floats[2] > 0 && floats[3] > 0 &&
        radii.every(v => v >= 0) && radii.some(v => v > 0) && !p[8] && !p[9], "invalid rounded clip");
    }
    else if (kind === 10) {
      check(floats.slice(0, 4).every((v, i) => Math.abs(v) <= 16777216 && floats[i+4] >= 0 &&
        floats[i+4] <= floats[2+i%2]/2) && floats[2] > 0 && floats[3] > 0 && floats[8] >= 0 &&
        floats[8] <= 1 && !p[9], "invalid group", 4);
    }
    else if (kind === 9) {
      check(Math.abs(floats[0]) <= 16777216 && p[1] <= 1 && !p.slice(2).some(Boolean), "invalid shadow", 4);
    }
    else if (kind === 8) {
      const area = floats[0] * floats[3] - floats[1] * floats[2];
      check(turnLimits.every((most, i) => floats[i] >= (i < 8 ? -most : 0) && floats[i] <= most) &&
        area > 0.99 && area < 1.01, "invalid turn", 4);
    }
    // Fit 2 repeats the surface.
    else if (kind === 3 && (p[3] & 255) === 2) observed |= 32;
    // `readBlurs` checks a blur, which needs the viewport.
    const matrix = kind === 3 && p[4] === 1;
    if (matrix) {
      observed |= 4096;
      check(floats[5] >= 0 && floats[5] <= 8 && floats[6] >= 0 && floats[6] <= 8 &&
        floats[7] >= 0 && floats[7] <= 1, "invalid picture matrix");
    }
    if (kind === 2 || kind === 3) check(p[0] && (kind !== 3 || (p[1] && (p[3] & ~(0x100 | surface_nearest)) >>> 0 <= 2)) && p[2] <= 65535 && p.slice(kind === 2 ? 3 : matrix ? 8 : 4).every(v => !v), "invalid extension payload");
    entries.push({ ordinal, kind, p, f:floats });
  }
  check(nextStop === stopCount, "unused colour stops", 4);
  // Whether a fill lies on text, and so whether 16 is needed, only the commands tell.
  check((observed | caps & 16) === caps, "required caps disagree with NBEX entries");
  check(Boolean(caps & 2) === Boolean(u(16)), "invalid icon epoch");
  return { id:u(8), caps, epoch:u(16), entries };
}

export const AX_ROLE_GRID = 37;
export const AX_ROLE_TABLE = 38;
export const AX_ROLE_TABLE_ROW = 39;
export const AX_ROLE_COLUMN_HEADER = 40;
export const AX_ROLE_ROW_HEADER = 41;
export const AX_ROLE_CELL = 42;
export const AX_ROLE_MENU_CHECK = 43;
export const AX_ROLE_MENU_RADIO = 44;
export const AX_ROLE_SPIN_BUTTON = 45;
export const AX_NODE_CURRENT = 0x1C000;
export const AX_NODE_MIXED = 0x20000;
export const AX_NODE_SECURE = 0x40000;
export const AX_NODE_PLACEHOLDER = 0x80000;
export const AX_NODE_SHORTCUT = 0x100000;
export const AX_NODE_NAMED = 0x200000;
const axSizes = {36:8, [AX_ROLE_COLUMN_HEADER]:12, [AX_ROLE_ROW_HEADER]:8,
  [AX_ROLE_CELL]:8, [AX_ROLE_SPIN_BUTTON]:32};
const invalidRoles = [3, 4, 11, 13, 14, 18, AX_ROLE_SPIN_BUTTON];
const flagRoles = { 0x800: invalidRoles, 0x40: [11, 13, 14], 0x80: [16, 20], 0x100: [18], 0x400: [20] };
const focusableRoles = [11, 12, 13, 14, 16, 18];
// Roles 17 and 19 carry a relation in row_index: the selected Tab and the expanded ComboBox, or the
// text field (3, 4) that a ListBox completes.
// A v4 Tooltip (21) names its trigger, any earlier node that is no overlay (21..24), whatever its flags.
const relationTarget = { 17: [16, 0x80], 19: [18, 0x100], 21: [0, 0], 24: [0, 0x800] };
// v6 roles 25..36: allowed flags, then the least (-1) and greatest (the least) row_index.
const axRules = [[AX_NODE_CURRENT | 0x237], [0x277], [0x337], [0x223b, 0, 10000], [0x31, -1, 10000],
  [1], [1], [1], [1], [1, 1, Infinity], [0x233], [0x17b7, 1, Infinity],
  [0x237,0,Infinity], [0x237,0,Infinity], [0x6b7,1,Infinity], [0x237,1,Infinity],
  [0x237,1,Infinity], [0x2b7,1,Infinity], [AX_NODE_MIXED | 0x277,0,Infinity], [0x277,0,Infinity], [0x2a3b]];
/** The NBAX version this module's host speaks: what an entry must report and a mirror negotiate. */
export const AX_VERSION = 7;

// FOCUSABLE (0x200) is independent of PRESS and valid only on enabled v2/v3 control roles.
// Passive v4 roles 21..23 and v5 ErrorMessage (24) carry only ENABLED.
export function decodeAx(bytes, version = AX_VERSION) {
  check(version === AX_VERSION, "unsupported NBAX version", 4);
  const { u, i, f, short } = reader(bytes, 0x5841424e, 32, version);
  const view = new DataView(bytes.buffer, bytes.byteOffset, bytes.byteLength);
  const count = u(16), pool = u(20), revFlags = u(28), rev = revFlags & 0x3fffffff;
  check(short(6) === 32 && count <= 174761 && bytes.length <= 16777216 && rev > 0 &&
    pool >= 32 + 72 * count && u(24) === bytes.length && pool <= bytes.length &&
    !(bytes.length % 2) && bytes.length-pool <= 4194304, "invalid NBAX header");
  let ext = 32 + 72 * count, end = ext;
  for (let n = 0; n < count; n++) {
    const flags = u(88 + 72*n);
    end += (flags & AX_NODE_PLACEHOLDER ? 8 : axSizes[u(44 + 72*n)] ?? 0) + (flags & AX_NODE_SHORTCUT ? 8 : 0);
  }
  check(end === pool, "invalid NBAX extensions");
  const string = (off, len) => {
    check(!(off % 2) && pool + off + len * 2 <= bytes.length, "invalid NBAX string");
    return packBytesU16(bytes.subarray(pool + off, pool + off + len * 2));
  };
  const ids = new Set(), nodes = [];
  const focused = i(12);
  check(focused >= -1 && focused < count, "invalid focused index");
  for (let n = 0; n < count; n++) {
    const at = 32 + 72 * n, lo = u(at), hi = u(at+4), parent = i(at+8), role = u(at+12);
    const key = hi + ":" + lo;
    check((lo || hi) && !ids.has(key) && parent >= -1 && parent < n && role >= 1 && role <= AX_ROLE_SPIN_BUTTON, "invalid NBAX node");
    ids.add(key);
    const [x,y,w,h] = words(f, at+16, 4), flags = u(at+56), mode = (flags >> 4) & 3;
    const target = relationTarget[role], rowIndex = i(at+60), rowCount = i(at+64), rule = axRules[role - 25];
    const [mask, least = -1, greatest = least] = rule ?? [[2,5,16,20].includes(role) ? AX_NODE_CURRENT | 0xfff : role === 11 ? AX_NODE_MIXED | 0xfff :
      role === 3 ? AX_NODE_SECURE | AX_NODE_PLACEHOLDER | 0xfff : role === 4 ? AX_NODE_PLACEHOLDER | 0xfff : 0xfff];
    // A slider's row_count is its small step (low half) and its large one, in basis points.
    check([x,y,w,h].every(Number.isFinite) && w >= 0 && h >= 0 && !(flags & ~(mask | AX_NODE_SHORTCUT | (role === 2 ? AX_NODE_NAMED : 0))) && (flags & AX_NODE_CURRENT) <= 0x10000 && (flags & (AX_NODE_MIXED | 0x40)) !== (AX_NODE_MIXED | 0x40) &&
      (!(flags & (rule ? 0x2608 : 0x600)) || (flags & 1)) &&
      (role !== 28 || (rowCount & 0xffff) <= 10000 && rowCount >>> 16 <= 10000) &&
      (rule ? rowIndex >= least && rowIndex <= greatest &&
          (role !== 36 || !(flags & 0x100) || (flags & 0x1000)) :
        (!(flags & 0x200) || focusableRoles.includes(role)) &&
        Object.entries(flagRoles).every(([bit, allowed]) => !(flags & bit) || allowed.includes(role)) &&
        (role <= 20 || !(flags & ~(1 | AX_NODE_SHORTCUT)))) &&
      Boolean(flags & 2) === (focused === n), "invalid NBAX geometry or flags");
    if (target) {
      const related = nodes[rowIndex];
      check(rowIndex === -1 || (rowIndex >= 0 && rowIndex < n && (target[0] ?
        related.role === target[0] && (related.flags & target[1]) || role === 19 && (related.role === 3 || related.role === 4) :
        role === 24 ? invalidRoles.includes(related.role) && (related.flags & target[1]) : related.role <= 20 || related.role > 24)),
        "invalid NBAX relation");
    }
    const labelCU = u(at+36), totalCU = u(at+68), valueCU = u(at+44), valueOff = u(at+40);
    const selStart = i(at+48), selLen = i(at+52);
    check(labelCU <= 256 && selStart >= 0 && selLen >= 0 && selStart + selLen <= totalCU, "invalid NBAX selection");
    if (mode === 1) check(valueCU === totalCU && valueCU <= 32768, "invalid inline value");
    else check(!valueCU && !valueOff && (mode === 0) === (totalCU === 0), "invalid external value");
    const state = {};
    if (flags & AX_NODE_PLACEHOLDER) {
      check(u(ext+4) <= 256, "invalid NBAX string");
      state.placeholder = string(u(ext),u(ext+4));
      ext += 8;
    }
    if (flags & AX_NODE_SHORTCUT) {
      check(u(ext+4) <= 256, "invalid NBAX string");
      state.shortcut = string(u(ext),u(ext+4));
      ext += 8;
    }
    const current = flags >> 14 & 7;
    if (current) state.current = [null,"page","step","date","true"][current];
    if ([7,9,16,20,36,AX_ROLE_MENU_CHECK,AX_ROLE_MENU_RADIO].includes(role)) {
      const pos = role === 36 ? i(ext) : rowIndex, size = role === 36 ? i(ext+4) : rowCount;
      check(pos === 0 && size === 0 || pos > 0 && pos <= size, "invalid NBAX position");
      if (pos) Object.assign(state, {pos, size});
    }
    if (role === AX_ROLE_GRID || role === AX_ROLE_TABLE) check(rowCount > 0, "invalid NBAX table");
    if (role >= AX_ROLE_TABLE_ROW && role <= AX_ROLE_CELL) {
      const owner = nodes[parent], table = role === AX_ROLE_TABLE_ROW ? owner : nodes[owner?.parent];
      check((table?.role === AX_ROLE_GRID || table?.role === AX_ROLE_TABLE) && rowIndex <= table.rowIndex, "invalid NBAX row");
      state.grid = table.role === AX_ROLE_GRID;
      if (role === AX_ROLE_TABLE_ROW) check(!rowCount, "invalid NBAX row");
      else {
        const rows = i(ext), columns = i(ext+4);
        check(owner.role === AX_ROLE_TABLE_ROW && owner.rowIndex === rowIndex && rowCount > 0 &&
          rows > 0 && columns > 0 && rowIndex+rows-1 <= table.rowIndex &&
          rowCount+columns-1 <= table.rowCount, "invalid NBAX cell");
        Object.assign(state,{rows,columns});
        if (role === AX_ROLE_COLUMN_HEADER) {
          check(u(ext+8) <= 2, "invalid NBAX sort");
          state.sort = ["none","ascending","descending"][u(ext+8)];
        }
      }
    }
    if (role === AX_ROLE_SPIN_BUTTON) {
      const range = [0,8,16,24].map(k => view.getFloat64(ext+k,true));
      const [now,min,max,step] = range;
      check(rowCount >= 0 && rowCount <= 3 && range.every(Number.isFinite) && min <= now && now <= max && step > 0, "invalid NBAX range");
      Object.assign(state,{now,step});
      if (!(rowCount & 1)) state.min = min;
      if (!(rowCount & 2)) state.max = max;
    }
    ext += axSizes[role] ?? 0;
    nodes.push({ ...state,lo,hi,parent,role,x,y,w,h,label:string(u(at+32), labelCU),
      value:mode === 1 ? string(valueOff,valueCU) : "", mode, flags, selStart,selLen,
      rowIndex:target ? -1 : rowIndex, relation:target ? rowIndex : -1, rowCount,totalCU });
  }
  return { id:u(8), version, rev, revFlags, focused, nodes };
}

const vk = "KeyA KeyS KeyD KeyF KeyH KeyG KeyZ KeyX KeyC KeyV IntlBackslash KeyB KeyQ KeyW KeyE KeyR KeyY KeyT Digit1 Digit2 Digit3 Digit4 Digit6 Digit5 Equal Digit9 Digit7 Minus Digit8 Digit0 BracketRight KeyO KeyU BracketLeft KeyI KeyP Enter KeyL KeyJ Quote KeyK Semicolon Backslash Comma Slash KeyN KeyM Period Tab Space Backquote Backspace NumpadBackspace Escape MetaRight MetaLeft ShiftLeft CapsLock AltLeft ControlLeft ShiftRight AltRight ControlRight Fn F17 NumpadDecimal  NumpadMultiply  NumpadAdd  NumLock AudioVolumeUp AudioVolumeDown AudioVolumeMute NumpadDivide NumpadEnter  NumpadSubtract F18 F19 NumpadEqual Numpad0 Numpad1 Numpad2 Numpad3 Numpad4 Numpad5 Numpad6 Numpad7 F20 Numpad8 Numpad9 IntlYen IntlRo NumpadComma F5 F6 F7 F3 F8 F9 Lang2 F11 Lang1 F13 F16 F14  F10 ContextMenu F12  F15 Insert Home PageUp Delete F4 End F2 PageDown F1 ArrowLeft ArrowRight ArrowDown ArrowUp  PrintScreen ScrollLock Pause F21 F22 F23 F24".split(" ");
export const keyCode = code => code ? vk.indexOf(code) : -1;
export const modifiers = e => (e.shiftKey ? 1 : 0) | (e.ctrlKey ? 2 : 0) |
  (e.altKey ? 4 : 0) | (e.metaKey ? 8 : 0);
