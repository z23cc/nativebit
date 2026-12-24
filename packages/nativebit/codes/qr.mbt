///|
/// Something that cannot be encoded as asked. The text says why.
pub suberror CodeError {
  /// More data than the largest code of the kind holds.
  TooLong(String)
  /// A character the code cannot represent.
  BadChar(String)
}

///|
/// How much damage a QR code survives: L about 7 %, M about 15 %,
/// Q about 25 %, H about 30 % of the codewords.
#derive(Eq, Debug)
pub(all) enum EcLevel {
  L
  M
  Q
  H
}

///|
fn EcLevel::index(self : EcLevel) -> Int32 {
  match self {
    L => 0
    M => 1
    Q => 2
    H => 3
  }
}

///|
/// Error correction codewords per block, by level then version 1 to 40.
let ecc_per_block : FixedArray[FixedArray[Int32]] = [
  [
    7, 10, 15, 20, 26, 18, 20, 24, 30, 18, 20, 24, 26, 30, 22, 24, 28, 30, 28, 28,
    28, 28, 30, 30, 26, 28, 30, 30, 30, 30, 30, 30, 30, 30, 30, 30, 30, 30, 30, 30,
  ],
  [
    10, 16, 26, 18, 24, 16, 18, 22, 22, 26, 30, 22, 22, 24, 24, 28, 28, 26, 26, 26,
    26, 28, 28, 28, 28, 28, 28, 28, 28, 28, 28, 28, 28, 28, 28, 28, 28, 28, 28, 28,
  ],
  [
    13, 22, 18, 26, 18, 24, 18, 22, 20, 24, 28, 26, 24, 20, 30, 24, 28, 28, 26, 30,
    28, 30, 30, 30, 30, 28, 30, 30, 30, 30, 30, 30, 30, 30, 30, 30, 30, 30, 30, 30,
  ],
  [
    17, 28, 22, 16, 22, 28, 26, 26, 24, 28, 24, 28, 22, 24, 24, 30, 28, 28, 26, 28,
    30, 24, 30, 30, 30, 30, 30, 30, 30, 30, 30, 30, 30, 30, 30, 30, 30, 30, 30, 30,
  ],
]

///|
/// Error correction blocks per code, by level then version 1 to 40.
let num_blocks : FixedArray[FixedArray[Int32]] = [
  [
    1, 1, 1, 1, 1, 2, 2, 2, 2, 4, 4, 4, 4, 4, 6, 6, 6, 6, 7, 8, 8, 9, 9, 10, 12,
    12, 12, 13, 14, 15, 16, 17, 18, 19, 19, 20, 21, 22, 24, 25,
  ],
  [
    1, 1, 1, 2, 2, 4, 4, 4, 5, 5, 5, 8, 9, 9, 10, 10, 11, 13, 14, 16, 17, 17, 18,
    20, 21, 23, 25, 26, 28, 29, 31, 33, 35, 37, 38, 40, 43, 45, 47, 49,
  ],
  [
    1, 1, 2, 2, 4, 4, 6, 6, 8, 8, 8, 10, 12, 16, 12, 17, 16, 18, 21, 20, 23, 23,
    25, 27, 29, 34, 34, 35, 38, 40, 43, 45, 48, 51, 53, 56, 59, 62, 65, 68,
  ],
  [
    1, 1, 2, 4, 4, 4, 5, 6, 8, 8, 11, 11, 16, 16, 18, 16, 19, 21, 25, 25, 25, 34,
    30, 32, 35, 37, 40, 42, 45, 48, 51, 54, 57, 60, 63, 66, 70, 74, 77, 81,
  ],
]

///|
/// A finished QR code. `dark` is true for a dark module; the quiet zone
/// is not part of the code, draw four modules of background around it.
#derive(Eq)
pub struct QrCode {
  version : Int32
  level : EcLevel
  size : Int32
  modules : FixedArray[Bool]
}

