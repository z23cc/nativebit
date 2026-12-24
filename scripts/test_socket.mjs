import { execFileSync } from "node:child_process";
import { readFile } from "node:fs/promises";
import { engines } from "../bench/web/engines.mjs";

execFileSync("moon", ["build", "--target", "wasm-gc", "--release", "--strip", "tests/http_web/socket"],
  { stdio: "inherit" });
const wasm = await readFile("_build/wasm-gc/release/build/z23cc/nativebit_tests/http_web/socket/socket.wasm");
const module = await readFile("platform/web/socket.mjs");
for (const engine of engines) {
  const browser = await engine.launch({ headless: true });
  try {
    const page = await browser.newPage();
    page.on("console", msg => console.log(msg.text()));
    await page.goto(process.argv[2] + "/socket-test");
    await page.evaluate(async ({source, bytes}) => {
      const {connectSockets} = await import(source);
      const code = await WebAssembly.compile(Uint8Array.from(atob(bytes), c => c.charCodeAt(0)), {
        builtins:["js-string"], importedStringConstants:"_",
      });
      const hooks = connectSockets({wake() {}});
      const {exports} = await WebAssembly.instantiate(code, {host:hooks.imports});
      const pause = n => new Promise(resolve => setTimeout(resolve,n));
      for (let mode=0;mode<17;mode++) {
        if (mode === 14) continue;
        console.log("socket " + mode);
        exports.start(location.origin.replace("http","ws"), mode);
        if (mode === 12) await pause(250);
        const start = performance.now();
        while (!exports.frame(Math.floor(performance.now()))) {
          if (performance.now()-start > 8000) throw Error("timeout " + mode);
          await pause(10);
        }
      }
      // Even empty messages must count against the browser's queue.
      let socket;
      window.WebSocket = class {
        constructor() { socket = this; this.readyState = 1; }
        close() { this.readyState = 3; }
      };
      const {ws_open,ws_take,ws_control} = hooks.imports;
      const id = ws_open("ws://127.0.0.1/\n", 64, 32, 3000);
      for (let i=0; i<1025; ++i) socket.onmessage({data:""});
      for (let i=0; i<1024; ++i) {
        if (ws_take(id)!==1) throw Error("dropped accepted message");
        ws_control(id,-2);
      }
      if (socket.readyState!==3 || ws_take(id)!==-9) throw Error("count overflow");
      hooks.dispose();
    }, {source:"data:text/javascript;base64," + module.toString("base64"), bytes:wasm.toString("base64")});
    console.log("SOCKET_WEB_PASS",engine.name());
  } finally { await browser.close(); }
}
