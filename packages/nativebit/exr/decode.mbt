///|
#derive(Eq, @debug.Debug)
pub(all) suberror Failure {
  Corrupt
  Unsupported(String)
  Limit
  Cancelled
  Closed
}

///|
priv struct Reader {
  b : BytesView
  mut at : Int32
}

///|
fn Reader::take(r : Reader, n : Int32) -> BytesView raise Failure {
  guard n >= 0 && n <= r.b.length() - r.at else { raise Corrupt }
  r.at += n
  r.b[r.at - n:r.at]
}

///|
fn Reader::int(r : Reader) -> Int32 raise Failure {
  let a = r.take(4)
  a[0].to_int() |
  (a[1].to_int() << 8) |
  (a[2].to_int() << 16) |
  (a[3].to_int() << 24)
}

///|
fn Reader::name(r : Reader) -> String raise Failure {
  let start = r.at
  for i in 0..<256 {
    if r.take(1)[0] == 0 {
      return @ascii.decode_lossy(r.b[start:start + i])
    }
  }
  raise Corrupt
}

///|
priv struct Channel {
  offset : Int32
  size : Int32
}

///|
priv struct Layout {
  channels : Array[Channel]
  rgba : Array[Channel?]
  words : Int32
  codec : Int32
  tw : Int32
  th : Int32
  cols : Int32
  tiled : Bool
}

///|
pub struct Image {
  width : Int32
  height : Int32
  x : Int32
  y : Int32
  chromaticities : FixedArray[Float]?
  priv layout : Layout
  priv blocks : FixedArray[Block?]
}

///|
priv struct Block {
  w : Int32
  h : Int32
  planar : Bool
  pages : Array[FixedArray[UInt16]]
}

///|
fn Block::get(b : Block, i : Int32) -> Int32 {
  b.pages[i >> 14][i & 16383].to_int()
}

///|
fn Block::put(b : Block, i : Int32, v : Int32) -> Unit {
  b.pages[i >> 14][i & 16383] = v.to_uint16()
}

///|
fn half(v : Int32) -> Float {
  let s = (v & 32768) << 16
  let a = v & 32767
  if a < 1024 {
    Float::from_int(a) / (if s == 0 { 16777216.0F } else { -16777216.0F })
  } else {
    Float::reinterpret_from_int(
      s | ((a << 13) + ((if a >= 31744 { 224 } else { 112 }) << 23)),
    )
  }
}

///|
/// Data-window coordinates. Values are as stored, before display conversion.
pub fn Image::pixel(
  self : Image,
  x : Int32,
  y : Int32,
) -> (Float, Float, Float, Float)? {
  let i = x - self.x
  let j = y - self.y
  guard i >= 0 && i < self.width && j >= 0 && j < self.height else {
    return None
  }
  let p = self.layout
  guard self.blocks[j / p.th * p.cols + i / p.tw] is Some(b) else {
    return None
  }
  fn sample(index : Int32) -> Float {
    guard p.rgba[index] is Some(c) else { return 1.0F }
    let row = if b.planar {
      c.offset * b.h + j % p.th * c.size
    } else {
      j % p.th * p.words + c.offset
    }
    let k = row * b.w + i % p.tw * c.size
    if c.size == 1 {
      half(b.get(k))
    } else {
      Float::reinterpret_from_int(b.get(k) | (b.get(k + 1) << 16))
    }
  }
  Some((sample(0), sample(1), sample(2), sample(3)))
}

///|
priv struct Job {
  file : Bytes
  image : Image
  table : Int32
  payload : Int32
  spans : @sorted_map.SortedMap[Int32, Int32]
  mut index : Int32
  mut work : (() -> Bool raise Failure)?
}

///|
struct Decoder {
  mut job : Job?
  mut cancelled : Bool
}

///|
fn levels(n : Int32, tile : Int32, mode : Int32) -> Array[Int32] {
  let mut k = n
  let sizes = [(k - 1) / tile + 1]
  while k > 1 && (mode & 3) != 0 {
    k = (k + (mode >> 4)) / 2
    sizes.push((k - 1) / tile + 1)
  }
  sizes
}