///|
pub fn QrCode::version(self : QrCode) -> Int32 {
  self.version
}

///|
pub fn QrCode::level(self : QrCode) -> EcLevel {
  self.level
}

///|
/// Modules along one side, without the quiet zone.
pub fn QrCode::size(self : QrCode) -> Int32 {
  self.size
}

///|
pub fn QrCode::dark(self : QrCode, x : Int32, y : Int32) -> Bool {
  self.modules[y * self.size + x]
}

///|
/// Character count bits by mode (numeric, alphanumeric, byte) for the
/// version group of `version`: 1 to 9, 10 to 26, 27 to 40.
fn count_bits(version : Int32, mode : Int32) -> Int32 {
  let table : FixedArray[FixedArray[Int32]] = [
    [10, 9, 8],
    [12, 11, 16],
    [14, 13, 16],
  ]
  let group = if version < 10 { 0 } else if version < 27 { 1 } else { 2 }
  table[group][mode]
}

///|
/// Bits of data a segment of `len` characters carries in `mode`.
fn segment_data_bits(mode : Int32, len : Int32) -> Int32 {
  match mode {
    0 => len / 3 * 10 + [0, 4, 7][len % 3]
    1 => len / 2 * 11 + len % 2 * 6
    _ => len * 8
  }
}

///|
/// The 45 characters of the alphanumeric mode, in value order.
let alnum_chars : String = "0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZ $%*+-./:"

///|
fn alnum_value(c : Char) -> Int32 {
  let mut i = 0
  for ch in alnum_chars {
    if ch == c {
      return i
    }
    i += 1
  }
  -1
}

///|
/// UTF-8 bytes of one character.
fn utf8_bytes(c : Char) -> FixedArray[Byte] {
  let v = c.to_int()
  if v < 0x80 {
    [v.to_byte()]
  } else if v < 0x800 {
    [(0xC0 | (v >> 6)).to_byte(), (0x80 | (v & 0x3F)).to_byte()]
  } else if v < 0x10000 {
    [
      (0xE0 | (v >> 12)).to_byte(),
      (0x80 | ((v >> 6) & 0x3F)).to_byte(),
      (0x80 | (v & 0x3F)).to_byte(),
    ]
  } else {
    [
      (0xF0 | (v >> 18)).to_byte(),
      (0x80 | ((v >> 12) & 0x3F)).to_byte(),
      (0x80 | ((v >> 6) & 0x3F)).to_byte(),
      (0x80 | (v & 0x3F)).to_byte(),
    ]
  }
}

///|
/// One part of the input in one mode: characters `start` to `end`
/// (excluded) of the text, and the bits it takes at this version.
priv struct Segment {
  mode : Int32
  start : Int32
  len : Int32
}

