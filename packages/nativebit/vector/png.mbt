///|
let png_crc : FixedArray[UInt32] = FixedArray::makei(256, i => {
  let mut v = i.reinterpret_as_uint()
  for _ in 0..<8 {
    v = (v >> 1) ^ (if (v & 1U) == 0U { 0U } else { 0xedb88320U })
  }
  v
})

///|
fn paeth(a : Int32, b : Int32, c : Int32) -> Int32 {
  let x = (b - c).abs()
  let y = (a - c).abs()
  let z = (a + b - 2 * c).abs()
  if x <= y && x <= z {
    a
  } else if y <= z {
    b
  } else {
    c
  }
}

///|
/// Unpremultiply before prediction. Predictors use the preceding unfiltered row.
fn scanlines(b : Bitmap) -> Bytes {
  let n = b.stride
  let rows : FixedArray[Byte] = FixedArray::make((n + 1) * b.height_px, 0)
  let mut prev : FixedArray[Byte] = FixedArray::make(n + 4, 0)
  let mut row = prev.copy()
  let scratch : FixedArray[Byte] = FixedArray::make(n, 0)
  for y in 0..<b.height_px {
    let start = y * (n + 1)
    for x in 0..<b.width_px {
      let i = y * n + x * 4
      let alpha = b.bytes[i + 3].to_int()
      for k in 0..<3 {
        let v = b.bytes[i + 2 - k].to_int()
        row[4 + x * 4 + k] = if alpha == 0 {
          0
        } else {
          ((v * 255 + alpha / 2) / alpha).min(255).to_byte()
        }
      }
      row[7 + x * 4] = alpha.to_byte()
    }
    let mut best = n * 128 + 1
    for filter in 0..<5 {
      let mut cost = 0
      for i in 0..<n {
        let a = row[i].to_int()
        let u = prev[i + 4].to_int()
        let predict = match filter {
          0 => 0
          1 => a
          2 => u
          3 => (a + u) / 2
          _ => paeth(a, u, prev[i].to_int())
        }
        let v = (row[i + 4].to_int() - predict) & 255
        scratch[i] = v.to_byte()
        cost += v.min(256 - v)
        if cost >= best {
          break
        }
      }
      if cost < best {
        rows[start] = filter.to_byte()
        for i in 0..<n {
          rows[start + 1 + i] = scratch[i]
        }
        best = cost
        if cost == 0 {
          break
        }
      }
    }
    let swap = row
    row = prev
    prev = swap
  }
  Bytes::from_array(rows[:])
}

///|
/// Straight RGBA8 with adaptive row filters and a single zlib stream.
pub fn Bitmap::png(b : Bitmap) -> Bytes {
  guard b.width_px > 0 && b.height_px > 0 else { return b"" }
  let data = @compress.zlib(scanlines(b))
  let out : FixedArray[Byte] = FixedArray::make(57 + data.length(), 0)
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
  chunk(b"IDAT", data.length(), () => put(data))
  chunk(b"IEND", 0, () => ())
  Bytes::from_array(out[:])
}
