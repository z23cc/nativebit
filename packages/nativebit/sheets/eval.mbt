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
  let path : Map[Key, Bool] = Map([])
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
          _ if path.contains(k) => vals.push(One(Error(Cycle)))
          Some(cell) => {
            path[k] = true
            stack.push(Save(k))
            stack.push(Eval(cell.expr))
          }
        }
      Save(k) => {
        path.remove(k)
        let scalar = pop()
        b.cells[k].cache = scalar
        vals.push(One(scalar))
      }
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
        stack.push(Eval(cond))
      }
      Choose(yes, no) =>
        match truth(pop()) {
          Boolean(v) => stack.push(Eval(if v { yes } else { no }))
          e => vals.push(One(e))
        }
      Eval(Call("IFERROR", [e, alt])) => {
        stack.push(Fallback(alt))
        stack.push(Eval(e))
      }
      Fallback(alt) => {
        let v = pop()
        if v is Error(_) {
          stack.push(Eval(alt))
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
        if result is Number(x) {
          b.prefix[a] = x
        }
        vals.push(One(result))
      }
      Eval(Call(f, args)) => {
        stack.push(Apply(f, args.length()))
        for i = args.length() - 1; i >= 0; i = i - 1 {
          stack.push(Eval(args[i]))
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
