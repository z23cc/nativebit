import assert from "node:assert/strict";
import { execFileSync } from "node:child_process";
import { once } from "node:events";
import { readFile } from "node:fs/promises";
import { createServer } from "node:http";
import test from "node:test";

const root = new URL("../", import.meta.url);
execFileSync("moon", ["build", "--target", "wasm-gc", "--release", "--strip", "tests/http_web"],
  { cwd: root, stdio: "inherit" });
const wasm = await readFile(new URL("_build/wasm-gc/release/build/z23cc/nativebit_tests/http_web/http_web.wasm", root));
const moduleURL = new URL("platform/web/http_client.mjs", root);
const adapter = await readFile(moduleURL);

let manualCount = 0;
let heldBack = false, truncated;
function serve(req, res) {
  res.setHeader("Cache-Control", "no-store");
  if (req.url === "/") return res.writeHead(200, { "Content-Type": "text/html" }).end("HTTP");
  if (req.url === "/module") return res.writeHead(200, { "Content-Type": "text/javascript" }).end(adapter);
  if (req.url === "/wasm") return res.writeHead(200, { "Content-Type": "application/wasm" }).end(wasm);
  if (req.url === "/manual-count") {
    res.end(String(manualCount));
    manualCount = 0;
    return;
  }
  if (req.url.startsWith("/upload/")) {
    const chunks = [];
    req.on("data",chunk=>chunks.push(chunk));
    req.on("end",()=>{
      const bytes = Buffer.concat(chunks);
      assert.equal(bytes.length, Number(req.headers["content-length"]));
      if (req.url === "/upload/17") assert.deepEqual(bytes,Buffer.from([0,255,98]));
      else if (req.url === "/upload/18") {
        const marker = "--"+req.headers["content-type"].split("boundary=")[1];
        assert.equal(marker.length,34);
        assert.deepEqual(bytes.toString("latin1").split(marker),[
          "",'\r\nContent-Disposition: form-data; name="x%0D%0A%22"\r\n\r\na\r\nb\r\n',
          '\r\nContent-Disposition: form-data; name="pic"; filename="a%22%0A"\r\n'+
          'Content-Type: application/octet-stream\r\n\r\na\0\xffbc\r\n',"--\r\n"]);
      } else {
        assert.ok(["/upload/25","/upload/19","/upload/22","/upload/second"].includes(req.url));
        assert.deepEqual(bytes, Buffer.from([97,0,255,98,99]));
        if (req.url === "/upload/25") {
          ++manualCount;
          return res.writeHead(307,{Location:"/upload/must-not-replay"}).end();
        }
        if (req.url === "/upload/19") return res.writeHead(307,{Location:"/upload/second"}).end();
      }
      res.writeHead(204).end();
    });
    return;
  }
  if (req.url === "/events" || req.url === "/unicode") {
    if (req.headers.accept !== "text/event-stream") return res.writeHead(400).end();
    const cursor = req.headers["last-event-id"];
    if (cursor) {
      return res.writeHead(cursor === "resume" && req.url === "/events" ? 204 : 400).end();
    }
    res.writeHead(200, { "Content-Type": "text/event-stream; charset=utf-8" });
    res.write(Buffer.from([0xef]));
    const id = req.url === "/events" ? "resume" : "值";
    const body = Buffer.from(`\uFEFF: ping\r\nretry:250\nid:${id}\nevent:t\ndata:👋\ndata:y\n\ndata:last\n\nid:discard\n`);
    return setTimeout(() => res.end(body.subarray(1)), 20);
  }
  if (req.url === "/jump") return res.writeHead(302, { Location: "/empty" }).end();
  if (req.url === "/empty") return res.writeHead(204).end();
  if (req.url === "/slow") return;
  if (req.url === "/bad") return req.socket.end("HTTP/1.1 200 OK\r\nX: bad\x00header\r\n\r\n");
  if (req.url === "/big" || req.url === "/held") {
    if (req.url === "/held") heldBack = false;
    let left = 8 << 20;
    const data = Buffer.alloc(65536);
    function pump() {
      while (left) {
        left -= data.length;
        if (!res.write(data)) {
          if (req.url === "/held") heldBack = true;
          return res.once("drain", pump);
        }
      }
      res.end();
    }
    return pump();
  }
  if (req.url === "/held-back") return res.end(String(heldBack));
  if (req.url === "/truncated") {
    res.writeHead(200, { "Content-Length": 400 * 1024 });
    truncated = res;
    res.write(Buffer.alloc(300 * 1024));
    return;
  }
  if (req.url === "/cut-now") {
    truncated.destroy();
    return res.end();
  }
  if (req.url === "/large") return res.end(Buffer.alloc(20000));
  if (req.url === "/unknown") { res.write("data"); return res.end(); }
  if (req.url === "/cut") {
    res.writeHead(200, { "Content-Length": 100 });
    res.write("x");
    return setTimeout(() => res.destroy(), 100);
  }
  if (req.url === "/endless") {
    res.write("data");
    const timer = setInterval(() => res.write("data"), 20);
    res.on("close", () => clearInterval(timer));
    return;
  }
  if (req.url === "/echo" && req.method === "POST") {
    const parts = [];
    req.on("data", p => parts.push(p));
    req.on("end", () => {
      res.writeHead(409, { "X-Echo": req.headers["x-test"], "Set-Cookie": "bad=1" });
      setTimeout(() => res.end(Buffer.concat(parts)), 100);
    });
    return;
  }
  res.writeHead(404).end();
}

