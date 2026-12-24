///|
#cfg(target="native")
#borrow(dst)
extern "C" fn fill(dst : FixedArray[Byte], size : Int32) -> Int32 = "nb_entropy"

///|
#cfg(target="native")
fn generate(n : Int32) -> Bytes? {
  let buf = FixedArray::make(n, b'\x00')
  if fill(buf, n) == 1 {
    Some(Bytes::from_array(buf[:]))
  } else {
    None
  }
}

///|
#cfg(target="js")
extern "js" fn draw(n : Int32) -> Bytes =
  #| (n) => { try { return globalThis.crypto.getRandomValues(new Uint8Array(n)); } catch { return new Uint8Array(); } }

///|
#cfg(target="js")
fn generate(n : Int32) -> Bytes? {
  let buf = draw(n)
  if buf.length() == n {
    Some(buf)
  } else {
    None
  }
}

///|
#cfg(any(target="wasm", target="wasm-gc"))
fn word() -> Int64 = "host" "entropy_u32"

///|
#cfg(any(target="wasm", target="wasm-gc"))
fn generate(n : Int32) -> Bytes? {
  let buf = FixedArray::make(n, b'\x00')
  for i = 0; i < n; i = i + 4 {
    let x = word()
    guard x >= 0L && x <= 0xffffffffL else { return None }
    for j in 0..<(n - i).min(4) {
      buf[i + j] = (x >> (8 * j)).to_byte()
    }
  }
  Some(Bytes::from_array(buf[:]))
}

///|
/// OS entropy, up to the Web Crypto single-request limit. No PRNG fallback.
pub fn bytes(size : Int32) -> Bytes? {
  if size < 0 || size > 65536 {
    None
  } else if size == 0 {
    Some(b"")
  } else {
    generate(size)
  }
}

///|
fn uuid(b : Bytes, ms : Int64?) -> String {
  let raw = Bytes::makei(16, i => {
    if i < 6 && ms is Some(t) {
      return (t >> (40 - i * 8)).to_byte()
    }
    let v = b[if ms is Some(_) { i - 6 } else { i }]
    match i {
      6 => (v & 15) | (if ms is Some(_) { 0x70 } else { 0x40 })
      8 => (v & 63) | 128
      _ => v
    }
  })
  let h = @hex.encode(raw)
  "\{h[:8]}-\{h[8:12]}-\{h[12:16]}-\{h[16:20]}-\{h[20:]}"
}

///|
pub fn uuid_v4() -> String? {
  bytes(16).map(b => uuid(b, None))
}

///|
/// RFC 9562 random tail. No ordering guarantee within a millisecond.
pub fn uuid_v7(unix_ms : Int64) -> String? {
  guard unix_ms >= 0L && unix_ms <= 0xffffffffffffL else { return None }
  bytes(10).map(b => uuid(b, Some(unix_ms)))
}
