///|
priv enum Arg {
  One(Value)
  Block(Int32, Int32, Map[(Int32, Int32), Value])
}

///|
fn Arg::at(a : Arg, r : Int32, c : Int32) -> Value {
  match a {
    One(x) if r == 0 && c == 0 => x
    Block(h, w, m) if r >= 0 && r < h && c >= 0 && c < w =>
      m.get_or_default((r, c), Blank)
    _ => Error(Ref)
  }
}

///|
priv enum Task {
  Eval(Expr)
  Visit(Key)
  Save(Key)
  Pack(Area, Array[(Int32, Int32)])
  Apply(String, Int32)
  Choose(Expr, Expr)
  Fallback(Expr)
  Sum(Area, Double)
}

///|
pub fn Book::value(
  b : Book,
  sheet : String,
  r : Int32,
  c : Int32,
  budget~ : Int32 = 500000,
) -> Value {
  let s = sheet.to_upper()
  guard valid(r, c) && b.names.contains(s) else { return Error(Ref) }
  let stack : Array[Task] = [Visit((s, r, c))]
  let path : Map[Key, Int32] = Map([])
  let chain = []
  // Keep unresolved components on the path until their root returns.
  // Back edges can still join sibling branches after one has finished.
  let roots : Array[Int32] = []
  let cycles : Map[Key, Bool] = Map([])
  let vals : Array[Arg] = []
  let pop = () => vals.pop().unwrap().at(0, 0)
  let mut left = budget
  while stack.pop() is Some(t) {
    if left <= 0 {
      return Pending
    }
    left -= 1
    match t {
      Visit(k) =>
        match b.cells.get(k) {
          None => vals.push(One(Blank))
          Some(cell) if cell.cache != Pending => vals.push(One(cell.cache))
          _ if path.get(k) is Some(start) => {
            while roots[roots.length() - 1] > start {
              ignore(roots.pop())
            }
            cycles[chain[roots[roots.length() - 1]]] = true
            vals.push(One(Error(Cycle)))
          }
          Some(cell) => {
            roots.push(chain.length())
            path[k] = chain.length()
            chain.push(k)
            stack.push(Save(k))
            stack.push(Eval(cell.expr))
          }
        }
      Save(k) => {
        let value = pop()
        let pos = path[k]
        guard pos == roots[roots.length() - 1] else {
          vals.push(One(Error(Cycle)))
          continue
        }
        ignore(roots.pop())
        let scalar = if cycles.contains(k) {
          Error(Cycle)
        } else if value == Blank {
          Number(0)
        } else {
          value
        }
        while chain.length() > pos {
          let cell = chain.pop().unwrap()
          path.remove(cell)
          b.cells[cell].cache = scalar
        }
        vals.push(One(scalar))
      }
      Eval(Invalid) => vals.push(One(Error(Value)))
      Eval(Lit(v)) => vals.push(One(v))
      Eval(Read(a, range)) => {
        guard b.cols.get(a.sheet) is Some(cols) else {
          vals.push(One(Error(Ref)))
          continue
        }
        if !range {
          stack.push(Visit((a.sheet, a.r, a.c)))
          continue
        }
        let coords = []
        stack.push(Pack(a, coords))
        for j, rows in cols.range(low=a.c, high=a.c + a.w - 1) {
          for i, _ in rows.range(low=a.r, high=a.r + a.h - 1) {
            if coords.length() >= left {
              return Pending
            }
            coords.push((i - a.r, j - a.c))
            stack.push(Visit((a.sheet, i, j)))
          }
        }
      }
      Pack(a, coords) => {
        let map = Map([])
        for pos in coords {
          map[pos] = pop()
        }
        vals.push(Block(a.h, a.w, map))
      }
      Eval(Call("IF", [cond, yes, no])) => {
        stack.push(Choose(yes, no))
        stack.push(Eval(scalar_expr(cond)))
      }
      Choose(yes, no) =>
        match truth(pop()) {
          Boolean(v) => stack.push(Eval(scalar_expr(if v { yes } else { no })))
          e => vals.push(One(e))
        }
      Eval(Call("IFERROR", [e, alt])) => {
        stack.push(Fallback(alt))
        stack.push(Eval(scalar_expr(e)))
      }
      Fallback(alt) => {
        let v = pop()
        if v is Error(_) {
          stack.push(Eval(scalar_expr(alt)))
        } else {
          vals.push(One(v))
        }
      }
      Eval(Call("SUM", [Read(a, true)])) if a.w == 1 &&
        b.names.contains(a.sheet) =>
        if b.prefix.get({ ..a, h: a.h - 1, }) is Some(n) {
          stack.push(Sum(a, n))
          stack.push(Visit((a.sheet, a.r + a.h - 1, a.c)))
        } else {
          stack.push(Sum(a, 0))
          stack.push(Eval(Read(a, true)))
        }
      Sum(a, n) => {
        let arg = vals.pop().unwrap()
        let result = match arg {
          One(Error(e)) => Error(e)
          One(Number(x)) => number(n + x)
          One(_) => Number(n)
          _ => calculate("SUM", [arg], b.today)
        }
        if cycles.is_empty() && result is Number(x) {
          b.prefix[a] = x
        }
        vals.push(One(result))
      }
      Eval(Call(f, args)) => {
        stack.push(Apply(f, args.length()))
        for i = args.length() - 1; i >= 0; i = i - 1 {
          match args[i] {
            Read(a, _) if accepts_range(f, i) => stack.push(Eval(Read(a, true)))
            Read(a, true) if a.h > 1 || a.w > 1 =>
              stack.push(Eval(Lit(Error(Value))))
            e => stack.push(Eval(e))
          }
        }
      }
      Apply(f, n) => {
        let i = vals.length() - n
        let v = calculate(f, vals[i:].to_owned(), b.today)
        vals.truncate(i)
        vals.push(One(v))
      }
    }
  }
  pop()
}

///|
fn scalar_expr(e : Expr) -> Expr {
  if e is Read(a, true) && (a.h > 1 || a.w > 1) {
    Lit(Error(Value))
  } else {
    e
  }
}

///|
fn accepts_range(f : String, i : Int32) -> Bool {
  match f {
    "SUM" | "AVERAGE" | "MIN" | "MAX" | "COUNT" | "COUNTA" | "AND" | "OR" =>
      true
    "INDEX" | "COUNTIF" => i == 0
    "SUMIF" => i == 0 || i == 2
    "MATCH" | "VLOOKUP" => i == 1
    "XLOOKUP" => i == 1 || i == 2
    _ => false
  }
}
