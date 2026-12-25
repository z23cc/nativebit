///|
fn be32(b : Bytes, at : Int32) -> Int32 {
  (be16(b, at) << 16) | be16(b, at + 2)
}

///|
fn le24(b : Bytes, at : Int32) -> Int32 {
  le16(b, at) | (b[at + 2].to_int() << 16)
}

///|
/// A generic HEIF brand alone also matches HEIC files.
fn avif_brand(b : Bytes) -> Bool {
  guard has_tag(b, 4, b"ftyp") else { return false }
  let n = be32(b, 0).min(b.length())
  for at = 8; n > 0 && at <= n - 4; at = at + 4 {
    if at != 12 && (has_tag(b, at, b"avif") || has_tag(b, at, b"avis")) {
      return true
    }
  }
  false
}

///|
/// ISO boxes can carry a 64-bit length. No byte string here exceeds Int::MAX.
fn boxes(
  b : Bytes,
  start : Int32,
  end : Int32,
  level : Int32,
) -> ImageHeader raise ImageError {
  let mut at = start
  let mut best = still(Avif, 0, 0, 0)
  while end - at >= 8 {
    let mut n = be32(b, at)
    let mut p = at + 8
    if n == 1 {
      guard end - p >= 8 && be32(b, p) == 0 else { raise Corrupt }
      n = be32(b, p + 4)
      p += 8
    } else if n == 0 {
      n = end - at
    }
    guard n >= p - at && n <= end - at else { raise Corrupt }
    let tag = at + 4
    at += n
    if level == 0 && (has_tag(b, tag, b"jxlc") || has_tag(b, tag, b"jxlp")) {
      return jxl_size(b, if has_tag(b, tag, b"jxlp") { p + 4 } else { p }, at)
    }
    if level < 3 && has_tag(b, tag, [b"meta", b"iprp", b"ipco"][level]) {
      return boxes(b, if level == 0 { p + 4 } else { p }, at, level + 1)
    }
    if level == 3 && has_tag(b, tag, b"ispe") && at - p >= 12 {
      let w = be32(b, p + 4)
      let h = be32(b, p + 8)
      guard w > 0 && h > 0 else { raise Corrupt }
      if w.to_int64() * h.to_int64() >
        best.width_px.to_int64() * best.height_px.to_int64() {
        best = still(Avif, w, h, 0)
      }
    }
  }
  guard best.width_px > 0 else { raise Corrupt }
  best
}

///|
/// JPEG XL's SizeHeader is little-endian, with an optional fixed aspect ratio.
fn jxl_size(
  b : Bytes,
  start : Int32,
  end : Int32,
) -> ImageHeader raise ImageError {
  guard end - start >= 4 && has_tag(b, start, b"\xff\x0a") else {
    raise Corrupt
  }
  let mut at = 16
  let bits = fn(n : Int32) -> Int32 raise ImageError {
    guard (at + n + 7) / 8 <= end - start else { raise Corrupt }
    let mut value = 0
    for i in 0..<n {
      value = value | (((b[start + at / 8].to_int() >> (at % 8)) & 1) << i)
      at += 1
    }
    value
  }
  let small = bits(1) == 1
  let side = fn() -> Int32 raise ImageError {
    if small {
      (bits(5) + 1) * 8
    } else {
      bits([9, 13, 18, 30][bits(2)]) + 1
    }
  }
  let h = side()
  let ratio = bits(3)
  let w = if ratio == 0 {
    side()
  } else {
    let (a, c) = [(1, 1), (6, 5), (4, 3), (3, 2), (16, 9), (5, 4), (2, 1)][ratio -
      1]
    (h.to_int64() * a.to_int64() / c.to_int64()).to_int()
  }
  still(Jxl, w, h, 0)
}