///|
/// The shortest split of `chars` into numeric, alphanumeric and byte
/// segments at `version`, by dynamic programming over every split.
fn optimize_segments(
  chars : Array[Char],
  byte_len : Array[Int32],
  version : Int32,
) -> Array[Segment] {
  let n = chars.length()
  // cost[i] is the fewest bits for the first i characters; prev[i] the
  // segment (mode, start) that ends at i with that cost.
  let cost : Array[Int32] = Array::make(n + 1, 0x3FFFFFFF)
  let prev : Array[(Int32, Int32)] = Array::make(n + 1, (2, 0))
  cost[0] = 0
  // Prefix counts: bytes, and characters each mode cannot take.
  let prefix : Array[Int32] = Array::make(n + 1, 0)
  let bad_num : Array[Int32] = Array::make(n + 1, 0)
  let bad_aln : Array[Int32] = Array::make(n + 1, 0)
  // first_ok_*[end]: the first start whose segment to `end` is all in
  // the mode.
  let first_ok_num : Array[Int32] = Array::make(n + 1, 0)
  let first_ok_aln : Array[Int32] = Array::make(n + 1, 0)
  for i in 0..<n {
    prefix[i + 1] = prefix[i] + byte_len[i]
    bad_num[i + 1] = bad_num[i] +
      (if chars[i] < '0' || chars[i] > '9' { 1 } else { 0 })
    bad_aln[i + 1] = bad_aln[i] +
      (if alnum_value(chars[i]) < 0 { 1 } else { 0 })
    first_ok_num[i + 1] = if chars[i] < '0' || chars[i] > '9' {
      i + 1
    } else {
      first_ok_num[i]
    }
    first_ok_aln[i + 1] = if alnum_value(chars[i]) < 0 {
      i + 1
    } else {
      first_ok_aln[i]
    }
  }
  // One walk over the text. For each mode and each residue of the
  // segment length (mod 3, mod 2, or bytes), a queue holds the best
  // start seen: the cheapest cost[start] less what its data would have
  // cost up to there, so a segment's price is one lookup per mode.
  let limit : FixedArray[Int32] = [
    (1 << count_bits(version, 0)) - 1,
    (1 << count_bits(version, 1)) - 1,
    (1 << count_bits(version, 2)) - 1,
  ]
  let header : FixedArray[Int32] = [
    4 + count_bits(version, 0),
    4 + count_bits(version, 1),
    4 + count_bits(version, 2),
  ]
  let value = (j : Int32, mode : Int32) => {
    match mode {
      0 => cost[j] - 10 * (j / 3)
      1 => cost[j] - 11 * (j / 2)
      _ => cost[j] - 8 * prefix[j]
    }
  }
  // queues[mode][residue of start], and where each queue now begins.
  let queues : Array[Array[Array[Int32]]] = [
    [[], [], []],
    [[], [], []],
    [[], [], []],
  ]
  let heads : Array[Array[Int32]] = [[0, 0, 0], [0, 0, 0], [0, 0, 0]]
  let push_start = (j : Int32) => {
    for mode in 0..<3 {
      let res = if mode == 0 { j % 3 } else if mode == 1 { j % 2 } else { 0 }
      let q = queues[mode][res]
      let v = value(j, mode)
      while q.length() > heads[mode][res] && value(q[q.length() - 1], mode) >= v {
        q.pop() |> ignore
      }
      q.push(j)
    }
  }
  // The first start whose segment to `end` stays in this mode and
  // under its count field. The byte window only moves forward.
  let byte_lo = Ref(0)
  let bound = (end : Int32, mode : Int32) => {
    if mode == 2 {
      while prefix[byte_lo.val] < prefix[end] - limit[2] {
        byte_lo.val += 1
      }
      byte_lo.val
    } else if mode == 0 {
      first_ok_num[end].max(end - limit[0])
    } else {
      first_ok_aln[end].max(end - limit[1])
    }
  }
  for end in 1..<=n {
    push_start(end - 1)
    for mode in 0..<3 {
      let lo = bound(end, mode)
      let residues = if mode == 0 { 3 } else if mode == 1 { 2 } else { 1 }
      for res in 0..<residues {
        let q = queues[mode][res]
        while heads[mode][res] < q.length() && q[heads[mode][res]] < lo {
          heads[mode][res] += 1
        }
        guard heads[mode][res] < q.length() else { continue }
        let start = q[heads[mode][res]]
        let count = if mode == 2 {
          prefix[end] - prefix[start]
        } else {
          end - start
        }
        let total = cost[start] + header[mode] + segment_data_bits(mode, count)
        if total < cost[end] {
          cost[end] = total
          prev[end] = (mode, start)
        }
      }
    }
  }
  let out : Array[Segment] = []
  let mut end = n
  while end > 0 {
    let (mode, start) = prev[end]
    out.push({ mode, start, len: end - start, })
    end = start
  }
  out.rev()
}

