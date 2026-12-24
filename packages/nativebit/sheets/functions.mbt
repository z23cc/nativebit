///|
fn digits(n : Double) -> String {
  if n == 0 {
    return "0"
  }
  let raw = n.abs().to_string()
  let (mantissa, e) = raw.split_once("e").unwrap_or((raw[:], "0"))
  let all = mantissa.replace_all(old=".", new="")
  let tail = all.trim_start(chars="0")
  let mut k = mantissa.find(".").unwrap_or(mantissa.length()) +
    tail.length() -
    all.length() +
    (@string.parse_int(e) catch { _ => 0 })
  let mut d = tail.to_owned()
  if d.length() > 15 {
    let head = @string.parse_int64(d[:15]) catch { _ => 0L }
    d = (head + (if d[15] >= 53 { 1L } else { 0L })).to_string()
    if d.length() > 15 {
      k += 1
    }
  }
  d = d.trim_end(chars="0").to_owned()
  let point = i => d[:i].to_owned() + "." + d[i:].to_owned()
  let sign = if n < 0 { "-" } else { "" }
  sign +
  (if k > 15 || k < -5 {
    (if d.length() == 1 { d } else { point(1) }) + "E" + (k - 1).to_string()
  } else if k <= 0 {
    "0." + "0".repeat(-k) + d
  } else if k < d.length() {
    point(k)
  } else {
    d.pad_end(k, '0')
  })
}

///|
pub fn Value::display(v : Value) -> String {
  match v {
    Blank => ""
    Number(n) => if n.is_finite() { digits(n) } else { "#NUM!" }
    Text(s) => s
    Boolean(b) => if b { "TRUE" } else { "FALSE" }
    Error(e) => e.text()
    Pending => "…"
  }
}

///|
priv suberror Fault {
  Fail(Failure)
}

///|
fn num(v : Value) -> Double raise Fault {
  match v {
    Blank => 0
    Boolean(b) => if b { 1 } else { 0 }
    Number(n) => n
    Text(s) =>
      match literal(s) {
        Number(x) => x
        Error(Num) => raise Fail(Num)
        _ => raise Fail(Value)
      }
    Error(e) => raise Fail(e)
    Pending => raise Fail(Value)
  }
}

///|
fn truth(v : Value) -> Value {
  Boolean(num(v) != 0) catch {
    Fail(e) => Error(e)
  }
}

///|
fn cmp(x : Value, y : Value) -> Int32 raise Fault {
  match (x, y) {
    (Boolean(a), Boolean(b)) => a.compare(b)
    (Boolean(_), Blank) | (Blank, Boolean(_)) => num(x).compare(num(y))
    (Boolean(_), _) => 1
    (_, Boolean(_)) => -1
    (Text(a), Text(b)) => a.to_upper().compare(b.to_upper())
    (Text(a), Blank) => a.compare("")
    (Blank, Text(b)) => "".compare(b)
    (Text(_), _) => 1
    (_, Text(_)) => -1
    _ => {
      let a = num(x)
      let b = num(y)
      if a == b ||
        (
          (a - b).abs() <= 1.0e-14 * a.abs().max(b.abs()) &&
          digits(a) == digits(b)
        ) {
        0
      } else {
        a.compare(b)
      }
    }
  }
}

///|
fn test_cmp(op : String, x : Int32) -> Bool {
  match op {
    ">" => x > 0
    ">=" => x >= 0
    "<" => x < 0
    "<=" => x <= 0
    "<>" => x != 0
    _ => x == 0
  }
}

///|
fn serial(y : Int32, m : Int32, d : Int32) -> Int32 {
  let year = y + (if m <= 2 { -1 } else { 0 })
  let month = if m <= 2 { m + 9 } else { m - 3 }
  let n = 365 * year +
    year / 4 -
    year / 100 +
    year / 400 +
    (153 * month + 2) / 5 +
    d -
    693901
  n + (if year >= 1900 { 1 } else { 0 })
}

///|
fn date(n : Int32) -> (Int32, Int32, Int32) raise Fault {
  guard n >= 0 && n <= 2958465 else { raise Fail(Num) }
  let mut y = 1900
  for step = 4096; step > 0; step = step / 2 {
    if serial(y + step, 1, 1) <= n {
      y += step
    }
  }
  let mut m = 1
  while m < 12 && serial(y, m + 1, 1) <= n {
    m += 1
  }
  (y, m, n - serial(y, m, 1) + 1)
}

