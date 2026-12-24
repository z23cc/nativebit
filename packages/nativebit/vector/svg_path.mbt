///|
/// Where in the source reading or drawing stopped.
pub suberror SvgError {
  /// The document is not well-formed XML with an `svg` root.
  Invalid(Int32)
  /// The file asks for too much. The text says of what.
  Limit(Int32, String)
}

///|
priv struct Scanner {
  s : String
  mut i : Int32
}

///|
fn scan(s : String) -> Scanner {
  { s, i: 0, }
}

///|
fn Scanner::peek(t : Scanner) -> Int32 {
  if t.i < t.s.length() {
    t.s[t.i].to_int()
  } else {
    -1
  }
}

///|
fn Scanner::take(t : Scanner, k : Int32) -> Bool {
  if t.peek() == k {
    t.i += 1
    true
  } else {
    false
  }
}

///|
fn Scanner::has(t : Scanner, word : String) -> Bool {
  if t.s[t.i:].has_prefix(word) {
    t.i += word.length()
    true
  } else {
    false
  }
}

///|
fn Scanner::space(t : Scanner) -> Unit {
  while t.peek() >= 0 && t.peek() <= 32 {
    t.i += 1
  }
}

///|
fn Scanner::slice(t : Scanner, start : Int32) -> String {
  t.s[start:t.i].to_owned()
}

///|
fn digit(k : Int32) -> Bool {
  k >= 48 && k <= 57
}

///|
fn letter(k : Int32) -> Bool {
  (k >= 65 && k <= 90) || (k >= 97 && k <= 122)
}

///|
fn Scanner::separator(t : Scanner) -> Unit {
  t.space()
  if t.take(44) {
    t.space()
  }
}

///|
fn Scanner::num(t : Scanner) -> Double raise SvgError {
  t.separator()
  let start = t.i
  if !t.take(45) {
    ignore(t.take(43))
  }
  let a = t.i
  while digit(t.peek()) {
    t.i += 1
  }
  let mut count = t.i - a
  if t.take(46) {
    let b = t.i
    while digit(t.peek()) {
      t.i += 1
    }
    count += t.i - b
  }
  if count == 0 {
    raise Invalid(t.i)
  }
  // An `e` without digits starts a unit such as `em`.
  let end = t.i
  if t.take(69) || t.take(101) {
    if !t.take(45) {
      ignore(t.take(43))
    }
    if digit(t.peek()) {
      while digit(t.peek()) {
        t.i += 1
      }
    } else {
      t.i = end
    }
  }
  if t.i - start > 128 {
    raise Invalid(start)
  }
  try @string.parse_double(t.s[start:t.i]) |> safe catch {
    _ => raise Invalid(start)
  }
}

///|
fn Scanner::flag(t : Scanner) -> Bool raise SvgError {
  t.separator()
  if t.take(48) {
    false
  } else if t.take(49) {
    true
  } else {
    raise Invalid(t.i)
  }
}

///|
fn Scanner::pair(t : Scanner, o : Point) -> Point raise SvgError {
  let x = t.num()
  let y = t.num()
  pt(o.x + x, o.y + y)
}

///|
/// Path data up to the first mistake, as SVG asks for. `inner` gets the commands that end inside
/// of an arc.
fn path_data(t : Scanner, inner : Array[Int32]) -> Path {
  let p = Path::new()
  t.path_into(p, inner) catch {
    _ => ()
  }
  p
}

