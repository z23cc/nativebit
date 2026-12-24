import assert from "node:assert/strict";
import { readFile } from "node:fs/promises";
import { join } from "node:path";
import { engines } from "./engines.mjs";

const root = process.argv[2];
const shots = process.env.NATIVEBIT_FIRST_SHOTS;
for (const engine of engines) {
  const browser = await engine.launch({headless:true});
  try {
    const compare = await browser.newPage();
    const one = async (width,height,colorScheme) => {
      const page = await browser.newPage({viewport:{width,height},colorScheme});
      const filename = phase => shots && join(shots,engine.name()+"-"+colorScheme+"-"+width+"-"+phase+".png");
      const errors = [];
      page.on("pageerror", err=>errors.push(err.message));
      let resolveRequest, release;
      const paused = new Promise(done=>resolveRequest=done);
      const gate = new Promise(done=>release=done);
      await page.route("**/*", async route => {
        const path = new URL(route.request().url()).pathname.slice("/guide/".length) || "index.html";
        if (path==="favicon.ico") return route.fulfill({status:404});
        if (path==="web.wasm") {
          resolveRequest();
          await gate;
        }
        const body = await readFile(join(root,path));
        await route.fulfill({body,contentType:path.endsWith("wasm")?"application/wasm":
          path.endsWith("html")?"text/html":path.endsWith("woff")?"font/woff":"text/javascript"});
      });
      await page.addInitScript(()=>{
        window.score=0;
        if (PerformanceObserver.supportedEntryTypes.includes("layout-shift"))
          new PerformanceObserver(list=>{
            for (const entry of list.getEntries()) window.score+=entry.value;
          }).observe({type:"layout-shift",buffered:true});
      });
      await page.goto("https://example.org/guide/",{waitUntil:"domcontentloaded"});
      await Promise.race([paused,page.waitForFunction(()=>document.querySelector("#failure:not([hidden])"),null,{timeout:10000})]);
      const visible=page.locator("#nb-first > div:visible");
      assert.equal(await visible.count(),1);
      assert.equal(await page.getByRole("heading",{level:2}).innerText(),"LAKE <Guide> & Trail");
      assert.equal(await page.getByRole("link").getAttribute("href"),"https://example.org/guide");
      await page.evaluate(()=>document.fonts.ready.then(()=>true));
      const staticPNG=await page.screenshot({path:filename("static")});
      await page.locator("#outside").evaluate(el=>el.hidden=false);
      await page.locator("#outside").fill("Search by name");
      await page.locator("#outside").evaluate(el=>el.setSelectionRange(3,8));
      await new Promise(done=>setTimeout(done,3000));
      release();
      await page.waitForSelector("#nb-first",{state:"detached",timeout:10000});
      await page.waitForFunction(()=>window.__nbWebHost?.acceptedFrames>0);
      assert.deepEqual(await page.evaluate(()=>{
        const el=document.activeElement;
        return [el.id,el.value,el.selectionStart,el.selectionEnd];
      }),["outside","Search by name",3,8]);
      await page.locator("#outside").evaluate(el=>{el.value="";el.blur();el.hidden=true});
      const livePNG=await page.screenshot({path:filename("live")});
      const cls=await page.evaluate(()=>window.score);
      const diff=await compare.evaluate(async images=>{
        const pixels=await Promise.all(images.map(async src=>{
          const im=new Image();
          im.src="data:image/png;base64,"+src;
          await im.decode();
          const c=document.createElement("canvas");
          c.width=im.width; c.height=im.height;
          const g=c.getContext("2d");
          g.drawImage(im,0,0);
          return g.getImageData(0,0,c.width,c.height).data;
        }));
        let changed=0, sum=0;
        for(let i=0;i<pixels[0].length;i+=4) {
          let d=0;
          for(let j=i;j<i+4;j++) d+=Math.abs(pixels[0][j]-pixels[1][j]);
          if(d) changed++;
          sum+=d;
        }
        return {changed,mean:sum/pixels[0].length};
      },[staticPNG,livePNG].map(buf=>buf.toString("base64")));
      console.log(engine.name(),width,colorScheme,JSON.stringify(diff),"CLS",engine.name()==="chromium"?cls:"unsupported");
      assert.equal(cls,0);
      assert.ok(diff.changed/(width*height)<0.01 && diff.mean<0.5);
      assert.deepEqual(errors,[]);
      await page.close();
    };
    for (const scheme of ["light","dark"]) for(const [width,height] of [[390,844],[960,720]])
      await one(width,height,scheme);
    const page=await browser.newPage({javaScriptEnabled:false,viewport:{width:760,height:880}});
    await page.setContent(await readFile(join(root,"index.html"),"utf8"));
    assert.equal(await page.locator("#nb-first>div:visible").count(),1);
    assert.equal(await page.getByRole("heading").innerText(),"LAKE <Guide> & Trail");
    const origin = await page.getByRole("heading").boundingBox();
    await page.setViewportSize({width:390,height:844});
    assert.deepEqual(await page.getByRole("heading").boundingBox(), origin);
    await page.setViewportSize({width:320,height:480});
    assert.deepEqual(await page.getByRole("heading").boundingBox(), origin);
  } finally { await browser.close() }
}
