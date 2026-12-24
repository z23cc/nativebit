// Run a fresh headless Chromium over a private pipe. Fetch serves the staged files
// from memory, so the app never needs a listening port or access to a user profile.
import { spawn } from "node:child_process";
import { once } from "node:events";
import { readFileSync, writeFileSync, renameSync, mkdtempSync, rmSync, readdirSync } from "node:fs";
import { join } from "node:path";
import { tmpdir } from "node:os";
import { createHash } from "node:crypto";
import { gzipSync } from "node:zlib";

const [, , browser, site, dimensions] = process.argv;
const read = path => readFileSync(join(site,path),"utf8");
const page = read("index.html");
const anchor = /<canvas\b[^>]*>/i.exec(page);
if (!anchor || page.includes("nb-first")) throw Error("Expected a Web page with one app canvas and no nb-first element");
const origin = "https://first.nativebit.invalid";
const base = new URL(page.match(/<base\s[^>]*href=["']([^"']+)["']/i)?.[1] || "/",origin);
if (base.origin !== origin || !base.pathname.endsWith("/")) throw Error("Use a local directory for <base href>");
const files = new Map();
function addFiles(dir) {
  for (const file of readdirSync(join(site,dir),{withFileTypes:true})) {
    const path = dir + file.name;
    if (file.isDirectory()) addFiles(path + "/");
    if (file.isFile()) files.set("/"+path, () => readFileSync(join(site,path)));
  }
}
addFiles("");
const live = "/js/nb_live.mjs", host = "/js/nb_web_host.mjs";
if (files.has(live) || !files.has(host)) throw Error("Expected an unmodified NativeBit Web host");
files.set(live, files.get(host));
files.set(host, () => readFileSync(new URL("./static_page.mjs",import.meta.url)));
const types = { html:"text/html", mjs:"text/javascript", js:"text/javascript", wasm:"application/wasm",
  css:"text/css", png:"image/png", jpg:"image/jpeg", svg:"image/svg+xml", json:"application/json" };

async function sample(width, height, theme) {
  const profile = mkdtempSync(join(tmpdir(),"nb-first-"));
  const child = spawn(browser, ["--headless","--disable-background-networking","--no-first-run",
    "--use-mock-keychain","--disable-component-update","--disable-search-engine-choice-screen","--disable-sync","--no-default-browser-check","--disable-extensions","--remote-debugging-pipe","--user-data-dir="+profile,"about:blank"],
    {stdio:["ignore","ignore","pipe","pipe","pipe"]});
  const pending = new Map();
  let sequence = 0, sessionId, buffer = "", said = "", failed;
  function send(method, params = {}) {
    const id = ++sequence;
    return new Promise((resolve,reject) => {
      if (failed) return reject(failed);
      pending.set(id,{resolve,reject});
      child.stdio[3].write(JSON.stringify({id,sessionId,method,params})+"\0");
    });
  }
  function abort(error) {
    failed ??= error;
    for (const p of pending.values()) p.reject(failed);
    pending.clear();
  }
  child.on("error",abort);
  child.stderr.setEncoding("utf8").on("data",text => { said = (said+text).slice(0,2000); });
  child.once("close",() => abort(Error("Chromium exited during capture\n"+said)));
  // A pipe breaks before the exit is known. Only the exit tells why.
  for (const pipe of child.stdio.slice(3)) pipe.on("error",() => {});
  const deadline = setTimeout(() => child.kill("SIGKILL"), 20000);
  child.stdio[4].setEncoding("utf8").on("data",data => {
    const parts = (buffer+data).split("\0");
    buffer = parts.pop();
    for (const message of parts) {
      const {id,result,error,method,params} = JSON.parse(message);
      const task = pending.get(id);
      pending.delete(id);
      if (task) error ? task.reject(Error(error.message)) : task.resolve(result);
      if (method !== "Fetch.requestPaused") continue;
      const {requestId,request} = params;
      const url = new URL(request.url);
      let path;
      try {
        if (url.origin === origin && url.pathname.startsWith(base.pathname))
          path = "/"+decodeURIComponent(url.pathname.slice(base.pathname.length));
      } catch {}
      if (path === "/") path = "/index.html";
      const source = files.get(path);
      const type = types[path?.split(".").pop()] ?? "application/octet-stream";
      send("Fetch.fulfillRequest",{requestId,responseCode:source?200:404,
        responseHeaders:[{name:"Content-Type",value:type},
          {name:"Content-Security-Policy", value:"default-src 'self' data: blob:; script-src 'self' 'wasm-unsafe-eval'; style-src 'self' 'unsafe-inline'; worker-src 'self' blob:"}],body:source?.().toString("base64")}).catch(abort);
    }
  });
  try {
    const {targetId} = await send("Target.createTarget",{url:"about:blank"});
    ({sessionId} = await send("Target.attachToTarget",{targetId,flatten:true}));
    await send("Fetch.enable",{patterns:[{urlPattern:"http*"}]});
    await send("Emulation.setDeviceMetricsOverride",{width,height,deviceScaleFactor:1,mobile:false});
    await send("Emulation.setEmulatedMedia",{features:[{name:"prefers-color-scheme",value:theme},
      {name:"prefers-reduced-motion",value:"reduce"}]});
    await send("Emulation.setTimezoneOverride",{timezoneId:"UTC"});
    await send("Page.addScriptToEvaluateOnNewDocument",{source:`
      let seed=1;
      Math.random=()=>((seed=Math.imul(1664525,seed)+1013904223>>>0)/4294967296);
      Date = new Proxy(Date,{
        get:(d,k)=>k==="now" ? ()=>0 : d[k],
        apply:d=>new d(0).toString(),
        construct:(d,args)=>new d(...(args.length?args:[0]))
      });`});
    await send("Page.enable");
    await send("Page.navigate",{url:base.href});
    for (let i=0;i<150;i++) {
      const {result} = await send("Runtime.evaluate",{expression:"globalThis.nbCapture",returnByValue:true});
      if (result.value?.error) throw Error(result.value.error);
      if (result.value) return result.value;
      await new Promise(resolve=>setTimeout(resolve,60));
    }
    throw Error("No accepted first frame. Check startApp, fonts and local assets.");
  } finally {
    if (child.pid && child.exitCode === null && child.signalCode === null) {
      child.kill();
      await once(child,"exit");
    }
    clearTimeout(deadline);
    rmSync(profile,{recursive:true,force:true,maxRetries:3});
  }
}