// Run the exact same Wasm entry and Fetch adapter under Node and both browsers.
async function exercise({ origin, source, engine }) {
  const { connectHttp } = await import(source);
  const bytes = await (await fetch(origin + "/wasm")).arrayBuffer();
  const compiled = await WebAssembly.compile(bytes, { builtins: ["js-string"], importedStringConstants: "_" });
  let wake;
  const file = new File([new Uint8Array([97,0,255,98,99])],"sample");
  const keys = new Map([["paste:4",file],["paste:1",file],["paste:2",file],["paste:3",file],["launch:1",{getFile:async()=>file}]]);
  let reads = 0;
  keys.set("launch:2",{getFile:async()=>reads++ ? new File(["changed"],"sample") : file});
  const hooks = connectHttp({wake:()=>wake?.(), takeFile(key) {
    const value = keys.get(key);
    keys.delete(key);
    return value;
  }});
  const { exports: port } = await WebAssembly.instantiate(compiled, { host: hooks.imports });
  const want = (got, expected) => {
    if (got !== expected) throw Error("got " + got + ", expected " + expected);
  };
  const pause = ms => new Promise(resolve => setTimeout(resolve, ms));
  function start(id, path, { limit = 50000, idle = 1000, total = 4000, hops = 5, cache = false } = {}) {
    want(port.begin(id, origin + path, path === "/echo", limit, idle, total, hops, cache), 1);
  }
  async function next() {
    for (;;) {
      const u = port.poll();
      if (u) return u;
      await new Promise((resolve, reject) => {
        const timeout = setTimeout(() => reject(Error("no HTTP wake")), 5000);
        wake = () => { clearTimeout(timeout); resolve(); };
      });
    }
  }
  try {
    start(1, "/slow");
    // Longer than any stall of a busy machine, shorter than the wait for the ack.
    start(2, "/echo", { idle: 400 });
    start(3, "/empty");
    want(await next(), "2:409/true");
    await pause(500);
    want(port.poll(), "");
    port.ack(2);
    want(await next(), "2:binary");
    port.ack(2);
    want(port.poll(), "2:progress/5");
    want(await next(), "2:end");
    want(await next(), "3:204/false");
    port.ack(3);
    want(await next(), "3:end");
    port.cancel(1);
    start(4, "/jump", { hops: 0 });
    want(await next(), "4:redirect");
    start(5, "/jump");
    want(await next(), "5:204/false");
    port.ack(5);
    want(await next(), "5:end");
    start(6, "/slow", { idle: 60 });
    want(await next(), "6:idle");
    start(7, "/endless", { total: 500 });
    want(await next(), "7:200/false");
    port.ack(7);
    const chunk = await next();
    if (!chunk.startsWith("7:chunk/")) throw Error(chunk);
    await pause(550);
    want(port.poll(), "");
    port.ack(7);
    for (;;) {
      const u = await next();
      if (u === "7:total") break;
      if (u.startsWith("7:progress/")) continue;
      if (!u.startsWith("7:chunk/")) throw Error(u);
      port.ack(7);
    }
    start(8, "/unknown", { limit: 3 });
    want(await next(), "8:200/false");
    port.ack(8);
    want(await next(), "8:chunk/3");
    port.ack(8);
    want(await next(), "8:progress/3");
    want(await next(), "8:limit");
    start(9, "/large", { limit: 19999 });
    want(await next(), "9:limit");
    start(10, "/bad");
    want(await next(), "10:network");
    start(11, "/cut");
    for (;;) {
      const u = await next();
      if (u === "11:network") break;
      if (!/^11:(200|chunk|progress)\//.test(u)) throw Error(u);
      port.ack(11);
    }
    start(12, "/endless");
    want(await next(), "12:200/false");
    port.cancel(12);
    await pause(40);
    want(port.poll(), "");
    // A wake requests a turn. Only acknowledgements within that turn may
    // release more buffered data without paying another 16 ms.
    const big = 8 << 20, windowSize = 1 << 20;
    let turns = 0, sum = 0, scheduled = false;
    await new Promise((resolve, reject) => {
      const timer = setTimeout(() => reject(Error("transfer stalled")), 20000);
      wake = () => {
        if (scheduled) return;
        scheduled = true;
        setTimeout(() => {
          scheduled = false;
          turns++;
          for (let u; (u = port.poll());) {
            if (u === "13:end") { clearTimeout(timer); return resolve(); }
            if (u.startsWith("13:progress/")) continue;
            if (u.startsWith("13:chunk/")) sum += Number(u.split("/")[1]);
            else if (u !== "13:200/false") { clearTimeout(timer); return reject(Error(u)); }
            port.ack(13);
          }
        }, 16);
      };
      start(13, "/big", { limit: big, total: 19000 });
    });
    want(sum, big);
    wake = null;
    // Measure bytes accepted at the reader boundary, independently of
    // browser and kernel receive buffers.
    const original = globalThis.fetch;
    let received = 0, last = 0;
    const policies = [];
    const observe = async (...args) => {
      policies.push(args[1].cache);
      const r = await original(...args);
      const pipe = r.body.getReader();
      const read = pipe.read.bind(pipe);
      pipe.read = async () => {
        const item = await read();
        last = item.value?.length ?? 0;
        received += last;
        return item;
      };
      r.body.getReader = () => pipe;
      return r;
    };
    globalThis.fetch = observe;
    start(14, "/truncated", { limit: big, idle: 4000 });
    globalThis.fetch = original;
    want(await next(), "14:200/false");
    // WebKit can keep bytes 16233..307200 inside the network process
    // until a cut and discard them. Every byte returned by read() is owed.
    await pause(100);
    await fetch(origin + "/cut-now");
    port.ack(14);
    let cut = 0;
    for (;;) {
      const u = await next();
      if (u === "14:network") break;
      if (u.startsWith("14:progress/")) continue;
      if (u.startsWith("14:chunk/")) cut += Number(u.split("/")[1]);
      else want(u, "14:200/false");
      await pause(100);
      port.ack(14);
    }
    want(cut, received);
    if (engine !== "webkit") want(cut, 300 * 1024);
    if (!cut) throw Error("browser delivered no cut prefix");
    received = last = 0;
    globalThis.fetch = observe;
    start(15, "/held", { limit: big, idle: 150, cache: true });
    want(await next(), "15:200/false");
    globalThis.fetch = original;
    await pause(500);
    const held = received, tail = last;
    want(await (await fetch(origin + "/held-back")).text(), "true");
    port.ack(15);
    let resumed = 0;
    for (;;) {
      const u = await next();
      if (u === "15:end") break;
      if (u.startsWith("15:progress/")) continue;
      if (!u.startsWith("15:chunk/")) throw Error(u);
      resumed += Number(u.split("/")[1]);
      port.ack(15);
    }
    want(resumed, big);
    want(policies.join(","), "no-store,default");
    // One browser read can straddle the window. Its tail precedes Total too.
    globalThis.fetch = async () => new Response(new Uint8Array(windowSize + 7));
    start(16, "/held", { limit: big, total: 100 });
    globalThis.fetch = original;
    want(await next(), "16:200/false");
    await pause(150);
    port.ack(16);
    let buffered = 0;
    for (;;) {
      const u = port.poll();
      if (u === "16:total") break;
      if (u.startsWith("16:progress/")) continue;
      if (!u.startsWith("16:chunk/")) throw Error("missing buffered data: " + u);
      buffered += Number(u.split("/")[1]);
      port.ack(16);
    }
    want(buffered, windowSize + 7);
    for (let id=17;id<=22;id++) {
      want(port.upload(id,origin+"/upload/"+id),1);
      if (id>=20) want(await next(),id+(id===20 ? ":limit" : ":error"));
      else {
        want(await next(),id+":204/false");
        port.ack(id);
        want(await next(),id+":end");
      }
    }

    start(23, "/jump", { hops: -1 });
    want(await next(), "23:opaque");
    want(port.poll(), "");
    port.ack(23);
    want(await next(), "23:end");
    start(24, "/empty", { hops: -1 });
    want(await next(), "24:204/false");
    port.ack(24);
    want(await next(), "24:end");
    want(port.upload(25,origin+"/upload/25"),1);
    want(await next(),"25:opaque");
    port.ack(25);
    want(await next(),"25:end");
    want(keys.size,0);
    want(await (await fetch(origin+"/manual-count")).text(),"1");
    for (const [path, id, end] of [["/events", "resume", "done"], ["/unicode", "值", "unsupported"]]) {
      const { exports: stream } = await WebAssembly.instantiate(compiled, { host: hooks.imports });
      let sends = 0;
      globalThis.fetch = (...args) => { ++sends; return original(...args); };
      stream.subscribe(origin + path);
      const until = performance.now() + 5000;
      let result;
      do {
        result = stream.frame(Math.floor(performance.now()));
        if (/\/(done|error|unsupported)$/.test(result)) break;
        await pause(10);
      } while (performance.now() < until);
      globalThis.fetch = original;
      want(result, id + "/t/👋\ny" + id + "/message/last/" + end);
      want(sends, end === "done" ? 2 : 1);
    }

    if (turns > 128 || held < windowSize || held > windowSize + tail) {
      throw Error(JSON.stringify({ turns, cut, held, tail }));
    }
  } finally {
    port.close();
    hooks.dispose();
  }
}

test("HTTP Wasm queue, binary stream, limits, redirects, idle, total, cancellation and SSE resume", async t => {
  const server = createServer(serve).listen(0, "127.0.0.1");
  await once(server, "listening");
  const origin = "http://127.0.0.1:" + server.address().port;
  t.after(() => { server.close(); server.closeAllConnections(); });
  await t.test("node", () => exercise({ origin, source: moduleURL.href }));
  if (process.env.NATIVEBIT_BROWSER !== undefined) {
    const { engines } = await import("../bench/web/engines.mjs");
    assert.ok(engines.length);
    for (const engine of engines) {
      await t.test(engine.name(), async () => {
        const browser = await engine.launch({ headless: true });
        try {
          const page = await browser.newPage();
          await page.goto(origin);
          await page.evaluate(exercise, { origin, source: origin + "/module", engine: engine.name() });
        } finally { await browser.close(); }
      });
    }
  }
});