///|
/// Modules that are not data in a code of `version`.
fn raw_data_modules(version : Int32) -> Int32 {
  let mut result = (16 * version + 128) * version + 64
  if version >= 2 {
    let align = version / 7 + 2
    result -= (25 * align - 10) * align - 55
    if version >= 7 {
      result -= 36
    }
  }
  result
}

///|
/// Data codewords a code of `version` at `level` holds.
fn data_codewords(version : Int32, level : EcLevel) -> Int32 {
  raw_data_modules(version) / 8 -
  ecc_per_block[level.index()][version - 1] *
  num_blocks[level.index()][version - 1]
}

///|
/// Writes `value` as `len` bits, most significant first.
fn push_bits(bits : Array[Bool], value : Int32, len : Int32) -> Unit {
  for i in 0..<len {
    bits.push(((value >> (len - i - 1)) & 1) != 0)
  }
}

///|
/// The data bit string of the segments, padded to `capacity` codewords.
fn data_bits(
  chars : Array[Char],
  byte_len : Array[Int32],
  flat : FixedArray[Byte],
  offsets : Array[Int32],
  segments : Array[Segment],
  version : Int32,
  capacity : Int32,
) -> FixedArray[Byte] {
  let bits : Array[Bool] = []
  let mode_bits : FixedArray[Int32] = [1, 2, 4]
  for seg in segments {
    push_bits(bits, mode_bits[seg.mode], 4)
    let count = if seg.mode == 2 {
      let mut n = 0
      for i in seg.start..<(seg.start + seg.len) {
        n += byte_len[i]
      }
      n
    } else {
      seg.len
    }
    push_bits(bits, count, count_bits(version, seg.mode))
    let end = seg.start + seg.len
    if seg.mode == 0 {
      let mut i = seg.start
      while i < end {
        let take = (end - i).min(3)
        let mut v = 0
        for j in 0..<take {
          v = v * 10 + (chars[i + j].to_int() - 48)
        }
        push_bits(bits, v, [0, 4, 7, 10][take])
        i += take
      }
    } else if seg.mode == 1 {
      let mut i = seg.start
      while i < end {
        if end - i >= 2 {
          push_bits(
            bits,
            alnum_value(chars[i]) * 45 + alnum_value(chars[i + 1]),
            11,
          )
          i += 2
        } else {
          push_bits(bits, alnum_value(chars[i]), 6)
          i += 1
        }
      }
    } else {
      for k in offsets[seg.start]..<offsets[end] {
        push_bits(bits, flat[k].to_int(), 8)
      }
    }
  }
  let cap_bits = capacity * 8
  let term = (cap_bits - bits.length()).min(4)
  for _ in 0..<term {
    bits.push(false)
  }
  while bits.length() % 8 != 0 {
    bits.push(false)
  }
  let out : Array[Byte] = []
  let mut i = 0
  while i < bits.length() {
    let mut v = 0
    for j in 0..<8 {
      v = (v << 1) | (if bits[i + j] { 1 } else { 0 })
    }
    out.push(v.to_byte())
    i += 8
  }
  let pads : FixedArray[Int32] = [0xEC, 0x11]
  let mut p = 0
  while out.length() < capacity {
    out.push(pads[p % 2].to_byte())
    p += 1
  }
  FixedArray::from_array(out)
}

///|
/// Galois field tables for the primitive polynomial x^8 + x^4 + x^3 + x^2 + 1.
fn gf_tables() -> (FixedArray[Int32], FixedArray[Int32]) {
  let exp : Array[Int32] = Array::make(512, 0)
  let log : Array[Int32] = Array::make(256, 0)
  let mut x = 1
  for i in 0..<255 {
    exp[i] = x
    log[x] = i
    x = x << 1
    if (x & 0x100) != 0 {
      x = x ^ 0x11D
    }
  }
  for i in 255..<512 {
    exp[i] = exp[i - 255]
  }
  (FixedArray::from_array(exp), FixedArray::from_array(log))
}

