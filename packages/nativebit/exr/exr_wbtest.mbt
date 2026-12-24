///|
fn decode(file : Bytes) -> Image raise Failure {
  let d = Decoder::new(file)
  while true {
    if d.step() is Some(image) {
      return image
    }
  } nobreak {
    raise Corrupt
  }
}

///|
fn compare(file : Bytes, sum : Int32) -> Unit raise {
  let img = decode(file)
  let mut hash = 0
  for c in 0..<4 {
    for y in 0..<img.height {
      for x in 0..<img.width {
        let (r, g, b, a) = img.pixel(x + img.x, y + img.y).unwrap()
        let v = match c {
          0 => r
          1 => g
          2 => b
          _ => a
        }
        hash = hash * 31 + (if v.is_nan() { 1 } else { v.reinterpret_as_int() })
      }
    }
  }
  assert_eq(hash, sum)
}

///|
/// A Y tile at a negative origin. All words have identical low and high bytes,
/// so the predicted stream is a literal followed by a run.
fn fixture(
  codec : Int32,
  tiled~ : Bool = false,
  size~ : Int32 = 64,
  payload? : Bytes,
  flags~ : Int32 = 0,
) -> Bytes {
  let buf = @buffer.Buffer()
  let int = fn(x) { buf.write_int_le(x) }
  int(20000630)
  int(2 | flags | (if tiled { 512 } else { 0 }))
  buf.write_bytesview(b"channels\x00chlist\x00")
  int(19)
  buf.write_bytesview(b"Y\x00")
  for v in [1, 0, 1, 1] {
    int(v)
  }
  buf.write_byte(0)
  buf.write_bytesview(b"compression\x00compression\x00")
  int(1)
  buf.write_byte(codec.to_byte())
  buf.write_bytesview(b"dataWindow\x00box2i\x00")
  int(16)
  for v in [-7, -3, size - 8, -3] {
    int(v)
  }
  if tiled {
    buf.write_bytesview(b"tiles\x00tiledesc\x00")
    int(9)
    int(size)
    int(1)
    buf.write_byte(0)
  }
  buf.write_byte(0)
  int(buf.to_bytes().length() + 8)
  int(0)
  if tiled {
    for _ in 0..<4 {
      int(0)
    }
  } else {
    int(-3)
  }
  let bytes = if payload is Some(b) {
    b
  } else if codec == 1 {
    b"\xff\x3c\x7e\x80"
  } else if codec == 2 || codec == 3 {
    @compress.zlib(Bytes::makei(128, i => if i == 0 { 0x3c } else { 128 }))
  } else {
    Bytes::make(128, 0x3c)
  }
  int(bytes.length())
  buf.write_bytesview(bytes[:])
  buf.to_bytes()
}

///|
test "raw, RLE, ZIPS, ZIP, raw fallback for PIZ in scanlines and tiles" {
  for codec in 0..<=4 {
    for tiled in [false, true] {
      let image = decode(fixture(codec, tiled~))
      let a = half(0x3c3c)
      assert_eq(image.pixel(-7, -3), Some((a, a, a, 1.0F)))
      assert_eq(image.pixel(56, -3), Some((a, a, a, 1.0F)))
      assert_true(image.pixel(57, -3) is None)
    }
  }
}

///|
fn failure(bytes : Bytes) -> Failure {
  try {
    ignore(decode(bytes))
    abort("accepted corrupt file")
  } catch {
    e => e
  }
}

///|
test "short files, dimensions, expansion, deep, multipart, codecs" {
  let file = fixture(3)
  for n in 0..<file.length() {
    assert_true(failure(file[:n].to_owned()) is Corrupt)
  }
  assert_true(failure(fixture(0, size=16777217)) is Limit)
  assert_true(failure(fixture(3, size=65536, payload=b"a")) is Limit)
  assert_true(failure(fixture(0, flags=2048)) is Unsupported("deep"))
  assert_true(failure(fixture(0, flags=4096)) is Unsupported("multipart"))
  for i, name in ["PXR24", "B44", "B44A", "DWAA", "DWAB", "HTJ2K256", "HTJ2K32"] {
    assert_eq(failure(fixture(i + 5)), Unsupported(name))
  }
}

