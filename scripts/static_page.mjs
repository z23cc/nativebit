// Loaded instead of the Web host only in the packer's isolated browser.
export * from "./nb_live.mjs";
import {startApp as start} from "./nb_live.mjs";
import {decodeFrame, decodeExt, unpackU16Bytes} from "./nb_wire.mjs";

const color = n => `rgba(${n&255},${(n>>>8)&255},${(n>>>16)&255},${(n>>>24)/255})`;
const px = n => Math.round(n*100)/100+"px";
const radius = r => r.some(Boolean) ? ";border-radius:"+r.map(px).join(" ") : "";
const faces = new Map();
const blobURL = URL.createObjectURL;
const blobs = new Map();
URL.createObjectURL = b => {
  const url = blobURL.call(URL,b);
  if (b instanceof Blob) blobs.set(url,b);
  return url;
};
window.FontFace = class extends FontFace {
  constructor(name,source,options) {
    super(name,source,options);
    if (/^nb-app-face-\d+$/.test(name)) faces.set(this,source);
  }
};

async function captureFonts() {
  const result = [];
  for (const [face,source] of faces) {
    if (!document.fonts.has(face)) continue;
    const data = blobs.get(source.slice(4,-1));
    const bytes = data ? await new Promise((resolve,reject)=>{
      const reader = new FileReader();
      reader.onload = () => resolve(reader.result.split(",")[1]);
      reader.onerror = reject;
      reader.readAsDataURL(data);
    }) : null;
    result.push({bytes, name:face.family, source:bytes ? null : source,weight:face.weight,
      style:face.style,features:face.featureSettings,axes:face.variationSettings});
  }
  return result;
}

// Read the source bitmap, never the composited frame (an overlay might cover it).
function picture(ctx, icons, entry) {
  const [id, gen] = entry.p;
  const image = document.createElement("canvas");
  if (entry.kind === 2) {
    const icon = icons.get(id);
    if (!icon) return;
    image.width = icon.w;
    image.height = icon.h;
    const context = image.getContext("2d");
    const rgba = context.createImageData(image.width,image.height);
    for (const [i,alpha] of icon.alpha.entries()) {
      rgba.data.set([gen&255,(gen>>>8)&255,(gen>>>16)&255,alpha*(gen>>>24)/255],4*i);
    }
    context.putImageData(rgba,0,0);
  } else {
    let copied = false;
    ctx.renderer.writeSurface(id, gen, source => {
      if (source.canvas.width*source.canvas.height <= 4000000) {
        image.width = source.canvas.width;
        image.height = source.canvas.height;
        image.getContext("2d").drawImage(source.canvas,0,0);
        copied = true;
      }
      return false; // Keep the accepted surface's revision.
    });
    if (!copied) return;
  }
  return image.toDataURL();
}

