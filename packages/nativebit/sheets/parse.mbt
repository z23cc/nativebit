///|
#derive(Eq, @debug.Debug)
pub(all) enum Failure {
  Div0
  Ref
  Name
  Value
  NotAvailable
  Cycle
  Num
}

///|
#derive(Eq, @debug.Debug)
pub(all) enum Value {
  Blank
  Number(Double)
  Text(String)
  Boolean(Bool)
  Error(Failure)
  Pending
}

///|
let errors : Array[Failure] = [Div0, Ref, Name, Value, NotAvailable, Cycle, Num]

///|
pub fn Failure::text(self : Failure) -> String {
  ["#DIV/0!", "#REF!", "#NAME?", "#VALUE!", "#N/A", "#CYCLE!", "#NUM!"][errors
  .search(self)
  .unwrap()]
}

///|
fn number(n : Double) -> Value {
  if n.is_finite() {
    Number(n)
  } else {
    Error(Num)
  }
}

///|
fn literal(s : String) -> Value {
  match s.to_upper() {
    "" => Blank
    "TRUE" => Boolean(true)
    "FALSE" => Boolean(false)
    t if t.has_prefix("#") =>
      errors
      .iter()
      .find_first(e => e.text() == t)
      .map_or(Text(s), e => Error(e))
    _ =>
      lexmatch s.trim() {
        re"^[+\-]?([0-9]+\.?[0-9]*|\.[0-9]+)([eE][+\-]?[0-9]+)?$" =>
          number(@string.parse_double(s.trim())) catch {
            _ => Text(s)
          }
        _ => Text(s)
      }
  }
}

///|
const Rows = 1048576

///|
const Cols = 16384

///|
#derive(Eq, Hash)
priv struct Area {
  sheet : String
  r : Int32
  c : Int32
  h : Int32
  w : Int32
}

///|
priv enum Expr {
  Invalid
  Lit(Value)
  Read(Area, Bool)
  Call(String, Array[Expr])
}

///|
priv struct Parser {
  sheet : String
  tokens : Array[StringView]
  mut i : Int32
  refs : Array[(Int32, Int32, Area)]
  mut clock : Bool
}

///|
priv suberror Bad {
  Bad
}

///|
fn tokenize(s : String) -> Array[StringView] raise Bad {
  guard s.length() <= 8192 else { raise Bad }
  let out = []
  let mut rest = s[1:]
  while !rest.is_empty() {
    lexmatch rest {
      (re"^[[:space:]]+", after=b) => rest = b
      (
        re"^(\"([^\"]|\"\")*\"|'([^']|'')*'|#([dD][iI][vV]/0!|[nN]/[aA]|[A-Za-z]+[!?])|([0-9]+\.?[0-9]*|\.[0-9]+)([eE][+\-]?[0-9]+)?|[a-zA-Z_$.\u{80}-\u{10ffff}][a-zA-Z_$.0-9\u{80}-\u{10ffff}]*|<=|>=|<>|.)" as t,
        after=b,
      ) => {
        out.push(t)
        rest = b
      }
      _ => raise Bad
    }
  }
  out.push("")
  out
}

///|
fn point(t : StringView) -> (Int32, Int32) raise Bad {
  lexmatch t {
    re"^\$?" + (re"[A-Za-z]*" as col) + re"\$?" + (re"[0-9]*" as row) + re"$" => {
      let mut c = 0
      guard col.length() <= 3 && !(col.is_empty() && row.is_empty()) else {
        raise Bad
      }
      for ch in col {
        c = c * 26 + ch.to_ascii_uppercase().to_int() - 64
      }
      let r = if row.is_empty() {
        0
      } else {
        @string.parse_int(row) catch {
          _ => raise Bad
        }
      }
      guard c <= Cols && r <= Rows && (row.is_empty() || r > 0) else {
        raise Bad
      }
      (r - 1, c - 1)
    }
    _ => raise Bad
  }
}

///|
fn Parser::take(p : Parser) -> StringView raise Bad {
  let t = p.tokens[p.i]
  guard !t.is_empty() else { raise Bad }
  p.i += 1
  t
}

