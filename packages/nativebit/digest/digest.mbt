///|
pub(all) enum Algorithm {
  Sha256
  Sha512
}

///|
pub fn Algorithm::hash(self : Algorithm, data : BytesView) -> Bytes {
  sha(self is Sha256, iv, b"", data)
}

///|
/// RFC 2104. Hash the padded key block separately to avoid copying the message.
pub fn Algorithm::hmac(
  self : Algorithm,
  key : BytesView,
  data : BytesView,
) -> Bytes {
  let short = self is Sha256
  mac(if short { 64 } else { 128 }, key, data, (prefix, data) => {
    sha(short, iv, prefix, data)
  })
}

///|
/// SHA-512 from its own starting state, cut to 48 bytes.
pub fn sha384(data : BytesView) -> Bytes {
  half(b"", data)
}

///|
pub fn hmac_sha384(key : BytesView, data : BytesView) -> Bytes {
  mac(128, key, data, half)
}

///|
fn half(prefix : BytesView, data : BytesView) -> Bytes {
  sha(false, iv384, prefix, data)[:48].to_owned()
}

///|
fn mac(
  block : Int32,
  key : BytesView,
  data : BytesView,
  hash : (BytesView, BytesView) -> Bytes,
) -> Bytes {
  let k = if key.length() > block { hash(b"", key)[:] } else { key }
  fn pad(c : Byte) -> Bytes {
    Bytes::makei(block, i => if i < k.length() { k[i] ^ c } else { c })
  }
  let inner = hash(pad(0x36), data)
  hash(pad(0x5c), inner)
}

///|
/// The length is public. For equal lengths read every byte regardless of mismatch.
pub fn constant_time_equal(a : BytesView, b : BytesView) -> Bool {
  guard a.length() == b.length() else { return false }
  let mut diff = 0
  for i in 0..<a.length() {
    diff = diff | (a[i] ^ b[i]).to_int()
  }
  diff == 0
}

///|
/// FIPS 180-4 §§ 5–6. SHA-256 uses the upper halves of the SHA-512 IV and K.
/// A prefix, if present, must be exactly one block.
fn sha(
  short : Bool,
  iv : FixedArray[UInt64],
  prefix : BytesView,
  data : BytesView,
) -> Bytes {
  let size = if short { 4 } else { 8 }
  let width = size * 8
  let block = 16 * size
  let rounds = if short { 64 } else { 80 }
  let mask = 0xffffffffffffffffUL >> (64 - width)
  let state = FixedArray::makei(8, i => iv[i] >> (64 - width))
  let w = FixedArray::make(80, 0UL)
  fn rot(x : UInt64, n : Int32) -> UInt64 {
    (x >> n) | ((x << (width - n)) & mask)
  }
  let n = data.length()
  let bits = (n.to_uint64() + prefix.length().to_uint64()) * 8UL
  let blocks = n / block + (if n % block < block - 2 * size { 1 } else { 2 })
  for i = (if prefix.length() == 0 { 0 } else { -1 }); i < blocks; i = i + 1 {
    let off = i * block
    for j in 0..<16 {
      let mut value = 0UL
      for k in (j * size)..<((j + 1) * size) {
        let at = off + k
        let next = if i < 0 {
          prefix[k]
        } else if i + 1 == blocks && k >= block - 8 {
          (bits >> ((block - 1 - k) * 8)).to_byte()
        } else if at >= 0 && at < n {
          data[at]
        } else if at == n {
          b'\x80'
        } else {
          b'\x00'
        }
        value = (value << 8) | next.to_uint64()
      }
      w[j] = value
    }
    for j in 16..<rounds {
      let x = w[j - 15]
      let y = w[j - 2]
      let s0 = if short {
        rot(x, 7) ^ rot(x, 18) ^ (x >> 3)
      } else {
        rot(x, 1) ^ rot(x, 8) ^ (x >> 7)
      }
      let s1 = if short {
        rot(y, 17) ^ rot(y, 19) ^ (y >> 10)
      } else {
        rot(y, 19) ^ rot(y, 61) ^ (y >> 6)
      }
      w[j] = (w[j - 16] + s0 + w[j - 7] + s1) & mask
    }
    let mut a = state[0]
    let mut b = state[1]
    let mut c = state[2]
    let mut d = state[3]
    let mut e = state[4]
    let mut f = state[5]
    let mut g = state[6]
    let mut h = state[7]
    for j in 0..<rounds {
      let sum1 = if short {
        rot(e, 6) ^ rot(e, 11) ^ rot(e, 25)
      } else {
        rot(e, 14) ^ rot(e, 18) ^ rot(e, 41)
      }
      let sum0 = if short {
        rot(a, 2) ^ rot(a, 13) ^ rot(a, 22)
      } else {
        rot(a, 28) ^ rot(a, 34) ^ rot(a, 39)
      }
      let choose = g ^ (e & (f ^ g))
      let majority = (a & b) ^ (c & (a ^ b))
      let t = h + sum1 + choose + (constants[j] >> (64 - width)) + w[j]
      h = g
      g = f
      f = e
      e = (d + t) & mask
      d = c
      c = b
      b = a
      a = (t + sum0 + majority) & mask
    }
    for j, v in [a, b, c, d, e, f, g, h] {
      state[j] = (state[j] + v) & mask
    }
  }
  Bytes::makei(8 * size, i => {
    (state[i / size] >> ((size - 1 - i % size) * 8)).to_byte()
  })
}

