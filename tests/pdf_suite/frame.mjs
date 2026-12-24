// A real Chromium PDF frame. Never call the platform print dialog.
import {readFileSync} from "node:fs";
import {strict as assert} from "node:assert";
import {chromium} from "../../bench/web/node_modules/playwright/index.mjs";
const browser = await chromium.launch({channel:"chromium",headless:true});
try {
  const page = await browser.newPage();
  await page.route("https://print.test/**", r=>r.fulfill({contentType:"text/html",body:"<canvas></canvas><button>Print</button>"}));
  await page.goto("https://print.test/");
  await page.evaluate(async ([source,b64])=>{
    const {connectPanels}=await import(URL.createObjectURL(new Blob([source],{type:"text/javascript"})));
    const api=connectPanels({canvas:document.querySelector("canvas"),wake(){}});
    const data=atob(b64);
    let packed="";
    for(let i=0;i<data.length;i+=2) packed+=String.fromCharCode(data.charCodeAt(i)|(data.charCodeAt(i+1)<<8));
    document.addEventListener("load",event=>{
      if (!(event.target instanceof HTMLIFrameElement)) return;
      const win=event.target.contentWindow;
      win.print=function(){
        window.seen=[this===win,win.document.contentType,win.location.protocol];
        win.dispatchEvent(new Event("afterprint"));
      };
    },true);
    document.querySelector("button").onclick=()=>api.imports.panel_print(1,packed,data.length,(_,code)=>window.code=code);
    window.closePanel=api.dispose;
  },[readFileSync("platform/web/panels.mjs","utf8"),readFileSync("_build/sample.pdf","base64")]);
  await page.click("button");
  await page.waitForFunction(()=>window.code!==undefined,null,{timeout:8000});
  assert.deepEqual(await page.evaluate(()=>[window.code,window.seen]),[0,[true,"application/pdf","blob:"]]);
  assert.equal(await page.locator("iframe").count(),1);
  await page.evaluate(()=>window.closePanel());
  assert.equal(await page.locator("iframe").count(),0);
  console.log("PDF_FRAME_CHROMIUM_PASS");
} finally { await browser.close(); }