///|
fn Parser::eat(p : Parser, t : StringView) -> Bool {
  if p.tokens[p.i] != t {
    return false
  }
  p.i += 1
  true
}

///|
fn Parser::atom(p : Parser, d : Int32) -> Expr raise Bad {
  let first = p.take()
  guard first != "\"" && first != "'" else { raise Bad }
  let name = first.to_upper().to_owned()
  if first == "-" || first == "+" {
    return Call(name, [Lit(Number(0)), p.expr(6, d)])
  }
  if first == "(" || p.eat("(") {
    let args = []
    if !p.eat(")") {
      for ;; {
        if p.tokens[p.i] is ("," | ")") {
          guard first != "(" else { raise Bad }
          if args.is_empty() && name == "DATE" {
            raise Bad
          }
          args.push(
            Lit(
              if name
                is ("LEFT"
                | "RIGHT"
                | "MID"
                | "SUBSTITUTE"
                | "TEXT"
                | "IFERROR") {
                Blank
              } else {
                Number(0)
              },
            ),
          )
        } else {
          args.push(p.expr(0, d))
        }
        if p.eat(")") {
          break
        }
        guard p.eat(",") else { raise Bad }
      }
    }
    if name == "TODAY" {
      p.clock = true
    }
    if first != "(" {
      if name == "IFERROR" && args is [Lit(Blank), _] {
        return Lit(Error(NotAvailable))
      }
      if name == "IF" && args.length() == 2 {
        args.push(Lit(Boolean(false)))
      }
      if name == "SUMIF" && args is [Read(a, _), _, Read(b, _)] {
        let target = { ..b, h: a.h, w: a.w, }
        guard valid(b.r + a.h - 1, b.c + a.w - 1) else {
          return Lit(Error(Ref))
        }
        if target != b {
          // This implicit dependency has no spelling in the source.
          p.refs.push((-1, 0, target))
          args[2] = Read(target, true)
        }
      }
      return Call(file_calls.get_or_default((false, name), name), args)
    }
    guard args.length() == 1 else { raise Bad }
    return args[0]
  }
  if first.has_prefix("\"") {
    return Lit(
      Text(
        first[1:first.length() - 1].replace_all(old="\"\"", new="\"").to_owned(),
      ),
    )
  }
  let remote = p.eat("!")
  let sheet = if !remote {
    p.sheet
  } else if first.has_prefix("'") {
    first[1:first.length() - 1]
    .replace_all(old="''", new="'")
    .to_upper()
    .to_owned()
  } else {
    name
  }
  let a = if remote { p.take() } else { first }
  let range = p.eat(":")
  let b = if range { p.take() } else { a }
  if !remote && !range {
    let v = literal(a.to_owned())
    if !(v is Text(_)) {
      return Lit(v)
    }
  }
  let (r, c) = point(a) catch {
    _ => return Lit(Error(if remote || range { Ref } else { Name }))
  }
  let (y, x) = point(b)
  guard (r < 0) == (y < 0) &&
    (c < 0) == (x < 0) &&
    (range || (r >= 0 && c >= 0)) else {
    return Lit(Error(Name))
  }
  let area = {
    sheet,
    r: r.min(y).max(0),
    c: c.min(x).max(0),
    h: if r < 0 {
      Rows
    } else {
      (y - r).abs() + 1
    },
    w: if c < 0 {
      Cols
    } else {
      (x - c).abs() + 1
    },
  }
  p.refs.push((first.start_offset(), b.start_offset() + b.length(), area))
  Read(area, range)
}

///|
fn Parser::expr(p : Parser, min : Int32, d : Int32) -> Expr raise Bad {
  guard d < 64 else { raise Bad }
  let mut e = p.atom(d + 1)
  for ;; {
    let op = p.tokens[p.i].to_owned()
    let k = match op {
      "=" | "<>" | "<" | ">" | "<=" | ">=" => 1
      "&" => 2
      "+" | "-" => 3
      "*" | "/" => 4
      "^" => 5
      "%" => 6
      _ => -1
    }
    if k < min {
      break
    }
    p.i += 1
    e = if k == 6 {
      Call("/", [e, Lit(Number(100))])
    } else {
      Call(op, [e, p.expr(k + 1, d + 1)])
    }
  }
  e
}
