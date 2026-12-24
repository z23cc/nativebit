///|
type Key = (String, Int32, Int32)

///|
priv struct Cell {
  source : String
  expr : Expr
  refs : Array[(Int32, Int32, Area)]
  mut cache : Value
}

///|
type Axis = @sorted_map.SortedMap[Int32, @sorted_map.SortedMap[Int32, Bool]]

///|
struct Book {
  mut names : Map[String, String]
  mut cells : Map[Key, Cell]
  mut cols : Map[String, Axis]
  mut bins : Map[(Int32, Int32), Map[Key, Map[(Key, Area), Bool]]]
  prefix : Map[Area, Double]
  mut clock : Map[Key, Bool]
  today : (() -> Int32)?
}

///|
pub fn Book::new(today? : () -> Int32) -> Book {
  { names: {}, cells: {}, cols: {}, bins: {}, prefix: {}, clock: {}, today, }
}

///|
pub fn Book::add_sheet(b : Book, name : String) -> Bool {
  let s = name.to_upper()
  guard name.length() is (1..<=31) &&
    !b.names.contains(s) &&
    !name.has_prefix("'") &&
    !name.has_suffix("'") &&
    ![":", "/", "\\", "?", "*", "[", "]"].any(x => name.contains(x[:])) else {
    return false
  }
  b.names[s] = name
  b.cols[s] = @sorted_map.SortedMap([])
  if !b.cells.is_empty() {
    b.reset()
  }
  true
}

///|
pub fn Book::sheets(b : Book) -> Array[String] {
  b.names.values().to_array()
}

///|
// Bucket dimensions round each span up to a power of two. Each reference
// crosses at most four buckets, even for an entire row or column.
fn Book::edges(b : Book, k : Key, cell : Cell, add : Bool) -> Unit {
  for (_, _, a) in cell.refs {
    let y = 32 - (a.h - 1).clz()
    let x = 32 - (a.w - 1).clz()
    let bins = b.bins.get_or_init((y, x), () => Map([]))
    for i in (a.r >> y)..<=((a.r + a.h - 1) >> y) {
      for j in (a.c >> x)..<=((a.c + a.w - 1) >> x) {
        let bin = (a.sheet, i, j)
        let edges = bins.get_or_init(bin, () => Map([]))
        if add {
          edges[(k, a)] = true
        } else {
          edges.remove((k, a))
          if edges.is_empty() {
            bins.remove(bin)
          }
        }
      }
    }
  }
}

///|
fn Book::invalidate(b : Book, queue : Array[Key]) -> Unit {
  b.prefix.clear()
  while queue.pop() is Some(k) {
    let (s, r, c) = k
    for (y, x), bins in b.bins {
      guard bins.get((s, r >> y, c >> x)) is Some(edges) else { continue }
      for (key, a), _ in edges {
        if r >= a.r &&
          r < a.r + a.h &&
          c >= a.c &&
          c < a.c + a.w &&
          b.cells[key].cache != Pending {
          b.cells[key].cache = Pending
          queue.push(key)
        }
      }
    }
  }
}

///|
pub fn Book::refresh_today(b : Book) -> Unit {
  let keys = b.clock.keys().to_array()
  for k in keys {
    b.cells[k].cache = Pending
  }
  b.invalidate(keys)
}

///|
fn valid(r : Int32, c : Int32) -> Bool {
  r >= 0 && r < Rows && c >= 0 && c < Cols
}

///|
fn Book::insert(b : Book, k : Key, source : String) -> Unit {
  let (s, r, c) = k
  let rows = b.cols[s].get_or_init(c, () => @sorted_map.SortedMap([]))
  if source == "" {
    rows.remove(r)
    if rows.is_empty() {
      b.cols[s].remove(c)
    }
    b.cells.remove(k)
    return
  }
  rows[r] = true
  let refs = []
  let expr = if source.has_prefix("=") {
    try {
      let p = { sheet: s, tokens: tokenize(source), i: 0, refs, clock: false, }
      let e = p.expr(0, 0)
      guard p.tokens[p.i] == "" else { raise Bad }
      if p.clock {
        b.clock[k] = true
      }
      e
    } catch {
      _ => {
        refs.clear()
        Lit(Error(Value))
      }
    }
  } else {
    Lit(
      if source.has_prefix("'") {
        Text(source[1:].to_owned())
      } else {
        literal(source)
      },
    )
  }
  let cell = {
    source,
    expr,
    refs,
    cache: if expr is Lit(v) {
      v
    } else {
      Pending
    },
  }
  b.cells[k] = cell
  b.edges(k, cell, true)
}

///|
fn Book::reset(b : Book) -> Unit {
  b.prefix.clear()
  for _, cell in b.cells {
    if !(cell.expr is Lit(_)) {
      cell.cache = Pending
    }
  }
}

///|
pub fn Book::set(
  b : Book,
  sheet : String,
  r : Int32,
  c : Int32,
  source : String,
) -> Bool {
  let s = sheet.to_upper()
  guard b.names.contains(s) && valid(r, c) else { return false }
  let k = (s, r, c)
  if b.cells.get(k) is Some(old) {
    if old.source == source {
      return true
    }
    b.edges(k, old, false)
    b.clock.remove(k)
  }
  b.invalidate([k])
  b.insert(k, source)
  true
}

///|
pub fn Book::input(b : Book, sheet : String, r : Int32, c : Int32) -> String {
  b.cells.get((sheet.to_upper(), r, c)).map_or("", cell => cell.source)
}