///|
let iv : FixedArray[UInt64] = [
  0x6a09e667f3bcc908UL, 0xbb67ae8584caa73bUL, 0x3c6ef372fe94f82bUL, 0xa54ff53a5f1d36f1UL,
  0x510e527fade682d1UL, 0x9b05688c2b3e6c1fUL, 0x1f83d9abfb41bd6bUL, 0x5be0cd19137e2179UL,
]

///|
let iv384 : FixedArray[UInt64] = [
  0xcbbb9d5dc1059ed8UL, 0x629a292a367cd507UL, 0x9159015a3070dd17UL, 0x152fecd8f70e5939UL,
  0x67332667ffc00b31UL, 0x8eb44a8768581511UL, 0xdb0c2e0d64f98fa7UL, 0x47b5481dbefa4fa4UL,
]

///|
let constants : FixedArray[UInt64] = [
  0x428a2f98d728ae22UL, 0x7137449123ef65cdUL, 0xb5c0fbcfec4d3b2fUL, 0xe9b5dba58189dbbcUL,
  0x3956c25bf348b538UL, 0x59f111f1b605d019UL, 0x923f82a4af194f9bUL, 0xab1c5ed5da6d8118UL,
  0xd807aa98a3030242UL, 0x12835b0145706fbeUL, 0x243185be4ee4b28cUL, 0x550c7dc3d5ffb4e2UL,
  0x72be5d74f27b896fUL, 0x80deb1fe3b1696b1UL, 0x9bdc06a725c71235UL, 0xc19bf174cf692694UL,
  0xe49b69c19ef14ad2UL, 0xefbe4786384f25e3UL, 0x0fc19dc68b8cd5b5UL, 0x240ca1cc77ac9c65UL,
  0x2de92c6f592b0275UL, 0x4a7484aa6ea6e483UL, 0x5cb0a9dcbd41fbd4UL, 0x76f988da831153b5UL,
  0x983e5152ee66dfabUL, 0xa831c66d2db43210UL, 0xb00327c898fb213fUL, 0xbf597fc7beef0ee4UL,
  0xc6e00bf33da88fc2UL, 0xd5a79147930aa725UL, 0x06ca6351e003826fUL, 0x142929670a0e6e70UL,
  0x27b70a8546d22ffcUL, 0x2e1b21385c26c926UL, 0x4d2c6dfc5ac42aedUL, 0x53380d139d95b3dfUL,
  0x650a73548baf63deUL, 0x766a0abb3c77b2a8UL, 0x81c2c92e47edaee6UL, 0x92722c851482353bUL,
  0xa2bfe8a14cf10364UL, 0xa81a664bbc423001UL, 0xc24b8b70d0f89791UL, 0xc76c51a30654be30UL,
  0xd192e819d6ef5218UL, 0xd69906245565a910UL, 0xf40e35855771202aUL, 0x106aa07032bbd1b8UL,
  0x19a4c116b8d2d0c8UL, 0x1e376c085141ab53UL, 0x2748774cdf8eeb99UL, 0x34b0bcb5e19b48a8UL,
  0x391c0cb3c5c95a63UL, 0x4ed8aa4ae3418acbUL, 0x5b9cca4f7763e373UL, 0x682e6ff3d6b2b8a3UL,
  0x748f82ee5defb2fcUL, 0x78a5636f43172f60UL, 0x84c87814a1f0ab72UL, 0x8cc702081a6439ecUL,
  0x90befffa23631e28UL, 0xa4506cebde82bde9UL, 0xbef9a3f7b2c67915UL, 0xc67178f2e372532bUL,
  0xca273eceea26619cUL, 0xd186b8c721c0c207UL, 0xeada7dd6cde0eb1eUL, 0xf57d4f7fee6ed178UL,
  0x06f067aa72176fbaUL, 0x0a637dc5a2c898a6UL, 0x113f9804bef90daeUL, 0x1b710b35131c471bUL,
  0x28db77f523047d84UL, 0x32caab7b40c72493UL, 0x3c9ebe0a15c9bebcUL, 0x431d67c49c100d4cUL,
  0x4cc5d4becb3e42b6UL, 0x597f299cfc657e2aUL, 0x5fcb6fab3ad6faecUL, 0x6c44198c4a475817UL,
]
