///|
/// The moving lanes and stationary targets stay fixed between document updates.
priv struct Group {
  source : Document
  targets : Document
  lanes : Map[Int32, Lane]
  edges : Array[Clip]
  keys : Array[UInt64]
  locked : UInt64?
}

///|
fn Document::group(
  self : Document,
  clips : Array[Clip],
  anchor : Clip,
) -> Group raise Problem {
  let keys = []
  let by_row : Map[Int32, Array[Clip]] = Map([])
  let selected = Map([])
  let mut locked = None
  let mut a = Limit
  let mut b = 0L
  for old in clips {
    guard self.clip(old.key) is Some(c) else { raise Stale(old.key) }
    if c.locked {
      locked = Some(c.key)
    }
    a = a.min(c.start)
    b = b.max(c.end())
    keys.push(c.key)
    selected[c.key] = true
    let r = self.rows[c.track]
    if !by_row.contains(r) {
      by_row[r] = []
    }
    by_row[r].push(c)
  }
  let lanes = Map([])
  let rest = self.lanes.copy()
  for r, items in by_row {
    let l = rest[r]
    lanes[r] = lane(l.track, items)
    rest[r] = lane(l.track, l.items.filter(c => !selected.contains(c.key)))
  }
  {
    source: self,
    targets: { ..self, lanes: rest, },
    lanes,
    keys,
    locked,
    edges: [anchor, { ..anchor, start: a, length: b - a, }],
  }
}

///|
fn Group::translate(
  self : Group,
  by : Int32,
  delta : Int64,
) -> Plan raise Problem {
  if self.locked is Some(k) {
    raise Locked(k)
  }
  let d = self.source
  let span = self.edges[1]
  if span.start + delta < 0L || span.end() + delta > Limit {
    raise Bounds(span.key)
  }
  for r, l in self.lanes {
    let row = r + by
    guard row >= 0 && row < d.lanes.length() else { raise Bounds(l.track.key) }
    let dest = self.targets.lanes[row]
    if dest.track.locked || l.track.locked {
      raise Locked(dest.track.key)
    }
    if !dest.track.overlap {
      if l.track.overlap {
        for i in 1..<l.items.length() {
          if l.items[i - 1].end() > l.items[i].start {
            raise Overlap(l.items[i].key)
          }
        }
      }
      if !dest.items.is_empty() {
        let mut i = 0
        let mut j = 0
        while i < l.items.length() && j < dest.items.length() {
          let a = l.items[i]
          let b = dest.items[j]
          if a.end() + delta <= b.start {
            i = l.first(b.start - delta)
          } else if b.end() <= a.start + delta {
            j = dest.first(a.start + delta)
          } else {
            raise Overlap(a.key)
          }
        }
      }
    }
  }
  let c = self.edges[0]
  let after = {
    ..c,
    start: c.start + delta,
    track: d.lanes[d.rows[c.track] + by].track.key,
  }
  {
    changes: if c == after {
      []
    } else {
      [{ key: c.key, before: c, after, }]
    },
    suffix: None,
    batch: Some((self, by, delta)),
  }
}