///|
fn rounded(n : Double, k : Int32) -> Double {
  if k > 308 {
    return n
  }
  if k < -308 {
    return 0
  }
  let scale = @math.pow(10, k.to_double())
  let scaled = n.abs() * scale
  if scaled >= 1.0e15 {
    return n
  }
  let decimal = @string.parse_double(digits(scaled)[:]) catch { _ => scaled }
  let a = (decimal + 0.5).floor() / scale
  if n < 0 {
    -a
  } else {
    a
  }
}

///|
fn formatted(n : Double, pattern : String) -> String raise Fault {
  let f = pattern.to_lower()
  lexmatch f[:] {
    re"^yyyy(-|/)mm(-|/)dd$" => ()
    re"^(#,##)?0(\.0+)?%?$" => ()
    _ => raise Fail(Value)
  }
  if f.contains("yy") {
    guard n >= 0 && n < 2958466 else { raise Fail(Num) }
    let (y, m, d) = date(n.to_int())
    return f
      .replace_all(old="yyyy", new=y.to_string())
      .replace_all(old="mm", new=m.to_string().pad_start(2, '0'))
      .replace_all(old="dd", new=d.to_string().pad_start(2, '0'))
  }
  let k = f.after(".").map_or(0, s => s.trim_end(chars="%").length())
  let pct = f.has_suffix("%")
  guard k <= 15 else { raise Fail(Value) }
  let v = rounded(if pct { n * 100 } else { n }, k)
  guard v.is_finite() else { raise Fail(Num) }
  let s = digits(v.abs())
  if s.contains("E") {
    raise Fail(Value)
  }
  let (int, frac) = s.split_once(".").unwrap_or((s[:], ""))
  let out = StringBuilder()
  if v < 0 {
    out.write_char('-')
  }
  for i in 0..<int.length() {
    if i > 0 && f.contains(",") && (int.length() - i) % 3 == 0 {
      out.write_char(',')
    }
    out.write_view(int[i:i + 1])
  }
  if k > 0 {
    out.write_char('.')
    out.write_string(frac.pad_end(k, '0'))
  }
  if pct {
    out.write_char('%')
  }
  out.to_string()
}

///|
fn Arg::items(a : Arg) -> Map[(Int32, Int32), Value] {
  match a {
    One(v) => Map([((0, 0), v)])
    Block(_, _, m) => m
  }
}

///|
fn aggregate(f : String, args : Array[Arg]) -> Value raise Fault {
  let mut count = 0
  let mut n = 0.0
  for a in args {
    for v in a.items().values() {
      if v is Blank {
        continue
      }
      if f == "COUNTA" {
        count += 1
        continue
      }
      if f == "COUNT" &&
        !(v is Number(_)) &&
        (
          a is Block(_, _, _) ||
          v is Error(_) ||
          (v is Text(t) && !(literal(t) is Number(_)))
        ) {
        continue
      }
      if !(v is Number(_)) &&
        a is Block(_, _, _) &&
        !(v is Boolean(_) && (f == "OR" || f == "AND")) &&
        (!(v is Error(_)) || f == "COUNT") {
        continue
      }
      if f == "AND" || f == "OR" {
        if v is Text(_) {
          raise Fail(Value)
        }
        if (num(v) != 0) == (f == "OR") {
          n = 1
        }
      } else {
        let x = num(v)
        n = match f {
          "MIN" if count > 0 => n.min(x)
          "MAX" if count > 0 => n.max(x)
          "MIN" | "MAX" => x
          _ => n + x
        }
      }
      count += 1
    }
  }
  match f {
    "AND" | "OR" =>
      if count == 0 {
        Error(Value)
      } else {
        Boolean((n != 0) == (f == "OR"))
      }
    "COUNT" | "COUNTA" => Number(count.to_double())
    "AVERAGE" =>
      if count == 0 {
        Error(Div0)
      } else {
        number(n / count.to_double())
      }
    _ => number(n)
  }
}