///|
fn animation(b : Bytes, header : ImageHeader) -> ImageHeader raise ImageError {
  let png = header.format is Png
  let delays = []
  let mut at = if png { 8 } else { 30 }
  let mut count = 0
  let mut plays = -1
  let mut sequence = 0
  let mut pixels = false
  let mut ended = false
  let end = if png {
    b.length()
  } else {
    let len = b.unsafe_read_uint32_le(4).reinterpret_as_int()
    guard len >= 22 && len <= b.length() - 8 else { raise Corrupt }
    len + 8
  }
  while end - at >= 8 {
    let len = if png {
      be32(b, at)
    } else {
      b.unsafe_read_uint32_le(at + 4).reinterpret_as_int()
    }
    let tag = if png { at + 4 } else { at }
    let p = at + 8
    let tail = if png { 4 } else { len & 1 }
    guard len >= 0 && len <= end - p - tail else { raise Corrupt }
    at = p + len + tail
    if png {
      if has_tag(b, tag, b"IEND") {
        ended = len == 0
        break
      }
      if has_tag(b, tag, b"acTL") {
        guard len == 8 && plays < 0 && !pixels else { raise Corrupt }
        count = be32(b, p)
        plays = be32(b, p + 4)
        guard count > 0 && count <= 10000 && plays >= 0 else { raise Corrupt }
      }
      if has_tag(b, tag, b"IDAT") {
        pixels = true
      }
      if has_tag(b, tag, b"fdAT") {
        guard len >= 4 && !delays.is_empty() && be32(b, p) == sequence else {
          raise Corrupt
        }
        sequence += 1
        pixels = true
      }
      if !has_tag(b, tag, b"fcTL") {
        continue
      }
      guard len == 26 &&
        be32(b, p) == sequence &&
        (delays.is_empty() || pixels) &&
        b[p + 24].to_int() <= 2 &&
        b[p + 25].to_int() <= 1 else {
        raise Corrupt
      }
      sequence += 1
      pixels = false
    } else {
      if has_tag(b, tag, b"ANIM") {
        guard len == 6 && plays < 0 else { raise Corrupt }
        plays = le16(b, p + 4)
      }
      if !has_tag(b, tag, b"ANMF") {
        continue
      }
      guard len >= 24 else { raise Corrupt }
    }
    guard plays >= 0 && delays.length() < 10000 else { raise Corrupt }
    let (x, y, w, h, delay) = if png {
      let den = be16(b, p + 22)
      (
        be32(b, p + 12),
        be32(b, p + 16),
        be32(b, p + 4),
        be32(b, p + 8),
        be16(b, p + 20) * 1000 / (if den == 0 { 100 } else { den }),
      )
    } else {
      (
        le24(b, p) * 2,
        le24(b, p + 3) * 2,
        le24(b, p + 6) + 1,
        le24(b, p + 9) + 1,
        le24(b, p + 12),
      )
    }
    guard w > 0 &&
      h > 0 &&
      x >= 0 &&
      y >= 0 &&
      x <= header.width_px - w &&
      y <= header.height_px - h else {
      raise Corrupt
    }
    delays.push(if delay <= 10 { 100 } else { delay })
  }
  guard (png || at == end) &&
    !delays.is_empty() &&
    (!png || (ended && pixels && count == delays.length())) else {
    raise Corrupt
  }
  { ..header, delays_ms: delays, plays, }
}

///|
/// The size of a HEIC or HEIF photo as stored, `None` for every other file.
/// Windows show no such picture themselves, so `ImageFormat` does not name it;
/// a host with the decoder can still turn one into a JPEG.
pub fn read_heif_size(bytes : Bytes) -> (Int32, Int32)? {
  guard has_tag(bytes, 4, b"ftyp") &&
    !avif_brand(bytes) &&
    [b"heic", b"heix", b"heim", b"heis", b"hevc", b"mif1", b"msf1"]
    .iter()
    .any(brand => has_tag(bytes, 8, brand)) else {
    return None
  }
  let header = boxes(bytes, 0, bytes.length(), 0) catch { _ => return None }
  Some((header.width_px, header.height_px))
}
