///|
priv struct Bits {
  bytes : BytesView
  mut pos : Int32
  end : Int32
}

///|
fn Bits::read(self : Bits, width : Int32) -> Int32 raise Failure {
  guard self.pos + width <= self.end else { raise Corrupt }
  let mut v = 0
  for _ in 0..<width {
    v = (v << 1) |
      ((self.bytes[self.pos >> 3].to_int() >> (7 - (self.pos & 7))) & 1)
    self.pos += 1
  }
  v
}

///|
fn pair(b : Block, k : Int32, d : Int32, small : Bool) -> Unit {
  let lo = b.get(k)
  let hi = b.get(k + d)
  if small {
    let diff = hi << 16 >> 16
    let a = lo + ((diff + 1) >> 1)
    b.put(k, a)
    b.put(k + d, a - diff)
  } else {
    let v = lo - (hi >> 1)
    b.put(k, v + hi - 32768)
    b.put(k + d, v)
  }
}

///|
/// Wavelet bands share the channel's word plane. Each scale undoes columns
/// before rows. An odd final column or row needs just one inverse pair.
fn wave(b : Block, p : Layout, small : Bool) -> () -> Bool {
  let mut scale = 1
  while scale <= b.w.min(b.h) / 2 {
    scale *= 2
  }
  let mut c = 0
  let mut i = 0
  fn() {
    let mut left = 4096
    while scale > 1 {
      let half = scale / 2
      let nx = (b.w + half) / scale
      let ny = (b.h + half) / scale
      let ch = p.channels[c]
      let dx = half * ch.size
      let dy = dx * b.w
      while i < nx * ny {
        let x = i % nx * scale
        let y = i / nx * scale
        let row = x + scale <= b.w
        let col = y + scale <= b.h
        for t in 0..<ch.size {
          let k = ch.offset * b.w * b.h + (y * b.w + x) * ch.size + t
          if col {
            pair(b, k, dy, small)
            if row {
              pair(b, k + dx, dy, small)
            }
          }
          if row {
            pair(b, k, dx, small)
            if col {
              pair(b, k + dy, dx, small)
            }
          }
        }
        i += 1
        left -= 1
        if left == 0 {
          return false
        }
      }
      i = 0
      c += 1
      if c == p.channels.length() {
        c = 0
        scale = half
      }
    }
    true
  }
}

///|
fn piz(
  src : BytesView,
  b : Block,
  layout : Layout,
  n : Int32,
) -> (() -> Bool raise Failure) raise Failure {
  let r = { b: src, at: 0, }
  let span = r.int()
  let start = span & 65535
  let end = span >> 16
  guard start <= 8191 && end >= 0 && end <= 8191 else { raise Corrupt }
  let map = r.take((end - start + 1).max(0))
  let len = r.int()
  guard len == src.length() - r.at else { raise Corrupt }
  let first = r.int()
  let repeat = r.int()
  let size = r.int()
  let count = r.int()
  guard r.int() == 0 &&
    first >= 0 &&
    first < repeat &&
    repeat <= 65536 &&
    size > 0 &&
    size <= 50000 &&
    count > 0 &&
    (count + 7) / 8 == len - 20 - size else {
    raise Corrupt
  }
  let table = { bytes: r.take(size), pos: 0, end: size * 8, }
  let bits = { bytes: src[r.at:], pos: 0, end: count, }
  let codes : Array[Array[Int32]] = Array::makei(59, _ => [])
  let base = FixedArray::make(59, 0L)
  let lut = [0]
  let mut sym = first
  let mut i = 0
  let mut restore : (() -> Bool)? = None
  let mut mapped = 0
  fn() raise Failure {
    if sym <= repeat {
      for _ in 0..<8192 {
        let width = table.read(6)
        if width >= 59 {
          sym += if width == 63 { table.read(8) + 6 } else { width - 57 }
        } else {
          if width != 0 {
            codes[width].push(sym)
          }
          sym += 1
        }
        if sym > repeat {
          break
        }
      }
      if sym <= repeat {
        return false
      }
      guard sym == repeat + 1 && table.end - table.pos < 8 else {
        raise Corrupt
      }
      // EXR assigns the longest codes first.
      let mut next = 0L
      for z in 0..<58 {
        let k = 58 - z
        base[k] = next
        next += codes[k].length().to_int64()
        guard (next & 1L) == 0 else { raise Corrupt }
        next = next >> 1
      }
      guard next == 1 else { raise Corrupt }
      for v in 0..<(map.length() * 8) {
        if ((map[v / 8].to_int() >> (v % 8)) & 1) != 0 && start * 8 + v > 0 {
          lut.push(start * 8 + v)
        }
      }
      return false
    }
    if i < n {
      let stop = i + 4096
      while i < n && i < stop {
        let mut code = 0L
        let mut value = -1
        for k in 1..<=58 {
          code = (code << 1) | bits.read(1).to_int64()
          let index = code - base[k]
          if index >= 0 && index < codes[k].length().to_int64() {
            value = codes[k][index.to_int()]
            break
          }
        }
        guard value >= 0 else { raise Corrupt }
        if value == repeat {
          let times = bits.read(8)
          guard i > 0 && times > 0 && i + times <= n else { raise Corrupt }
          let x = b.get(i - 1)
          for _ in 0..<times {
            b.put(i, x)
            i += 1
          }
        } else {
          b.put(i, value)
          i += 1
        }
      }
      if i == n {
        guard bits.pos == bits.end else { raise Corrupt }
        restore = Some(wave(b, layout, lut.length() <= 16384))
      }
      return false
    }
    if restore is Some(f) {
      if !f() {
        return false
      }
      restore = None
    }
    let stop = (mapped + 16384).min(n)
    for k in mapped..<stop {
      let v = b.get(k)
      guard v < lut.length() else { raise Corrupt }
      b.put(k, lut[v])
    }
    mapped = stop
    mapped == n
  }
}