///|
test "offset pointing into header, short runs, overlong runs, bad Adler and PIZ table" {
  let file = fixture(0).to_fixedarray()
  let offset = file.length() - 144
  file[offset] = 0
  assert_true(failure(Bytes::from_array(file)) is Corrupt)
  for bytes in [b"\xfe\x00", b"\x7f\x00\x00\x01", b"\x00"] {
    assert_true(failure(fixture(1, payload=bytes)) is Corrupt)
  }
  let bad = fixture(3).to_fixedarray()
  bad[bad.length() - 1] = bad[bad.length() - 1] ^ 1
  assert_true(failure(Bytes::from_array(bad)) is Corrupt)
  let p = @buffer.Buffer()
  for v in [8191, 22, 0, 1, 1, 1, 0] {
    p.write_int_le(v)
  }
  p.write_bytesview(b"\xff\x00")
  assert_true(failure(fixture(4, payload=p.to_bytes())) is Corrupt)
}

///|
test "yield inside a tile, cancel and close" {
  let d = Decoder::new(
    fixture(0, size=1048576, tiled=true, payload=Bytes::make(2097152, 0)),
  )
  assert_true(d.step(budget=70) is None)
  assert_true(d.step(budget=1000, yield_now=() => true) is None)
  d.cancel()
  assert_true((Ok(d.step()) catch { e => Err(e) }) is Err(Cancelled))
  let done = Decoder::new(fixture(1))
  assert_true(done.step(budget=10) is Some(_))
  assert_true((Ok(done.step()) catch { e => Err(e) }) is Err(Closed))
}

///|
/// Written by OpenEXR 3.5.3, one odd-sized PIZ tile. G uses two word planes.
test "tiled PIZ preserves HALF and FLOAT and the two odd edges" {
  let encoded =
    #|di8xAQICAABjaGFubmVscwBjaGxpc3QANwAAAEIAAQAAAAAAAAABAAAAAQAAAEcAAgAAAAAAAAABAAAAAQAAAFIAAQAAAAAAAAABAAAAAQAAAABj
    #|b21wcmVzc2lvbgBjb21wcmVzc2lvbgABAAAABGRhdGFXaW5kb3cAYm94MmkAEAAAAAAAAAAAAAAAFgAAABIAAABkaXNwbGF5V2luZG93AGJveDJp
    #|ABAAAAAAAAAAAAAAABYAAAASAAAAbGluZU9yZGVyAGxpbmVPcmRlcgABAAAAAHBpeGVsQXNwZWN0UmF0aW8AZmxvYXQABAAAAAAAgD9zY3JlZW5X
    #|aW5kb3dDZW50ZXIAdjJmAAgAAAAAAAAAAAAAAHNjcmVlbldpbmRvd1dpZHRoAGZsb2F0AAQAAAAAAIA/dGlsZXMAdGlsZWRlc2MACQAAABcAAAAT
    #|AAAAAABdAQAAAAAAAAAAAAAAAAAAAAAAAAAAAACmBAAAAAfABwEAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
    #|AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAQAA
    #|AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAABAAAAAAAAAAAAAAAAAAAAAQAAAAAAAAABAAAAAAAAAAHdAwAAAAAAAAAAAQDDAQAALRAAAAAA
    #|AAAEUQQf////////////////////////////////////////////////////////////////////////////////////////////////////////
    #|////////////////////////////////////////////////////////////////////////////////////////////////////////////////
    #|////////////////////////////////////////////////////////////////////////////////////////////////////////////////
    #|////////////////////////////////////////////////////////////////////////////////////////////////////////////////
    #|////////////////////////////////////////////////////////////////////////////////////////////////////////////////
    #|//////////////////////////////////wcUkAgIYUkCVlZWVCVCQURqI1EaiNRGog0EqCVBKglQSGmaiNRGojURqI0ASsrKysqEgojURqI1Eai
    #|NRBoJUEqCVBKgkNM1EaiNRGojURoAlZWVlQlQkFEaiNRGojURqINBKglQSoJUEhpmojURqI1EaiNAErKysrKhIKI1EaiNRGojUQaCVBKglQSoJDT
    #|NRGojURqI1EaAAkNCQ0JDQkNCQ0JBRGojURqI1EaiCBAYwIDGBAYwIDGBAYwIDlAI8X8uG973ve973vb/f7/f7/eBj4+Pj4+Pj4+Pj4+OASguG97
    #|3ve973vb/f7/f7/eBj4+Pj4+Pj4+Pj4+OASAv5cN73ve973ve3+/3+/3+8DHx8fHx8fHx8fHx8cAlBcN73ve973ve3+/3+/3+8DHx8fHx8fHx8fH
    #|x8cP8P8P8P8P8PDe973ve973sDwPA8DwPA8DwPA8DwPAhKysrKhKhIKI1EaiNRGojUQaCVBKglQSoJDTNRGojURqI1EaAJWVlZWVCQURqI1EaiNR
    #|Gog0EqCVBKglQSGmaiNRGojURqI0ASsrKyoSoSCiNRGojURqI1EGglQSoJUEqCQ0zURqI1EaiNRGgCVlZWVlQkFEaiNRGojURqINBKglQSoJUEhp
    #|mojURqI1EaiNAASGhIaEhoSGhIaEgojURqI1EaiNRBAgMYEBjAgMYEBjAgMYEBg=
  let file = @base64.decode(encoded, ignore_whitespace=true)
  let img = decode(file)
  for y in 0..<19 {
    for x in 0..<23 {
      let (r, g, b, a) = img.pixel(x, y).unwrap()
      assert_eq(r, Float::from_int((y * 23 + x) % 4) / 2.0F)
      assert_eq(g, Float::from_int(y % 4) / 32.0F)
      assert_eq(b, r)
      assert_eq(a, 1.0F)
    }
  }
  let d = Decoder::new(file)
  assert_true(d.step(budget=3) is None)
  assert_true(
    (Ok(
      d.step(budget=50, yield_now=() => {
        d.cancel()
        false
      }),
    ) catch {
      e => Err(e)
    })
    is Err(Cancelled),
  )
}

