///|
/// A split row names zero-based source lines. A missing side is a spacer.
pub struct Pair {
  left : Int32?
  right : Int32?
}

///|
/// UTF-16 ranges, half-open. No ranges means to leave the line tint alone.
pub struct Changes {
  left : Array[(Int32, Int32)]
  right : Array[(Int32, Int32)]
}

///|
fn word(c : Char) -> Bool {
  match c {
    'a'..<='z' | 'A'..<='Z' | '0'..<='9' | '_' => true
    _ => false
  }
}

///|
/// Break only before known starters. Keep marks, joiners, jamo, flags and unknown
/// scripts together conservatively, even if that joins several graphemes.
fn tokens(s : String) -> Array[String] {
  let result = []
  let mut offset = 0
  let mut start = 0
  let mut prev = ' '
  for c in s {
    let starter = match c.to_int() {
      0..<=127
      | 0x3041..<=0x3096
      | 0x30a1..<=0x30fa
      | 0x3400..<=0x9fff
      | 0xac00..<=0xd7a3
      | 0xf900..<=0xfaff
      | 0x20000..<=0x323af => true
      _ => false
    }
    let join = match prev.to_int() {
      0x600..<=0x605
      | 0x6dd
      | 0x70f
      | 0x890..<=0x891
      | 0x8e2
      | 0xd4e
      | 0x110bd
      | 0x110cd
      | 0x111c2..<=0x111c3
      | 0x113d1
      | 0x1193f
      | 0x11941
      | 0x11a3a
      | 0x11a84..<=0x11a89
      | 0x11d46
      | 0x11f02
      | 0x1100..<=0x115f
      | 0xa960..<=0xa97c
      | 0x200d => true
      _ => prev == '\r' && c == '\n'
    }
    if offset > start && starter && !join && !(word(prev) && word(c)) {
      result.push(slice(s, start, offset))
      start = offset
    }
    prev = c
    offset += if c.to_int() > 65535 { 2 } else { 1 }
  }
  if offset > start {
    result.push(slice(s, start, offset))
  }
  result
}

///|
fn ranges(
  a : Array[String],
  b : Array[String],
  common : Array[(Int32, Int32)],
) -> Changes {
  let left = []
  let right = []
  let mut x = 0
  let mut y = 0
  let mut i = 0
  let mut j = 0
  let mut shared = 0
  common.push((a.length(), b.length()))
  for p in common {
    let l = x
    let r = y
    while i < p.0 {
      x += a[i].length()
      i += 1
    }
    while j < p.1 {
      y += b[j].length()
      j += 1
    }
    if x > l {
      left.push((l, x))
    }
    if y > r {
      right.push((r, y))
    }
    if i < a.length() {
      let n = a[i].length()
      x += n
      y += n
      shared += n
      i += 1
      j += 1
    }
  }
  if shared * 4 < x.max(y) {
    return { left: [], right: [], }
  }
  { left, right, }
}

///|
pub fn inline_changes(old : String, new : String) -> Changes {
  guard old.length().max(new.length()) <= 512 else {
    return { left: [], right: [], }
  }
  let a = tokens(old)
  let b = tokens(new)
  guard a.length() * b.length() <= 16384 else {
    return { left: [], right: [], }
  }
  ranges(a, b, matches(a, b, 0, 0, a.length(), b.length()))
}

///|
/// Greedy ordered alignment with bounded lookahead, using shared character bigrams.
fn likeness(a : String, b : String) -> Int32 {
  let n = a.length()
  let m = b.length()
  if n.max(m) > 512 || n.min(m) < 2 {
    return 0
  }
  let grams : Map[Int32, Int32] = Map([])
  for i in 1..<n {
    let k = (a[i - 1].to_int() << 16) | a[i].to_int()
    grams[k] = grams.get_or_default(k, 0) + 1
  }
  let mut hits = 0
  for j in 1..<m {
    let k = (b[j - 1].to_int() << 16) | b[j].to_int()
    let count = grams.get_or_default(k, 0)
    if count > 0 {
      grams[k] = count - 1
      hits += 1
    }
  }
  hits * 200 / (n + m - 2)
}

///|
pub fn Diff::pairs(self : Diff, index : Int32) -> Array[Pair] {
  guard self.hunks.get(index) is Some(h) else { return [] }
  let out = []
  let mut i = h.old_start
  let mut j = h.new_start
  let mut budget = 65536
  while i < h.old_end || j < h.new_end {
    let mut skip = 0
    let mut score = 34
    if budget > 0 && i < h.old_end && j < h.new_end {
      for d in -4..<5 {
        let x = i + (-d).max(0)
        let y = j + d.max(0)
        if x < h.old_end && y < h.new_end {
          let l = self.old[x]
          let r = self.new[y]
          budget -= l.length().min(512) + r.length().min(512) + 1
          let like = likeness(l, r) - d.abs() * 3
          if like > score {
            score = like
            skip = d
          }
        }
      }
    }
    let left = if skip <= 0 && i < h.old_end { Some(i) } else { None }
    let right = if skip >= 0 && j < h.new_end { Some(j) } else { None }
    out.push(Pair::{ left, right, })
    if left is Some(_) {
      i += 1
    }
    if right is Some(_) {
      j += 1
    }
  }
  out
}