///|
fn gf_mul(
  exp : FixedArray[Int32],
  log : FixedArray[Int32],
  a : Int32,
  b : Int32,
) -> Int32 {
  if a == 0 || b == 0 {
    0
  } else {
    exp[log[a] + log[b]]
  }
}

///|
/// The Reed-Solomon divisor of degree `degree`, without its leading 1.
fn rs_divisor(
  exp : FixedArray[Int32],
  log : FixedArray[Int32],
  degree : Int32,
) -> Array[Int32] {
  let result : Array[Int32] = Array::make(degree, 0)
  result[degree - 1] = 1
  let mut root = 1
  for _ in 0..<degree {
    for j in 0..<degree {
      result[j] = gf_mul(exp, log, result[j], root)
      if j + 1 < degree {
        result[j] = result[j] ^ result[j + 1]
      }
    }
    root = gf_mul(exp, log, root, 2)
  }
  result
}

///|
/// Error correction codewords of one data block.
fn rs_encode(
  exp : FixedArray[Int32],
  log : FixedArray[Int32],
  data : Array[Byte],
  divisor : Array[Int32],
) -> Array[Byte] {
  let degree = divisor.length()
  let rem : Array[Int32] = Array::make(degree, 0)
  for b in data {
    let factor = b.to_int() ^ rem[0]
    for i in 0..<(degree - 1) {
      rem[i] = rem[i + 1]
    }
    rem[degree - 1] = 0
    for i in 0..<degree {
      rem[i] = rem[i] ^ gf_mul(exp, log, divisor[i], factor)
    }
  }
  rem.map(x => x.to_byte())
}

///|
/// Data and correction codewords of all blocks, interleaved.
fn add_ecc(
  data : FixedArray[Byte],
  version : Int32,
  level : EcLevel,
) -> FixedArray[Byte] {
  let li = level.index()
  let ecc_len = ecc_per_block[li][version - 1]
  let blocks = num_blocks[li][version - 1]
  let total = raw_data_modules(version) / 8
  let short_len = total / blocks
  let long_count = total % blocks
  let (exp, log) = gf_tables()
  let divisor = rs_divisor(exp, log, ecc_len)
  let data_blocks : Array[Array[Byte]] = []
  let ecc_blocks : Array[Array[Byte]] = []
  let mut offset = 0
  for i in 0..<blocks {
    let data_len = short_len -
      ecc_len +
      (if i >= blocks - long_count { 1 } else { 0 })
    let block : Array[Byte] = []
    for j in 0..<data_len {
      block.push(data[offset + j])
    }
    offset += data_len
    data_blocks.push(block)
    ecc_blocks.push(rs_encode(exp, log, block, divisor))
  }
  let out : Array[Byte] = []
  let max_data = short_len - ecc_len + 1
  for j in 0..<max_data {
    for i in 0..<blocks {
      if j < data_blocks[i].length() {
        out.push(data_blocks[i][j])
      }
    }
  }
  for j in 0..<ecc_len {
    for i in 0..<blocks {
      out.push(ecc_blocks[i][j])
    }
  }
  FixedArray::from_array(out)
}

///|
/// Centres of the alignment patterns of `version`.
fn alignment_positions(version : Int32, size : Int32) -> Array[Int32] {
  if version == 1 {
    return []
  }
  let num = version / 7 + 2
  let step = if version == 32 {
    26
  } else {
    (version * 4 + num * 2 + 1) / (num * 2 - 2) * 2
  }
  let out : Array[Int32] = [size - 7]
  while out.length() < num - 1 {
    out.insert(0, out[0] - step)
  }
  out.insert(0, 6)
  out
}

///|
/// The 18 bits beside a code of version 7 or more.
fn version_bits(version : Int32) -> Int32 {
  // BCH(18,6): the remainder of version << 12 divided by 0x1F25.
  let mut rem = version << 12
  for step in 0..<6 {
    let i = 17 - step
    if ((rem >> i) & 1) != 0 {
      rem = rem ^ (0x1F25 << (i - 12))
    }
  }
  (version << 12) | (rem & 0xFFF)
}