///|
test "PIZ large alphabet modular wavelet and half specials" {
  let b = { w: 2, h: 1, planar: true, pages: [FixedArray::make(2, 0)], }
  b.put(0, 32767)
  b.put(1, 65535)
  pair(b, 0, 1, false)
  assert_eq(b.get(0), 32767)
  assert_eq(b.get(1), 0)
  assert_true(half(0x7c00).is_pos_inf() && half(0xfe00).is_nan())
  assert_eq(half(0x8000).reinterpret_as_int(), -2147483648)
  assert_eq(half(1), 1.0F / 16777216.0F)
}

///|
test "tile index must match the coordinates and payloads must not overlap" {
  let file = fixture(0, tiled=true)
  let table = file.length() - 128 - 20 - 8
  let head = file[:table].to_fixedarray()
  head[table - 10] = 32
  let out = @buffer.Buffer()
  out.write_bytesview(Bytes::from_array(head)[:])
  let pos = table + 16
  out.write_int_le(pos)
  out.write_int_le(0)
  out.write_int_le(pos + 24)
  out.write_int_le(0)
  for i in 0..<2 {
    out.write_int_le(i)
    for _ in 0..<3 {
      out.write_int_le(0)
    }
    out.write_int_le(64)
    out.write_int_le(0)
  }
  out.write_bytesview(Bytes::make(60, 0)[:])
  assert_true(failure(out.to_bytes()) is Corrupt)
  let valid = out.to_bytes().to_fixedarray()
  valid[table + 8] = (pos + 84).to_byte()
  let buf = @buffer.Buffer()
  buf.write_bytesview(Bytes::from_array(valid)[:pos + 24])
  buf.write_bytesview(Bytes::make(60, 0)[:])
  buf.write_bytesview(Bytes::from_array(valid)[pos + 24:])
  assert_eq(decode(buf.to_bytes()).width, 64)
  let malformed = file.to_fixedarray()
  malformed[table + 8] = 1
  assert_true(failure(Bytes::from_array(malformed)) is Corrupt)
}