///|
fn lookup(f : String, args : Array[Arg]) -> Value raise Fault {
  let key = args[0].at(0, 0)
  if key is Error(e) {
    raise Fail(e)
  }
  let table = args[1]
  guard table is Block(h, w, _) else { raise Fail(Value) }
  if f == "XLOOKUP" {
    guard args[2] is Block(r, c, _) && h == r && w == c else {
      raise Fail(Value)
    }
  }
  if f != "VLOOKUP" && h > 1 && w > 1 {
    raise Fail(Value)
  }
  let horizontal = f != "VLOOKUP" && table is Block(1, _, _)
  let col = if f == "VLOOKUP" { int_arg(args, 2) - 1 } else { 0 }
  guard col >= 0 && col < w else { raise Fail(Value) }
  let approx = match f {
    "VLOOKUP" => args.length() == 3 || int_arg(args, 3) != 0
    "MATCH" =>
      args.length() == 2 ||
      (match int_arg(args, 2) {
        0 => false
        1 => true
        _ => raise Fail(Value)
      })
    _ => false
  }
  let mut found = -1
  for (i, j), v in table.items() {
    if (if horizontal { i } else { j }) != 0 {
      continue
    }
    if v is Error(_) ||
      (v is Text(_)) != (key is Text(_)) ||
      (v is Boolean(_)) != (key is Boolean(_)) {
      continue
    }
    let cmp = cmp(v, key)
    if cmp == 0 || (approx && cmp < 0) {
      found = if horizontal { j } else { i }
      if !approx {
        break
      }
    }
  }
  if found < 0 {
    return if f == "XLOOKUP" && args.length() == 4 {
      args[3].at(0, 0)
    } else {
      Error(NotAvailable)
    }
  }
  match f {
    "MATCH" => Number((found + 1).to_double())
    "XLOOKUP" if horizontal => args[2].at(0, found)
    "XLOOKUP" => args[2].at(found, 0)
    _ => table.at(found, col)
  }
}

///|
fn int_arg(args : Array[Arg], i : Int32) -> Int32 raise Fault {
  let v = num(args[i].at(0, 0))
  guard v.is_finite() && v.abs() < 2147483647 else { raise Fail(Num) }
  v.to_int()
}

///|
fn calculate(f : String, args : Array[Arg], clock : (() -> Int32)?) -> Value {
  compute(f, args, clock) catch {
    Fail(e) => Error(e)
  }
}

