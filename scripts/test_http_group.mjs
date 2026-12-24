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

function serve(req, res) {
  res.setHeader("Cache-Control", "no-store");
  if (req.url === "/") return res.writeHead(200, { "Content-Type": "text/html" }).end("HTTP");
  if (req.url === "/module") return res.writeHead(200, { "Content-Type": "text/javascript" }).end(adapter);
  if (req.url === "/wasm") return res.writeHead(200, { "Content-Type": "application/wasm" }).end(wasm);
  if (req.url === "/jump") return res.writeHead(302, { Location: "/empty" }).end();
  if (req.url === "/empty") return res.writeHead(204).end();
  if (req.url === "/slow") return;
  if (req.url === "/bad") return req.socket.end("HTTP/1.1 200 OK\r\nX: bad\x00header\r\n\r\n");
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
async function exercise({ origin, source }) {
  const { connectHttp } = await import(source);
  const bytes = await (await fetch(origin + "/wasm")).arrayBuffer();
  const compiled = await WebAssembly.compile(bytes, { builtins: ["js-string"], importedStringConstants: "_" });
  let wake;
  const hooks = connectHttp({ wake: () => wake?.() });
  const { exports: port } = await WebAssembly.instantiate(compiled, { host: hooks.imports });
  const want = (got, expected) => {
    if (got !== expected) throw Error("got " + got + ", expected " + expected);
  };
  const pause = ms => new Promise(resolve => setTimeout(resolve, ms));
  function start(id, path, { limit = 50000, idle = 1000, total = 4000, hops = 5 } = {}) {
    want(port.begin(id, origin + path, path === "/echo", limit, idle, total, hops), 1);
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
    start(2, "/echo", { idle: 40 });
    start(3, "/empty");
    want(await next(), "2:409/true");
    await pause(80);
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
    want(await next(), "7:total");
    start(8, "/unknown", { limit: 3 });
    want(await next(), "8:200/false");
    port.ack(8);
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
  } finally {
    port.close();
    hooks.dispose();
  }
}

test("HTTP Wasm queue, binary stream, limits, redirects, idle, total and cancellation", async t => {
  const server = createServer(serve).listen(0, "127.0.0.1");
  await once(server, "listening");
  const origin = "http://127.0.0.1:" + server.address().port;
  t.after(() => { server.close(); server.closeAllConnections(); });
  await exercise({ origin, source: moduleURL.href });
  if (process.env.NATIVEBIT_BROWSER !== undefined) {
    const { engines } = await import("../bench/web/engines.mjs");
    assert.ok(engines.length);
    for (const engine of engines) {
      await t.test(engine.name(), async () => {
        const browser = await engine.launch({ headless: true });
        try {
          const page = await browser.newPage();
          await page.goto(origin);
          await page.evaluate(exercise, { origin, source: origin + "/module" });
        } finally { await browser.close(); }
      });
    }
  }
});
