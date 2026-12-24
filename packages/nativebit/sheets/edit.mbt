///|
priv enum Change {
  Copy(Int32, Int32)
  Title(String)
  Splice(Bool, Int32, Int32, Int32)
}

///|
fn shift(x : Int32, at : Int32, remove : Int32, insert : Int32) -> Int32 {
  if x < at {
    x
  } else if x < at + remove {
    -1
  } else {
    x - remove + insert
  }
}

///|
fn label(c : Int32) -> String {
  let mut name = ""
  for n = c + 1; n > 0; n = (n - 1) / 26 {
    name = (65 + (n - 1) % 26).to_char().unwrap().to_string() + name
  }
  name
}

///|
fn moved(t : StringView, a : Area, op : Change) -> String raise Bad {
  let (r, c) = point(t)
  let mut i = r
  let mut j = c
  let fixed_col = c >= 0 && t.has_prefix("$")
  let fixed_row = r >= 0 && (if fixed_col { t[1:] } else { t }).contains("$")
  match op {
    Copy(y, x) => {
      if r >= 0 && !fixed_row {
        i += y
      }
      if c >= 0 && !fixed_col {
        j += x
      }
    }
    Splice(rows, k, n, m) => {
      let (v, start, len) = if rows { (r, a.r, a.h) } else { (c, a.c, a.w) }
      let mut to = shift(v, k, n, m)
      if v >= 0 && to < 0 {
        if start >= k && start + len <= k + n {
          raise Bad
        }
        to = if v == start { k + m } else { k - 1 }
      }
      if rows {
        i = to
      } else {
        j = to
      }
    }
    _ => ()
  }
  if i == r && j == c {
    return t.to_owned()
  }
  guard (r < 0 || i >= 0) && (c < 0 || j >= 0) && valid(i.max(0), j.max(0)) else {
    raise Bad
  }
  let col = if fixed_col { "$" + label(j) } else { label(j) }
  let row = if i < 0 { "" } else { (i + 1).to_string() }
  col + (if fixed_row { "$" + row } else { row })
}

///|
fn rewrite(cell : Cell, s : String, change : Change) -> String {
  let out = StringBuilder()
  let mut start = 0
  for (lo, hi, a) in cell.refs {
    if lo < 0 {
      continue
    }
    guard s == a.sheet || change is Copy(_, _) else { continue }
    out.write_view(cell.source[start:lo])
    let raw = cell.source[lo:hi]
    let (prefix, body) = raw.rev_split_once("!").unwrap_or(("", raw))
    let name = if prefix == "" { "" } else { prefix.to_owned() + "!" }
    let token = match change {
      Title("") => "#REF!"
      Title(t) if name != "" =>
        "'" + t.replace_all(old="'", new="''") + "'!" + body.to_owned()
      _ =>
        try {
          let parts = body.split(":").map(t => t.trim()).to_array()
          let first = moved(parts[0], a, change)
          if parts.length() == 1 {
            name + first
          } else {
            let between = body[parts[0].length():body.length() -
              parts[1].length()]
            name + first + between.to_owned() + moved(parts[1], a, change)
          }
        } catch {
          _ => "#REF!"
        }
    }
    out.write_string(token)
    start = hi
  }
  out.write_view(cell.source[start:])
  out.to_string()
}

///|
pub fn Book::copy(
  b : Book,
  sheet : String,
  r : Int32,
  c : Int32,
  to_row : Int32,
  to_col : Int32,
) -> Bool {
  let s = sheet.to_upper()
  guard valid(r, c) && valid(to_row, to_col) else { return false }
  let src = b.cells
    .get((s, r, c))
    .map_or("", v => rewrite(v, s, Copy(to_row - r, to_col - c)))
  b.set(s, to_row, to_col, src)
}

///|
// Structural operations rebuild indexes only after all target addresses are checked.
fn Book::change(b : Book, name : String, change : Change) -> Bool {
  let s = name.to_upper()
  guard b.names.contains(s) else { return false }
  if change is Splice(rows, k, n, m) {
    let max = if rows { Rows } else { Cols }
    guard k >= 0 && k < max && n >= 0 && n <= max - k && m >= 0 && m <= max - k else {
      return false
    }
  }
  let next = Book::new(today?=b.today)
  for key, t in b.names {
    let title = if key == s && change is Title(new_name) { new_name } else { t }
    if title != "" && !next.add_sheet(title) {
      return false
    }
  }
  for (s0, r, c), cell in b.cells {
    let mut key = (s0, r, c)
    if s0 == s {
      match change {
        Title("") => continue
        Title(t) => key = (t.to_upper(), r, c)
        Splice(rows, k, n, m) => {
          let to = shift(if rows { r } else { c }, k, n, m)
          if to < 0 {
            continue
          }
          if rows {
            if to >= Rows {
              return false
            }
            key = (s, to, c)
          } else {
            if to >= Cols {
              return false
            }
            key = (s, r, to)
          }
        }
        _ => ()
      }
    }
    next.insert(key, rewrite(cell, s, change))
  }
  b.names = next.names
  b.cols = next.cols
  b.cells = next.cells
  b.bins = next.bins
  b.clock = next.clock
  b.prefix.clear()
  true
}

///|
pub fn Book::rename_sheet(b : Book, s : String, name : String) -> Bool {
  name != "" && b.change(s, Title(name))
}

///|
pub fn Book::remove_sheet(b : Book, s : String) -> Bool {
  b.change(s, Title(""))
}

///|
pub fn Book::splice_rows(
  b : Book,
  s : String,
  at : Int32,
  remove : Int32,
  insert : Int32,
) -> Bool {
  b.change(s, Splice(true, at, remove, insert))
}

///|
pub fn Book::splice_columns(
  b : Book,
  s : String,
  at : Int32,
  remove : Int32,
  insert : Int32,
) -> Bool {
  b.change(s, Splice(false, at, remove, insert))
}
