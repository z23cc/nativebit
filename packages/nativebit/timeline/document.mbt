///|
#derive(Eq, Debug)
pub suberror Problem {
  Duplicate(UInt64)
  Missing(UInt64)
  Locked(UInt64)
  Bounds(UInt64)
  Overlap(UInt64)
  Stale(UInt64)
  InvalidGesture
}

///|
#derive(Eq)
pub(all) enum Color {
  Semantic(@widgets.Tone)
  Custom(@nb.Color)
}

///|
#derive(Eq)
pub(all) struct Track {
  height : Double
  color : Color
  key : UInt64
  name : String
  locked : Bool
  muted : Bool
  overlap : Bool
}

///|
pub fn Track::new(
  key : UInt64,
  name : String,
  locked~ : Bool = false,
  muted~ : Bool = false,
  overlap~ : Bool = false,
  height~ : Double = 44,
  color~ : Color = Semantic(Accent),
) -> Track {
  { key, name, locked, muted, overlap, height, color, }
}

///|
#derive(Eq)
pub(all) struct Clip {
  color : Color?
  key : UInt64
  track : UInt64
  name : String
  start : Int64
  length : Int64
  source_in : Int64
  source_length : Int64
  locked : Bool
}

///|
const Limit : Int64 = 9007199254740991L

///|
pub fn Clip::new(
  key : UInt64,
  track : UInt64,
  name : String,
  start : Int64,
  length : Int64,
  source_in~ : Int64 = 0L,
  source_length~ : Int64 = 9007199254740991L,
  locked~ : Bool = false,
  color? : Color,
) -> Clip {
  { color, key, track, name, start, length, source_in, source_length, locked, }
}

///|
fn Clip::end(self : Clip) -> Int64 {
  self.start + self.length
}

///|
fn Clip::check(self : Clip, min : Int64) -> Unit raise Problem {
  if self.start < 0L ||
    self.length < min ||
    self.start > Limit - self.length ||
    self.source_length < 0L ||
    self.source_length > Limit ||
    self.source_in < 0L ||
    self.source_in > self.source_length - self.length {
    raise Bounds(self.key)
  }
}

///|
#derive(Eq)
pub(all) struct Marker {
  key : UInt64
  name : String
  frame : Int64
}

///|
priv struct Lane {
  track : Track
  items : Array[Clip]
  max_end : Array[Int64]
  ends : Array[Clip]
  last_lock : Int32
  tree : Array[Int64]
}

///|
fn order(a : Clip, b : Clip) -> Int32 {
  if a.start == b.start {
    a.key.compare(b.key)
  } else {
    a.start.compare(b.start)
  }
}

///|
fn lane(track : Track, items : Array[Clip]) -> Lane raise Problem {
  items.sort_by(order)
  let max_end = []
  let mut end = 0L
  let mut last_lock = -1
  for i, c in items {
    if !track.overlap && c.start < end {
      raise Overlap(c.key)
    }
    end = end.max(c.end())
    max_end.push(end)
    if c.locked {
      last_lock = i
    }
  }
  let ends = items.copy()
  if track.overlap {
    ends.sort_by((a, b) => a.end().compare(b.end()))
  }
  let n = items.length()
  let tree = if track.overlap { Array::make(2 * n, 0L) } else { [] }
  if track.overlap {
    for i, c in items {
      tree[i + n] = c.end()
    }
    for i = n - 1; i > 0; i = i - 1 {
      tree[i] = tree[2 * i].max(tree[2 * i + 1])
    }
  }
  { track, items, max_end, ends, last_lock, tree, }
}

///|
/// Range maximum for overlapping clips, where one long clip can hide many short ones.
fn Lane::latest(self : Lane, a : Int32, b : Int32) -> Int64 {
  if !self.track.overlap {
    return self.items[b - 1].end()
  }
  let mut lo = a + self.items.length()
  let mut hi = b + self.items.length()
  let mut best = 0L
  while lo < hi {
    if lo % 2 == 1 {
      best = best.max(self.tree[lo])
      lo = lo + 1
    }
    if hi % 2 == 1 {
      hi = hi - 1
      best = best.max(self.tree[hi])
    }
    lo = lo / 2
    hi = hi / 2
  }
  best
}

///|
fn Lane::next(self : Lane, i : Int32, left : Int64) -> Int32 {
  let n = self.items.length()
  if i >= n || self.items[i].end() > left {
    return i
  }
  i + lower(n - i, j => self.latest(i, i + j + 1) > left)
}

///|
fn lower(n : Int32, p : (Int32) -> Bool) -> Int32 {
  let mut lo = 0
  let mut hi = n
  while lo < hi {
    let mid = (lo + hi) / 2
    if p(mid) {
      hi = mid
    } else {
      lo = mid + 1
    }
  }
  lo
}

///|
fn Lane::first(self : Lane, f : Int64) -> Int32 {
  lower(self.items.length(), i => self.max_end[i] > f)
}

///|
pub struct Document {
  priv offsets : Array[Double]
  priv lanes : Array[Lane]
  priv rows : Map[UInt64, Int32]
  priv index : @hashmap.HashMap[UInt64, Clip]
  priv markers : Array[Marker]
  minimum : Int64
  length : Int64
  priv extent : Int64
}

