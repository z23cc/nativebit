///|
priv struct MockCell {
  start : Int32
  mut level : Int32
}

///|
/// Approximation for tests of Hebrew/Arabic mixed with Latin words and digits.
/// Neutrals take their neighbours' direction on agreement and the base otherwise.
fn mock_cells(
  req : StyledText,
  ln : ShapedLine,
  adv : Array[Float],
  spaced : Bool,
) -> Array[MockCell] {
  let text = req.text
  let base = if req.direction is Some(Rtl) ||
    (
      req.direction is None &&
      spaced &&
      text.length() > 0 &&
      text[0].to_int() is (0x590..<=0x8FF | 0xFB1D..<=0xFDFF | 0xFE70..<=0xFEFC)
    ) {
    1
  } else {
    0
  }
  let cells : Array[MockCell] = []
  let mut strong = base
  let mut prev = base
  let mut pending = 0
  let stop = ln.utf16_start + ln.utf16_len
  let mut i = ln.utf16_start
  while i < stop {
    let mut end = next_code_point(text, i)
    while end < stop && adv[end] < 0 {
      end += 1
    }
    let c = text[i].to_int()
    let level = if req.direction is None {
      base
    } else {
      match c {
        0x30..<=0x39 | 0x660..<=0x669 | 0x6F0..<=0x6F9 =>
          if strong == 1 || base == 1 {
            2
          } else {
            0
          }
        0x590..<=0x8FF | 0xFB1D..<=0xFDFF | 0xFE70..<=0xFEFC => {
          strong = 1
          1
        }
        0x41..<=0x5A | 0x61..<=0x7A | 0xC0..<=0x58F | 0x3000..<=0xD7FF => {
          strong = 0
          base * 2
        }
        _ => -1
      }
    }
    if level >= 0 {
      let side = if level == 2 && strong == 1 { 1 } else { level % 2 }
      for j in pending..<cells.length() {
        cells[j].level = if side != prev {
          base
        } else if side == 1 {
          1
        } else {
          base * 2
        }
      }
      prev = side
      pending = cells.length() + 1
    }
    cells.push({ start: i, level: if level < 0 { base } else { level }, })
    i = end
  }
  for level in [2, 1] {
    let mut i = 0
    while i < cells.length() {
      let mut j = i
      while j < cells.length() && cells[j].level >= level {
        j += 1
      }
      for k in 0..<((j - i) / 2) {
        cells.swap(i + k, j - 1 - k)
      }
      i = j + 1
    }
  }
  cells
}

///|
fn mock_stops(
  req : StyledText,
  lines : Array[ShapedLine],
  adv : Array[Float],
  spaced : Bool,
) -> Array[Float] {
  let edges = Array::make(2 * req.text.length(), 0.0F / 0.0F)
  for ln in lines {
    let cells = mock_cells(req, ln, adv, spaced)
    let mut x = if req.direction is Some(Rtl) && ln.cut is Dotted {
      ln.width_pt - cells.fold(init=0.0F, (n, c) => n + adv[c.start])
    } else {
      0.0F
    }
    for c in cells {
      let right = x + adv[c.start]
      edges[2 * c.start] = if c.level == 1 { right } else { x }
      edges[2 * c.start + 1] = if c.level == 1 { x } else { right }
      x = right
    }
  }
  edges
}

///|
fn mock_caret(edges : Array[Float], ln : ShapedLine, pos : Int32) -> Float {
  let last = pos == ln.utf16_start + ln.utf16_len
  let mut i = if last { pos - 1 } else { pos }
  while i >= ln.utf16_start && edges[i * 2].is_nan() {
    i -= 1
  }
  if i < ln.utf16_start {
    0
  } else {
    edges[2 * i + (if last { 1 } else { 0 })]
  }
}

///|
fn mock_hit(
  edges : Array[Float],
  ln : ShapedLine,
  x : Float,
  glyph : Bool,
) -> Int32 {
  let start = ln.utf16_start
  let end = start + ln.utf16_len
  guard !x.is_nan() && start < end else { return start }
  // A wrapped line hangs trailing blanks outside its measured width.
  let mut right = ln.width_pt
  if x > right {
    for i in start..<end {
      let a = edges[2 * i]
      if !a.is_nan() {
        right = right.max(a).max(edges[2 * i + 1])
      }
    }
  }
  let at = x.clamp(min=0, max=right)
  let mut distance = 1.0e30F
  let mut nearest = start
  for i in start..<end {
    let a = edges[2 * i]
    if a.is_nan() {
      continue
    }
    let b = edges[2 * i + 1]
    if glyph && at >= a.min(b) && at < a.max(b) {
      return i
    }
    let d = if glyph {
      (a - at).abs().min((b - at).abs())
    } else {
      (a - at).abs()
    }
    if d < distance {
      nearest = i
      distance = d
    }
  }
  if !glyph && (mock_caret(edges, ln, end) - at).abs() < distance {
    end
  } else {
    nearest
  }
}

///|
fn mock_spans(
  edges : Array[Float],
  ln : ShapedLine,
  q : SpanQuery,
) -> Array[(Float, Float)] {
  let out = []
  for
    i in ln.utf16_start.max(q.start)..<(ln.utf16_start + ln.utf16_len).min(
      q.end,
    ) {
    let a = edges[2 * i]
    let b = edges[2 * i + 1]
    if !a.is_nan() {
      add_span(out, a.min(b), a.max(b))
    }
  }
  out
}
