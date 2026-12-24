///|
/// Only an accepted write may become a read. A third slot freezes the
/// outgoing page while the other two alternate, including on interruption.
priv struct PictureFrame {
  frame : UInt32
  page : UInt64
  geometry : Array[Int64]
  write : Int32
  from : Int32
}

///|
priv struct PictureProgram {
  program : UInt32
  mask : Int32
  page : UInt64
  progress : Float
  block : FixedArray[Float]
  base : Int32
  mut shown : PictureFrame?
  mut pending : PictureFrame?
}

///|
/// Attach a compiled picture program. An id of zero drops its history.
pub fn Scene::set_picture_program(
  self : Scene,
  id : StableId,
  program : UInt32,
  mask : Int32,
  page : UInt64,
  progress : Float,
  block : FixedArray[Float],
) -> Bool {
  guard self.is_valid(id) else { return false }
  let pk = pack_stable_id(id)
  let all = self.ensure_groups().pictures
  let old = all.get(pk)
  if program == 0 {
    guard old is Some(_) else { return true }
    all.remove(pk)
  } else {
    guard mask > 0 &&
      mask < 32 &&
      progress >= 0 &&
      progress <= 1 &&
      block.length() >= 4 &&
      block.length() <= 64 &&
      block.length() % 4 == 0 &&
      block.iter().all(v => v.abs() <= 1.0e6) else {
      return false
    }
    let mut base = 2
    if (mask & 12) != 0 {
      if old is Some(o) && o.base != 2 {
        base = o.base
      } else {
        base = 6
        while all.values().any(p => p.base == base) {
          base += 3
        }
        if base > 9 {
          return false
        }
      }
    }
    let p : PictureProgram = {
      program,
      mask,
      page,
      progress,
      block,
      base,
      shown: None,
      pending: None,
    }
    if old is Some(o) && o.program == program && o.base == base {
      p.shown = o.shown
      p.pending = o.pending
    }
    all[pk] = p
  }
  self.mark_slot_paint_dirty(id.idx)
  true
}

///|
fn PictureProgram::append(
  self : PictureProgram,
  s : Scene,
  pk : UInt64,
  box : PixelClip,
  w : Int64,
  h : Int64,
  rows : Array[UInt32],
) -> Unit {
  let geometry = [
    w,
    h,
    box.x0,
    box.y0,
    box.x1,
    box.y1,
    self.block[3].reinterpret_as_uint().to_uint64().reinterpret_as_int64(),
  ]
  if self.pending is Some(f) && f.frame == s.accepted_frame_id() {
    self.shown = self.pending
  }
  let mut prev = 0
  let mut from = 0
  if self.base != 2 &&
    self.shown is Some(f) &&
    f.geometry == geometry &&
    f.frame == s.accepted_frame_id() {
    prev = f.write
    if (self.mask & 8) != 0 {
      from = if self.page != f.page { prev } else { f.from }
    }
  }
  let mut write = self.base
  while write == prev || write == from {
    write += 1
  }
  self.pending = Some({
    frame: s.frame_id(),
    page: self.page,
    geometry,
    write,
    from,
  })
  let flags = self.mask | (prev << 8) | (from << 12) | (write << 16)
  let n = self.block.length()
  rows.append([
    0U,
    7U,
    self.program,
    pk.to_uint(),
    (pk >> 32).to_uint(),
    flags.reinterpret_as_uint(),
    self.progress.reinterpret_as_uint(),
    n.reinterpret_as_uint(),
  ])
  for i in 0..<((n + 5) / 6) {
    rows.push(0)
    rows.push(8)
    for j in 0..<6 {
      let k = 6 * i + j
      rows.push(if k < n { self.block[k].reinterpret_as_uint() } else { 0U })
    }
  }
}

///|
fn PictureProgram::slot_mask(self : PictureProgram) -> Int32 {
  (if self.base == 2 { 4 } else { 7 << self.base }) |
  (if (self.mask & 2) != 0 { 32 } else { 0 })
}

///|
fn valid_picture(word : (Int32) -> UInt32, left : Int32) -> Int32 {
  let n = word(7).reinterpret_as_int()
  let rows = n / 6 + (if n % 6 == 0 { 0 } else { 1 })
  let flags = word(5)
  let a = (flags >> 8) & 15
  let b = (flags >> 12) & 15
  let c = flags >> 16
  let t = Float::reinterpret_from_uint(word(6))
  let ok = (i : UInt32) => {
    i == 0 || (i >= 6 && i < 12 && i != c && i / 3 == c / 3)
  }
  guard n >= 4 &&
    n <= 64 &&
    n % 4 == 0 &&
    rows < left &&
    word(2) > 0 &&
    (word(3) | word(4)) != 0 &&
    t >= 0 &&
    t <= 1 &&
    (flags & 255) > 0 &&
    (flags & 255) < 32 &&
    ok(a) &&
    ok(b) &&
    (c == 2 || (c >= 6 && c < 12)) else {
    return 0
  }
  for r in 1..<=rows {
    guard word(8 * r) == word(0) && word(8 * r + 1) == 8 else { return 0 }
    for k in 0..<6 {
      let x = Float::reinterpret_from_uint(word(8 * r + 2 + k))
      guard x.abs() <= 1.0e6 && ((r - 1) * 6 + k < n || x == 0) else {
        return 0
      }
    }
  }
  rows
}