///|
/// Read a bounded header. Chunk offsets and compressed data are checked lazily.
pub fn Decoder::new(file : Bytes) -> Decoder raise Failure {
  let r = { b: file[:], at: 0, }
  guard r.int() == 20000630 else { raise Corrupt }
  let flags = r.int()
  if (flags & 0x1000) != 0 {
    raise Unsupported("multipart")
  }
  if (flags & 0x800) != 0 {
    raise Unsupported("deep")
  }
  guard (flags & 0xfffff9ff) == 2 else { raise Unsupported("version") }
  let tiled = (flags & 512) != 0
  let attrs : Map[String, (String, BytesView)] = Map([])
  while true {
    let key = r.name()
    if key == "" {
      break
    }
    guard !attrs.contains(key) else { raise Corrupt }
    let kind = r.name()
    let value = r.take(r.int())
    guard r.at <= 1048576 && attrs.length() < 256 else { raise Limit }
    attrs[key] = (kind, value)
  }
  fn attr(key : String, kind : String, len : Int32) -> Reader raise Failure {
    guard attrs.get(key) is Some((ty, b)) &&
      ty == kind &&
      (len < 0 || b.length() == len) else {
      raise Corrupt
    }
    { b, at: 0, }
  }
  let dw = attr("dataWindow", "box2i", 16)
  let x = dw.int()
  let y = dw.int()
  let w = dw.int().to_int64() - x.to_int64() + 1
  let h = dw.int().to_int64() - y.to_int64() + 1
  guard w > 0 && h > 0 else { raise Corrupt }
  guard w <= 16777216 && h <= 16777216 && w * h <= 16777216 else { raise Limit }
  let width = w.to_int()
  let height = h.to_int()
  let chromaticities = if attrs.contains("chromaticities") {
    let c = attr("chromaticities", "chromaticities", 32)
    Some(FixedArray::makei(8, _ => Float::reinterpret_from_int(c.int())))
  } else {
    None
  }
  let codec = attr("compression", "compression", 1).b[0].to_int()
  if codec > 4 {
    let names = ["PXR24", "B44", "B44A", "DWAA", "DWAB", "HTJ2K256", "HTJ2K32"]
    raise Unsupported(names.get(codec - 5).unwrap_or("compression \{codec}"))
  }
  let cl = attr("channels", "chlist", -1)
  let channels = []
  let mut words = 0
  let by_name : Map[String, Channel] = Map([])
  while true {
    let name = cl.name()
    if name == "" {
      break
    }
    guard ["R", "G", "B", "A", "Y"].contains(name) else {
      raise Unsupported("channel \{name}")
    }
    guard !by_name.contains(name) else { raise Corrupt }
    let size = cl.int()
    guard size == 1 || size == 2 else { raise Unsupported("sample type") }
    ignore(cl.take(4))
    guard cl.int() == 1 && cl.int() == 1 else {
      raise Unsupported("subsampling")
    }
    let ch = { offset: words, size, }
    channels.push(ch)
    by_name[name] = ch
    words += size
  }
  guard cl.at == cl.b.length() else { raise Corrupt }
  let rgb = ["R", "G", "B"]
  let rgba = if by_name.contains("Y") {
    ["Y", "Y", "Y", "A"]
  } else {
    ["R", "G", "B", "A"]
  }
  guard rgb.every(n => by_name.contains(n) != by_name.contains("Y")) else {
    raise Unsupported("channels")
  }
  let (tw, th, mode) = if tiled {
    let t = attr("tiles", "tiledesc", 9)
    (t.int(), t.int(), t.b[8].to_int())
  } else {
    (width, if codec == 4 { 32 } else if codec == 3 { 16 } else { 1 }, 0)
  }
  guard tw > 0 && th > 0 && (mode & 0xec) == 0 && (mode & 3) != 3 else {
    raise Corrupt
  }
  let xs = levels(width, tw, mode)
  let ys = levels(height, th, mode)
  let cols = xs[0]
  let count = cols * ys[0]
  guard count <= 262144 && tw.min(width) * th.min(height) * words <= 33554432 else {
    raise Limit
  }
  let mut total = 0
  if (mode & 3) == 1 {
    for i in 0..<xs.length().max(ys.length()) {
      total += xs.get(i).unwrap_or(1) * ys.get(i).unwrap_or(1)
    }
  } else {
    for a in xs {
      for b in ys {
        total += a * b
      }
    }
  }
  guard total <= 1048576 else { raise Limit }
  let table = r.at
  ignore(r.take(total * 8))
  let layout = {
    channels,
    rgba: rgba.map(n => by_name.get(n)),
    words,
    codec,
    tw,
    th,
    cols,
    tiled,
  }
  let image = {
    width,
    height,
    x,
    y,
    chromaticities,
    layout,
    blocks: FixedArray::make(count, None),
  }
  {
    job: Some({
      file,
      image,
      table,
      spans: @sorted_map.SortedMap([]),
      payload: r.at,
      index: 0,
      work: None,
    }),
    cancelled: false,
  }
}

