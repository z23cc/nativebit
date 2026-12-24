import { connectHistory } from "./js/history.mjs";
import { connectLaunch } from "./js/launch.mjs";

window.addEventListener("pageshow", e => window.restored = e.persisted);
const canvas = document.querySelector("canvas");
const ctx = { canvas, wake() { queueMicrotask(() => hooks.beforeStep()); } };
const hooks = connectHistory(ctx, { setup: connectLaunch });
const font = new FontFace("Probe", 'url("./regular.ttf")');
await font.load();
const module = await WebAssembly.compile(await (await fetch("./web.wasm")).arrayBuffer(),
  { builtins: ["js-string"], importedStringConstants: "_" });
const app = (await WebAssembly.instantiate(module, { host: hooks.imports })).exports;
app.start();
Object.assign(window, { app, hooks, connectHistory, ctx });
