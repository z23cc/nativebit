// Runs in the browser. The blanks at the end of a line hang past it, as on the desktops, and no width has
// them. Gives every case that is wrong.
export async function wrongBlanks() {
  const { createShaper } = await import("/platform/web/js/nb_text_shaper.mjs");
  const { packBytesU16, unpackU16Bytes } = await import("/platform/web/js/nb_wire.mjs");
  const shaper = createShaper();
  const { shape_styled, shape_read_metrics_u16, shape_caret_x, shape_utf16_for_x, shape_line_spans_u16 } =
    shaper.imports;
  const noWrap = 16, ellipsis = 32, spaced = 64, bold = 3, box = 32;
  // A run is [start, end, face, spacing].
  const shape = (text, width, { flags = 0, limit = 0, runs = [], spacing = 0 } = {}) => {
    const words = [flags, limit];
    const bits = value => new Uint32Array(Float32Array.of(value).buffer)[0];
    if (flags & spaced) words.push(bits(spacing));
    for (const [start, end, face, gap = spacing] of runs) {
      words.push(start, end, face, bits(1), 0, ...(flags & spaced ? [bits(gap)] : []));
    }
    return shape_styled(text, 16, width, 1, packBytesU16(new Uint8Array(Uint32Array.from(words).buffer)), 0);
  };
  const widthOf = (text, options) => shaper.get(shape(text, -1, options)).lines[0].width;
  const floats = packed => [...new Float32Array(unpackU16Bytes(packed, packed.length * 2).buffer)];
  const wrong = [];
  const same = (a, b) => typeof a === "number" && typeof b === "number" ? Math.abs(a - b) < 0.1
    : Array.isArray(a) && Array.isArray(b) ? a.length === b.length && a.every((item, i) => same(item, b[i]))
      : a === b;
  const equal = (name, got, expected) => {
    if (!same(got, expected)) wrong.push(`${name}: ${JSON.stringify(got)}, not ${JSON.stringify(expected)}`);
  };
  // Every line as [text, width], and the width of the layout is that of the widest one.
  const lines = (name, text, width, expected, options) => {
    const id = shape(text, width, options);
    const got = shaper.get(id).lines;
    equal(name, got.map(line => [text.slice(line.start, line.start + line.length), line.width]), expected);
    equal(`${name}, layout`, floats(shape_read_metrics_u16(id))[0], Math.max(...expected.map(([, w]) => w)));
    return id;
  };
  const spans = (id, start, end) => floats(shape_line_spans_u16(id, 0, start, end));

  const a = widthOf("aaa"), b = widthOf("bbb"), narrow = Math.max(a, b) + 1;
  for (const blanks of [" ", "   ", "          ", "\t", "\u3000", "\u3000\u3000", "\u200b", "\u2003", "\u2009",
    " \t\u3000"]) {
    lines(`blanks ${escape(blanks)}`, `aaa${blanks}bbb`, narrow, [[`aaa${blanks}`, a], ["bbb", b]]);
  }
  // A blank without a break is part of its word, which is cut where it no longer fits.
  for (const blank of ["\u00a0", "\u202f"]) {
    const rest = widthOf(blank + "i");
    lines(`no break ${escape(blank)}`, `aaa${blank}i`, a + 1, [["aaa", a], [blank + "i", rest]]);
    lines(`no break ${escape(blank)} at the end`, `aaa${blank}`, 200, [["aaa" + blank, widthOf("aaa" + blank)]]);
  }
  lines("room for one blank", "aaa   bbb", Math.max(widthOf("aaa "), b) + 1, [["aaa   ", a], ["bbb", b]]);
  lines("hard break", "aaa   \nbbb", narrow, [["aaa   ", a], ["bbb", b]]);
  lines("hard break with room", "aaa   \nbbb", 200, [["aaa   ", a], ["bbb", b]]);
  lines("end of the text", "bbb aaa   ", narrow, [["bbb ", b], ["aaa   ", a]]);
  lines("only blanks", " ".repeat(20), 20, [[" ".repeat(20), 0]]);
  lines("only blanks, then a word", " ".repeat(20) + "aaa", narrow, [[" ".repeat(20), 0], ["aaa", a]]);
  lines("long word", "aaaaaa   bbb", narrow, [["aaa", a], ["aaa   ", a], ["bbb", b]]);
  lines("wide characters", "中文 中文", widthOf("中文") + 1, [["中文 ", widthOf("中文")], ["中文", widthOf("中文")]]);
  lines("bold blanks", "aaa   bbb", narrow, [["aaa   ", a], ["bbb", b]], { runs: [[3, 6, bold]] });
  const heavy = widthOf("aaa", { runs: [[0, 3, bold]] });
  lines("bold word", "aaa   bbb", Math.max(heavy, b) + 1, [["aaa   ", heavy], ["bbb", b]],
    { runs: [[0, 4, bold]] });
  const loose = { flags: spaced, spacing: 3 };
  lines("letter spacing", "aaa   bbb", narrow + 9, [["aaa   ", a + 9], ["bbb", b + 9]], loose);
  lines("inline box", "a\ufffc   bbb", widthOf("a") + 31, [["a\ufffc   ", widthOf("a") + 30], ["bbb", b]],
    { flags: spaced, runs: [[1, 2, box, 30]] });

  // The caret and the selection go on over the blanks, and a caret does not leave the box.
  const roomy = narrow + 2 * widthOf(" ");
  const id = lines("caret", "aaa          bbb", roomy, [["aaa          ", a], ["bbb", b]]);
  equal("caret behind the word", shape_caret_x(id, 0, 3), a);
  equal("caret in the blanks", shape_caret_x(id, 0, 4), widthOf("aaa "));
  equal("caret at the end", shape_caret_x(id, 0, 13), roomy);
  equal("click past the end", [shape_utf16_for_x(id, 0, 1000), shape_utf16_for_x(id, 0, -1000)], [13, 0]);
  equal("selected blanks", spans(id, 3, 13), [a, widthOf("aaa          ")]);

  const alef = widthOf("אבג"), dalet = widthOf("דהו");
  const rtl = lines("right to left", "אבג   דהו", Math.max(alef, dalet) + 1, [["אבג   ", alef], ["דהו", dalet]]);
  equal("right to left, carets", [0, 3, 4, 6].map(at => shape_caret_x(rtl, 0, at)), [alef, 0, 0, 0]);
  equal("right to left, clicks", [-1000, 1000].map(x => shape_utf16_for_x(rtl, 0, x)), [6, 0]);
  equal("right to left, selected word", spans(rtl, 0, 3), [0, alef]);
  equal("right to left, selected blanks", spans(rtl, 3, 6), [-widthOf("   "), 0]);
  const mixed = widthOf("אבג abc");
  const ends = lines("right to left, Latin at the end", "אבג abc   דהו", mixed + 1,
    [["אבג abc   ", mixed], ["דהו", dalet]]);
  equal("right to left, selected blanks after Latin", spans(ends, 7, 10), [-widthOf("   "), 0]);
  const latin = widthOf("abc אבג");
  const starts = lines("Hebrew at the end", "abc אבג   xyz", latin + 1, [["abc אבג   ", latin], ["xyz", widthOf("xyz")]]);
  equal("selected blanks after Hebrew", spans(starts, 7, 10), [latin, latin + widthOf("   ")]);

  // Blanks alone hide nothing and take no "…".
  const cuts = (...input) => shaper.get(shape(...input)).lines.map(({ length, cut }) => [length, cut]);
  equal("one line of two", cuts("aaa   bbb", narrow, { limit: 1 }), [[6, 1]]);
  equal("one line of one", cuts("aaa   ", narrow, { limit: 1, flags: ellipsis }), [[6, 0]]);
  equal("dots", cuts("aaa   bbb", widthOf("aaa…") + 1, { limit: 1, flags: ellipsis }), [[3, 2]]);
  equal("dots on the second line", cuts("aaa   bbb ccc", Math.max(a, widthOf("bbb…")) + 1,
    { limit: 2, flags: ellipsis }), [[6, 0], [3, 2]]);
  equal("one long line", cuts("aaa   ", narrow, { flags: noWrap | ellipsis }), [[6, 0]]);
  // A field that does not wrap scrolls to the caret behind its blanks.
  const open = shape("aaa   ", -1);
  equal("without wrapping", [shaper.get(open).lines[0].width, shape_caret_x(open, 0, 6)],
    [a + widthOf("   "), a + widthOf("   ")]);
  return wrong;
}

