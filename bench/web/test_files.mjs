import {readFile} from "node:fs/promises";
import {strict as assert} from "node:assert";
import {engines} from "./engines.mjs";

for (const engine of engines) await verify(engine);

async function verify(engine) {
  const browser = await engine.launchPersistentContext("",{headless:true});
  try { await scenario(await browser.newPage()); } finally { await browser.close(); }
  console.log("OPFS_PASS",engine.name());
}

async function scenario(page) {
  await page.route("https://files.invalid/**",async route => {
    const file = new URL(route.request().url()).pathname.slice(1);
    if (!file) return route.fulfill({contentType:"text/html",body:"<canvas></canvas>"});
    if (!["files.mjs","store.mjs"].includes(file)) return route.abort();
    const body = await readFile(new URL("../../platform/web/" + file,import.meta.url));
    await route.fulfill({contentType:"text/javascript",body});
  });
  await page.goto("https://files.invalid/");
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
    const app = "test." + crypto.randomUUID();
    const {start,call,bus} = setup(app);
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
    const second=setup(app+".other");
    results.push(await second.call("read",name));
    second.bus.dispose();
    await op("remove",name);
    await op("remove","data/a/c");
    await op("remove","data/a/f");
    await op("remove","data/a");
    const check = (actual,expected) => {
      if (JSON.stringify(actual)!==JSON.stringify(expected)) throw new Error(JSON.stringify({actual,expected}));
    };
    const ok = [0,""];
    check(await call("link","data"),[-10,""]);
    const delay = ms => new Promise(resolve => setTimeout(resolve,ms));
    const timed = p => Promise.race([p,delay(6000).then(() => { throw Error("watch timed out"); })]);
    const src="data/nested", dest="tmp/final";
    check(await call("mkdir",src),ok);
    const watch = start("watch","data");
    check(await timed(watch.next()),[1,""]);
    const peer=setup(app);
    async function change(op,...args) {
      const event = watch.next();
      check(await timed(peer.call(op,src+"/表",...args)),ok);
      const [code,text] = await timed(event);
      check(code,1);
      if (text && !text.split("\0").includes(src+"/表")) throw Error("bad path "+text);
    }
    await change("write","",data);
    await change("append","","d");
    await change("remove");
    watch.cancel();
    peer.bus.dispose();
    check(await call("write",src+"/bytes","",data),ok);
    check(await call("rename",src,src+"/child"),[-1,""]);
    check(await call("rename",src,src),ok);
    check(await call("rename",src,dest),ok);
    check(await call("read",dest+"/bytes"),[0,data]);
    check(await call("info",src),[-2,""]);
    const file = FileSystemFileHandle.prototype, folder = FileSystemDirectoryHandle.prototype;
    const move = file.move, moveDir = folder.move, writer = file.createWritable;
    try {
      file.move = folder.move = undefined;
      check(await call("mkdir",dest+"/sub"),ok);
      check(await call("write",dest+"/sub/file","","held"),ok);
      check(await call("rename",dest+"/bytes",dest+"/sub/file"),[-3,""]);
      check(await call("read",dest+"/sub/file"),[0,"held"]);
      check(await call("rename",dest+"/bytes",dest+"/new"),ok);
      file.createWritable = async function() {
        if (this.name === "file") throw new DOMException("full","QuotaExceededError");
        return writer.call(this);
      };
      check(await call("rename",dest,src),[-7,""]);
      check(await call("info",src),[-2,""]);
      check(await call("read",dest+"/sub/file"),[0,"held"]);
      file.createWritable = writer;
      check(await call("rename",dest,src),ok);
      check(await call("read",src+"/sub/file"),[0,"held"]);
      check(await call("read",src+"/new"),[0,data]);
      check(await call("info",dest),[-2,""]);
    } finally {
      file.move = move;
      folder.move = moveDir;
      file.createWritable = writer;
    }
    const cancelled = start("watch",src), closed = start("watch",src);
    check(await timed(cancelled.next()),[1,""]);
    check(await timed(closed.next()),[1,""]);
    const late = Promise.race([cancelled.next(),closed.next()]);
    await delay(20);
    cancelled.cancel();
    bus.dispose();
    const other = setup(app);
    check(await other.call("remove",src+"/new"),ok);
    check(await Promise.race([late,delay(700).then(() => "quiet")]),"quiet");
    const previous = window.FileSystemObserver;
    try {
      let send, stopped = false;
      window.FileSystemObserver = class {
        constructor(callback) { send = callback; }
        async observe() {}
        disconnect() { stopped=true; }
      };
      const slow = other.start("watch",src);
      check(await timed(slow.next()),[1,""]);
      send([{type:"modified",relativePathComponents:["a"]}]);
      send([{type:"appeared",relativePathComponents:["b"]}]);
      check(await timed(slow.next()),[1,""]);
      send([{type:"moved",relativePathComponents:["to"],relativePathMovedFrom:["from"]}]);
      check(await timed(slow.next()),[1,src+"/from\0"+src+"/to"]);
      send([{type:"errored"}]);
      check(await timed(slow.next()),[-11,""]);
      check(stopped,true);
    } finally { window.FileSystemObserver = previous; }
    other.bus.dispose();
    const root = await navigator.storage.getDirectory();
    for (const key of [app,app+".other"]) await root.removeEntry("nb:store:"+key,{recursive:true});
    return results;
  });
  const ok=[0,""];
  assert.deepEqual(results,[
    ...Array(8).fill([-1,""]),[-2,""],[0,"data"],[0,"tmp"],[0,"cache"],ok,[-3,""],
    ok,ok,[0,"\0\xffbd"],[0,"\xffb"],[-7,""],[-7,""],ok,ok,[0,"\0\xffbd"],[-6,""],ok,
    ["fc","ff","f文档"],[-2,""],[-2,""],ok,ok,ok,ok,
  ]);
}