///|
fn unpack(
  src : BytesView,
  codec : Int32,
  b : Block,
  n : Int32,
) -> () -> Bool raise Failure {
  let zip = if codec >= 2 {
    Some(@compress.Zlib.decoder(max_output=n))
  } else {
    None
  }
  let mut i = 0
  let mut j = 0
  let mut last = 0
  fn emit(x : Byte) {
    if codec == 0 {
      if (j & 1) == 0 {
        b.put(j / 2, x.to_int())
      } else {
        b.put(j / 2, b.get(j / 2) | (x.to_int() << 8))
      }
    } else {
      last = (last + x.to_int() + (if j == 0 { 0 } else { 128 })) & 255
      if j < n / 2 {
        b.put(j, last)
      } else {
        b.put(j - n / 2, b.get(j - n / 2) | (last << 8))
      }
    }
    j += 1
  }
  fn consume(bytes : Bytes) {
    for x in bytes {
      emit(x)
    }
  }
  fn() raise Failure {
    let stop = j + 16384
    let limit = i + 8192
    while i < src.length() && j < stop && i < limit {
      if zip is Some(s) {
        let end = (i + 64).min(src.length())
        guard s.push(src[i:end], consume, finish=end == src.length()) is Ok(_) else {
          raise Corrupt
        }
        i = end
      } else if codec == 1 {
        let h = src[i].to_int()
        i += 1
        let len = if h < 128 { h + 1 } else { 256 - h }
        let bytes = if h < 128 { 1 } else { len }
        guard i + bytes <= src.length() && j + len <= n else { raise Corrupt }
        for k in 0..<len {
          emit(src[i + k % bytes])
        }
        i += bytes
      } else {
        emit(src[i])
        i += 1
      }
    }
    if i < src.length() {
      return false
    }
    guard j == n else { raise Corrupt }
    true
  }
}

///|
fn Job::chunk(j : Job) -> (() -> Bool raise Failure) raise Failure {
  let img = j.image
  let p = img.layout
  let r = { b: j.file[:], at: j.table + j.index * 8, }
  let off = r.int()
  guard r.int() == 0 && off >= j.payload && off < j.file.length() else {
    raise Corrupt
  }
  r.at = off
  let x = j.index % p.cols
  let y = j.index / p.cols
  if p.tiled {
    guard r.int() == x && r.int() == y && r.int() == 0 && r.int() == 0 else {
      raise Corrupt
    }
  } else {
    guard r.int() == img.y + y * p.th else { raise Corrupt }
  }
  let w = p.tw.min(img.width - x * p.tw)
  let h = p.th.min(img.height - y * p.th)
  let n = w * h * p.words
  let src = r.take(r.int())
  if j.spans.last_le(off) is Some((_, end)) && end > off {
    raise Corrupt
  }
  if j.spans.first_ge(off) is Some((start, _)) && start < r.at {
    raise Corrupt
  }
  j.spans[off] = r.at
  guard src.length() <= n * 2 && src.length() > 0 else { raise Corrupt }
  guard src.length().to_int64() * 1024 >= n.to_int64() * 2 else { raise Limit }
  let codec = if src.length() == n * 2 { 0 } else { p.codec }
  let b = { w, h, planar: codec == 4, pages: [], }
  img.blocks[j.index] = Some(b)
  let mut allocated = 0
  let run = if codec == 4 {
    piz(src, b, p, n)
  } else {
    unpack(src, codec, b, n * 2)
  }
  fn() raise Failure {
    if allocated < n {
      let len = (n - allocated).min(16384)
      b.pages.push(FixedArray::make(len, 0))
      allocated += len
      return false
    }
    run()
  }
}

///|
/// One budget unit advances a bounded page of a chunk, including inside tiles.
/// A scheduler can stop earlier between units. Completion and failure close the decoder.
pub fn Decoder::step(
  self : Decoder,
  budget~ : Int32 = 1,
  yield_now~ : () -> Bool = () => false,
) -> Image? raise Failure {
  guard self.job is Some(j) else {
    raise if self.cancelled { Cancelled } else { Closed }
  }
  self.job = None
  for i in 0..<budget {
    if i > 0 && (yield_now() || self.cancelled) {
      break
    }
    if j.work is Some(f) {
      if f() {
        j.work = None
        j.index += 1
        if j.index == j.image.blocks.length() {
          return Some(j.image)
        }
      }
    } else {
      j.work = Some(j.chunk())
    }
  }
  if self.cancelled {
    raise Cancelled
  }
  self.job = Some(j)
  None
}

///|
pub fn Decoder::cancel(self : Decoder) -> Unit {
  self.cancelled = true
  self.job = None
}