// Runs in the browser against the same packed submit interface as the Wasm host.
export async function checkRender(scale) {
  const { createRenderer, inspectFrames } = await import("/platform/web/js/nb_canvas_renderer.mjs");
  const { createShaper } = await import("/platform/web/js/nb_text_shaper.mjs");
  const { packBytesU16 } = await import("/platform/web/js/nb_wire.mjs");
  function check(ok, reason) {
    if (!ok) throw new Error(`DPR ${scale}: ${reason}`);
  }

  const canvas = document.createElement("canvas");
  const inspection = inspectFrames(canvas);
  const shaper = createShaper();
  const renderer = createRenderer(canvas, shaper);
  const text = "中文排版测试中文排版测试\n\ne\u0301 👩‍💻\nשלום\n";
  const id = shaper.imports.shape_paragraph(text, 18, 96, 1);
  // A plain line is one piece, which holds its text and direction.
  const lines = shaper.get(id).lines.map(line => ({ ...line.pieces[0], ...line }));
  const segments = new Intl.Segmenter(undefined, { granularity: "grapheme" });
  const boundaries = new Set(Array.from(segments.segment(text), part => part.index));
  boundaries.add(text.length);
  let cursor = 0;
  for (const [i, line] of lines.entries()) {
    check(line.start === cursor && text.startsWith(line.text, cursor), "lost text at " + cursor);
    check(line.width <= 96 && boundaries.has(cursor), "bad wrap at " + cursor);
    const end = cursor + line.text.length;
    for (const offset of [cursor, end]) {
      const x = shaper.imports.shape_caret_x(id, i, offset);
      check(shaper.imports.shape_utf16_for_x(id, i, x) === offset, "caret mismatch at " + offset);
    }
    cursor = end + Number(text[end] === "\n");
  }
  check(cursor === text.length && lines.length >= 6 && lines.at(-1).text === "" &&
    lines.at(-2).direction === "rtl" && lines.at(-4).text === "", "hard/soft breaks or RTL direction");

  const icon = renderer.imports.register_r8_icon(2, 1, "\u00ff", 2, 1);
  const surface = document.createElement("canvas");
  surface.width = surface.height = 8;
  const source = surface.getContext("2d");
  source.fillStyle = "#0f0";
  source.fillRect(0, 0, 8, 8);
  renderer.registerSurface(1, 1, surface, 1);

  // Each entry is a little-endian u32 unless explicitly encoded as an f32.
  const bits = n => new Uint32Array(new Float32Array([n * scale]).buffer)[0];
  const quad = (x, y, w, h, color, radius = 0) => [
    ...[x, y, w, h, radius, radius, radius, radius].map(bits), color, 0, 0, 0, 0, 0, 0, 0,
  ];
  const pack = words => packBytesU16(new Uint8Array(words.buffer));
  function encodeFrame(commands, quads, { id = 1, clear = 0, width = 256, height = 320 } = {}) {
    const offset = 64 + commands.length * 32;
    const base = new Uint32Array(offset / 4 + quads.length * 16);
    base.set([0x5046424e, 0x10001, id, clear, width * scale, height * scale, bits(1),
      commands.length, quads.length, 64, offset, base.byteLength]);
    commands.forEach((cmd, i) => base.set(cmd, 16 + i * 8));
    base.set(quads.flat(), offset / 4);
    return base;
  }

  function encodeExtensions(entries, id, caps, epoch = 0) {
    const ext = new Uint32Array(8 + entries.length * 12);
    ext.set([0x5845424e, 1, id, caps, epoch, entries.length, ext.byteLength]);
    entries.forEach((entry, i) => ext.set(entry, 8 + i * 12));
    return ext;
  }

  function submit(target, base, ext) {
    return target.imports.submit_frame_ext(pack(base), base.byteLength,
      ext ? pack(ext) : "", ext?.byteLength ?? 0);
  }

  const blue = 0xffff0000, red = 0xff0000ff;
  const quads = [
    quad(0, 0, 64, 64, blue),
    // Transparent center with a red border and a hard shadow down and right.
    [...quad(72, 8, 32, 32, 0, 8).slice(0, 9), red, bits(4), 0, blue, bits(8), bits(4), 0],
    [...quad(128, 8, 32, 32, 0).slice(0, 11), bits(3), blue, bits(6), 0, 0],
    quad(176, 8, 32, 32, 0),
    quad(216, 8, 32, 32, 0, 12),
  ];
  const commands = [
    [0, 8 * scale, 8 * scale, 48 * scale, 48 * scale],
    [2, 0, 1], [1], [2, 1, 2], [2, 3, 1], [2, 4, 1],
    [3, id, 0, lines.length, bits(8), bits(64), 0xff000000, 65535],
  ];
  const extensions = [
    [0, 1, ...[8, 8, 48, 48, 20, 0, 0, 0].map(bits)],
    [4, 2, icon, red, 65535],
    [5, 3, 1, 1, 65535, 0],
  ];
  const base = encodeFrame(commands, quads);
  const ext = encodeExtensions(extensions, 1, 7, 1);
  check(submit(renderer, base, ext) === 0, "submit failed");
  const read = target => target.getContext("2d").getImageData(0, 0, target.width, target.height).data;
  const samePixels = (a, b) => a.length === b.length && a.every((value, i) => value === b[i]);
  // The largest difference in what shows, since a faint pixel keeps few bits of its colour.
  const levelsApart = (a, b) => {
    let worst = 0;
    for (let i = 0; i < a.length; i += 4) for (let c = 0; c < 4; ++c) {
      const shown = data => c === 3 ? data[i + 3] : data[i + c] * data[i + 3] / 255;
      worst = Math.max(worst, Math.abs(shown(a) - shown(b)));
    }
    return worst;
  };
  const data = read(canvas);
  const pixels = new Uint32Array(data.buffer);
  const pixel = (x, y) => pixels[y * scale * canvas.width + x * scale];
  for (const [x, y, expected] of [
    [4, 32, 0], [10, 10, 0], [54, 10, blue], [32, 32, blue],
    [88, 10, red], [88, 24, 0], [88, 44, blue], [88, 50, 0],
    [144, 24, 0], [180, 24, red], [204, 24, 0], [217, 9, 0], [232, 24, 0xff00ff00],
  ]) check(pixel(x, y) === expected, `pixel (${x},${y}) = ${pixel(x, y).toString(16)}`);
  const near = pixel(144, 42) >>> 24, far = pixel(144, 49) >>> 24;
  check(near > far && far > 0, `blurred shadow alpha ${near}/${far}`);

  // Sample inside each line, avoiding cross-engine differences at glyph edges.
  for (const line of lines) {
    const y = Math.round((64 + line.baseline) * scale);
    const start = (y - Math.floor(line.ascent * scale * 0.8)) * canvas.width;
    const ink = pixels.subarray(start, y * canvas.width).some(p => p >>> 24);
    check(ink === Boolean(line.text), "unexpected ink at UTF-16 offset " + line.start);
  }
  check(submit(renderer, base, ext) === 0 && samePixels(read(canvas), data), "atlas replay changed pixels");
  check(inspection.damage.full === 2 && inspection.damage.last.kind === "full",
    "shadow and surface replay must repaint the full frame");

  {
    const { boxEffects } = await import("/platform/web/box_effects.mjs");
    const target = document.createElement("canvas"), fonts = createShaper();
    let reads=0;
    const draw = createRenderer(target,fonts,undefined,(make,...args) => boxEffects((w,h) => {
      const c=make(w,h), ctx=c.getContext("2d"), read=ctx.getImageData.bind(ctx);
      ctx.getImageData=(...params)=>{ reads++; return read(...params); };
      return c;
    },...args));
    const mm = fonts.imports.shape_paragraph("MM",30,-1,1);
    const f = encodeFrame([[0,0,0,160*scale,120*scale],[3,mm,0,1,0,0,0xffffffff,65535],[1]],[]);
    const e = new Uint32Array([0x5845424e,0x30001,1,8192,0,0,128,0,
      1,1,0,1,red,0,0,bits(50),1,1,0,1,0xff00ff00,0,0,bits(105),1,1,1,2,blue,bits(2),0,bits(50)]);
    const plain = createRenderer(document.createElement("canvas"),fonts);
    check(!submit(plain,f,e),"text without optional Web effects");
    for (const dx of [0,0,NaN,75]) {
      e[14] = bits(dx);
      const status = submit(draw,f,e);
      if (!Number.isFinite(dx)) { check(status===2,"invalid shadow"); continue; }
      check(!status,"text shadow refused");
      const ink = read(target);
      const counts = [0,0,0];
      for (let y=50*scale; y<160*scale; ++y) for (let x=0; x<target.width; ++x) {
        const p = (y*target.width+x)*4;
        if (!ink[p+3]) continue;
        check(y<120*scale,"shadow escaped clip");
        if (ink[p]>20) check((x>=70*scale)===!!dx,"stale shadow");
        for (let j=0; j<3; j++) if (ink[p+j]>20) counts[j]++;
      }
      check(counts.every(n=>n>5),"missing shadow "+counts);
    }
    check(reads===1,"moving shadow read back glyphs again");
    e[12]=blue;
    check(!submit(draw,f,e) && reads===1,"tint change read back glyphs");
    const tinted=read(target);
    check(!tinted.slice(4*50*scale*target.width).some((v,i)=>!(i%4) && v),"old red shadow");
    check(!submit(draw,f,null) && !submit(draw,f,e) && reads===2,"shadow scratch outlived its last frame");
  }

  {
    const { boxEffects } = await import("/platform/web/box_effects.mjs");
    const target = document.createElement("canvas");
    const draw = createRenderer(target,shaper,undefined,boxEffects);
    const q = quad(0,0,80,80,red,40);
    q[9] = blue; q[10] = bits(3);
    const f = encodeFrame([[2,0,1],[0,80*scale,0,80*scale,80*scale],[2,1,1],[1]],[q,quad(80,0,80,80,red)]);
    const e = new Uint32Array([0x5845424e,0x20001,1,8193,0,1,144,0,
      1,1,...[80,0,80,80,40,40,40,40].map(bits),0,0,
      0,2,0,0,0,0,0,0,1,2,0,0,0,0,0,0]);
    for (const s of [1,0.01,NaN,1]) {
      e[25]=e[33]=bits(s/scale);
      const status=submit(draw,f,e);
      if (!Number.isFinite(s)) { check(status===2,"invalid curve"); continue; }
      check(!status,"continuous corner refused");
      const px=new Uint32Array(read(target).buffer);
      for (const [x,y,color] of [[7,7,blue],[10,10,red],[90,10,red],[4,4,0]]) {
        const got=px[scale*(y*target.width+x)];
        check(got===(s===1?color:0),"corner "+s+" at "+x+" = "+got.toString(16));
      }
    }
  }

  // Same horizontal cut as platform/common/tests/shadow_pixels.h.
  {
    const target = document.createElement("canvas"), draw = createRenderer(target, createShaper());
    const green = 0xff00ff00;
    const boxes = [blue, red, 0, green, blue].map((shadow, i) => [
      ...quad(40, 40, 80, 80, i === 2 ? 0xffffffff : 0, 12).slice(0, 9),
      i === 2 ? red : 0, bits(2), 0, shadow, 0, bits(i === 4 ? 6 : 0), 0,
    ]);
    const f = encodeFrame(boxes.map((_, i) => [2, i, 1]), boxes);
    const e = encodeExtensions([[0, 9, bits(12)], [1, 9, bits(6)], [3, 9, bits(8), 1], [4, 9, bits(-2), 1]], 1, 1024);
    check(submit(draw, f, e) === 0, "layered shadows");
    const row = new Uint32Array(read(target).buffer);
    for (let x = 0; x < 150; x++) {
      const want = x < 28 || x >= 132 ? 0 : x < 34 || x >= 126 ? blue :
        x < 42 || x >= 118 ? red : x < 46 ? blue : x < 50 || x >= 110 ? green : 0xffffffff;
      check(row[scale * (80 * target.width + x)] === want, "shadow pixel " + x);
    }
    e[11] = 2;
    check(submit(draw, f, e) === 4, "invalid inset accepted");
  }

  {
    const { boxEffects } = await import("/platform/web/box_effects.mjs");
    const target = document.createElement("canvas"), draw = createRenderer(target, createShaper(), undefined, boxEffects);
    const clip = [0, 20*scale, 20*scale, 100*scale, 100*scale];
    const fields = [...[20,20,100,100,20,10,30,40].map(bits), bits(0.5/scale)];
    const f = encodeFrame([clip, [2,0,2], [1], clip, [2,2,1], [1], [2,3,1]],
      [quad(0,0,140,140,red),quad(0,0,140,140,blue),quad(20,20,5,5,0xff00ff00),quad(140,20,10,10,red)]);
    const e = encodeExtensions([[0,10,...fields],[3,10,...fields]],1,2048);
    check(submit(draw,f,e) === 0, "groups");
    const rgba = read(target);
    for (let y = 0; y < 140*scale; y++) for (let x = 0; x < 140*scale; x++) {
      if (x < 25*scale && y < 25*scale) continue;
      const dx = (x+0.5)/scale-20, dy = (y+0.5)/scale-20;
      const alpha = 127.5 * Math.max(0, Math.min(1, dx/20, (100-dx)/30)) * Math.max(0, Math.min(1, dy/10, (100-dy)/40));
      const i = 4*(y*target.width+x);
      check(!rgba[i] && !rgba[i+1] && Math.abs(rgba[i+3]-alpha) < 2,
        "group pixel " + [x,y,rgba[i+3],alpha]);
    }
    check(rgba[4*scale*(25*target.width+145)] === 255, "group leaked into sibling");
    const box=[20,20,100,100,0,0,0,0,1/scale].map(bits);
    function program(entries,ops) {
      const base=encodeExtensions(entries,1,2048|8192);
      const result=new Uint32Array(base.length+8*ops.length);
      result.set(base); result[1]|=ops.length<<16; result[6]=result.byteLength;
      result.set(ops.flat(),base.length);
      return result;
    }
    const card=encodeFrame([clip,[2,0,2],[1]],
      [quad(20,20,50,100,0xffc08040),quad(70,20,50,100,0xff4060c0)]);
    const plane=program([[0,10,...box]],[[0,5,...[160,0,40,0,100,20].map(bits)],[0,6,bits(.5/scale),0,bits(1/scale),0,0,0]]);
    check(submit(draw,card,plane)===0,"projected group");
    const shot=read(target);
    for (const [x,y,...rgb] of [[50,92,64,128,192],[94,40,64,128,192],[125,35,192,96,64]]) {
      const at=4*scale*(y*target.width+x);
      check(rgb.every((v,i)=>Math.abs(v-shot[at+i])<=2),"projected sample "+[x,y,...shot.slice(at,at+4)]);
    }
    check(!shot[4*scale*(100*target.width+120)+3],"outside projected card");
    const maskRows=i=>[[i,4,1,0,0,0,0,0],[i,4,0,0,0,0,bits(1/scale),0],[i,4,0,0,0,0,0,bits(1/scale)]];
    const clipped=program([[0,10,...box]],[...maskRows(0),[...plane.slice(-16,-8)],[...plane.slice(-8)]]);
    check(submit(draw,card,clipped)===0,"projected path");
    const result=read(target);
    check(result[4*scale*(52*target.width+94)+3] && !result[4*scale*(35*target.width+125)+3],"projected mask coordinates");
    plane[plane.length-6]=bits(-2/scale);
    check(submit(draw,card,plane)!==0,"eye crossing accepted");
    const {connectEffects}=await import("/platform/web/effects.mjs");
    const effects=connectEffects({renderer:draw,wake(){}});
    const port=effects.imports;
    const id=port.effect_open(`//nb-picture
float pEncode(float x) {return x>0.0031308?1.055*pow(x,1.0/2.4)-0.055:x*12.92;}
float4 encoded(float4 c) {
  float4 v=clamp(c/max(c.a,0.000001),0.0,1.0);
  return float4(pEncode(v.r),pEncode(v.g),pEncode(v.b),1.0)*c.a;
}
float pDecode(float x) {return x>0.04045?pow((x+0.055)/1.055,2.4):x/12.92;}
float4 linearColor(float4 c) {
  c=clamp(c,0.0,1.0);
  return float4(pDecode(c.r),pDecode(c.g),pDecode(c.b),1.0)*c.a;
}
float4 tap(PICTURE_INPUTS float u, float v) {
float2 q=clamp(float2(u,v),0.0,1.0)*i[16].zw-0.5;
float4 c=float4(0.0,0.0,0.0,0.0);
for (int j=0;j<4;++j) {
  float2 a=floor(q)+float2(float(j&1),float(j>>1)), w=1.0-abs(q-a);
  a=clamp(i[16].xy+clamp(a,float2(0.0,0.0),i[16].zw-1.0),float2(0.0,0.0),i[17].xy-1.0);
  float4 t=READ_IMAGE(a);
  c+=t*w.x*w.y;
}
return float4(clamp(c.rgb/max(c.a,0.000001),0.0,1.0),c.a);
}
float hash(float a, float b) {
uint h = (uint(int(floor(clamp(a, -1.0e9, 1.0e9)))) * 0x9E3779B1u) ^ (uint(int(floor(clamp(b, -1.0e9, 1.0e9)))) * 0x85EBCA77u);
h = (h ^ (h >> 15)) * 0x2C1B3C6Du;
h = (h ^ (h >> 12)) * 0x297A2D39u;
h = h ^ (h >> 15);
return float(h >> 8) / 16777216.0;
}
float quot(float a, float b) {
return abs(b) < 1.0e-12 ? 0.0 : clamp(a / b, -1.0e12, 1.0e12);
}
float angle(float a, float b) {
return a == 0.0 ? (b < 0.0 ? 3.1415927 : 0.0) : atan2(a, b);
}
float4 shade(SHADE_INPUTS float x, float y) {
float4 c2=tap(IMAGE_ARG(tex0) x, y);
float v2 = c2[0];
float v3 = c2[1];
float v4 = c2[2];
float v5 = c2[3];
float4 c6=tap(IMAGE_ARG(tex1) x, y);
float v6 = c6[0];
float v7 = c6[1];
float v8 = c6[2];
float v9 = c6[3];
float4 c10=tap(IMAGE_ARG(tex2) x, y) * i[17].w;
float v10 = c10[0];
float v11 = c10[1];
float v12 = c10[2];
float v13 = c10[3];
float4 c14=tap(IMAGE_ARG(tex3) x, y);
float v14 = c14[0];
float v15 = c14[1];
float v16 = c14[2];
float v17 = c14[3];
float v19 = v14 - v2;
float v20 = v19 * i[17].z;
float v21 = v2 + v20;
return float4(v21, v7, v10, (1.0));
}
`);
    check(id && port.effect_state(id)===1,"picture compile "+port.effect_reason(id));
    for(const dark of [false,true]) {
      for(const pass of [0,1]){
        const back=dark?0xff102030:0xffe0d0c0;
        const base=encodeFrame([[2,0,1],clip,[2,1,1],[1]],
          [quad(0,0,150,150,back),quad(20,20,100,100,pass?0xff4060c0:0xff806040)]);
        const flags=pass?31|(7<<16)|(6<<8)|(6<<12):31|(6<<16);
        const ext=program([[1,10,...box]],[[1,7,id,42,0,flags,bits((pass ? .5 : 1)/scale),4],[1,8,bits(100),bits(100),0,bits(1),0,0]]);
        check(submit(draw,base,ext)===0,"picture refused");
        const rgb=read(target).slice(4*scale*(target.width*50+50),4*scale*(target.width*50+50)+3);
        check([pass?128:64,dark?32:208,pass?64:0].every((v,k)=>Math.abs(v-rgb[k])<=2),"picture "+[pass,dark,...rgb]);
        const pair=[[...ext.slice(-16,-8)],[...ext.slice(-8)]], rows=maskRows(1);
        const packet=ops=>program([[1,10,...box]],ops);
        check(submit(draw,base,packet([...pair,...rows]))!==0,"path after picture");
        check(submit(draw,base,packet([...rows,...pair]))===0,"picture mask");
        const masked=read(target);
        check(Math.abs(masked[4*scale*(target.width*50+50)]-rgb[0])<=2 &&
          Math.abs(masked[4*scale*(target.width*90+90)]-(back&255))<=2,"clipped picture result");
        ext[ext.length-7]=9;
        check(submit(draw,base,ext)!==0,"invalid uniform accepted");
      }
    }
    port.effect_close(id);
    effects.dispose();
    const nested=encodeFrame([clip,[2,0,1],clip,[2,1,1],[1],[1]],
      [quad(20,20,100,100,0xffc08040),quad(20,20,100,100,0xff4060c0)]);
    const expected=[[192,96,64],[48,48,48],[208,176,208],[96,97,161],[64,96,64],[192,128,192],[255,205,255],[1,0,4],[161,96,96],[96,112,168],[128,32,128],[160,128,160],[187,91,59],[64,128,192],[187,91,59],[69,133,197]];
    for (const [k,rgb] of expected.entries()) {
      const cmd=program([[0,10,...box],[2,10,...box]],[[2,3,0,k,0,0,0,0]]);
      check(submit(draw,nested,cmd)===0,"blend "+k);
      const pixel=read(target).slice(4*50*scale*(target.width+1),4*50*scale*(target.width+1)+3);
      check(rgb.every((v,i)=>Math.abs(v-pixel[i])<=2),"blend "+k+" "+pixel);
    }
    const half=program([[0,10,...box],[2,10,...box.slice(0,8),bits(0.5/scale)]],[[2,3,0,1,0,0,0,0]]);
    check(submit(draw,nested,half)===0,"translucent multiply");
    const mixed=read(target).slice(4*50*scale*(target.width+1));
    check([56,88,120].every((v,i)=>Math.abs(v-mixed[i])<=2),"translucent multiply "+mixed.slice(0,3));
    const programFrame=encodeFrame([clip,[2,0,1],[1]],[quad(74,30,42,42,red)]);
    const cmd=program([[0,10,...box]],[[0,3,7,0,0,bits(1/scale),0,0],[0,3,9,0,0,bits(3/scale),0,0],
      [0,3,10,0,0xff00ff00,bits(2/scale),bits(60),0]]);
    check(submit(draw,programFrame,cmd)===0,"filter pass");
    const row=read(target).slice(4*50*scale*target.width);
    if (document.createElement("canvas").getContext("webgl2")) {
      check(row[4*94*scale+1]>=253&&row[4*94*scale+2]>=253&&row[4*154*scale+1]>=253&&
        !row[4*154*scale+2]&&!row[4*190*scale+3]&&Math.abs(row[4*74*scale+3]-144)<=2,
        "filter pixels "+[row[4*94*scale+1],row[4*154*scale+1],row[4*74*scale+3]]);
    }
    const path=program([[0,10,...box]],[[0,4,1,0,0,0,0,0],[0,4,0,0,0,0,bits(1/scale),0],[0,4,0,0,0,0,0,bits(1/scale)]]);
    check(submit(draw,programFrame,path)===0,"path clip");
    const alpha=(x,y)=>read(target)[4*(y*scale*target.width+x*scale)+3];
    check(alpha(77,50)>252 && !alpha(96,50),"path samples");
    const bare=document.createElement("canvas"), plain=createRenderer(bare,createShaper());
    check(submit(plain,programFrame,path)===0 && !read(bare).some(v=>v),"missing mask hook must close");
    plain.dispose();
    path[path.length-3]=bits(NaN);
    check(submit(draw,programFrame,path)!==0,"invalid mask reserved bits");
    path[path.length-3]=0;
    path[path.length-1]=bits(NaN);
    check(submit(draw,programFrame,path)!==0,"invalid vertex");
    e[18] = bits(1.5);
    check(submit(draw,f,e) === 4, "group opacity > 1");
  }

  {
    const { boxEffects } = await import("/platform/web/box_effects.mjs");
    const target = document.createElement("canvas"), draw = createRenderer(target, createShaper(), undefined, boxEffects);
    const src = document.createElement("canvas"), g = src.getContext("2d");
    src.width = 3;
    src.height = 1;
    g.putImageData(new ImageData(new Uint8ClampedArray([255,0,0,255, 0,255,0,128, 0,0,255,0]),3,1),0,0);
    draw.registerSurface(1,1,src,1);
    const f = encodeFrame([[2,0,1]], [quad(10,20,3/scale,1/scale,0)]);
    const e = encodeExtensions([[0,3,1,1,65535,256,1,...[0.75,0.5,1].map(x => bits(x/scale))]],1,4100);
    check(submit(draw,f,e) === 0,"picture matrix");
    const rgba = read(target).slice(4*scale*(20*target.width+10),4*scale*(20*target.width+10)+12);
    const gl = document.createElement("canvas").getContext("webgl2", {preserveDrawingBuffer:true});
    const expected = gl ? [84,84,84,255, 132,132,132,128, 0,0,0,0] : [255,0,0,255, 0,255,0,128, 0,0,0,0];
    check(rgba.every((v,i) => Math.abs(v-expected[i])<=3), "matrix pixel " + rgba + " expected " + expected);
    const loss = gl?.getExtension("WEBGL_lose_context");
    if (loss && scale === 1) {
      const hooks = boxEffects(() => gl.canvas);
      const filter = () => hooks.picture({canvas:src, owned:true, rev:1}, {p:[1,1], f:[0,0,0,0,1,0.75,0.5,1]});
      const red = () => {
        const pixel = document.createElement("canvas").getContext("2d");
        pixel.drawImage(filter(), 0, 0);
        return pixel.getImageData(0,0,1,1).data[0];
      };
      const event = name => new Promise((resolve,reject) => {
        const timer = setTimeout(() => reject(new Error(name)), 5000);
        gl.canvas.addEventListener(name, () => { clearTimeout(timer); setTimeout(resolve,0); }, {once:true});
      });
      check(Math.abs(red()-84)<=3,"filter before loss");
      const lost = event("webglcontextlost");
      loss.loseContext();
      await lost;
      check(filter() === src,"lost filter must return source");
      const restored = event("webglcontextrestored");
      loss.restoreContext();
      await restored;
      check(Math.abs(red()-84)<=3,"filter after restore");
    }
    const plain = createRenderer(target, createShaper());
    plain.registerSurface(1,1,src,1);
    check(submit(plain,f,e) === 0 && read(target)[4*scale*(20*target.width+10)] === 255,"no matrix hook");
    e[17] = bits(1.5);
    check(submit(draw,f,e) !== 0,"invalid grayscale");
  }

  const damageCanvas = document.createElement("canvas");
  const damageInspection = inspectFrames(damageCanvas);
  const previous = createRenderer(damageCanvas, createShaper());
  const damageRenderer = createRenderer(damageCanvas, createShaper());
  const counts = { full: 0, partial: 0, unchanged: 0 };
  let paintedPixels = 0, totalPixels = 0, frameId = 0;
  function compareFrame(label, kind, commands, quads, viewport = {}, roundedClip) {
    const id = ++frameId;
    const { width = 96, height = 72, clear = 0 } = viewport;
    const base = encodeFrame(commands, quads, { id, width, height, clear });
    const ext = roundedClip && encodeExtensions([[1, 1, ...roundedClip.map(bits)]], id, 1);
    check(submit(damageRenderer, base, ext) === 0, `${label}: incremental submit failed`);
    const reference = document.createElement("canvas");
    check(submit(createRenderer(reference, createShaper()), base, ext) === 0,
      `${label}: full submit failed`);
    check(damageCanvas.width === width * scale && damageCanvas.height === height * scale,
      `${label}: wrong canvas dimensions`);
    check(samePixels(read(damageCanvas), read(reference)), `${label}: pixels differ from a fresh full render`);

    const damage = damageInspection.damage;
    const area = width * height * scale * scale;
    check(damage.last.kind === kind, `${label}: expected ${kind} damage, got ${JSON.stringify(damage.last)}`);
    counts[kind]++;
    totalPixels += area;
    if (kind === "full") paintedPixels += area;
    if (kind === "partial") {
      const { x, y, w, h } = damage.last.rect;
      check([x, y, w, h].every(Number.isInteger) && x >= 0 && y >= 0 && w > 0 && h > 0 &&
        x + w <= damageCanvas.width && y + h <= damageCanvas.height && w * h <= area * 0.6,
        `${label}: invalid physical damage rectangle`);
      paintedPixels += w * h;
    }
    check(Object.entries(counts).every(([name, count]) => damage[name] === count) &&
      damage.totalPixels === totalPixels && damage.paintedPixels === paintedPixels &&
      damageInspection.count === counts.full + counts.partial + counts.unchanged,
      `${label}: incorrect cumulative diagnostics ${JSON.stringify(damage)}`);
  }

  const fixed = quad(72, 48, 12, 12, blue);
  const overlay = quad(18, 12, 20, 18, 0x80ff0000);
  const scene = x => [fixed, quad(x, 8, 22, 20, 0x800000ff), overlay];
  const drawFixed = [2, 0, 1];
  const clipped = clip => [drawFixed, [0, ...clip.map(n => n * scale)], [2, 1, 2], [1]];
  const wideClip = clipped([4, 4, 44, 32]);
  const narrowClip = clipped([20, 8, 15, 22]);
  compareFrame("first frame", "full", wideClip, scene(8));
  compareFrame("move with alpha overlap", "partial", wideClip, scene(18));

  const beforeId = damageInspection.frame.id;
  const beforeDamage = JSON.stringify(damageInspection.damage);
  const beforePixels = read(damageCanvas);
  const rejected = encodeFrame([[3, 0, 0, 1, 0, 0, red, 65535]], [],
    { id: ++frameId, width: 100, height: 76, clear: red });
  check(submit(damageRenderer, rejected) === 3, "missing shape was not rejected");
  check(damageInspection.count === 2 && damageInspection.frame.id === beforeId &&
    JSON.stringify(damageInspection.damage) === beforeDamage &&
    damageCanvas.width === 96 * scale && damageCanvas.height === 72 * scale &&
    samePixels(read(damageCanvas), beforePixels), "rejected frame changed accepted state");
  compareFrame("identical frame after rejection", "unchanged", wideClip, scene(18));

  previous.dispose();
  compareFrame("dispose previous renderer", "unchanged", wideClip, scene(18));
  for (const type of ["contextlost", "contextrestored"]) {
    damageCanvas.dispatchEvent(new Event(type));
    compareFrame(type, "full", wideClip, scene(18));
  }

  compareFrame("rectangular clip change", "partial", narrowClip, scene(18));
  compareFrame("rounded clip change", "partial", narrowClip, scene(18), {},
    [20, 8, 15, 22, 7, 7, 7, 7]);
  compareFrame("remove clipped content", "partial", [drawFixed], [fixed]);
  compareFrame("resize", "full", [drawFixed], [fixed], { width: 100, height: 76 });
  compareFrame("clear color change", "full", [drawFixed], [fixed],
    { width: 100, height: 76, clear: red });
  compareFrame("large damage", "full", [[2, 0, 2]], [fixed, quad(0, 0, 84, 68, blue)],
    { width: 100, height: 76, clear: red });

  // A write to one of the app's surfaces repaints its box, under what lies over it, and no more.
  const pictureCanvas = document.createElement("canvas");
  const pictureDamage = inspectFrames(pictureCanvas).damage;
  const picture = createRenderer(pictureCanvas, createShaper()), pictures = picture.imports;
  const pictureGen = pictures.surface_device(), pictureId = pictures.surface_create(2, 2);
  const paintPicture = (port, color) => check(port.surface_upload(pictureId, pictureGen, 0, 0, 2, 2,
    pack(new Uint32Array(4).fill(color))) === 1, "surface upload");
  const pictureBase = encodeFrame([drawFixed, [2, 1, 1], [2, 2, 1]],
    [fixed, quad(8, 8, 32, 32, 0, 10), overlay], { width: 96, height: 72 });
  const pictureFrame = (id, kind, label) => {
    const ext = encodeExtensions([[1, 3, id, pictureGen, 65535, 0]], 1, 4);
    check(submit(picture, pictureBase, ext) === 0, label + ": submit failed");
    check(pictureDamage.last.kind === kind, `${label}: ${JSON.stringify(pictureDamage.last)}`);
    return ext;
  };
  paintPicture(pictures, 0xffff0000);
  pictureFrame(pictureId, "full", "first picture");
  pictureFrame(pictureId, "unchanged", "same picture");
  const firstPicture = read(pictureCanvas);
  paintPicture(pictures, 0xff00ff00);
  const pictureExt = pictureFrame(pictureId, "partial", "next picture");
  const drawn = pictureDamage.last.rect;
  check(drawn.x === 8 * scale - 1 && drawn.y === drawn.x && drawn.w === 32 * scale + 2 &&
    drawn.h === drawn.w, "wrong picture damage bounds");
  check(picture.surfaceRect === null, "an app surface was named as the page's");
  const freshCanvas = document.createElement("canvas"), fresh = createRenderer(freshCanvas, createShaper());
  check(fresh.imports.surface_create(2, 2) === pictureId, "surface numbering");
  paintPicture(fresh.imports, 0xff00ff00);
  check(submit(fresh, pictureBase, pictureExt) === 0 && samePixels(read(pictureCanvas), read(freshCanvas)) &&
    !samePixels(read(pictureCanvas), firstPicture), "partial picture differs from full render");
  check(pictures.surface_upload(pictureId, pictureGen, 0, 0, 2, 2,
    pack(new Uint32Array([0xffff0000,0xff0000ff,0xffff0000,0xff0000ff]))) === 1, "two colors");
  pictureFrame(pictureId, "partial", "smooth");
  const edgeX = 22 * scale, edgeY = 33 * scale;
  const redAtEdge = () => read(pictureCanvas)[4 * (edgeY * pictureCanvas.width + edgeX)];
  check(redAtEdge() > 0 && redAtEdge() < 250, "smoothed boundary");
  const { surface_nearest } = await import("/platform/web/js/nb_wire.mjs");
  const sharp = encodeExtensions([[1, 3, pictureId, pictureGen, 65535, surface_nearest]], 1, 4);
  check(submit(picture, pictureBase, sharp) === 0 && pictureDamage.last.kind === "partial" &&
    redAtEdge() === 255, "changing just the sampling flag must sharpen the picture");
  pictures.surface_release(pictureId, pictureGen);
  pictureFrame(pictureId, "partial", "released picture");
  picture.registerSurface(9, pictureGen, surface, 1);
  pictureFrame(9, "full", "page surface");
  pictureFrame(9, "full", "same page surface");
  check(picture.surfaceRect?.w === 32, "the page's surface was not named");
  // A tile goes over the box again and again from its top left, pixel for pixel: behind hard edges,
  // round ones and an opacity, and where a small damage redraws part of it.
  const tiles = [blue, 0xff00ff00, 0xff7f3311, 0xff010203, red, 0], tileId = pictures.surface_create(3, 2);
  check(pictures.surface_upload(tileId, pictureGen, 0, 0, 3, 2, pack(new Uint32Array(tiles))) === 1, "tile upload");
  // surface_upload takes BGRA.
  const swap = c => (c & 0xff00ff00 | c >>> 16 & 255 | (c & 255) << 16) >>> 0;
  for (const [radius, alpha, bg] of [[0, 65535, 0xff336699], [10, 65535, 0xff336699], [0, 32768, 0]]) {
    const ext = encodeExtensions([[0, 3, tileId, pictureGen, alpha, 2]], 1, 36);
    for (const over of [red, blue]) {
      const base = encodeFrame([[2, 0, 1], [2, 1, 1]], [quad(8, 4, 41, 33, bg, radius), quad(20, 12, 4, 4, over)],
        { width: 64, height: 48 });
      check(submit(picture, base, ext) === 0, "tile submit");
    }
    check(pictureDamage.last.kind === "partial", "a tile was redrawn for the box over it");
    const shownPixels = new Uint32Array(read(pictureCanvas).buffer);
    let wrong = 0;
    for (let y = 12 * scale; y < 30 * scale; ++y) for (let x = 24 * scale; x < 40 * scale; ++x) {
      const color = swap(tiles[(y - 4 * scale) % 2 * 3 + (x - 8 * scale) % 3]);
      const got = shownPixels[y * pictureCanvas.width + x];
      wrong += alpha === 65535 ? got !== (color || bg) : (got >>> 24) !== (color ? 128 : 0);
    }
    check(!wrong, `${wrong} wrong pixels of a tile, radius ${radius}, opacity ${alpha}`);
  }
  check(submit(picture, encodeFrame([[2, 0, 1]], [quad(0, 0, 8, 8, 0)]),
    encodeExtensions([[0, 3, tileId, pictureGen, 65535, 2]], 1, 4)) !== 0, "a tile without its bit");
  // A browser with a coarse clock can call every one of these frames free.
  check(pictures.frame_cost() >= 0, "no cost of a frame");

  const fillCanvas = document.createElement("canvas");
  const fillFrames = inspectFrames(fillCanvas);
  const painter = createRenderer(fillCanvas, createShaper());
  const box = quad(8, 8, 32, 32, blue, 10);
  const green = 0xff00ff00;
  box[9] = green;
  box[10] = bits(3);
  const pair = encodeFrame([drawFixed, [2, 1, 1]], [box, fixed], { width: 96, height: 72 });
  const float = v => new Uint32Array(new Float32Array([v]).buffer)[0];
  const fillPacket = (shape, numbers, stops = [[0, red], [1, blue]]) => {
    const words = new Uint32Array(20 + 2 * stops.length);
    words.set([0x5845424e, 1, 1, 8, 0, 1, words.byteLength, stops.length, 0, 4,
      stops.length << 8 | shape, 0, ...numbers.map(float)]);
    words.set(stops.flatMap(([offset, color]) => [float(offset), color]), 20);
    return words;
  };
  const colors = () => new Uint32Array(read(fillCanvas).buffer);
  const index = (x, y) => y * fillCanvas.width + x;
  const stripe = u => {
    const start = 8 * Math.floor((u - 0.5) / 8);
    let sum = 0;
    for (let k = start; k < u + 0.5; k += 8)
      sum += Math.max(0, Math.min(k + 3, u + 0.5) - Math.max(k, u - 0.5));
    return sum;
  };
  const cases = [
    [[0.5, 1 / (32 * scale), 0], x => 0.5 + x / (32 * scale)],
    [[0, 2, -2, 1 / 24, 1 / 16], (x, y) => Math.hypot((x - 2) / 24, (y + 2) / 16)],
    [[-0.125, 0, 0], (x, y) => (0.875 + Math.atan2(x, -y) / (2 * Math.PI)) % 1],
    [[0, 3, 8], (x, y) => stripe((x + y) / Math.SQRT2)],
  ];
  for (const [shape, [numbers, position]] of cases.entries()) {
    const extra = fillPacket(shape, numbers);
    check(submit(painter, pair, extra) === 0, "fill submit " + shape);
    const image = colors();
    check(!image[index(8 * scale, 8 * scale)] && image[index(24 * scale, 9 * scale)] === green,
      "fill escaped corner or covered border " + shape);
    check(image[index(76 * scale, 52 * scale)] === blue, "plain quad changed");
    for (const dx of [-9, -4, 1, 6, 10]) for (const dy of [-8, -3, 2, 7]) {
      const x = (24 + dx) * scale, y = (24 + dy) * scale;
      const t = Math.min(1, Math.max(0, position(dx * scale + 0.5, dy * scale + 0.5)));
      const got = image[index(x, y)];
      [255 * (1 - t), 0, 255 * t, 255].forEach((v, c) => {
        const channel = got >>> (8 * c) & 255;
        check(Math.abs(channel - Math.round(v)) <= 2,
          `fill ${shape} at (${x},${y}) channel ${c}: ${channel} vs ${v}`);
      });
    }
  }
  // Two stops at one place are a jump, alone, first or last. The same list is in
  // `metal_tests/box_fill_wbtest.mbt` and `test_win_render_dwrite.cpp`.
  const jumps = [
    [[0.5, red], [0.5, blue]],
    [[0.5, red], [0.5, blue], [1, green]],
    [[0, green], [0.5, red], [0.5, blue]],
  ];
  const jumpShapes = [
    [[0.5, 1 / (32 * scale), 0], x => 0.5 + x / (32 * scale)],
    [[0, 0, 0, 1 / (16 * scale), 1 / (16 * scale)], (x, y) => Math.hypot(x, y) / (16 * scale)],
    [[0, 0, 0], (x, y) => (1 + Math.atan2(x, -y) / (2 * Math.PI)) % 1],
  ];
  const wrong = [];
  for (const [shape, [numbers, position]] of jumpShapes.entries()) for (const [n, stops] of jumps.entries()) {
    check(submit(painter, pair, fillPacket(shape, numbers, stops)) === 0, "jump submit");
    const image = colors();
    for (const [dx, dy] of [[-10, -7], [-2, -7], [2, -7], [10, -7], [5, 6], [-5, 6]]) {
      const x = (24 + dx) * scale, y = (24 + dy) * scale;
      const t = position(dx * scale + 0.5, dy * scale + 0.5);
      const share = Math.min(1, Math.max(0, 2 * t - 1)), rest = Math.min(1, 2 * t);
      const want = t >= 0.5 ? (n === 1 ? [0, share, 1 - share] : [0, 0, 1])
        : n === 2 ? [rest, 1 - rest, 0] : [1, 0, 0];
      const got = want.map((_, c) => image[index(x, y)] >>> (8 * c) & 255);
      if (want.some((v, c) => Math.abs(got[c] - 255 * v) > 2.5))
        wrong.push(`shape ${shape} jump ${n} at ${t.toFixed(3)}: ${got}`);
    }
  }
  check(!wrong.length, wrong.join("; "));
  const changed = fillPacket(3, cases[3][0]);
  check(submit(painter, pair, changed) === 0, "stripes submit");
  check(submit(painter, pair, changed) === 0 && fillFrames.damage.last.kind === "unchanged",
    "equal fill table redrew");
  const prior = colors();
  changed[23] = green;
  check(submit(painter, pair, changed) === 0 && fillFrames.damage.last.kind === "partial",
    "changed stop did not repaint locally");
  const { x, y, w, h } = fillFrames.damage.last.rect;
  check(x === 8 * scale - 1 && y === x && w === 32 * scale + 2 && h === w, "wrong fill damage bounds");
  const after = colors();
  check(!samePixels(prior, after), "stop change invisible");
  const reference = document.createElement("canvas");
  check(submit(createRenderer(reference, createShaper()), pair, changed) === 0 &&
    samePixels(read(fillCanvas), read(reference)), "partial fill differs from full render");
  prior.forEach((value, i) => {
    const px = i % fillCanvas.width, py = Math.floor(i / fillCanvas.width);
    if (px < 8 * scale || px >= 40 * scale || py < 8 * scale || py >= 40 * scale)
      check(after[i] === value, "stop change affected a neighbour");
  });

  const missing = changed.slice();
  missing[8] = 2;
  check(submit(painter, pair, missing) === 1, "accepted missing fill target");
  const multi = encodeFrame([[2, 0, 2]], [box, fixed]);
  check(submit(painter, multi, changed) === 4, "multi-quad fill target not refused for good");
  for (const size of [[0, 32], [32, 0]]) {
    const empty = encodeFrame([drawFixed], [quad(8, 8, ...size, blue)]);
    check(submit(painter, empty, changed) === 4, "empty fill target not refused for good");
  }
  painter.dispose();
  checkInkFills();
  if (scale === 1) checkTextWidth();

  // Text is as wide on every screen and at every zoom as the shaper measured it. Each range ends in
  // an "H", whose stem gives a sharp edge, and has a colour to be told apart by.
  function checkTextWidth() {
    // The right end of the ink of one colour, in pixels.
    const inkEnd = (data, width, channel) => {
      let end = 0;
      for (let i = 0; i < data.length; i += 4) {
        const alpha = data[i + 3], x = i / 4 % width;
        if (alpha > 8 && data[i + channel] > 128) end = Math.max(end, x + alpha / 255);
      }
      return end;
    };
    // Text that the browser draws by itself, at a scale, from a place in pixels.
    const plain = ({ style, size, family }, text, ratio, x, y, width, height, color) => {
      const ctx = new OffscreenCanvas(width, height).getContext("2d");
      ctx.font = `${style}${size}px ${family}`;
      ctx.fillStyle = color;
      ctx.setTransform(ratio, 0, 0, ratio, x, y);
      ctx.fillText(text, 0, 0);
      return ctx.getImageData(0, 0, width, height).data;
    };
    // `zoom` is a power of two, which is written as a half float.
    const drawn = (renderer, id, dpr, zoom, width, height) => {
      const base = encodeFrame([[3, id, 0, 1, bits(10), bits(4), 0xff000000,
        (15 + Math.log2(zoom) << 10) * 65536 + 65535]], [], { width, height });
      base[6] = float(dpr);
      check(submit(renderer, base) === 0, "text submit");
    };
    const line = "The chance that a visitor buys is a curve AVATAR ToH";
    const chinese = "中文也可以写在公式里，访问人数与下单人数的比例H";
    const bold = 2, mono = 8;
    const cases = {
      system: [[line, 0]],
      semibold: [[line, bold]],
      monospace: [[line, mono]],
      chinese: [[chinese, 0]],
      "a font of the app": [[line, 0]],
      // Ranges of one face are one piece, which is cut where the colour changes.
      colours: [["The chanceH", 0], [" that a visitorH", 0], [" buysH", 0]],
      runs: [["What it cannot setH", 0], [" stays as it wasH", bold], [" writtenH", mono]],
      "chinese runs": [["中文也可以H", 0], [" 写在公式里H", bold], [" 访问人数H", 0]],
    };
    const failures = [];
    for (const [name, parts] of Object.entries(cases)) for (const size of [13, 15, 22]) {
      const canvas = document.createElement("canvas"), shaper = createShaper();
      if (name === "a font of the app") shaper.setFontFamily(1, "Georgia");
      const renderer = createRenderer(canvas, shaper);
      const text = parts.map(([part]) => part).join("");
      const words = new Uint32Array(2 + 5 * parts.length), ends = [];
      parts.forEach(([part, face], i) => {
        const from = ends.at(-1) ?? 0, end = from + part.length;
        words.set([from, end, 16 | face, float(1), 0xff000000 | 255 << 8 * i], 2 + 5 * i);
        ends.push(end);
      });
      const id = shaper.imports.shape_styled(text, size, -1, 1, packBytesU16(new Uint8Array(words.buffer)));
      const { lines: [shaped] } = shaper.get(id);
      for (const dpr of [1, 1.5, 2]) for (const zoom of [0.5, 1, 4]) {
        const ratio = dpr * zoom, height = Math.ceil(size * ratio * 2) + 8;
        drawn(renderer, id, dpr, zoom, Math.ceil(shaped.width * ratio) + 40, height);
        const data = read(canvas);
        ends.forEach((end, i) => {
          // The edges of a selection of the "H".
          const spans = shaper.imports.shape_line_spans_u16(id, 0, end - 1, end);
          const [left] = new Float32Array(Uint16Array.from(spans, c => c.charCodeAt(0)).buffer);
          const piece = shaped.pieces.find(({ start, length }) => end <= start + length);
          // A piece starts at a whole pixel, and the glyphs in it anywhere.
          const from = 10 + Math.round(piece.x * ratio) + (left - piece.x) * ratio;
          const alone = plain(piece, "H", ratio, from, size * ratio * 1.5, canvas.width, height, "#f00");
          const off = inkEnd(data, canvas.width, i) - inkEnd(alone, canvas.width, 0);
          if (Math.abs(off) > 0.5) failures.push(`${name} ${size} at ${dpr} x ${zoom}, range ${i}: ${off.toFixed(2)}`);
        });
      }
      renderer.dispose();
    }

    // An emoji that was drawn small does not stay as coarse as it was when it is drawn large.
    const canvas = document.createElement("canvas"), shaper = createShaper();
    const renderer = createRenderer(canvas, shaper);
    const id = shaper.imports.shape_paragraph("😀", 15, -1, 1);
    const { lines: [{ baseline, pieces: [piece] }] } = shaper.get(id);
    for (const zoom of [1, 8]) drawn(renderer, id, 1, zoom, 180, 180);
    const other = { ...piece, family: `"drawn only here", ${piece.family}` };
    const want = plain(other, "😀", 8, 10, Math.round(4 + baseline * 8), 180, 180, "#000");
    const worst = levelsApart(want, read(canvas));
    if (!want.some(Boolean) || worst > 3) failures.push(`an emoji first drawn small is ${worst} levels off`);
    renderer.dispose();
    check(!failures.length, `${failures.length} failures of scaled text: ${failures.join("; ")}`);
  }

  // Fills on borders and on text, which need capability 16.
  function checkInkFills() {
    const canvas = document.createElement("canvas");
    const frames = inspectFrames(canvas);
    const shaper = createShaper();
    const renderer = createRenderer(canvas, shaper);
    const colors = () => new Uint32Array(read(canvas).buffer);
    // A linear fill from `x` 0 to `width` of the node, whose places are counted from `from`.
    const packet = (command, onBorder, width, from, stops, caps = 24) => {
      const words = new Uint32Array(20 + 2 * stops.length);
      words.set([0x5845424e, 1, 1, caps, 0, 1, words.byteLength, stops.length, command, 4,
        stops.length << 8, 0, float(from), float(1 / (width * scale)), 0, 0, 0, onBorder, 0, 0]);
      words.set(stops.flatMap(([offset, color]) => [float(offset), color]), 20);
      return words;
    };
    const ramp = [[0, red], [1, blue]];
    const near = (got, want, slack) =>
      want.every((v, c) => Math.abs((got >>> (8 * c) & 255) - v) <= slack);

    // A border of 4 around a green box: the ring has the gradient and the box keeps its colour.
    const box = quad(8, 8, 32, 32, green, 10);
    box[9] = green;
    box[10] = bits(4);
    const ringed = encodeFrame([[2, 0, 1]], [box], { width: 192, height: 160 });
    check(submit(renderer, ringed, packet(0, 1, 32, 0.5, ramp)) === 0, "border fill submit");
    let image = colors();
    const at = (x, y) => image[Math.round(y * scale) * canvas.width + Math.round(x * scale)];
    check(!at(8, 8) && at(24, 24) === green && at(14, 24) === green, "border fill covered the box");
    for (const x of [20, 24, 30]) for (const y of [9, 37]) {
      const t = (x - 8 + 0.5 / scale) / 32;
      check(near(at(x, y), [255 * (1 - t), 0, 255 * t, 255], 2), `border at (${x},${y})`);
    }
    // A clear border colour does not hide its fill.
    box[9] = 0;
    const clear = encodeFrame([[2, 0, 1]], [box], { width: 192, height: 160 });
    check(submit(renderer, clear, packet(0, 1, 32, 0.5, ramp)) === 0 &&
      samePixels(colors(), image), "a clear border hid its fill");

    // Shape a paragraph, with `[start, end, color]` ranges and at most `limit` lines.
    const shape = (text, size, width, ranges = [], limit = 0, target = shaper, face = 0) => {
      const words = new Uint32Array(2 + 5 * ranges.length);
      words[1] = limit;
      ranges.forEach(([start, end, color], i) =>
        words.set([start, end, 16 | face, float(1), color], 2 + 5 * i));
      // A cut line ends in "…".
      words[0] = (limit ? 32 : 0) | face;
      const id = target.imports.shape_styled(text, size, width, 1, packBytesU16(new Uint8Array(words.buffer)));
      return { id, lines: target.get(id).lines };
    };
    const draw = (id, from, count, x, y, color) => [3, id, from, count, bits(x), bits(y), color, 65535];
    const frame = commands => encodeFrame(commands, [], { width: 192, height: 160 });
    const flatStops = color => [[0, color], [1, color]];
    // Under a fill of one colour every glyph has the pixels of flat text, whatever its own colour,
    // and a range with a colour, an ellipsis and an emoji keep theirs.
    const dark = 0xff962814, faded = 0x8c962814, light = 0x8c78e6fa;
    const bright = 0xfff9f5f1, muted = 0xffb8a394, accent = 0xfff6823b;
    const words = "Gradient words that wrap over lines";
    // A browser draws light text heavier than dark. Flat text with ranges, with emoji or too wide for
    // the atlas is drawn in its colour, and all other text is cut from a mask of the same weight.
    const texts = {
      wrapped: [shape(words, 18, 110), dark, light],
      ellipsis: [shape(words, 18, 110, [], 1), dark, light],
      range: [shape(words, 18, 110, [[2, 12, 0xff00c000]]), dark, faded, bright],
      rtl: [shape("שלום עולם", 18, 180, [[0, 3, 0xff00c000]]), dark, faded, muted],
      oversize: [shape("Wide words ".repeat(60), 40, -1), dark, faded, bright, muted, accent],
      // An emoji does not fade with the stops, as it does with the colour of flat text.
      emoji: [shape("Hi 👩‍💻 there", 18, 180), dark, bright],
    };
    // On Linux the weight of the ink depends on its colour, also between two dark ones.
    const inkApart = navigator.userAgent.includes("Linux") ? 8 : 3;
    const [{ id, lines }] = texts.wrapped;
    check(lines.length > 1 && texts.ellipsis[0].lines.length === 1, "bad paragraphs");
    for (const [name, [{ id, lines }, ...colors]] of Object.entries(texts)) for (const color of colors) {
      check(submit(renderer, frame([draw(id, 0, lines.length, 8.3, 8.6, color)])) === 0, name);
      const want = read(canvas);
      check(want.some(Boolean), `${name}: no ink`);
      check(submit(renderer, frame([draw(id, 0, lines.length, 8.3, 8.6, red)]),
        packet(0, 0, 110, 0, flatStops(color))) === 0, `${name}: fill submit`);
      const worst = levelsApart(want, read(canvas));
      check(worst <= inkApart, `${name}: ${worst} levels from flat text`);
    }

    // Each line starts the gradient at the left of the paragraph and none draws outside its glyphs.
    const whole = draw(id, 0, lines.length, 8, 8, green);
    // Text under a gradient has the weight of the average colour.
    check(submit(renderer, frame([draw(id, 0, lines.length, 8, 8, 0xff800080)])) === 0, "flat paragraph");
    const mask = colors();
    check(submit(renderer, frame([whole]), packet(0, 0, 110, 0, ramp)) === 0, "gradient paragraph");
    image = colors();
    let solid = 0;
    image.forEach((value, i) => {
      check(Math.abs((value >>> 24) - (mask[i] >>> 24)) <= 2, "a gradient changed the coverage of text");
      if (value >>> 24 < 250) return;
      const t = Math.min(1, Math.max(0, (i % canvas.width + 0.5 - 8 * scale) / (110 * scale)));
      check(near(value, [255 * (1 - t), 0, 255 * t], 3), `text colour at ${t}`);
      ++solid;
    });
    check(solid > 50, "no solid ink to compare");

    // A moving fill repaints the text and nothing else, and a still one repaints nothing.
    check(submit(renderer, frame([whole]), packet(0, 0, 110, 0, ramp)) === 0 &&
      frames.damage.last.kind === "unchanged", "a still text fill repainted");
    const moved = packet(0, 0, 110, 0.25, ramp);
    check(submit(renderer, frame([whole]), moved) === 0 && frames.damage.last.kind === "partial",
      "a moved text fill did not repaint its text alone");
    check(!samePixels(colors(), image), "a moved text fill is invisible");
    const reference = document.createElement("canvas"), other = createShaper();
    const again = shape(words, 18, 110, [], 0, other);
    check(submit(createRenderer(reference, other),
      frame([draw(again.id, 0, again.lines.length, 8, 8, green)]), moved) === 0 &&
      samePixels(read(canvas), read(reference)), "a partial text repaint differs from a full one");

    // What a renderer that drew nothing before makes of a frame.
    const alone = (base, ext) => {
      const target = document.createElement("canvas"), first = createRenderer(target, shaper);
      check(submit(first, base, ext) === 0, "fresh submit");
      const data = read(target);
      first.dispose();
      return data;
    };
    const failures = [];
    const expect = (ok, reason) => ok || failures.push(reason);
    const same = (base, ext, reason) => {
      check(submit(renderer, base, ext) === 0, reason + ": submit");
      expect(samePixels(read(canvas), alone(base, ext)), reason);
    };
    const count = (data, test) => {
      let sum = 0;
      for (let i = 0; i < data.length; i += 4) sum += test(data[i], data[i + 1], data[i + 2], data[i + 3]);
      return sum;
    };

    // A line far wider than any canvas shows what a shorter one shows, and spoils nothing after it.
    const striped = packet(0, 0, 110, 0, ramp);
    striped[10] = 2 << 8 | 3;
    striped.set([2 * scale, 5 * scale].map(float), 13);
    const label = shape("Next", 24, -1), beside = [draw(label.id, 0, 1, 8, 60, green)];
    for (const emoji of ["", "😀"]) {
      const wide = shape(emoji + "W".repeat(3000) + emoji, 24, -1);
      const cut = shape(emoji + "W".repeat(30), 24, -1);
      for (const [name, ext] of Object.entries({ gradient: packet(0, 0, 110, 0, ramp), stripes: striped })) {
        const title = `wide ${name}${emoji && " with emoji"}`;
        const long = frame([draw(wide.id, 0, 1, 8, 8, green)]);
        const want = alone(frame([draw(cut.id, 0, 1, 8, 8, green)]), ext);
        check(count(want, (r, g, b, a) => a > 200) > 100, title + ": no ink to compare");
        for (const time of ["first", "again"]) {
          check(submit(renderer, long, ext) === 0, title);
          // The gradient is counted from another pixel, which can round the other way.
          const worst = levelsApart(want, read(canvas));
          expect(worst <= 3, `${title}, ${time}: ${worst} levels from a shorter one`);
        }
        same(frame(beside), null, `flat label after ${title}`);
        same(frame(beside), ext, `filled label after ${title}`);
      }
      for (const [x, ink] of [[-20000, true], [300, false]]) {
        const moved = frame([draw(wide.id, 0, 1, x, 8, green)]);
        check(submit(renderer, moved, packet(0, 0, 110, 0, ramp)) === 0, "wide text moved");
        expect(count(read(canvas), (r, g, b, a) => a > 0) > 0 === ink, `wide text at ${x}`);
      }
    }

    // One size in pixels at two scales is not one raster: bounds are rounded at each.
    const scaled = (id, dpr, tint) => {
      const base = frame([draw(id, 0, 1, 8, 8, tint)]);
      base[6] = float(dpr);
      return base;
    };
    for (const text of ["Heading", "a😀b"]) for (const own of [[], [[0, 1, 0xff00c000]]]) {
      const small = shape(text, 17, -1, own), large = shape(text, 34, -1, own);
      for (const fills of [[null, null], [striped, striped], [null, striped], [striped, null]]) {
        const name = `${text} ${own.length} ${fills.map(Boolean)}`;
        for (const [id, dpr, ext] of [[small.id, 2, fills[0]], [large.id, 1, fills[1]], [small.id, 2, fills[0]]])
          same(scaled(id, dpr, dpr === 2 ? blue : red), ext, `${name} at scale ${dpr}`);
      }
    }

    // A range colours its glyphs, wherever they lean, and nothing else.
    const own = 0xff00ff00, solidRed = packet(0, 0, 110, 0, flatStops(red));
    const isGreen = (r, g, b, a) => a > 64 && g > 245 && r < 10 && b < 10;
    const isInk = (r, g, b, a) => a > 64;
    const italic = 4;
    for (const [name, line, all] of [
      ["f and a space", shape("f ", 64, -1, [[0, 1, own]], 0, shaper, italic), true],
      ["a mark of direction", shape("abc\u200eb", 40, -1, [[0, 5, own]]), true],
      ["part before a mark", shape("abc\u200eb", 40, -1, [[0, 3, own]]), false],
    ]) for (const ext of [null, solidRed]) {
      const base = frame([draw(line.id, 0, 1, 8, 8, red)]);
      check(submit(renderer, base, ext) === 0, name);
      const data = read(canvas), greens = count(data, isGreen), ink = count(data, isInk);
      expect(greens > 100 && (all ? greens === ink : greens < ink * 0.9),
        `${name}, ${ext ? "filled" : "flat"}: ${greens} of ${ink}`);
    }
    // Colours inside a word leave its glyphs where they are, kerned or joined. WebKit draws light
    // text heavier than dark, so the two are equally dark.
    for (const text of ["AVATAR To", "سلام عليكم"]) {
      const flat = shape(text, 30, -1);
      const cut = shape(text, 30, -1, [[1, 2], [3, 5], [6, 7]].map(range => [...range, 0xffff0a00]));
      const want = alone(frame([draw(flat.id, 0, 1, 8, 8, blue)]));
      for (const ext of [null, packet(0, 0, 110, 0, flatStops(blue))]) {
        check(submit(renderer, frame([draw(cut.id, 0, 1, 8, 8, blue)]), ext) === 0, text);
        const got = read(canvas);
        let off = 0;
        for (let i = 3; i < got.length; i += 4) off += Math.abs(got[i] - want[i]) > 64;
        expect(off <= 2, `${text}: colours moved ${off} pixels`);
      }
    }

    // Text scrolled by half a line: the clip cuts it and moves nothing.
    const half = (lines[1].top + 8 - lines[0].top) / 2 || 9, top = 8 - half;
    const scrolled = draw(id, 0, lines.length, 8, top, green);
    const box8 = [8, 8, 100, 24].map(n => n * scale), gradient = packet(1, 0, 110, 0, ramp);
    check(submit(renderer, frame([scrolled]), packet(0, 0, 110, 0, ramp)) === 0, "scrolled text");
    const uncut = colors();
    check(submit(renderer, frame([[0, ...box8], scrolled, [1]]), gradient) === 0, "clipped text");
    colors().forEach((value, i) => {
      const x = i % canvas.width, y = Math.floor(i / canvas.width);
      const inside = x >= box8[0] && y >= box8[1] && x < box8[0] + box8[2] && y < box8[1] + box8[3];
      check(value === (inside ? uncut[i] : 0), `clipped text at (${x},${y})`);
    });
    check(uncut.some((value, i) => value && i < box8[1] * canvas.width), "nothing was cut");

    // A scratch canvas without its context draws nothing: no frame is made of that, and the next
    // one starts with a new scratch.
    const context = OffscreenCanvasRenderingContext2D.prototype;
    const isLost = Object.getOwnPropertyDescriptor(context, "isContextLost");
    const fragile = createRenderer(document.createElement("canvas"), shaper);
    Object.defineProperty(context, "isContextLost", { configurable: true,
      value() { return this.canvas.width !== 192 * scale; } });
    const answer = submit(fragile, frame(beside), packet(0, 0, 110, 0, ramp));
    if (isLost) Object.defineProperty(context, "isContextLost", isLost);
    else delete context.isContextLost;
    expect(answer === 1, `a lost scratch was answered with ${answer}`);
    check(!failures.length, `${failures.length} failures: ${failures.join("; ")}`);

    // What needs 16 is refused for good without it, and 16 without such a fill is no packet at all.
    check(submit(renderer, frame([whole]), packet(0, 0, 110, 0, ramp, 8)) === 4, "text fill without 16");
    check(submit(renderer, ringed, packet(0, 1, 32, 0.5, ramp, 8)) === 4, "border fill without 16");
    check(submit(renderer, frame([whole]), packet(0, 1, 110, 0, ramp)) === 4, "border fill on text");
    check(submit(renderer, ringed, packet(0, 0, 32, 0.5, ramp)) === 1, "16 without its fill");
    renderer.dispose();
  }
  checkStrokes();
  checkMixedTable();
  checkBlurs();

  // Every pixel of a panel by a Gaussian summed here over what lies behind it. The native renderers
  // have the same in `backdrop_blur_pixels.h`.
  function checkBlurs() {
    const failures = [], expect = (ok, reason) => ok || failures.push(reason);
    const white = 0xffffffff, black = 0xff000000;
    let w = 160 * scale, h = 120 * scale, clear = white;
    const canvas = document.createElement("canvas"), frames = inspectFrames(canvas);
    const painter = createRenderer(canvas, createShaper());
    const keys = new Map(), keyOf = what => keys.get(what) ?? keys.set(what, keys.size + 1).size;
    // Tiles in colours that have nothing to do with each other, or in their opposites.
    const page = opposite => {
      let seed = 7;
      return Array.from({ length: 80 }, (_, i) => {
        seed = Math.imul(seed, 1664525) + 1013904223 >>> 0;
        const color = ((opposite ? ~seed : seed) >>> 8 | 0xff000000) >>> 0;
        return { box: quad(i % 10 * 16, Math.floor(i / 10) * 16, 16, 16, color) };
      });
    };
    const at = (x, y, w, h, color, radius) => ({ box: quad(x, y, w, h, color, radius) });
    // The entry `BackdropBlur::behind` makes for a box; `sigma` is in physical px.
    const panel = (x, y, bw, bh, sigma, { tint = 0, opacity = 1, key, radius, fill = red } = {}) => {
      const reach = Math.ceil(3 * sigma);
      let step = 1;
      while (step < 16 && sigma > 4 * step) step *= 2;
      const span = (from, length, size) => {
        const low = Math.floor(Math.max(0, from * scale - reach) / step) * step;
        const high = Math.ceil(((from + length) * scale + reach) / step) * step;
        return [low, Math.min(size, high) - low];
      };
      const [sx, sw] = span(x, bw, w), [sy, sh] = span(y, bh, h);
      return { ...at(x, y, bw, bh, fill, radius), sigma, step, key, x: sx, y: sy, w: sw, h: sh, tint, opacity };
    };
    const pack = parts => {
      const entries = [], before = [];
      parts.forEach((part, i) => {
        if ("sigma" in part) {
          const key = part.key ?? keyOf(before.join());
          entries.push([i, 5, float(part.sigma), part.x, part.y, part.w, part.h,
            (part.step | Math.round(part.opacity * 65535) << 16) >>> 0, part.tint, key, 0, 0]);
        }
        before.push(part.box, entries.at(-1));
      });
      return [encodeFrame(parts.map((_, i) => [2, i, 1]), parts.map(part => part.box), { width: w / scale, height: h / scale, clear }),
        entries.length ? encodeExtensions(entries, 1, 64) : null];
    };
    const show = (parts, target = painter) => submit(target, ...pack(parts));
    const draw = parts => {
      check(show(parts) === 0, "blur submit");
      return read(canvas);
    };
    // One direction of the Gaussian over the source, for every pixel of the window. The first and
    // the last texel go on past the source, before the blur and after it: beyond their middle
    // nothing changes, and what lies beyond the source is the mean of the pixels they cover.
    const sumAlong = (from, { sigma, step, x, y, w: sw, h: sh }, along) => {
      const to = new Float64Array(from.length), reach = Math.ceil(4 * sigma);
      const [low, size, length, lines, next, over] = along ? [x, sw, w, h, 1, w] : [y, sh, h, w, w, 1];
      const high = low + size, last = Math.floor((high - 1) / step) * step;
      const sums = Array.from({ length }, (_, i) => {
        const middle = Math.min(last + step / 2, Math.max(low + step / 2, i + 0.5)) - 0.5, first = Math.floor(middle) - reach;
        const weights = Array.from({ length: 2 * reach + 2 }, (_, j) => Math.exp(-((first + j - middle) ** 2) / (2 * sigma ** 2)));
        const total = weights.reduce((a, b) => a + b);
        return { first, weights: weights.map(v => v / total) };
      });
      const mean = (values, a, b) => values.slice(a, b).reduce((sum, v) => sum + v) / (b - a);
      for (let line = 0; line < lines; ++line) for (let c = 0; c < 3; ++c) {
        const values = Array.from({ length }, (_, i) => from[4 * (line * over + i * next) + c]);
        const before = mean(values, low, Math.min(high, low + step)), after = mean(values, last, high);
        for (let i = 0; i < length; ++i) {
          const { first, weights } = sums[i];
          let sum = 0;
          for (let j = 0; j < weights.length; ++j) {
            const at = first + j;
            sum += (at < low ? before : at >= high ? after : values[at]) * weights[j];
          }
          to[4 * (line * over + i * next) + c] = sum;
        }
      }
      return to;
    };
    const gaussian = (behind, blur) => sumAlong(sumAlong(behind, blur, true), blur, false);
    // Holds `shown` against the Gaussian over `behind` inside the panel. Outside nothing may change.
    const close = (name, shown, behind, blur) => {
      const sum = gaussian(behind, blur);
      const [x, y, bw, bh] = new Float32Array(Uint32Array.from(blur.box.slice(0, 4)).buffer);
      const { tint, opacity } = blur, over = (tint >>> 24) / 255;
      let most = 0;
      for (let i = 0; i < w * h; ++i) {
        const px = i % w, py = Math.floor(i / w), inside = px >= x && px < x + bw && py >= y && py < y + bh;
        for (let c = 0; c < 3; ++c) {
          const under = behind[4 * i + c], color = sum[4 * i + c] * (1 - over) + (tint >>> 8 * c & 255) * over;
          const want = inside ? color * opacity + under * (1 - opacity) : under;
          if (!inside) check(shown[4 * i + c] === want, `blur ${name} drew outside its box at (${px},${py})`);
          most = Math.max(most, Math.abs(shown[4 * i + c] - want));
        }
      }
      expect(most <= 4, `blur ${name} is off by ${most.toFixed(2)}`);
    };

    // A window whose sides are odd ends in texels that are cut off.
    for (const cut of [[9, 7], [0, 0]]) {
      [w, h] = [160 * scale - cut[0], 120 * scale - cut[1]];
      const pixel = 1 / scale, rim = [at(0, 0, pixel, 120, black), at((w - 1) / scale, 0, pixel, 120, black)];
      for (const behind of [page(false), [at(0, 0, 160, 120, white), ...rim]]) {
        const under = draw(behind);
        for (const sigma of [0.4, 1.5, 4, 7, 12, 20, 30, 48]) {
          for (const box of [[44, 32, 56, 44], [0, 0, 38, 30], [113, 75, 47, 45]]) {
            const blur = panel(...box, sigma);
            close(`sigma ${sigma} over ${box} of ${w} by ${h}`, draw([...behind, blur]), under, blur);
          }
        }
      }
    }
    // White stays white, whatever the texels cover.
    for (const size of [1001, 1023, 1024]) {
      [w, h] = [size, 95];
      for (const sigma of [2, 5, 12, 24, 40]) {
        const shown = draw([panel(0, 0, w / scale, h / scale, sigma)]);
        expect(shown.every(v => v === 255), `white of ${size} px at sigma ${sigma} is ${shown.reduce((a, b) => Math.min(a, b))}`);
      }
    }
    [w, h] = [160 * scale, 120 * scale];
    const plain = draw(page(false)), opposite = draw(page(true));
    // A source smaller than the box ends inside it, and goes on there.
    const inner = { ...panel(44, 32, 56, 44, 5), x: 60 * scale, y: 40 * scale, w: 20 * scale, h: 12 * scale };
    close("of a small source", draw([...page(false), inner]), plain, inner);
    const tinted = panel(44, 32, 56, 44, 9, { tint: 0x80f0e0d0, opacity: 0.5 });
    close("tint and opacity", draw([...page(false), tinted]), plain, tinted);

    // The same key shows the same blur, though the page is another one by now: it was not blurred
    // again. A new key takes up the page, and a frame without the blur keeps nothing of it.
    const keyed = key => panel(44, 32, 56, 44, 9, { key });
    draw([...page(false), keyed(9001)]);
    const kept = draw([...page(true), keyed(9001)]), sample = 4 * (54 * scale * w + 72 * scale);
    const wanted = [plain, opposite].map(behind => gaussian(behind, keyed(1)));
    const apart = (shown, want) => Math.max(...[0, 1, 2].map(c => Math.abs(shown[sample + c] - want[sample + c])));
    check(apart(kept, wanted[0]) <= 4 && apart(kept, wanted[1]) > 12, "a blur with the key it had was drawn again");
    draw([...page(false), keyed(9001)]);
    close("with a new key", draw([...page(true), keyed(9002)]), opposite, keyed(9002));
    draw(page(false));
    close("after a frame without", draw([...page(false), keyed(9002)]), plain, keyed(9002));

    const lower = panel(20, 20, 60, 40, 6, { tint: 0x40000000 }), upper = panel(60, 40, 60, 50, 6);
    const under = draw([...page(false), lower]);
    close("over a blur", draw([...page(false), lower, upper]), under, upper);

    // What a frame repaints is what a fresh renderer draws, wherever the change lies: behind one
    // panel, behind two that overlap, in front of them, away from them, or in a panel itself.
    // Whatever changes below a panel, near or far, has it blurred again.
    const small = scale * 1.5, spot = (x, y, color = green) => at(x, y, 6, 6, color, 2);
    const a = panel(20, 20, 40, 30, small, { radius: 8 }), b = panel(50, 40, 40, 30, small, { tint: 0x60ffffff });
    const frame = (behind, front, panels = [a, b]) => [...page(false), ...behind, ...panels, ...front];
    const c = panel(0, 0, 40, 30, small, { tint: 0x60ffffff }), stacked = tint => [c, { ...c, tint }];
    let last = null;
    for (const [name, parts, kind, most] of [
      ["first", frame([spot(24, 24)], [spot(30, 30, blue)])],
      ["the same", frame([spot(24, 24)], [spot(30, 30, blue)]), "unchanged"],
      ["behind one", frame([spot(26, 24)], [spot(30, 30, blue)]), "partial"],
      ["behind both", frame([spot(52, 44)], [spot(30, 30, blue)]), "partial"],
      ["in front", frame([spot(52, 44)], [spot(33, 30, blue)]), "partial", 14 * 11],
      ["away", frame([spot(140, 100)], [spot(33, 30, blue)])],
      ["further away", frame([spot(143, 100)], [spot(33, 30, blue)])],
      ["a tint", frame([spot(143, 100)], [], [a, { ...b, tint: 0x60000000 }]), "partial"],
      ["a new one", frame([spot(143, 100)], [], [a, b, panel(100, 80, 30, 20, small)]), "partial"],
      ["one moves", frame([spot(143, 100)], [], [panel(23, 20, 40, 30, small), b, panel(100, 80, 30, 20, small)]), "partial"],
      ["one goes", frame([spot(143, 100)], [], [b]), "partial"],
      ["the order", frame([spot(143, 100)], [], [b, a]), "partial"],
      ["two in one place", frame([], [spot(143, 100)], stacked(0))],
      ["the upper one's tint", frame([], [spot(140, 100, blue)], stacked(0x40000000))],
      ["the lower one's tint", frame([], [spot(143, 100)], [{ ...c, tint: 0x60000000 }, stacked(0x40000000)[1]])],
      ["one", frame([], [], [c])],
      ["its step", frame([], [], [{ ...c, step: 2 }])],
      ["its deviation", frame([], [], [{ ...c, step: 2, sigma: small + 1 }])],
    ]) {
      const shown = draw(parts), { damage } = frames;
      check(!kind || damage.last.kind === kind, `blur, ${name}: ${JSON.stringify(damage.last)}`);
      check(!most || damage.last.rect.w * damage.last.rect.h <= most * scale * scale,
        `blur, ${name}: repainted ${JSON.stringify(damage.last.rect)}`);
      const reference = document.createElement("canvas"), other = createRenderer(reference, createShaper());
      check(show(parts, other) === 0, "blur submit");
      const apart = levelsApart(shown, read(reference));
      check(apart === 0, `blur, ${name}: ${apart} levels from a fresh render`);
      check(kind === "unchanged" || !last || !samePixels(shown, last), `blur, ${name}: nothing changed`);
      other.dispose();
      last = shown;
    }

    // Four in a packet, two windows of source, and only whole steps.
    const row = Array.from({ length: 5 }, (_, i) => panel(4 + 30 * i, 8, 20, 20, 2));
    const whole = panel(0, 0, 160, 120, 60);
    check(show(row.slice(0, 4)) === 0 && show(row) === 4, "five blurs in a packet");
    check(show([whole, whole]) === 0 && show([whole, whole, row[0]]) === 4, "too much source");
    for (const wrong of [{ step: 3 }, { x: 1, step: 2 }, { sigma: 9, step: 1 }, { x: 0, y: 0, sigma: 1, step: 4 },
      { w: w + 1 }, { sigma: NaN }]) {
      check(show([{ ...row[1], ...wrong }]) === 4, `a blur with ${JSON.stringify(wrong)}`);
    }
    // A window that shows through has no ground to blur.
    clear = 0xfeffffff;
    check(show(row.slice(0, 1)) === 4 && show([row[0].box].map(box => ({ box }))) === 0, "a blur over nothing");
    clear = white;

    // A canvas that holds an image of another origin cannot be read back, and a browser may have no
    // more canvases or memory to give: the panel is flat, and the frame is taken as it is.
    const flat = [...page(true), panel(43, 31, 56, 44, 12, { fill: blue })];
    const failing = (prototype, name, fail, want = blue) => {
      const own = prototype[name];
      let calls = 0, status;
      prototype[name] = function (...args) { return fail(calls++) ?? own.apply(this, args); };
      try {
        status = [show(flat), show(flat)].join();
      } catch (error) {
        status = error;
      }
      prototype[name] = own;
      const pixel = new Uint32Array(read(canvas).buffer)[sample / 4];
      expect(status === "0,0" && (pixel === blue) === (want === blue), `${name} failed: ${status}, ${pixel.toString(16)}`);
      draw(page(false));
      return calls;
    };
    const kind = globalThis.OffscreenCanvas ?? HTMLCanvasElement;
    const paint = (globalThis.OffscreenCanvasRenderingContext2D ?? CanvasRenderingContext2D).prototype;
    failing(paint, "getImageData", () => { throw new DOMException("", "SecurityError"); });
    failing(paint, "getImageData", () => { throw new RangeError("Out of memory"); });
    failing(paint, "putImageData", () => { throw new DOMException("", "InvalidStateError"); });
    // Each of its canvases in turn.
    const made = failing(kind.prototype, "getContext", () => null, null);
    for (let n = 0; n < made; ++n) {
      failing(kind.prototype, "getContext", call => { if (call === n) throw new RangeError(); });
      failing(kind.prototype, "getContext", call => call === n ? { drawImage() {} } : null);
    }
    check(!failures.length, `${failures.length} failures: ${failures.join("; ")}`);
    painter.dispose();
  }

  // Strokes, a filled border, strokes again and a filled text take their records from one table.
  function checkMixedTable() {
    const canvas = document.createElement("canvas"), shaper = createShaper();
    const painter = createRenderer(canvas, shaper);
    const id = shaper.imports.shape_paragraph("ink", 30, -1, 1);
    const framed = quad(8, 32, 80, 28, 0);
    framed[10] = bits(4);
    const stops = [float(0), red, float(1), blue];
    const curve = (y, color) =>
      [...[8, y, 30, y - 9, 60, y + 9, 88, y, 3, 3, 0, 0, 0].map(float), color, 0, 0];
    const strokes = count => at => [7, count, at, 0, 0, float(1), float(1), 65535, 0, 0, 0];
    const fill = onBorder => at =>
      [4, 2 << 8, at, float(0.5), float(1 / (80 * scale)), 0, 0, 0, onBorder, 0, 0];
    const parts = [
      { box: quad(0, 0, 96, 30, 0), caps: 256, entry: strokes(2),
        records: [curve(15 * scale, red), curve(20 * scale, blue)].flat() },
      { box: framed, caps: 24, entry: fill(1), records: stops },
      { box: quad(0, 60, 96, 30, 0), caps: 256, entry: strokes(1), records: curve(75 * scale, blue) },
      { command: [3, id, 0, 1, bits(8), bits(92), 0xff000000, 65535], caps: 24, entry: fill(0),
        records: stops },
    ];
    const draw = list => {
      const quads = [], records = [], entries = [];
      let caps = 0;
      const commands = list.map((part, i) => {
        entries.push(i, ...part.entry(records.length / 2));
        records.push(...part.records);
        caps |= part.caps;
        return part.command ?? [2, quads.push(part.box) - 1, 1];
      });
      const base = encodeFrame(commands, quads, { width: 96, height: 140, clear: 0xffffffff });
      const words = Uint32Array.from([0x5845424e, 1, 1, caps, 0, list.length, 0, records.length / 2,
        ...entries, ...records]);
      words[6] = words.byteLength;
      check(submit(painter, base, words) === 0, `mixed table with ${caps}`);
      return read(canvas);
    };
    // The parts do not touch, so together they are what each is alone.
    const want = new Uint8Array(96 * 140 * 4 * scale * scale).fill(255);
    parts.forEach((part, i) => {
      let ink = 0;
      draw([part]).forEach((value, at) => { if (value !== 255) { want[at] = value; ++ink; } });
      check(ink > 200, `part ${i} of the mixed table has ${ink}`);
    });
    check(samePixels(draw(parts), want), "strokes and fills in one table differ from each alone");
    painter.dispose();
  }

  // Every pixel by its distance to the curve. The same scene is in `metal_tests/stroke_wbtest.mbt`
  // and `test_win_render_dwrite.cpp`.
  function checkStrokes() {
    // The rows of `metal_tests/stroke_wbtest.mbt`, which says what they are.
    const strokeShapes = [
      // stroke shapes begin
      ["loop", [48, 50, 18, 14, 78, 14, 48, 50, 8, 8, 0, 0, 0, 0, 34, 18, 61, 53, 416, 630]],
      ["tapered loop", [48, 50, 18, 14, 78, 14, 48, 50, 8, 0, 0, 0, 0, 0, 35, 20, 58, 53, 189, 359]],
      ["narrow bend", [40, 55, 40, -245, 50, -45, 50, 55, 4, 4, 0, 0, 0, 0, 37, 0, 52, 55, 294, 546]],
      ["flat line", [20.5, 30.5, 37, 33.5, 54, 37, 70.5, 40, 12, 12, 0, 0, 0, 0, 18, 23, 72, 46, 494, 723]],
      ["round line", [20.5, 30.5, 37, 33.5, 54, 37, 70.5, 40, 12, 12, 0, 0, 0, 1, 13, 23, 77, 46, 589, 852]],
      ["one long dash", [20.5, 30.5, 37, 33.5, 54, 37, 70.5, 40, 12, 12, 1000, 1, 0, 0, 18, 23, 72, 46, 494, 721]],
      ["flat point", [40.5, 30.5, 40.5, 30.5, 40.5, 30.5, 40.5, 30.5, 12, 12, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0]],
      ["round point", [40.5, 30.5, 40.5, 30.5, 40.5, 30.5, 40.5, 30.5, 12, 12, 0, 0, 0, 1, 33, 23, 47, 37, 87, 147]],
      ["short head", [30, 30, 31, 30.5, 32, 31.5, 33, 32, 30, 0, 0, 0, 0, 0, 22, 15, 38, 44, 30, 100]],
      // stroke shapes end
    ];
    const white = 0xffffffff;
    const strokes = [
      { p: [10, 14, 50, 14, 50, 58, 80, 58], w: [3, 3], color: blue },
      { p: [80, 58, 83, 58, 86, 58, 89, 58], w: [10, 0], color: blue },
      { p: [10, 62, 10, 40, 24, 30, 40, 40], w: [2, 9], color: green },
      { p: [50, 8, 60, 8, 70, 8, 86, 8], w: [4, 4], color: red, dash: [6, 5, 2] },
      { p: [66, 26, 78, 20, 90, 24, 86, 36], w: [8, 8], color: green, round: true },
    ];
    const canvas = document.createElement("canvas"), frames = inspectFrames(canvas);
    const painter = createRenderer(canvas, createShaper());
    const width = 96, height = 72;
    const packet = (list, place) => {
      const words = new Uint32Array(20 + 16 * list.length);
      words.set([0x5845424e, 1, 1, 256, 0, 1, words.byteLength, 8 * list.length, 0, 7,
        list.length, 0, ...place.map(float), 65535]);
      list.forEach(({ p, w, color, dash = [0, 0, 0], round }, i) =>
        words.set([...[...p, ...w, ...dash].map(float), color, round ? 4 : 0, 0], 20 + 16 * i));
      return words;
    };
    const area = encodeFrame([drawFixed], [quad(0, 0, width, height, 0)], { width, height, clear: white });
    const pixels = () => new Uint32Array(read(canvas).buffer);
    for (const [zoom, x, y] of [[1, 0, 0], [0.25, 20, 10], [8, -300, -200], [8, -560, -400], [8, -400, -20]]) {
      const place = [x * scale, y * scale, zoom * scale, zoom * scale];
      check(submit(painter, area, packet(strokes, place)) === 0, "strokes submit");
      const image = pixels();
      // Along each curve: a place in px, half the width there, and how far along it is in points.
      const samples = strokes.map(({ p, w }) => {
        const list = [];
        let along = 0, last = null;
        for (let i = 0; i <= 2000; ++i) {
          const t = i / 2000, u = 1 - t;
          const at = k => u * u * u * p[k] + 3 * u * u * t * p[k + 2] + 3 * u * t * t * p[k + 4] + t * t * t * p[k + 6];
          const point = [at(0), at(1)];
          if (last) along += Math.hypot(point[0] - last[0], point[1] - last[1]);
          last = point;
          const half = (w[0] * u + w[1] * t) / 2 * place[2];
          list.push([point[0] * place[2] + place[0], point[1] * place[3] + place[1],
            w[0] === w[1] ? Math.max(half, 0.5) : half, along]);
        }
        return list;
      });
      let inside = 0, outside = 0;
      for (let py = 0; py < canvas.height; ++py) for (let px = 0; px < canvas.width; ++px) {
        let want = white, sure = true;
        strokes.forEach(({ color, dash, w, round }, n) => {
          let best = Infinity, near = 0;
          samples[n].forEach(([sx, sy, half], i) => {
            const d = Math.hypot(sx - px - 0.5, sy - py - 0.5) - half;
            if (d < best) [best, near] = [d, i];
          });
          // The circles of a taper reach a little over its slanted sides.
          const margin = 1 + 0.08 * Math.abs(w[0] - w[1]) * place[2];
          if (best > margin) return;
          if (best > -margin || !round && (near < 60 || near > 1940)) { sure = false; return; }
          if (dash) {
            const u = (samples[n][near][3] + dash[2]) % (dash[0] + dash[1]);
            const edge = Math.min(u, Math.abs(u - dash[0]), dash[0] + dash[1] - u) * place[2];
            if (edge < 1.2) { sure = false; return; }
            if (u > dash[0]) return;
          }
          want = color;
          sure = true;
        });
        if (!sure) continue;
        if (want === white) ++outside;
        else ++inside;
        const got = image[py * canvas.width + px];
        check([0, 8, 16, 24].every(c => Math.abs((got >>> c & 255) - (want >>> c & 255)) <= 2),
          `stroke at zoom ${zoom} (${px},${py}) = ${got.toString(16)}, not ${want.toString(16)}`);
      }
      check(outside && (zoom < 1 || inside > 20), `nothing tested at zoom ${zoom}: ${inside}`);
      check(zoom >= 1 || image.some(v => v !== white), "strokes vanished when small");
    }
    const place = [0, 0, scale, scale];
    check(submit(painter, area, packet(strokes, place)) === 0, "strokes submit");
    check(submit(painter, area, packet(strokes, place)) === 0 && frames.damage.last.kind === "unchanged",
      "equal strokes redrew");
    const before = pixels();
    const moved = strokes.map((s, i) => i ? s : { ...s, p: s.p.with(3, 30) });
    check(submit(painter, area, packet(moved, place)) === 0 && frames.damage.last.kind !== "unchanged" &&
      !samePixels(before, pixels()), "a moved control point did not repaint");
    const alone = (stroke, at = place) => {
      check(submit(painter, area, packet([].concat(stroke), at)) === 0, "strokes submit");
      return pixels();
    };
    // At this scale: the box of a shape in points, its pixels by the square of the density.
    for (const [name, v] of strokeShapes) {
      const image = alone({ p: v.slice(0, 8), w: v.slice(8, 10), dash: v.slice(10, 13), round: v[13] === 1, color: 0xff000000 });
      let full = 0, ink = 0;
      image.forEach((color, i) => {
        full += (color & 255) === 0;
        if ((color & 255) >= 250) return;
        ++ink;
        const x = Math.floor(i % canvas.width / scale), y = Math.floor(Math.floor(i / canvas.width) / scale);
        check(x >= v[14] && y >= v[15] && x <= v[16] && y <= v[17], `stroke shape ${name} has ink at ${x},${y}`);
      });
      check(full >= v[18] * scale ** 2 && ink <= v[19] * scale ** 2, `stroke shape ${name}: ${full} black, ${ink} with ink`);
    }
    // Dashes are lengths in units: twice as wide is twice as long, in one piece and in two.
    const dashed = (x0, x1, phase) => ({
      p: [x0, 20, x0 + (x1 - x0) / 3, 20, x1 - (x1 - x0) / 3, 20, x1, 20], w: [4, 4], color: blue, dash: [6, 4, phase],
    });
    for (const list of [dashed(0, 40, 0), [dashed(0, 15, 0), dashed(15, 40, 5)]]) {
      const image = alone(list, [0, 0, 2 * scale, scale]);
      for (let x = 0; x < 80; ++x) {
        if (x % 20 === 0 || x % 20 === 11 || x % 20 === 12 || x % 20 === 19) continue;
        const got = image[20 * scale * canvas.width + x * scale];
        check(got === (x % 20 < 12 ? blue : white), `stretched dash at ${x}: ${got.toString(16)}`);
      }
    }
    painter.dispose();
  }
}
