// Never substitute a PRNG when Web Crypto is unavailable.
export function connectEntropy() {
  const u32 = new Uint32Array(1);
  return { imports: { entropy_u32() {
    try {
      return BigInt(globalThis.crypto.getRandomValues(u32)[0]);
    } catch {
      return -1n;
    }
  } } };
}
