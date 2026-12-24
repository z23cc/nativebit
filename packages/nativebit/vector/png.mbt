///|
let png_crc : FixedArray[UInt32] = FixedArray::makei(256, i => {
  let mut v = i.reinterpret_as_uint()
  for _ in 0..<8 {
    v = (v >> 1) ^ (if (v & 1U) == 0U { 0U } else { 0xedb88320U })
  }
  v
})

///|
/// Straight RGBA8, one IDAT with stored DEFLATE blocks. PNG has no empty image.
pub fn Bitmap::png(b : Bitmap) -> Bytes {
  guard b.width_px > 0 && b.height_px > 0 else { return b"" }
  let row = b.stride + 1
  let size = row * b.height_px
  let blocks = (size + 65534) / 65535
  let out : FixedArray[Byte] = FixedArray::make(63 + size + 5 * blocks, 0)
  let mut at = 0
  let put = (bytes : Bytes) => {
    out.blit_from_bytes(at, bytes, 0, bytes.length())
    at += bytes.length()
  }
  let u32 = (v : UInt32) => {
    for i in 0..<4 {
      out[at + i] = (v >> (24 - i * 8)).to_byte()
    }
    at += 4
  }
  let chunk = (kind : Bytes, length : Int32, body : () -> Unit) => {
    u32(length.reinterpret_as_uint())
    let first = at
    put(kind)
    body()
    let mut crc = 0xffffffffU
    for i in first..<at {
      crc = (crc >> 8) ^ png_crc[(crc ^ out[i].to_uint()).to_byte().to_int()]
    }
    u32(crc ^ 0xffffffffU)
  }
  put(b"\x89PNG\r\n\x1a\n")
  chunk(b"IHDR", 13, () => {
    u32(b.width_px.reinterpret_as_uint())
    u32(b.height_px.reinterpret_as_uint())
    put(b"\x08\x06\x00\x00\x00")
  })
  chunk(b"IDAT", size + 5 * blocks + 6, () => {
    put(b"\x78\x01")
    let mut a = 1
    let mut sum = 0
    let mut col = 0
    let mut src = 0
    for k in 0..<blocks {
      let len = (size - k * 65535).min(65535)
      out[at] = if k + 1 == blocks { 1 } else { 0 }
      out[at + 1] = len.to_byte()
      out[at + 2] = (len >> 8).to_byte()
      out[at + 3] = (65535 - len).to_byte()
      out[at + 4] = ((65535 - len) >> 8).to_byte()
      at += 5
      for _ in 0..<len {
        if col > 0 {
          let channel = (col - 1) % 4
          let alpha = b.bytes[src + 3].to_int()
          if channel == 3 {
            out[at] = alpha.to_byte()
            src += 4
          } else if alpha > 0 {
            let v = b.bytes[src + 2 - channel].to_int()
            out[at] = ((v * 255 + alpha / 2) / alpha).min(255).to_byte()
          }
        }
        a = (a + out[at].to_int()) % 65521
        sum = (sum + a) % 65521
        at += 1
        col += 1
        if col == row {
          col = 0
        }
      }
    }
    u32((sum.reinterpret_as_uint() << 16) | a.reinterpret_as_uint())
  })
  chunk(b"IEND", 0, () => ())
  Bytes::from_array(out[:])
}