///|
fn compute(
  f : String,
  args : Array[Arg],
  clock : (() -> Int32)?,
) -> Value raise Fault {
  let n = args.length()
  for a in args {
    if a is One(Error(e)) && f != "COUNT" && f != "COUNTA" && f != "XLOOKUP" {
      raise Fail(e)
    }
  }
  let at = i => args.get(i).map_or(Blank, a => a.at(0, 0))
  let int = (i : Int32) => int_arg(args, i)
  let a = at(0)
  let b = at(1)
  let s = a.display()
  let t = b.display()
  match (f, n) {
    ("SUM" | "COUNT" | "COUNTA" | "MIN" | "MAX" | "AVERAGE" | "AND" | "OR", _) =>
      aggregate(f, args)
    ("+" | "-" | "*" | "/" | "MOD" | "^" | "POWER" | "ROUND", 2) => {
      let x = num(a)
      let y = num(b)
      if y == 0 && (f == "/" || f == "MOD") {
        return Error(Div0)
      }
      number(
        match f {
          "+" => x + y
          "-" => x - y
          "*" => x * y
          "/" => x / y
          "MOD" => x - y * (x / y).floor()
          "ROUND" => rounded(x, int(1))
          _ => @math.pow(x, y)
        },
      )
    }
    ("<" | ">" | "<=" | ">=" | "=" | "<>", 2) => Boolean(test_cmp(f, cmp(a, b)))
    (
      "ABS"
      | "SQRT"
      | "NOT"
      | "LEN"
      | "TRIM"
      | "UPPER"
      | "LOWER"
      | "VALUE"
      | "YEAR"
      | "MONTH"
      | "DAY",
      0,
    ) => Error(Value)
    ("TRUE" | "FALSE", 0) => Boolean(f == "TRUE")
    ("NOT", 1) => Boolean(num(a) == 0)
    ("ABS", 1) => number(num(a).abs())
    ("SQRT", 1) => number(num(a).sqrt())
    ("LEN", 1) => Number(s.length().to_double())
    ("UPPER", 1) => Text(s.to_upper())
    ("LOWER", 1) => Text(s.to_lower())
    ("TRIM", 1) =>
      Text(s.split(" ").filter(x => !x.is_empty()).to_array().join(" "))
    ("&", 2) =>
      if s.length() + t.length() > 32767 {
        Error(Value)
      } else {
        Text(s + t)
      }
    ("LEFT" | "RIGHT", 1 | 2) | ("MID", 3) => {
      let len = if n == 1 { 1 } else { int(n - 1).min(s.length()) }
      let start = match f {
        "MID" => int(1) - 1
        "RIGHT" => s.length() - len
        _ => 0
      }
      guard start >= 0 && len >= 0 else { raise Fail(Value) }
      Text(
        s[start.min(s.length()):(start.min(s.length()) + len).min(s.length())].to_owned(),
      )
    }
    ("FIND", 2 | 3) => {
      let i = if n == 3 { int(2) - 1 } else { 0 }
      guard a != Blank &&
        i >= 0 &&
        i <= t.length() &&
        t[i:].find(s[:]) is Some(j) else {
        raise Fail(Value)
      }
      Number((i + j + 1).to_double())
    }
    ("SUBSTITUTE", 3 | 4) => {
      if t == "" {
        return a
      }
      let parts = s.split(t[:]).to_array()
      let replacement = at(2).display()
      let nth = if n == 4 { int(3) } else { 0 }
      if n == 4 && nth <= 0 {
        raise Fail(Value)
      }
      let delta = replacement.length() - t.length()
      if delta > 0 &&
        (if nth == 0 { parts.length() - 1 } else { 1 }) >
        (32767 - s.length()) / delta {
        raise Fail(Value)
      }
      let out = StringBuilder()
      for i, part in parts {
        if i > 0 {
          out.write_string(if nth == 0 || nth == i { replacement } else { t })
        }
        out.write_view(part)
      }
      Text(out.to_string())
    }
    ("TEXT", 2) => Text(formatted(num(a), t))
    ("VALUE", 1) => if a is Boolean(_) { a } else { number(num(a)) }
    ("DATE", 3) => {
      let y = int(0)
      let m = int(1)
      guard y >= 0 && y <= 9999 && m.abs() <= 120000 else { raise Fail(Num) }
      let shift = ((m - 1).to_double() / 12.0).floor().to_int()
      let d = serial(
        y + (if y < 1900 { 1900 } else { 0 }) + shift,
        m - shift * 12,
        int(2),
      )
      if d < 0 || d > 2958465 {
        Error(Num)
      } else {
        Number(d.to_double())
      }
    }
    ("TODAY", 0) =>
      clock.map_or(Error(NotAvailable), read => Number(read().to_double()))
    ("YEAR" | "MONTH" | "DAY", 1) => {
      let (y, m, d) = date(int(0))
      Number(
        (match f {
          "YEAR" => y
          "MONTH" => m
          _ => d
        }).to_double(),
      )
    }
    ("INDEX", 2 | 3) =>
      if int(1) <= 0 || (n == 3 && int(2) <= 0) {
        Error(Value)
      } else if n == 2 && args[0] is Block(1, _, _) {
        args[0].at(0, int(1) - 1)
      } else {
        args[0].at(int(1) - 1, if n == 2 { 0 } else { int(2) - 1 })
      }
    ("VLOOKUP" | "XLOOKUP", 3 | 4) | ("MATCH", 2 | 3) => lookup(f, args)
    ("COUNTIF", 2) | ("SUMIF", 2 | 3) => {
      guard args[0] is Block(_, _, _) && (n < 3 || args[2] is Block(_, _, _)) else {
        raise Fail(Value)
      }
      if t.contains("*") || t.contains("?") {
        raise Fail(Value)
      }
      let op = ["<>", "<=", ">=", "<", ">", "="]
        .iter()
        .find_first(x => t.has_prefix(x[:]))
        .unwrap_or("")
      let target = if b == Blank {
        Number(0)
      } else if b is Text(_) {
        literal(t[op.length():].to_owned())
      } else {
        b
      }
      let mut total = 0.0
      let cells = args[0].items()
      if f == "COUNTIF" &&
        args[0] is Block(h, w, _) &&
        matches(Blank, op, target) {
        total = h.to_double() * w.to_double() - cells.length().to_double()
      }
      for (r, c), v in (if n == 3 { args[2].items() } else { cells }) {
        if matches(args[0].at(r, c), op, target) {
          if f == "COUNTIF" {
            total += 1
          } else if v is Number(x) {
            total += x
          } else if v is Error(e) {
            raise Fail(e)
          }
        }
      }
      number(total)
    }
    _ => Error(Name)
  }
}

///|
fn matches(v : Value, op : String, target : Value) -> Bool raise Fault {
  if target == Blank {
    return (v == Blank || v == Text("")) != (op == "<>")
  }
  match (v, target) {
    (Number(_), Number(_)) | (Text(_), Text(_)) | (Boolean(_), Boolean(_)) =>
      test_cmp(op, cmp(v, target))
    _ => op == "<>"
  }
}
