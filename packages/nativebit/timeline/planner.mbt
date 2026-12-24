///|
#derive(Eq)
pub(all) enum Action {
  Move(Int32)
  Left
  Right
}

///|
priv struct Plan {
  batch : (Group, Int32, Int64)?
  changes : Array[Change]
  suffix : (Lane, Int32, Int64)?
}

///|
fn Plan::finish(self : Plan) -> Edit {
  if self.batch is Some((g, by, delta)) {
    let d = g.source
    let changes = g.keys.map(key => {
      let before = d.clip(key).unwrap()
      {
        key,
        before,
        after: {
          ..before,
          start: before.start + delta,
          track: d.lanes[d.rows[before.track] + by].track.key,
        },
      }
    })
    return { changes, added: [], removed: [], guards: [], reverse: [], }
  }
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
  let guards = if self.suffix is Some(_) {
    [{ anchor: changes[0].before, count: changes.length(), }]
  } else {
    []
  }
  {
    changes,
    added: [],
    removed: [],
    guards,
    reverse: guards.map(g => {
      ..g,
      count: changes.filter(c => order(c.after, g.anchor) >= 0).length(),
    }),
  }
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
          l.latest(i, l.items.length()) + shift > Limit {
          raise Bounds(k)
        }
      }
      return { batch: None, changes, suffix: Some((l, i, shift)), }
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
  { batch: None, changes, suffix: None, }
}

///|
pub(all) enum Command {
  Split(UInt64, Int64)
  Remove(Array[UInt64])
  Insert(Array[Clip])
}

///|
pub fn Edit::inserted(self : Edit) -> Array[Clip] {
  self.added.copy()
}

///|
pub fn Edit::deleted(self : Edit) -> Array[Clip] {
  self.removed.copy()
}

///|
pub fn Document::edit(
  self : Document,
  cmd : Command,
  new_key? : UInt64,
  ripple~ : Bool = false,
) -> Edit raise Problem {
  let changes = []
  let added = []
  let removed = []
  let guards = []
  let reverse = []
  match cmd {
    Split(k, at) => {
      guard self.clip(k) is Some(c) else { raise Missing(k) }
      guard new_key is Some(key) else { raise InvalidGesture }
      if c.locked {
        raise Locked(k)
      }
      if at <= c.start || at >= c.end() {
        raise Bounds(k)
      }
      let length = at - c.start
      changes.push({ key: k, before: c, after: { ..c, length, }, })
      added.push({
        ..c,
        key,
        start: at,
        length: c.length - length,
        source_in: c.source_in + length,
      })
    }
    Insert(cs) => added.append(cs)
    Remove(keys) => {
      let selected = Map([])
      let rows = Map([])
      for k in keys {
        guard self.clip(k) is Some(c) else { raise Missing(k) }
        if selected.contains(k) {
          raise Duplicate(k)
        }
        selected[k] = true
        removed.push(c)
        rows[c.track] = true
      }
      if ripple {
        for track, _ in rows {
          let items = self.lanes[self.rows[track]].items
          let mut shift = 0L

          let mut anchor = None
          for i, c in items {
            if selected.contains(c.key) {
              if shift == 0L {
                guards.push({ anchor: c, count: items.length() - i, })
                anchor = Some(c)
              }
              if c.length > Limit - shift {
                raise Bounds(c.key)
              }
              shift += c.length
            } else if shift > 0L {
              if c.locked {
                raise Locked(c.key)
              }
              changes.push({
                key: c.key,
                before: c,
                after: { ..c, start: c.start - shift, },
              })
            }
          }
          if anchor is Some(a) {
            reverse.push({
              anchor: a,
              count: changes
              .filter(v => v.after.track == track && order(v.after, a) >= 0)
              .length(),
            })
          }
        }
      }
    }
  }
  let edit = { changes, added, removed, guards, reverse, }
  ignore(self.apply(edit))
  edit
}
