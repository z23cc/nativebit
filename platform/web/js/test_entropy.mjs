import assert from "node:assert/strict";
import { connectEntropy } from "../entropy.mjs";

const { entropy_u32: word } = connectEntropy().imports;
for (let i = 0; i < 16; i++) {
  const n = word();
  assert.ok(n >= 0n && n <= 0xffffffffn);
}
const saved = Object.getOwnPropertyDescriptor(globalThis, "crypto");
try {
  Object.defineProperty(globalThis, "crypto", { value: undefined, configurable: true });
  assert.equal(word(), -1n);
} finally {
  Object.defineProperty(globalThis, "crypto", saved);
}