///|
/// The 15 format bits for a level and mask.
fn format_bits(level : EcLevel, mask : Int32) -> Int32 {
  let level_bits = match level {
    L => 1
    M => 0
    Q => 3
    H => 2
  }
  let data = (level_bits << 3) | mask
  let mut rem = data
  for _ in 0..<10 {
    rem = (rem << 1) ^ (((rem >> 9) & 1) * 0x537)
  }
  ((data << 10) | (rem & 0x3FF)) ^ 0x5412
}

///|
/// A code under construction: modules plus which are already taken by
/// the function patterns.
priv struct QrBuilder {
  size : Int32
  modules : Array[Bool]
  used : Array[Bool]
}

///|
fn QrBuilder::set(self : QrBuilder, x : Int32, y : Int32, dark : Bool) -> Unit {
  if 0 <= x && x < self.size && 0 <= y && y < self.size {
    self.modules[y * self.size + x] = dark
    self.used[y * self.size + x] = true
  }
}

///|
fn draw_function_patterns(
  b : QrBuilder,
  version : Int32,
  level : EcLevel,
) -> Unit {
  let size = b.size
  // Timing.
  for i in 0..<size {
    b.set(6, i, i % 2 == 0)
    b.set(i, 6, i % 2 == 0)
  }
  // Finders with separators.
  let finder = (dx : Int32, dy : Int32) => {
    for yy in -4..<=4 {
      for xx in -4..<=4 {
        let ring = xx.abs().max(yy.abs())
        b.set(dx + xx, dy + yy, ring != 2 && ring != 4)
      }
    }
  }
  finder(3, 3)
  finder(size - 4, 3)
  finder(3, size - 4)
  // Alignments.
  let pos = alignment_positions(version, size)
  for cy in pos {
    for cx in pos {
      let skip = (cx == 6 && cy == 6) ||
        (cx == 6 && cy == size - 7) ||
        (cx == size - 7 && cy == 6)
      if !skip {
        for dy in -2..<=2 {
          for dx in -2..<=2 {
            b.set(cx + dx, cy + dy, dx.abs().max(dy.abs()) != 1)
          }
        }
      }
    }
  }
  // Format bits, mask 0 for now; drawn again for the chosen mask.
  draw_format(b, level, 0)
  // Version bits.
  if version >= 7 {
    let bits = version_bits(version)
    for i in 0..<18 {
      let dark = ((bits >> i) & 1) != 0
      b.set(size - 11 + i % 3, i / 3, dark)
      b.set(i / 3, size - 11 + i % 3, dark)
    }
  }
}

///|
fn draw_format(b : QrBuilder, level : EcLevel, mask : Int32) -> Unit {
  let bits = format_bits(level, mask)
  let size = b.size
  let bit = (i : Int32) => ((bits >> i) & 1) != 0
  for i in 0..<=5 {
    b.set(8, i, bit(i))
  }
  b.set(8, 7, bit(6))
  b.set(8, 8, bit(7))
  b.set(7, 8, bit(8))
  for i in 9..<15 {
    b.set(14 - i, 8, bit(i))
  }
  for i in 0..<8 {
    b.set(size - 1 - i, 8, bit(i))
  }
  for i in 8..<15 {
    b.set(8, size - 15 + i, bit(i))
  }
  b.set(8, size - 8, true)
}

///|
fn mask_bit(mask : Int32, x : Int32, y : Int32) -> Bool {
  match mask {
    0 => (x + y) % 2 == 0
    1 => y % 2 == 0
    2 => x % 3 == 0
    3 => (x + y) % 3 == 0
    4 => (x / 3 + y / 2) % 2 == 0
    5 => x * y % 2 + x * y % 3 == 0
    6 => (x * y % 2 + x * y % 3) % 2 == 0
    _ => ((x + y) % 2 + x * y % 3) % 2 == 0
  }
}

