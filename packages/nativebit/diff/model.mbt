///|
/// Half-open ranges in the original line arrays. Equal lines separate adjacent hunks.
#derive(Eq, Debug)
pub struct Hunk {
  old_start : Int32
  old_end : Int32
  new_start : Int32
  new_end : Int32
}

///|
#derive(Eq, Debug)
pub struct Stats {
  added : Int32
  deleted : Int32
}

///|
/// Every line includes its LF if present. Indices refer to this snapshot.
pub struct Diff {
  old : ReadOnlyArray[String]
  new : ReadOnlyArray[String]
  hunks : ReadOnlyArray[Hunk]
  stats : Stats
}

///|
fn slice(s : String, a : Int32, b : Int32) -> String {
  s.clamped_view(start=a, end=b).to_owned()
}

///|
fn lines(text : String) -> Array[String] {
  let result = []
  let mut start = 0
  for i in 0..<text.length() {
    if text[i] == 10 {
      result.push(slice(text, start, i + 1))
      start = i + 1
    }
  }
  if start < text.length() {
    result.push(slice(text, start, text.length()))
  }
  result
}

///|
fn compact(line : String) -> String {
  let out = StringBuilder()
  for c in line {
    match c {
      ' ' | '\t' | '\r' | '\u{c}' => ()
      _ => out.write_char(c)
    }
  }
  out.to_string()
}

///|
fn unique(a : Array[String], lo : Int32, hi : Int32) -> Map[String, Int32] {
  let seen : Map[String, Int32] = Map([])
  for i in lo..<hi {
    seen[a[i]] = if seen.contains(a[i]) { -1 } else { i }
  }
  seen
}

///|
/// Patience sorting. Each pile points back to the top of the preceding pile as it was
/// when this match arrived.
fn anchors(
  a : Array[String],
  b : Array[String],
  lo : Int32,
  hi : Int32,
  end : Int32,
) -> Array[(Int32, Int32)] {
  let left = unique(a, lo, hi)
  let right = unique(b, lo, end)
  let piles : Array[Int32] = []
  let prev = Array::make(hi - lo, -1)
  for i in lo..<hi {
    guard left[a[i]] == i && right.get(a[i]) is Some(j) && j >= 0 else {
      continue
    }
    let mut l = 0
    let mut r = piles.length()
    while l < r {
      let m = (l + r) / 2
      if right[a[piles[m]]] < j {
        l = m + 1
      } else {
        r = m
      }
    }
    if l > 0 {
      prev[i - lo] = piles[l - 1]
    }
    if l == piles.length() {
      piles.push(i)
    } else {
      piles[l] = i
    }
  }
  let out = []
  if piles.last() is Some(last) {
    for i = last; i >= 0; i = prev[i - lo] {
      out.push((i, right[a[i]]))
    }
  }
  out.rev()
}

///|
/// The caller charges the entire rectangle against its budget before entering.
fn matches(
  a : Array[String],
  b : Array[String],
  x : Int32,
  y : Int32,
  n : Int32,
  m : Int32,
) -> Array[(Int32, Int32)] {
  let w = m + 1
  let table = Array::make((n + 1) * w, 0)
  for i = n - 1; i >= 0; i = i - 1 {
    for j = m - 1; j >= 0; j = j - 1 {
      let p = i * w + j
      table[p] = if a[x + i] == b[y + j] {
        table[p + w + 1] + 1
      } else {
        table[p + w].max(table[p + 1])
      }
    }
  }
  let out = []
  for i = 0, j = 0; i < n && j < m; {
    if a[x + i] == b[y + j] {
      out.push((x + i, y + j))
      continue i + 1, j + 1
    }
    if table[i * w + j + w] >= table[i * w + j + 1] {
      continue i + 1, j
    }
    continue i, j + 1
  }
  out
}

///|
fn indent(a : Array[String], i : Int32) -> Int32 {
  guard i >= 0 && i < a.length() else { return -1 }
  let mut col = 0
  for c in a[i] {
    match c {
      ' ' => col += 1
      '\t' => col = (col / 8 + 1) * 8
      '\n' | '\r' => return -1
      _ => return col
    }
    if col >= 80 {
      break
    }
  }
  col
}

///|
/// Prefer a break after a blank line or a dedent, penalize breaking inside a block.
fn boundary(a : Array[String], i : Int32) -> Int32 {
  let before = indent(a, i - 1)
  let after = indent(a, i)
  if before < 0 {
    -100
  } else if after < 0 {
    -40
  } else {
    after + (if after > before { 60 } else if after < before { -20 } else { 0 })
  }
}

///|
fn slide(hunks : Array[Hunk], a : Array[String], b : Array[String]) -> Unit {
  for i, h in hunks {
    guard h.old_start == h.old_end || h.new_start == h.new_end else { continue }
    let insertion = h.old_start == h.old_end
    let data = if insertion { b } else { a }
    let l = if insertion { h.new_start } else { h.old_start }
    let r = if insertion { h.new_end } else { h.old_end }
    let lo = if i == 0 { 0 } else { hunks[i - 1].old_end + 1 }
    let hi = if i + 1 == hunks.length() {
      a.length()
    } else {
      hunks[i + 1].old_start - 1
    }
    let mut d = 0
    while d > -64 && h.old_start + d > lo && data[l + d - 1] == data[r + d - 1] {
      d -= 1
    }
    let mut best = d
    let mut score = 1000
    while true {
      let cost = boundary(data, l + d) + boundary(data, r + d)
      if cost <= score {
        best = d
        score = cost
      }
      if d >= 64 || h.old_end + d >= hi || data[l + d] != data[r + d] {
        break
      }
      d += 1
    }
    hunks[i] = {
      old_start: h.old_start + best,
      old_end: h.old_end + best,
      new_start: h.new_start + best,
      new_end: h.new_end + best,
    }
  }
}

