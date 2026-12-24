///|
#derive(Eq, @debug.Debug)
pub(all) suberror XlsxError {
  InvalidZip
  InvalidXml
  InvalidBook
  TooLarge
  Unsupported(String)
}

///|
const PartLimit = 16777216

///|
const TotalLimit = 67108864

///|
let crc_table : Array[UInt32] = Array::makei(256, i => {
  let mut c = i.reinterpret_as_uint()
  for _ in 0..<8 {
    c = (c >> 1) ^ (if (c & 1U) != 0U { 0xedb88320U } else { 0U })
  }
  c
})

///|
fn checksum(data : Bytes) -> UInt32 {
  let mut crc = 0xffffffffU
  for b in data {
    crc = (crc >> 8) ^
      crc_table[((crc ^ b.to_uint()) & 255U).reinterpret_as_int()]
  }
  crc ^ 0xffffffffU
}

///|
fn unpack(z : Bytes) -> Map[String, Bytes] raise XlsxError {
  let len = z.length()
  guard len >= 22 && len <= TotalLimit else { raise InvalidZip }
  let u = (i : Int32) => z[i].to_int() | (z[i + 1].to_int() << 8)
  let d = i => u(i) | (u(i + 2) << 16)
  let mut end = len - 22
  while end >= 0 &&
        end >= len - 65557 &&
        (d(end) != 0x06054b50 || end + 22 + u(end + 20) != len) {
    end -= 1
  }
  guard end >= 0 &&
    end >= len - 65557 &&
    d(end + 4) == 0 &&
    u(end + 8) == u(end + 10) else {
    raise InvalidZip
  }
  let count = u(end + 10)
  guard count <= 512 else { raise TooLarge }
  let mut i = d(end + 16)
  guard i >= 0 && i <= end && end - i == d(end + 12) else { raise InvalidZip }
  let dir = i
  let mut total = 0
  let out = Map([])
  let spans = []
  for _ in 0..<count {
    guard i <= end - 46 && d(i) == 0x02014b50 && u(i + 34) == 0 else {
      raise InvalidZip
    }
    let flags = u(i + 8)
    let mode = u(i + 10)
    guard (flags & 0xf7f1) == 0 && (mode == 0 || mode == 8) else {
      raise Unsupported("ZIP flags or compression")
    }
    let size = d(i + 24)
    let n = d(i + 20)
    guard n >= 0 &&
      n <= TotalLimit &&
      size >= 0 &&
      size <= PartLimit &&
      (size + 249) / 250 <= n &&
      size <= TotalLimit - total else {
      raise TooLarge
    }
    total += size
    let k = u(i + 28)
    let next = i + 46 + k + u(i + 30) + u(i + 32)
    let j = d(i + 42)
    guard k > 0 &&
      k <= 1024 &&
      next <= end &&
      j >= 0 &&
      j <= dir - 30 &&
      d(j) == 0x04034b50 &&
      u(j + 6) == flags &&
      u(j + 8) == mode &&
      u(j + 26) == k else {
      raise InvalidZip
    }
    let start = j + 30 + k + u(j + 28)
    guard start <= dir - n &&
      z[i + 46:i + 46 + k] == z[j + 30:j + 30 + k] &&
      (
        (flags & 8) != 0 ||
        (d(j + 14) == d(i + 16) && d(j + 18) == n && d(j + 22) == size)
      ) else {
      raise InvalidZip
    }
    let name = @utf8.decode(z[i + 46:i + 46 + k]) catch {
      _ => raise InvalidZip
    }
    guard !name.has_prefix("/") &&
      !name.contains("\\") &&
      !name.contains("\u{0}") &&
      !name.contains(":") &&
      !name.split("/").any(x => x == ".." || x == ".") &&
      !out.contains(name) else {
      raise InvalidZip
    }
    let data = z[start:start + n]
    let mut stop = start + n
    if (flags & 8) != 0 {
      if stop <= dir - 4 && d(stop) == 0x08074b50 {
        stop += 4
      }
      guard stop <= dir - 12 &&
        d(stop) == d(i + 16) &&
        d(stop + 4) == n &&
        d(stop + 8) == size else {
        raise InvalidZip
      }
      stop += 12
    }
    for (lo, hi) in spans {
      guard j >= hi || stop <= lo else { raise InvalidZip }
    }
    spans.push((j, stop))
    let raw = if mode == 0 {
      data.to_owned()
    } else {
      guard @compress.Deflate.decompress(data, max_output=size.max(1)) is Ok(b) else {
        raise InvalidZip
      }
      b
    }
    guard raw.length() == size &&
      checksum(raw) == d(i + 16).reinterpret_as_uint() else {
      raise InvalidZip
    }
    out[name] = raw
    i = next
  }
  guard i == end else { raise InvalidZip }
  out
}

///|
fn pack(files : Map[String, String]) -> Bytes raise XlsxError {
  let data = @buffer.Buffer()
  let dir = @buffer.Buffer()
  let mut total = 0
  for name, text in files {
    let raw = @utf8.encode(text[:])
    let n = raw.length()
    guard n <= PartLimit && n <= TotalLimit - total else { raise TooLarge }
    total += n
    let packed = match @compress.Deflate.compress(raw[:], max_output=n.max(1)) {
      Ok(v) if v.length() < n && (n + 249) / 250 <= v.length() => v
      _ => raw
    }
    let crc = checksum(raw)
    let pos = data.length()
    for (out, central) in [(data, false), (dir, true)] {
      out.write_int_le(if central { 0x02014b50 } else { 0x04034b50 })
      if central {
        out.write_uint16_le(20)
      }
      out.write_uint16_le(20)
      out.write_uint16_le(0)
      out.write_uint16_le(if packed.length() == n { 0 } else { 8 })
      out.write_int_le(0x210000)
      out.write_uint_le(crc)
      out.write_int_le(packed.length())
      out.write_int_le(n)
      out.write_uint16_le(name.length().to_uint16())
      out.write_uint16_le(0)
      if central {
        out.write_uint16_le(0)
        out.write_int_le(0)
        out.write_int_le(0)
        out.write_int_le(pos)
      }
      out.write_string_utf8(name[:])
    }
    data.write_bytesview(packed[:])
  }
  let at = data.length()
  data.write_bytesview(dir.to_bytes()[:])
  data.write_int_le(0x06054b50)
  data.write_int_le(0)
  for _ in 0..<2 {
    data.write_uint16_le(files.length().to_uint16())
  }
  data.write_int_le(dir.length())
  data.write_int_le(at)
  data.write_uint16_le(0)
  guard data.length() <= TotalLimit else { raise TooLarge }
  data.to_bytes()
}