///|
fn Scanner::path_into(
  t : Scanner,
  p : Path,
  inner : Array[Int32],
) -> Unit raise SvgError {
  let mut cmd = 0
  let mut prev = 0
  let mut ctrl = pt(0, 0)
  t.space()
  while t.peek() >= 0 {
    if letter(t.peek()) {
      cmd = t.peek()
      t.i += 1
      t.space()
      if t.peek() == 44 {
        raise Invalid(t.i)
      }
      if p.commands.is_empty() && cmd != 77 && cmd != 109 {
        raise Invalid(t.i - 1)
      }
    }
    let a = p.current
    let o = if cmd >= 97 { a } else { pt(0, 0) }
    let op = if cmd >= 97 { cmd - 32 } else { cmd }
    match op {
      77 | 76 => {
        let b = t.pair(o)
        if op == 77 {
          p.move_to(b.x, b.y)
          cmd -= 1
        } else {
          p.line_to(b.x, b.y)
        }
      }
      72 => p.line_to(o.x + t.num(), a.y)
      86 => p.line_to(a.x, o.y + t.num())
      67 | 83 => {
        let u = if op == 67 {
          t.pair(o)
        } else if prev == 67 || prev == 83 {
          a.mul(2).sub(ctrl)
        } else {
          a
        }
        ctrl = t.pair(o)
        let b = t.pair(o)
        p.cubic_to(u.x, u.y, ctrl.x, ctrl.y, b.x, b.y)
      }
      81 | 84 => {
        ctrl = if op == 81 {
          t.pair(o)
        } else if prev == 81 || prev == 84 {
          a.mul(2).sub(ctrl)
        } else {
          a
        }
        let b = t.pair(o)
        p.quad_to(ctrl.x, ctrl.y, b.x, b.y)
      }
      65 => {
        let rx = t.num()
        let ry = t.num()
        let angle = t.num()
        let large = t.flag()
        let sweep = t.flag()
        let b = t.pair(o)
        p.ensure()
        let first = p.commands.length()
        p.arc_to(rx, ry, angle * Pi / 180, large, sweep, b.x, b.y)
        for i in first..<(p.commands.length() - 1) {
          inner.push(i)
        }
      }
      90 => {
        p.close()
        cmd = 0
      }
      _ => raise Invalid(t.i)
    }
    prev = op
    t.space()
  }
}

///|
/// The numbers of a list, or none when one of them is wrong.
fn numbers(s : String, most~ : Int32 = 0x7fffffff) -> Array[Double] {
  let t = scan(s)
  let v = []
  t.space()
  while t.peek() >= 0 {
    if v.length() >= most {
      return []
    }
    v.push(t.num() catch { _ => return [] })
    t.space()
  }
  v
}

///|
fn Scanner::name(t : Scanner) -> String raise SvgError {
  let start = t.i
  while letter(t.peek()) ||
        digit(t.peek()) ||
        t.peek() is (45 | 58 | 95 | 46) ||
        t.peek() >= 128 {
    t.i += 1
  }
  if start == t.i {
    raise Invalid(t.i)
  }
  t.slice(start)
}

///|
fn parse_matrix(s : String) -> Affine raise SvgError {
  if s == "none" {
    return Affine::identity()
  }
  let t = scan(s)
  let mut m = Affine::identity()
  t.space()
  while t.peek() >= 0 {
    let name = t.name()
    t.space()
    if !t.take(40) {
      raise Invalid(t.i)
    }
    let args = []
    t.space()
    while !t.take(41) {
      let v = t.num()
      args.push(
        if t.has("rad") {
          v * 180 / Pi
        } else if t.has("grad") {
          v * 0.9
        } else if t.has("turn") {
          v * 360
        } else {
          ignore(t.has("deg") || t.has("px"))
          v
        },
      )
      t.space()
    }
    let next = match (name, args) {
      ("matrix", [a, b, c, d, e, f]) => Affine::{ a, b, c, d, e, f, }
      ("translate", [x]) => Affine::translate(x, 0)
      ("translate", [x, y]) => Affine::translate(x, y)
      ("translateX", [x]) => Affine::translate(x, 0)
      ("translateY", [y]) => Affine::translate(0, y)
      ("scaleX", [x]) => Affine::scale(x, 1)
      ("scaleY", [y]) => Affine::scale(1, y)
      ("scale", [x]) => Affine::scale(x, x)
      ("scale", [x, y]) => Affine::scale(x, y)
      ("rotate", [r]) => Affine::rotate(r * Pi / 180)
      ("rotate", [r, x, y]) =>
        Affine::translate(x, y)
        .multiply(Affine::rotate(r * Pi / 180))
        .multiply(Affine::translate(-x, -y))
      ("skewX", [r]) => Affine::skew(r * Pi / 180, 0)
      ("skewY", [r]) => Affine::skew(0, r * Pi / 180)
      _ => raise Invalid(t.i)
    }
    m = m.multiply(next)
    t.separator()
  }
  m
}