///|
/// Save one frontier per edit distance. The shared budget bounds the total
/// search across all gaps, including long snakes on repeated input.
fn myers(
  a : Array[String],
  b : Array[String],
  x0 : Int32,
  y0 : Int32,
  n : Int32,
  m : Int32,
  budget : Ref[Int32],
) -> Array[(Int32, Int32)] {
  let limit = (n + m).min(128)
  if (n - m).abs() > limit || budget.val <= 0 {
    return []
  }
  let trace : Array[Array[Int32]] = []
  for d in 0..<=limit {
    let front = Array::make(d + 1, 0)
    for j in 0..<=d {
      budget.val -= 1
      if budget.val < 0 {
        return []
      }
      let k = 2 * j - d
      let mut x = if d == 0 {
        0
      } else if j == 0 || (j < d && trace[d - 1][j - 1] < trace[d - 1][j]) {
        trace[d - 1][j]
      } else {
        trace[d - 1][j - 1] + 1
      }
      let mut y = x - k
      while x < n && y < m {
        budget.val -= 1 + a[x0 + x].length().min(b[y0 + y].length()) / 32
        if budget.val < 0 {
          return []
        }
        if a[x0 + x] != b[y0 + y] {
          break
        }
        x += 1
        y += 1
      }
      front[j] = x
      if x == n && y == m {
        let pairs = []
        let mut at = j
        for step = d; step > 0; step = step - 1 {
          let prev = trace[step - 1]
          let down = at == 0 || (at < step && prev[at - 1] < prev[at])
          if !down {
            at -= 1
          }
          let before = prev[at]
          let start = if down { before } else { before + 1 }
          while x > start {
            x -= 1
            y -= 1
            pairs.push((x0 + x, y0 + y))
          }
          if down {
            y -= 1
          } else {
            x -= 1
          }
        }
        return pairs.rev()
      }
    }
    trace.push(front)
  }
  []
}

///|
pub fn compare(
  old : String,
  new : String,
  ignore_whitespace~ : Bool = false,
) -> Diff {
  let original = lines(old)
  let updated = lines(new)
  let a = if ignore_whitespace { original.map(compact) } else { original }
  let b = if ignore_whitespace { updated.map(compact) } else { updated }
  let hunks = []
  let mut x = 0
  let mut y = 0
  let mut added = 0
  let mut deleted = 0
  fn flush(u : Int32, v : Int32) -> Unit {
    if x < u || y < v {
      hunks.push({ old_start: x, old_end: u, new_start: y, new_end: v, })
      added += v - y
      deleted += u - x
    }
    x = u + 1
    y = v + 1
  }
  while x < a.length() && y < b.length() && a[x] == b[y] {
    x += 1
    y += 1
  }
  let mut u = a.length()
  let mut v = b.length()
  while u > x && v > y && a[u - 1] == b[v - 1] {
    u -= 1
    v -= 1
  }
  let points = if u > x && v > y { anchors(a, b, x, u, v) } else { [] }
  points.push((u, v))
  let budget = Ref(1048576)
  for point in points {
    let (i, j) = point
    while x < i && y < j && a[x] == b[y] {
      x += 1
      y += 1
    }
    let mut end = i
    let mut stop = j
    while end > x && stop > y && a[end - 1] == b[stop - 1] {
      end -= 1
      stop -= 1
    }
    if end > x && stop > y {
      for pair in myers(a, b, x, y, end - x, stop - y, budget) {
        flush(pair.0, pair.1)
      }
    }
    flush(end, stop)
    x = i + 1
    y = j + 1
  }
  slide(hunks, a, b)
  {
    old: ReadOnlyArray::from_array(original),
    new: ReadOnlyArray::from_array(updated),
    hunks: ReadOnlyArray::from_array(hunks),
    stats: { added, deleted, },
  }
}

///|
fn splice(
  a : ReadOnlyArray[String],
  b : ReadOnlyArray[String],
  start : Int32,
  end : Int32,
  from : Int32,
  to : Int32,
) -> String {
  let out = StringBuilder()
  for i in 0..<start {
    out.write_string(a[i])
  }
  for i in from..<to {
    out.write_string(b[i])
  }
  for i in end..<a.length() {
    out.write_string(a[i])
  }
  out.to_string()
}

///|
pub fn Diff::accept_hunk(self : Diff, index : Int32) -> String? {
  guard self.hunks.get(index) is Some(h) else { return None }
  Some(
    splice(self.old, self.new, h.old_start, h.old_end, h.new_start, h.new_end),
  )
}

///|
pub fn Diff::revert_hunk(self : Diff, index : Int32) -> String? {
  guard self.hunks.get(index) is Some(h) else { return None }
  Some(
    splice(self.new, self.old, h.new_start, h.new_end, h.old_start, h.old_end),
  )
}
