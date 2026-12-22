const fs = require("fs");
const buf = fs.readFileSync("_build/wasm-gc/release/build/z23cc/nativebit_examples/web_preview/web_preview.wasm");
const mod = new WebAssembly.Module(buf);
const imports = WebAssembly.Module.imports(mod);
if (imports.length !== 0) {
  throw new Error("Expected zero wasm imports, got: " + JSON.stringify(imports));
}
const e = new WebAssembly.Instance(mod, {}).exports;
const n0 = e.nb_web_init(800, 520, 2);
if (n0 < 64 || (e.nb_web_packet_u32(0) >>> 0) !== 0x5046424e) {
  throw new Error("Invalid initial NBFP v1 packet");
}
const c0 = e.nb_web_packet_u32(3) >>> 0;
// Right-click must not flip theme
e.nb_web_push_pointer(720, 40, 0, 2, 1);
e.nb_web_push_pointer(720, 40, 2, 2, 1);
e.nb_web_frame(16, 800, 520, 2);
if ((e.nb_web_packet_u32(3) >>> 0) !== c0) throw new Error("Right-click flipped theme");
// Primary click flips theme
e.nb_web_push_pointer(720, 40, 0, 0, 2);
e.nb_web_push_pointer(720, 40, 2, 0, 2);
e.nb_web_frame(32, 800, 520, 2);
const c1 = e.nb_web_packet_u32(3) >>> 0;
if (c1 === c0) throw new Error("Primary click did not flip clear color");
// Discrete wheel drives needs_frame to convergence
e.nb_web_push_scroll(200, 200, 0, 60, 0);
e.nb_web_frame(48, 800, 520, 2);
if (e.nb_web_needs_frame() !== 1) throw new Error("Expected needs_frame=1 during inertia");
let t = 64, ticks = 0;
while (e.nb_web_needs_frame() === 1 && ticks < 200) {
  e.nb_web_frame(t, 800, 520, 2);
  t += 16;
  ticks++;
}
if (e.nb_web_needs_frame() !== 0) throw new Error("Inertia did not settle");
e.nb_web_push_key(48, 0, 0);
const n2 = e.nb_web_frame(t + 16, 800, 520, 2);
if (n2 < 64) throw new Error("Post-interaction packet invalid");
console.log("wasm-gc Node smoke PASS:", { n0, c0: c0.toString(16), c1: c1.toString(16), ticks, n2 });