const samples = [];
for (const [width,height] of JSON.parse(dimensions)) {
  const light = await sample(width,height,"light");
  const dark = await sample(width,height,"dark");
  samples.push({width,light,dark});
}

function fontCSS({name,bytes,source,weight,style,features,axes}) {
  if (bytes) {
    const data = Buffer.from(bytes,"base64");
    const id = createHash("sha256").update(data).digest("hex").slice(0,20);
    const path = "js/nb-font-"+id+".font";
    if (files.has("/"+path)) throw Error("Duplicate font asset "+path);
    writeFileSync(join(site,path),data);
    source = "url(./"+path+")";
  }
  return `@font-face{font-family:${name};src:${source};font-weight:${weight};font-style:${style};font-feature-settings:${features};font-variation-settings:${axes || "normal"}}`;
}

function build(images) {
  let css = `#nb-first{position:absolute;inset:0;overflow:hidden;z-index:2}
#nb-first *{box-sizing:border-box;position:absolute;margin:0;padding:0;white-space:pre}
#nb-first>div{display:none;inset:0;overflow:hidden}
#nb-first a{color:inherit;text-decoration:inherit}
#failure{position:absolute;z-index:3}`;
  let html = '<div id="nb-first">';
  let count=0;
  const fonts = new Set();
  for (const [i,{width,light,dark}] of samples.entries()) {
    const query = [i ? `(min-width:${width}px)` : "",samples[i+1] ? `(${samples[i+1].width}px > width)` : ""].filter(Boolean);
    const both = JSON.stringify(light) === JSON.stringify(dark);
    for (const variant of both ? [light] : [light,dark]) {
      const selector = "#nb-first>.v"+(++count);
      const media = both ? query : query.concat(variant === light ? "(prefers-color-scheme:light)" : "(prefers-color-scheme:dark)");
      const rule = selector+"{display:block;background:"+variant.background+"}";
      css += media.length ? `@media ${media.join(" and ")}{${rule}}` : rule;
      for (const font of variant.fonts) fonts.add(fontCSS(font));
      html += `<div class="v${count}">`;
      for (const part of variant.parts) {
        if (part.image && !images) continue;
        css += selector+" ."+part.name+"{"+part.style+"}";
        html += part.html;
      }
      html += "</div>";
    }
  }
  css += [...fonts].join("");
  return {style:"<style>"+css.replaceAll("<","\\3c ")+"</style>",layer:html+"</div>"};
}
const size = ({style,layer}) => gzipSync(style+layer).length;
let output = build(true);
if (size(output)>40960) {
  console.warn("First frame exceeds 40 KiB gzip. Omitting pictures.");
  output = build(false);
}
if (size(output)>40960) throw Error("First frame exceeds 40 KiB gzip even without pictures. Use fewer samples.");
const before = page.slice(0,anchor.index);
const at = before.search(/<\/head>|<body\b|<main\b|<title\b/i);
if (at<0) throw Error("Expected <head>, <body> or <main> before the app canvas");
writeFileSync(join(site,"index.html"),before.slice(0,at)+output.style+before.slice(at)+output.layer+page.slice(anchor.index));
renameSync(join(site,host),join(site,live));
writeFileSync(join(site,host),`export * from "./nb_live.mjs";
import {startApp as start} from "./nb_live.mjs";
export function startApp(canvas,mirror,url,options={}) {
  return start(canvas,mirror,url,{...options,setup(ctx) {
    const hooks=options.setup?.(ctx);
    let layer=canvas.ownerDocument.getElementById("nb-first");
    return {...hooks,afterStep() {
      hooks?.afterStep?.();
      if (!layer || !ctx.acceptedFrames) return;
      if (layer.contains(canvas.ownerDocument.activeElement)) canvas.focus({preventScroll:true});
      layer.remove();
      layer=null;
    }};
  }});
}
`);