///|
/// Penalty of a finished matrix (rules 1 to 4 of the standard).
fn penalty(modules : FixedArray[Bool], size : Int32) -> Int32 {
  let at = (x : Int32, y : Int32) => modules[y * size + x]
  let mut score = 0
  // Rule 1: runs of five or more in rows and columns.
  let runs = (get : (Int32) -> Bool) => {
    let mut s = 0
    let mut run = 1
    for i in 1..<size {
      if get(i) == get(i - 1) {
        run += 1
      } else {
        if run >= 5 {
          s += run - 2
        }
        run = 1
      }
    }
    if run >= 5 {
      s += run - 2
    }
    s
  }
  for y in 0..<size {
    score += runs(x => at(x, y))
  }
  for x in 0..<size {
    score += runs(y => at(x, y))
  }
  // Rule 2: two by two blocks.
  for y in 0..<(size - 1) {
    for x in 0..<(size - 1) {
      if at(x, y) == at(x + 1, y) &&
        at(x, y) == at(x, y + 1) &&
        at(x, y) == at(x + 1, y + 1) {
        score += 3
      }
    }
  }
  // Rule 3: finder-like patterns with four light modules before or after.
  let pattern : FixedArray[Bool] = [true, false, true, true, true, false, true]
  let line = (get : (Int32) -> Bool, n : Int32) => {
    let mut s = 0
    for i in 0..<(n - 6) {
      let mut hit = true
      for j in 0..<7 {
        if get(i + j) != pattern[j] {
          hit = false
        }
      }
      if hit {
        let before = i >= 4 &&
          !get(i - 1) &&
          !get(i - 2) &&
          !get(i - 3) &&
          !get(i - 4)
        let after = i + 11 <= n &&
          !get(i + 7) &&
          !get(i + 8) &&
          !get(i + 9) &&
          !get(i + 10)
        if before || after {
          s += 40
        }
      }
    }
    s
  }
  for y in 0..<size {
    score += line(x => at(x, y), size)
  }
  for x in 0..<size {
    score += line(y => at(x, y), size)
  }
  // Rule 4: dark ratio away from half, in steps of five percent.
  let mut dark = 0
  for v in modules {
    if v {
      dark += 1
    }
  }
  let total = size * size
  let k = (((dark * 20 - total * 10).abs() + total - 1) / total - 1).max(0)
  score + k * 10
}

///|
/// Builds the matrix for one version, trying every mask.
fn build_matrix(
  codewords : FixedArray[Byte],
  version : Int32,
  level : EcLevel,
) -> QrCode {
  let size = version * 4 + 17
  let mut best : FixedArray[Bool]? = None
  let mut best_score = 0x3FFFFFFF
  for mask in 0..<8 {
    let b : QrBuilder = {
      size,
      modules: Array::make(size * size, false),
      used: Array::make(size * size, false),
    }
    draw_function_patterns(b, version, level)
    // Data in two-column zigzag from the bottom right.
    let mut bit_idx = 0
    let total_bits = codewords.length() * 8
    let mut upward = true
    let mut right = size - 1
    while right >= 1 {
      if right == 6 {
        right = 5
      }
      for pass in 0..<size {
        let y = if upward { size - 1 - pass } else { pass }
        for dx in 0..<2 {
          let x = right - dx
          if !b.used[y * size + x] {
            let mut dark = false
            if bit_idx < total_bits {
              let byte = codewords[bit_idx >> 3].to_int()
              dark = ((byte >> (7 - (bit_idx & 7))) & 1) != 0
              bit_idx += 1
            }
            if mask_bit(mask, x, y) {
              dark = !dark
            }
            b.modules[y * size + x] = dark
            b.used[y * size + x] = true
          }
        }
      }
      upward = !upward
      right -= 2
    }
    draw_format(b, level, mask)
    let modules = FixedArray::from_array(b.modules)
    let score = penalty(modules, size)
    if score < best_score {
      best_score = score
      best = Some(modules)
    }
  }
  { version, level, size, modules: best.unwrap(), }
}

