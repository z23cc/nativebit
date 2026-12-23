///|
#derive(Eq)
pub(all) enum Action {
  Move(Int32)
  Left
  Right
}

///|
priv struct Plan {
  changes : Array[Change]
  suffix : (Lane, Int32, Int64)?
}

///|
fn Plan::finish(self : Plan) -> Edit {
  let changes = self.changes.copy()
  if self.suffix is Some((l, i, d)) {
    for j in i..<l.items.length() {
      let c = l.items[j]
      changes.push({
        key: c.key,
        before: c,
        after: { ..c, start: c.start + d, },
      })
    }
  }
  { changes, }
}

///|
pub fn Document::plan(
  self : Document,
  keys : Array[UInt64],
  action : Action,
  delta : Int64,
  ripple~ : Bool = false,
) -> Edit raise Problem {
  self.preview(keys, action, delta, ripple).finish()
}

///|
fn Document::preview(
  self : Document,
  keys : Array[UInt64],
  action : Action,
  d : Int64,
  ripple : Bool,
) -> Plan raise Problem {
  guard keys.length() > 0 && d >= -Limit && d <= Limit else {
    raise InvalidGesture
  }
  if !(action is Move(_)) && keys.length() != 1 {
    raise InvalidGesture
  }
  let moving : Map[UInt64, Bool] = Map([])
  let changes = []
  for k in keys {
    if moving.contains(k) {
      raise Duplicate(k)
    }
    moving[k] = true
    guard self.clip(k) is Some(c) else { raise Missing(k) }
    let row = self.rows[c.track]
    let l = self.lanes[row]
    if c.locked || l.track.locked {
      raise Locked(k)
    }
    let after = match action {
      Move(by) => {
        if by < -row || by >= self.lanes.length() - row {
          raise Bounds(k)
        }
        let target = self.lanes[row + by].track
        if target.locked {
          raise Locked(target.key)
        }
        { ..c, start: c.start + d, track: target.key, }
      }
      Left =>
        {
          ..c,
          start: if ripple {
            c.start
          } else {
            c.start + d
          },
          source_in: c.source_in + d,
          length: c.length - d,
        }
      Right => { ..c, length: c.length + d, }
    }
    after.check(self.minimum)
    if after == c {
      continue
    }
    changes.push({ key: k, before: c, after, })
    if ripple && !(action is Move(_)) {
      let i = lower(l.items.length(), i => order(l.items[i], c) > 0)
      let shift = after.length - c.length
      if l.last_lock >= i {
        raise Locked(l.items[l.last_lock].key)
      }
      if i < l.items.length() {
        if l.items[i].start + shift < 0L ||
          l.ends[l.ends.length() - 1].end() + shift > Limit {
          raise Bounds(k)
        }
        return { changes, suffix: Some((l, i, shift)), }
      }
    }
  }
  let groups : Map[UInt64, Array[Clip]] = Map([])
  for change in changes {
    let c = change.after
    let l = self.lanes[self.rows[c.track]]
    if l.track.overlap {
      continue
    }
    for i = l.first(c.start)
        i < l.items.length() && l.items[i].start < c.end()
        i = i + 1 {
      if !moving.contains(l.items[i].key) {
        raise Overlap(c.key)
      }
    }
    if !groups.contains(c.track) {
      groups[c.track] = []
    }
    groups[c.track].push(c)
  }
  for _, items in groups {
    items.sort_by(order)
    for i in 1..<items.length() {
      if items[i - 1].end() > items[i].start {
        raise Overlap(items[i].key)
      }
    }
  }
  { changes, suffix: None, }
}
