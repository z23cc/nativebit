///|
fn header(
  b : BytesView,
  width : Int32,
) -> (Int32, Int32, Int32) raise ZoneError {
  guard b.length() >= 44 &&
    b[:4] == b"TZif" &&
    b[4] is (b'2' | b'3' | b'4') &&
    b[20:44]
    is [
      i32be(utc),
      i32be(std),
      i32be(leaps),
      i32be(n),
      i32be(types),
      i32be(chars),
    ] else {
    raise BadFile
  }
  guard types >= 1 &&
    types <= 256 &&
    n >= 0 &&
    n <= 32768 &&
    chars >= 1 &&
    chars <= 65536 &&
    (utc == 0 || utc == types) &&
    (std == 0 || std == types) else {
    raise BadFile
  }
  if leaps != 0 {
    raise Unsupported
  }
  let size = 44 + n * (width + 1) + types * 6 + chars + utc + std
  guard size <= b.length() else { raise BadFile }
  (n, types, size)
}

///|
/// Read the 64-bit block of a bounded TZif v2–4 file (POSIX seconds).
pub fn parse(data : Bytes) -> Zone raise ZoneError {
  guard data.length() <= 1048576 else { raise BadFile }
  let (_, _, skip) = header(data[:], 4)
  let b = data[skip:]
  let (n, k, size) = header(b, 8)
  guard b[4] == data[4] && b[40:44] is [i32be(chars)] else { raise BadFile }
  let base = 44 + 9 * n
  guard b[base + k * 6 + chars - 1] == 0 else { raise BadFile }
  let offsets = []
  for i in 0..<k {
    guard b[base + 6 * i:] is [i32be(x), 0 | 1, abbr, ..] &&
      abbr.to_int() < chars &&
      x >= -89999 &&
      x <= 93599 else {
      raise BadFile
    }
    offsets.push(x)
  }
  let times = []
  let values = []
  for i in 0..<n {
    guard b[44 + 8 * i:] is [i64be(t), ..] && (i == 0 || times[i - 1] < t) else {
      raise BadFile
    }
    let index = b[44 + 8 * n + i].to_int()
    guard index < k else { raise BadFile }
    times.push(t)
    values.push(offsets[index])
  }
  guard b[size:] is [b'\n', .. tail, b'\n'] && tail.length() <= 256 else {
    raise BadFile
  }
  let future = footer(@utf8.decode_lossy(tail), offsets)
  fn offset(t : Int64) -> Int32 raise ZoneError {
    guard t >= -62135800000L && t <= 253402500000L else { raise OutOfRange }
    if (n == 0 || t > times[n - 1]) && future is Some(f) {
      return f(t)
    }
    let mut lo = 0
    let mut hi = n
    while lo < hi {
      let m = (lo + hi) / 2
      if times[m] <= t {
        lo = m + 1
      } else {
        hi = m
      }
    }
    if lo == 0 {
      offsets[0]
    } else {
      values[lo - 1]
    }
  }
  { offset, offsets, }
}

///|
/// POSIX TZ offsets have the opposite sign to UTC offsets. Accept M rules
/// including signed transition hours and southern-hemisphere seasons.
fn footer(
  text : String,
  offsets : Array[Int32],
) -> ((Int64) -> Int32)? raise ZoneError {
  if text == "" {
    return None
  }
  let s = text.to_array()
  let mut pos = 0
  fn eat(c : Char) -> Bool {
    if s.get(pos) == Some(c) {
      pos += 1
      true
    } else {
      false
    }
  }
  fn label() -> Unit raise ZoneError {
    let quoted = eat('<')
    let start = pos
    while pos < s.length() &&
          (
            s[pos] is ('a'..<='z' | 'A'..<='Z') ||
            (quoted && s[pos] is ('0'..<='9' | '+' | '-'))
          ) {
      pos += 1
    }
    guard pos - start >= 3 && (!quoted || eat('>')) else { raise BadFile }
  }
  fn num(low : Int32, high : Int32) -> Int32 raise ZoneError {
    let start = pos
    let mut n = 0
    while pos < s.length() && s[pos] is ('0'..<='9') {
      n = n * 10 + s[pos].to_int() - 48
      guard n <= high else { raise BadFile }
      pos += 1
    }
    guard pos > start && n >= low else { raise BadFile }
    n
  }
  fn clock(max : Int32) -> Int32 raise ZoneError {
    let sign = if eat('-') {
      -1
    } else {
      eat('+') |> ignore
      1
    }
    let mut seconds = num(0, max) * 3600
    if eat(':') {
      seconds += num(0, 59) * 60
      if eat(':') {
        seconds += num(0, 59)
      }
    }
    sign * seconds
  }
  fn rule(offset : Int32) -> ((Int32) -> Int64) raise ZoneError {
    guard eat(',') && eat('M') else { raise Unsupported }
    let m = num(1, 12)
    guard eat('.') else { raise BadFile }
    let week = num(1, 5)
    guard eat('.') else { raise BadFile }
    let weekday = num(0, 6)
    let at = if eat('/') { clock(167) } else { 7200 }
    y => {
      let first = @widgets.CalendarDate::new(y, m, 1).unwrap()
      let d = (weekday + 6 - first.weekday()) % 7 + 7 * (week - 1)
      let delta = if @widgets.CalendarDate::new(y, m, d + 1) is None {
        d - 7
      } else {
        d
      }
      (day(first) + delta).to_int64() * 86400L + (at - offset).to_int64()
    }
  }
  label()
  let standard = -clock(24)
  offsets.push(standard)
  if pos == s.length() {
    return Some(_ => standard)
  }
  label()
  let summer = if s.get(pos) == Some(',') {
    standard + 3600
  } else {
    -clock(24)
  }
  offsets.push(summer)
  let start = rule(standard)
  let end = rule(summer)
  guard pos == s.length() else { raise Unsupported }
  Some(t => {
    let y = year(
      ((t + standard.to_int64() + 62135596800L) / 86400L).to_int() - 719162,
    )
    let a = start(y)
    let b = end(y)
    if (if a < b { a <= t && t < b } else { t >= a || t < b }) {
      summer
    } else {
      standard
    }
  })
}
