///|
/// A rectangle in points of the document, by its edges.
#derive(Eq)
priv struct Box {
  x0 : Double
  y0 : Double
  x1 : Double
  y1 : Double
}

///|
fn Box::meets(self : Box, other : Box) -> Bool {
  self.x0 <= other.x1 &&
  other.x0 <= self.x1 &&
  self.y0 <= other.y1 &&
  other.y0 <= self.y1
}

///|
fn Box::join(self : Box, other : Box) -> Box {
  {
    x0: self.x0.min(other.x0),
    y0: self.y0.min(other.y0),
    x1: self.x1.max(other.x1),
    y1: self.y1.max(other.y1),
  }
}

///|
fn Box::rect(self : Box) -> @nb.Rect {
  @nb.Rect::new(
    Float::from_double(self.x0),
    Float::from_double(self.y0),
    Float::from_double(self.x1 - self.x0),
    Float::from_double(self.y1 - self.y0),
  )
}

///|
fn Box::of(r : @nb.Rect) -> Box {
  let x0 = r.x.to_double()
  let y0 = r.y.to_double()
  { x0, y0, x1: x0 + r.w.to_double(), y1: y0 + r.h.to_double(), }
}

///|
/// Where the item `key` is.
priv struct Spot {
  key : UInt64
  at : Box
}

///|
/// The cells on one side of the smallest squares, in points.
const Cell : Double = 256

///|
const Levels : Int32 = 16

///|
/// Items by place. Squares of 256 pt hold the items up to that size, squares twice as wide those up
/// to twice the size, and so on. An item is in four squares at most, so a long edge costs no more
/// than a short one.
///
/// A list in a map is never changed: older documents share it.
priv struct Grid {
  levels : Array[@hashmap.HashMap[Int64, Array[Spot]]]
}

///|
fn Grid::new() -> Grid {
  { levels: Array::make(Levels, @hashmap.HashMap::empty()), }
}

///|
fn cell_size(level : Int32) -> Double {
  Cell * (1 << level).to_double()
}

///|
/// The first and last square of `b` on `level`: `(left, top, right, bottom)`.
fn cells(b : Box, level : Int32) -> (Int32, Int32, Int32, Int32) {
  let size = cell_size(level)
  let at = (v : Double) => {
    (v / size).floor().clamp(min=-1048576.0, max=1048576.0).to_int()
  }
  (at(b.x0), at(b.y0), at(b.x1), at(b.y1))
}

///|
fn cell_key(x : Int32, y : Int32) -> Int64 {
  (x.to_int64() << 32) | (y.to_int64() & 0xFFFFFFFFL)
}

///|
fn Grid::update(self : Grid, out : Array[Spot], into : Array[Spot]) -> Grid {
  if out.is_empty() && into.is_empty() {
    return self
  }
  let split = (spots : Array[Spot]) => {
    let by : Array[Array[(Int64, Spot)]] = Array::makei(Levels, _ => [])
    for s in spots {
      let size = (s.at.x1 - s.at.x0).max(s.at.y1 - s.at.y0)
      let mut level = 0
      while level + 1 < Levels && cell_size(level) < size {
        level += 1
      }
      let (l, t, r, b) = cells(s.at, level)
      for y in t..<=b {
        for x in l..<=r {
          by[level].push((cell_key(x, y), s))
        }
      }
    }
    by
  }
  let out = split(out)
  let into = split(into)
  {
    levels: self.levels.mapi((i, level) => {
      regroup(level, out[i], into[i], s => s.key)
    }),
  }
}

///|
/// `map` without the items of `out` and with those of `into`, each under its group. The items of a
/// group are in the order of their keys.
fn[K : Eq + Hash, V] regroup(
  map : @hashmap.HashMap[K, Array[V]],
  out : Array[(K, V)],
  into : Array[(K, V)],
  id : (V) -> UInt64,
) -> @hashmap.HashMap[K, Array[V]] {
  let gone : Map[K, Map[UInt64, Unit]] = Map([])
  let lists : Map[K, Array[V]] = Map([])
  for item in out {
    let (k, v) = item
    if gone.get(k) is Some(g) {
      g[id(v)] = ()
    } else {
      gone[k] = Map([(id(v), ())])
    }
  }
  for k, g in gone {
    lists[k] = map.get(k).unwrap_or([]).filter(v => !g.contains(id(v)))
  }
  for item in into {
    let (k, v) = item
    if lists.get(k) is Some(l) {
      l.push(v)
    } else {
      lists[k] = [..map.get(k).unwrap_or([]), v]
    }
  }
  let mut map = map
  for k, l in lists {
    if l.is_empty() {
      map = map.remove(k)
    } else {
      l.sort_by((a, b) => id(a).compare(id(b)))
      map = map.insert(k, l)
    }
  }
  map
}

///|
/// Calls `visit` once for each item whose box meets `b`, in no order.
fn Grid::query(self : Grid, b : Box, visit : (Spot) -> Unit) -> Unit {
  self.squares(b, (level, x, y, spots) => {
    let (l, t, _, _) = cells(b, level)
    for s in spots {
      // An item in several squares counts in the first of them that is looked at.
      let (sx, sy, _, _) = cells(s.at, level)
      if s.at.meets(b) && x == sx.max(l) && y == sy.max(t) {
        visit(s)
      }
    }
  })
}

///|
/// Calls `visit` with each square that meets `b` and has items: its level, its column and row.
fn Grid::squares(
  self : Grid,
  b : Box,
  visit : (Int32, Int32, Int32, Array[Spot]) -> Unit,
) -> Unit {
  for level, map in self.levels {
    if map.is_empty() {
      continue
    }
    let (l, t, r, bottom) = cells(b, level)
    let wide = (r - l + 1).to_double() * (bottom - t + 1).to_double()
    if wide > map.length().to_double() {
      map.each((k, spots) => {
        let x = (k >> 32).to_int()
        let y = k.to_int()
        if x >= l && x <= r && y >= t && y <= bottom {
          visit(level, x, y, spots)
        }
      })
    } else {
      for y in t..<=bottom {
        for x in l..<=r {
          if map.get(cell_key(x, y)) is Some(spots) {
            visit(level, x, y, spots)
          }
        }
      }
    }
  }
}
