import {readFile} from "node:fs/promises";
import {strict as assert} from "node:assert";
const {chromium} = await import(process.env.PLAYWRIGHT_MODULE || "playwright");
const browser = await chromium.launch({headless:true});
try {
  const page = await browser.newPage();
  await page.route("http://localhost/**",async route => {
    const file = new URL(route.request().url()).pathname.slice(1);
    if (!file) return route.fulfill({contentType:"text/html",body:"<canvas></canvas>"});
    if (!["files.mjs","store.mjs"].includes(file)) return route.abort();
    const body = await readFile(new URL("../../platform/web/" + file,import.meta.url));
    await route.fulfill({contentType:"text/javascript",body});
  });
  await page.goto("http://localhost/");
  const results = await page.evaluate(async () => {
    const {connectFiles} = await import("./files.mjs");
    const setup = key => {
      const bus = connectFiles({canvas:document.querySelector("canvas"),wake:()=>queueMicrotask(()=>bus.beforeStep())},key);
      const io = bus.imports;
      const start = (op,name,other="",data="",cap=2000,count=2,offset=0) => {
        let receive;
        let s = "";
        for (let i=0;i<data.length;i+=2) s+=String.fromCharCode(data.charCodeAt(i) | data.charCodeAt(i+1)<<8);
        const id = io.files_create(op,name,other,s,data.length,cap,count,BigInt(offset),
          (_,code,value)=>receive([code,value]));
        return {
          next:()=>new Promise(resolve=>{receive=resolve;io.files_pull(id)}),
          cancel:()=>io.files_cancel(id),
        };
      };
      const call = async (...args) => {
        const j=start(...args);
        try { return await j.next(); } finally { j.cancel(); }
      };
      return {start,call,bus};
    };
    const {start,call,bus} = setup("test.app");
    const results = [];
    const op = async (...args) => results.push(await call(...args));
    for (const bad of [".","..","/outside","a/../b","C:/x","a\\b","x\0y","a//b"]) await op("read",bad);
    await op("watch","data");
    await op("folder","data");
    await op("folder","tmp");
    await op("folder","cache");
    await op("mkdir","data/a");
    await op("mkdir","data/a");
    const name="data/a/文档";
    const data = "\0\xffb";
    const both = await Promise.all([call("write",name,"",data),call("append",name,"","d")]);
    results.push(...both);
    await op("read",name);
    await op("range",name,"","",2,1,1);
    await op("read",name,"","",3);
    await op("copy",name,"data/a/no","",3);
    await op("copy",name,"data/a/b");
    await op("rename","data/a/b","data/a/c");
    await op("read","data/a/c");
    await op("remove","data/a");
    await op("write","data/a/f");
    const iter = start("list","data/a");
    const names=[];
    for (;;) {
      const [code,batch] = await iter.next();
      if (code<0) throw new Error("list "+code);
      if (batch) names.push(...batch.split("\0"));
      if (!code) break;
    }
    iter.cancel();
    results.push(names.sort());
    const cancel=start("write","data/a/lost");
    cancel.next(); cancel.cancel();
    await op("read","data/a/lost");
    const second=setup("other.app");
    results.push(await second.call("read",name));
    second.bus.dispose();
    await op("remove",name);
    await op("remove","data/a/c");
    await op("remove","data/a/f");
    await op("remove","data/a");
    bus.dispose();
    return results;
  });
  const ok=[0,""];
  assert.deepEqual(results,[
    ...Array(8).fill([-1,""]),[-10,""],[0,"data"],[0,"tmp"],[0,"cache"],ok,[-3,""],
    ok,ok,[0,"\0\xffbd"],[0,"\xffb"],[-7,""],[-7,""],ok,ok,[0,"\0\xffbd"],[-6,""],ok,
    ["fc","ff","f文档"],[-2,""],[-2,""],ok,ok,ok,ok,
  ]);
  console.log("OPFS_PASS");
} finally { await browser.close(); }
