import assert from "node:assert/strict";
import { execFileSync } from "node:child_process";
import { readFile, readdir } from "node:fs/promises";
import { createServer } from "node:http";
import { once } from "node:events";
import { engines } from "./engines.mjs";

execFileSync("moon", ["build","--target","wasm-gc","--release","--strip","tests/embed_web"], {stdio:"inherit"});
const files = new Map([
  ["/", ["text/html", await readFile("tests/embed_web/article.html")]],
  ["/embed_web.wasm", ["application/wasm", await readFile("_build/wasm-gc/release/build/z23cc/nativebit_tests/embed_web/embed_web.wasm")]],
]);
for(const name of [...(await readdir("platform/web/js")).filter(n=>/^nb_.*mjs$/.test(n)).map(n=>"js/"+n),"island.mjs","box_effects.mjs","host_views.mjs","web_images.mjs"])
  files.set("/js/"+name.split("/").at(-1),["text/javascript",await readFile("platform/web/"+name)]);
const requests=[];
const remote=createServer((req,res)=>{
  requests.push([req.url,req.headers.referer]);
  res.writeHead(req.url==="/shore"?200:404,{"Content-Type":"image/svg+xml","Cache-Control":"no-store"});
  if(req.url!=="/shore") return res.end('not an image');
  res.end('<svg xmlns="http://www.w3.org/2000/svg" width="48" height="24"><rect width="48" height="24" fill="green"/></svg>');
});
remote.listen(0,"127.0.0.1");
await once(remote,"listening");
const images="http://127.0.0.1:"+remote.address().port;
const server=createServer((req,res)=>{
  const [type,data]=files.get(req.url)??[];
  res.writeHead(type?200:404,{"Content-Type":type??"text/plain"}).end(data);
});
server.listen(0,"127.0.0.1");
await once(server,"listening");
try {
  for(const engine of engines){
    const browser=await engine.launch({headless:true});
    try {
      const p=await browser.newPage({colorScheme:"light",viewport:{width:440,height:960}});
      p.setDefaultTimeout(6000);
      requests.length=0;
      const errors=[];
      p.on("pageerror",e=>{errors.push(e.message); console.error(e);});
      await p.addInitScript(()=>{
        const subscriptions=new Set();
        for(const target of [window,document,document.fonts]){
          const add=target.addEventListener.bind(target), remove=target.removeEventListener.bind(target);
          target.addEventListener=(name,f,...rest)=>{subscriptions.add(f);add(name,f,...rest)};
          target.removeEventListener=(name,f,...rest)=>{subscriptions.delete(f);remove(name,f,...rest)};
        }
        document.addEventListener("ready",e=>window.demo={...e.detail,subscriptions},{once:true});
      });
      await p.goto("http://127.0.0.1:"+server.address().port);
      await p.waitForFunction(()=>window.demo?.apps.every(a=>a.acceptedFrames>=2));
      const height=()=>p.locator("#west canvas").evaluate(c=>c.clientHeight);
      assert.deepEqual(await p.evaluate(()=>demo.apps[0].pixel(8,8)),[255,255,255,255]);
      const original=await height();
      assert.ok(original>80, String(original));
      const state=()=>p.evaluate(()=>[document.activeElement.id||document.activeElement.closest("section")?.id,...demo.apps.map(a=>a.exports.focused())]);
      const tab=async (key,wanted)=>{
        await p.keyboard.press(key);
        assert.deepEqual(await state(),wanted);
      };
      await p.focus("#before");
      await tab("Tab",["west",0,-1]);
      await p.keyboard.press("Enter");
      await p.waitForFunction(h=>document.querySelector("#west canvas").clientHeight>h,original);
      assert.equal(await p.locator("#east canvas").evaluate(c=>c.clientHeight),original);
      await tab("Tab",["west",1,-1]);
      await tab("Tab",["middle",-1,-1]);
      await tab("Tab",["east",-1,0]);
      await tab("Shift+Tab",["middle",-1,-1]);
      await tab("Shift+Tab",["west",1,-1]);
      await tab("Shift+Tab",["west",0,-1]);
      await tab("Shift+Tab",["before",-1,-1]);
      await p.locator('#west [role=button]').last().focus();
      await p.keyboard.press("Tab");
      assert.equal((await state())[0],"middle");
      await tab("Shift+Tab",["west",1,-1]);
      await p.locator('#west [role=button]').first().focus();
      await p.keyboard.press("Shift+Tab");
      assert.equal((await state())[0],"before");
      await p.evaluate(()=>scrollTo(0,0));
      await p.mouse.move(150, (await p.locator("#west canvas").boundingBox()).y+10);
      await p.mouse.wheel(0,130);
      await p.waitForFunction(()=>scrollY>0);
      await p.evaluate(()=>{ demo.apps[0].exports.cycle(); document.querySelector("#west").style.width="330px"; });
      await p.evaluate(async()=>{ for(let i=0;i<8;i++)await new Promise(requestAnimationFrame); });
      assert.equal(await p.evaluate(()=>demo.apps[0].pendingFrame),false);
      const contexts=await p.evaluate(async()=>{
        const {boxEffects}=await import("./js/box_effects.mjs");
        let count=0;
        const {apps,mount,subscriptions}=demo;
        const west=document.querySelector("#west");
        apps[0].dispose();
        const held=subscriptions.size;
        for(let i=0;i<20;i++){
          let gl;
          const next=await mount(west,{boxEffects(make){
            const effects=boxEffects((w,h)=>{
              const target=make(w,h);
              gl=target.getContext("webgl2");
              return target;
            });
            effects.picture({canvas:make(1,1)}, {f:[0,0,0,0,0,1,1,0],p:[0,0]});
            return effects;
          }});
          next.dispose();
          next.dispose();
          if(gl){
            count++;
            if (!gl.isContextLost()) throw Error("context still live");
          }
          if(west.childElementCount || next.pendingFrame || subscriptions.size!==held) throw Error("leaked mount "+i);
        }
        apps[1].dispose();
        if(document.querySelector("canvas,textarea,[data-nb-id]")) throw Error("leaked elements");
        return count;
      });
      await p.evaluate(async image=>{
        const {connectWebImages}=await import("./js/web_images.mjs");
        const {mountIsland}=await import("./js/island.mjs");
        const unmounted=await mountIsland(document.querySelector("#west"),"/embed_web.wasm",{setup(ctx){
          const a=connectWebImages(ctx);
          a.imports.prepare_image(image,"","fill","origin",false,42,()=>{throw Error("unmounted request")});
          return a;
        }});
        unmounted.dispose();
      },images+"/unmounted");
      assert.deepEqual(requests,[]);
      for(const path of ["/shore","/bad"]){
        await p.evaluate(async image=>{
          demo.picture=await demo.mount(document.querySelector("#west"),{image});
          if(demo.picture.exports.state()!==1)throw Error("loading");
          document.querySelector("#west").scrollIntoView();
        },images+path);
        await p.waitForFunction(n=>demo.picture.exports.state()===n,path==="/shore"?2:-1).catch(async e=>{console.log(path,requests,await p.evaluate(()=>[demo.picture.exports.state(),document.querySelector("#west img")?.parentElement?.outerHTML]));throw e});
        const img=p.locator("#west img");
        assert.deepEqual(await img.evaluate(i=>[i.alt,i.style.objectFit,i.referrerPolicy,i.loading,i.crossOrigin]),
          ["Shoreline","cover","no-referrer","lazy",null]);
        if(path==="/shore"){
          await p.waitForFunction(()=>document.querySelector("#west img").clientHeight===62);
          assert.equal(await img.evaluate(i=>i.clientWidth),124);
        }
        await p.evaluate(()=>demo.picture.dispose());
      }
      assert.deepEqual(requests,[["/shore",undefined],["/bad",undefined]]);
      assert.deepEqual(errors,[]);
      console.log("EMBED_PASS",engine.name(),"WebGL2 contexts released",contexts);
    } finally {await browser.close()}
  }
} finally {server.close();remote.close()}