///|
/// Encodes `text` as the smallest QR code at `level` that holds it, with
/// the shortest mix of numeric, alphanumeric and byte segments.
/// Raises `CodeError` when even version 40 cannot hold the text.
pub fn qr_encode(text : String, level : EcLevel) -> QrCode raise CodeError {
  let chars : Array[Char] = []
  let byte_len : Array[Int32] = []
  let flat : Array[Byte] = []
  let offsets : Array[Int32] = [0]
  for c in text {
    chars.push(c)
    let bs = utf8_bytes(c)
    byte_len.push(bs.length())
    for b in bs {
      flat.push(b)
    }
    offsets.push(flat.length())
  }
  qr_encode_chars(chars, byte_len, FixedArray::from_array(flat), offsets, level)
}

///|
/// Encodes raw `bytes` (one byte segment) as the smallest QR code at
/// `level` that holds them.
pub fn qr_encode_bytes(
  bytes : Bytes,
  level : EcLevel,
) -> QrCode raise CodeError {
  let n = bytes.length()
  // Each byte is the character of its own value: a segment in any mode
  // then writes exactly these bytes back.
  let chars : Array[Char] = Array::make(n, ' ')
  let byte_len : Array[Int32] = Array::make(n, 1)
  let offsets : Array[Int32] = []
  for i in 0..<=n {
    offsets.push(i)
  }
  let flat : Array[Byte] = []
  for i in 0..<n {
    chars[i] = bytes[i].to_int().unsafe_to_char()
    flat.push(bytes[i])
  }
  qr_encode_chars(chars, byte_len, FixedArray::from_array(flat), offsets, level)
}

///|
fn qr_encode_chars(
  chars : Array[Char],
  byte_len : Array[Int32],
  flat : FixedArray[Byte],
  offsets : Array[Int32],
  level : EcLevel,
) -> QrCode raise CodeError {
  // A lower bound on the bits: each character at the cheapest rate of
  // a mode that can take it. Past version 40 nothing fits, search or
  // not.
  let mut digits = 0
  let mut alnums = 0
  let mut rest_bytes = 0
  for i in 0..<chars.length() {
    if chars[i] >= '0' && chars[i] <= '9' {
      digits += 1
    } else if alnum_value(chars[i]) >= 0 {
      alnums += 1
    } else {
      rest_bytes += byte_len[i]
    }
  }
  let bound = 4 + digits * 10 / 3 + alnums * 11 / 2 + rest_bytes * 8
  if bound > data_codewords(40, level) * 8 {
    raise TooLong("more than version 40 at this level holds")
  }
  let grouped : Array[Array[Segment]?] = [None, None, None]
  for version in 1..<=40 {
    let group = if version < 10 { 0 } else if version < 27 { 1 } else { 2 }
    let segments = match grouped[group] {
      Some(found) => found
      None => {
        let found = optimize_segments(chars, byte_len, version)
        grouped[group] = Some(found)
        found
      }
    }
    let mut total = 0
    for seg in segments {
      let count = if seg.mode == 2 {
        let mut n = 0
        for i in seg.start..<(seg.start + seg.len) {
          n += byte_len[i]
        }
        n
      } else {
        seg.len
      }
      total += 4 +
        count_bits(version, seg.mode) +
        segment_data_bits(seg.mode, count)
    }
    let capacity = data_codewords(version, level)
    if total <= capacity * 8 {
      let data = data_bits(
        chars, byte_len, flat, offsets, segments, version, capacity,
      )
      return build_matrix(add_ecc(data, version, level), version, level)
    }
  }
  raise TooLong("more than version 40 at this level holds")
}