///|
fn duration(lanes : Array[Lane], extent : Int64) -> Int64 {
  lanes.fold(init=extent, (n, l) => n.max(l.max_end.last().unwrap_or(0L)))
}

///|
pub fn Document::new(
  tracks : Array[Track],
  clips : Array[Clip],
  markers~ : Array[Marker] = [],
  minimum~ : Int64 = 1L,
  length~ : Int64 = 0L,
) -> Document raise Problem {
  if minimum < 1L || minimum > Limit || length < 0L || length > Limit {
    raise InvalidGesture
  }
  let rows : Map[UInt64, Int32] = Map([])
  let groups : Array[Array[Clip]] = Array::makei(tracks.length(), _ => [])
  let offsets = [0.0]
  for i, t in tracks {
    guard t.height >= 24 && t.height <= 100000 else { raise Bounds(t.key) }
    offsets.push(offsets[i] + t.height)
    if rows.contains(t.key) {
      raise Duplicate(t.key)
    }
    rows[t.key] = i
  }
  let mut index = @hashmap.HashMap::empty()
  for c in clips {
    if index.get(c.key) is Some(_) {
      raise Duplicate(c.key)
    }
    guard rows.get(c.track) is Some(i) else { raise Missing(c.track) }
    c.check(minimum)
    groups[i].push(c)
    index = index.insert(c.key, c)
  }
  let lanes = []
  for i, t in tracks {
    lanes.push(lane(t, groups[i]))
  }
  let seen : Map[UInt64, Bool] = Map([])
  let markers = markers.copy()
  for m in markers {
    if seen.contains(m.key) {
      raise Duplicate(m.key)
    }
    if m.frame < 0L || m.frame > Limit {
      raise Bounds(m.key)
    }
    seen[m.key] = true
  }
  markers.sort_by((a, b) => a.frame.compare(b.frame))
  let extent = length.max(if markers.last() is Some(m) { m.frame } else { 0L })
  {
    lanes,
    offsets,
    rows,
    index,
    markers,
    minimum,
    extent,
    length: duration(lanes, extent),
  }
}

///|
pub fn Document::clip(self : Document, key : UInt64) -> Clip? {
  self.index.get(key)
}

///|
pub fn Document::clips(self : Document) -> Array[Clip] {
  let out = []
  for l in self.lanes {
    out.append(l.items)
  }
  out
}

///|
#derive(Eq)
pub(all) struct Change {
  key : UInt64
  before : Clip
  after : Clip
}

///|
priv struct Guard {
  anchor : Clip
  count : Int32
}

///|
struct Edit {
  added : Array[Clip]
  removed : Array[Clip]
  guards : Array[Guard]
  reverse : Array[Guard]
  changes : Array[Change]
}

///|
pub fn Edit::changes(self : Edit) -> Array[Change] {
  self.changes.copy()
}

///|
pub fn Edit::inverse(self : Edit) -> Edit {
  {
    added: self.removed,
    removed: self.added,
    guards: self.reverse,
    reverse: self.guards,
    changes: self.changes.map(c => {
      key: c.key,
      before: c.after,
      after: c.before,
    }),
  }
}

///|
pub fn Document::apply(self : Document, edit : Edit) -> Document raise Problem {
  let lanes = self.lanes.copy()
  let mut index = self.index
  let groups : Map[Int32, Array[Clip]] = Map([])
  for g in edit.guards {
    guard self.rows.get(g.anchor.track) is Some(r) else {
      raise Stale(g.anchor.key)
    }
    let items = self.lanes[r].items
    if items.length() -
      lower(items.length(), i => order(items[i], g.anchor) >= 0) !=
      g.count {
      raise Stale(g.anchor.key)
    }
  }
  for c in edit.removed {
    if index.get(c.key) != Some(c) {
      raise Stale(c.key)
    }
    let row = self.rows[c.track]
    if c.locked || lanes[row].track.locked {
      raise Locked(c.key)
    }
    groups[row] = []
    index = index.remove(c.key)
  }
  for c in edit.added {
    if index.get(c.key) is Some(_) {
      raise Duplicate(c.key)
    }
    guard self.rows.get(c.track) is Some(row) else { raise Missing(c.track) }
    if lanes[row].track.locked || c.locked {
      raise Locked(c.key)
    }
    c.check(self.minimum)
    if !groups.contains(row) {
      groups[row] = []
    }
    groups[row].push(c)
    index = index.insert(c.key, c)
  }
  for change in edit.changes {
    let c = change.after
    if self.clip(c.key) != Some(change.before) {
      raise Stale(c.key)
    }
    c.check(self.minimum)
    for k in [change.before.track, c.track] {
      guard self.rows.get(k) is Some(i) else { raise Missing(k) }
      if lanes[i].track.locked {
        raise Locked(k)
      }
      if !groups.contains(i) {
        groups[i] = []
      }
    }
    groups[self.rows[c.track]].push(c)
    index = index.insert(c.key, c)
  }
  for i, items in groups {
    for c in lanes[i].items {
      if index.get(c.key) == Some(c) {
        items.push(c)
      }
    }
    lanes[i] = lane(lanes[i].track, items)
  }
  { ..self, lanes, index, length: duration(lanes, self.extent), }
}