function contents(ctx, frame, ext, icons) {
  const {canvas,mirror,shaper} = ctx;
  const base = canvas.getBoundingClientRect();
  const rect = node => {
    const {x,y,width:w,height:h} = node.getBoundingClientRect();
    return {x:x-base.x,y:y-base.y,w,h,node};
  };
  const all = selector => [...mirror.querySelectorAll(selector)].map(rect);
  const fields = all('input,textarea,[role=textbox],[aria-multiline],[contenteditable=true]');
  const roles = all('[role=heading],[role=link],[role=img]');
  const hit = (box,x,y) => box.x <= x && x < box.x+box.w && box.y <= y && y < box.y+box.h;
  const overlaps = (a,b) => a.x < b.x+b.w && a.y < b.y+b.h && b.x < a.x+a.w && b.y < a.y+a.h;
  const parts = [], stack = [];
  let clip = {x:0,y:0,w:frame.width,h:frame.height};
  function add(tag,box,style,text="",attrs={}) {
    const {x,y,w,h} = box;
    if (!(w>0 && h>0 && clip.w>0 && clip.h>0 && overlaps(clip,box))) return;
    const name = "p"+parts.length;
    const el = document.createElement(tag);
    el.className = name;
    el.textContent = text;
    for (const [key,value] of Object.entries(attrs)) el.setAttribute(key,value);
    const inset = [clip.y-y,x+w-clip.x-clip.w,y+h-clip.y-clip.h,clip.x-x];
    const crop = inset.some(n=>n>0) ? ";clip-path:inset("+inset.map(n=>px(Math.max(0,n))).join(" ")+")" : "";
    parts.push({name,html:el.outerHTML,image:tag==="img",
      style:`left:${px(x)};top:${px(y)};width:${px(w)};height:${px(h)};${style}${crop}`});
  }
  const metrics = document.createElement("canvas").getContext("2d");
  function text(cmd) {
    const {words, floats,scale} = cmd;
    const shape = shaper.get(words[1]);
    const opacity = (words[7]&65535)/65535;
    if (!shape || !opacity) return;
    for (const line of shape.lines.slice(words[2],words[2]+words[3])) {
      for (const piece of line.pieces) {
        if (!piece.text.trim() || piece.box) continue;
        const x = Math.round(floats[4])+Math.round(scale*piece.x)+(piece.shift??0)*scale;
        const baseline = Math.round(floats[5]+scale*line.baseline);
        const font = piece.style+px(piece.size*scale)+" "+piece.family;
        metrics.font = font;
        const {fontBoundingBoxAscent:up,fontBoundingBoxDescent:down} = metrics.measureText(piece.text);
        const h = up+down, w = Math.ceil(piece.width*scale)+1;
        const box = {x,y:baseline-up,w,h};
        if (fields.some(field=>overlaps(field,box))) continue;
        const role = roles.find(r=>hit(r,x+w/2,box.y+h/2))?.node;
        const kind = role?.getAttribute("role");
        const attrs = {};
        let tag = "span";
        if (kind==="heading") tag = "h"+Math.min(6,Math.max(1,Number(role.getAttribute("aria-level"))||1));
        if (kind==="link") {
          const href = [role.getAttribute("href"), role.textContent, role.getAttribute("aria-label")]
            .find(v=>/^(?:https?:\/\/|\/(?!\/)|#)/i.test(v));
          if (href) {
            tag = "a";
            attrs.href = href;
          }
        }
        const style = document.createElement("span").style;
        style.font = font;
        style.lineHeight = px(h);
        style.color = color(words[6]);
        style.opacity = opacity;
        style.direction = piece.direction;
        style.textAlign = "left";
        add(tag,box,style.cssText,piece.text,attrs);
      }
    }
  }
  const entries = new Map(ext?.entries.map(e=>[e.ordinal,e]));
  for (const [index,cmd] of frame.commands.entries()) {
    const {tag,words} = cmd, extra = entries.get(index);
    if (tag===0) {
      stack.push(clip);
      const x = words[1]|0, y = words[2]|0;
      const l = Math.max(x,clip.x), t = Math.max(y,clip.y);
      clip = {x:l,y:t,w:Math.min(x+words[3],clip.x+clip.w)-l,h:Math.min(y+words[4],clip.y+clip.h)-t};
    } else if (tag===1) clip = stack.pop();
    else if (tag===3) text(cmd);
    else for (const q of frame.quads.slice(words[1],words[1]+words[2])) {
      if (extra?.kind===3 || extra?.kind===2) {
        if (!overlaps(q,clip) || fields.some(f=>overlaps(f,q))) continue;
        const src = picture(ctx,icons,extra);
        if (!src) continue;
        const node = roles.find(r=>r.node.getAttribute("role")==="img" && overlaps(q,r))?.node;
        add("img",q,"opacity:"+extra.p[2]/65535+radius(q.radii), "",{src,alt:node?.getAttribute("aria-label")??""});
      } else if (q.fill>>>24 || (q.borderWidth && q.border>>>24)) {
        const border = q.borderWidth ? ";border:"+px(q.borderWidth)+" solid "+color(q.border) : "";
        add("div",q,"background:"+color(q.fill)+border+radius(q.radii));
      }
    }
  }
  for (const box of all("img")) {
    const img = box.node;
    if (!img.hasAttribute("src")) continue;
    const url = new URL(img.src);
    if (url.origin===location.origin && url.pathname.startsWith(location.pathname)) {
      const src = "./"+url.pathname.slice(location.pathname.length)+url.search;
      add("img",box,"object-fit:"+img.style.objectFit,"",{src,alt:img.alt});
    }
  }
  const first = frame.quads[0];
  const opaque = first?.x===0 && first.y===0 && first.w>=frame.width && first.h>=frame.height &&
    (first.fill>>>24)===255 && !first.radii.some(Boolean);
  return {parts,background:color(opaque ? first.fill : frame.clear)};
}

export async function startApp(canvas,mirror,url,options={}) {
  let latest,context;
  const icons = new Map();
  try {
    const app = await start(canvas,mirror,url,{...options,setup(ctx) {
      context = ctx;
      const {imports} = ctx.renderer, submit = imports.submit_frame_ext;
      const register = imports.register_r8_icon;
      imports.register_r8_icon = (w,h,packed,n,epoch) => {
        const id = register(w,h,packed,n,epoch);
        if (id) icons.set(id,{w,h,alpha:unpackU16Bytes(packed,n)});
        return id;
      };
      imports.submit_frame_ext = (...args) => {
        const status = submit(...args);
        if (status===0) latest = args;
        return status;
      };
      return options.setup?.(ctx);
    }});
    for (let n=0;n<60;n++) {
      await new Promise(requestAnimationFrame);
      if (latest && n>=3 && !app.pendingFrame && document.fonts.status==="loaded") break;
    }
    const [base,len,ext,size] = latest;
    const result = contents(context, decodeFrame(unpackU16Bytes(base,len)),
      size ? decodeExt(unpackU16Bytes(ext,size)) : null, icons);
    globalThis.nbCapture = {...result,fonts:await captureFonts()};
    return app;
  } catch (error) {
    globalThis.nbCapture = {error:String(error)};
    throw error;
  }
}
