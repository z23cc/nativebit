///|
/// A plain model: an array of clips and tracks. Every rule is written the slow way.
priv struct Rng {
  mut s : UInt64
}

///|
fn Rng::next(self : Rng, n : Int32) -> Int32 {
  self.s = self.s * 6364136223846793005UL + 1442695040888963407UL
  ((self.s >> 33) % n.to_int64().reinterpret_as_uint64()).to_int()
}

///|
fn model_find(cs : Array[Clip], k : UInt64) -> Clip? {
  cs.iter().find_first(c => c.key == k)
}

///|
fn model_valid(ts : Array[Track], cs : Array[Clip], min : Int64) -> Bool {
  for c in cs {
    if c.start < 0L ||
      c.length < min ||
      c.source_in < 0L ||
      c.source_in + c.length > c.source_length ||
      c.start + c.length > 9007199254740991L {
      return false
    }
  }
  for i, a in cs {
    for j in (i + 1)..<cs.length() {
      let b = cs[j]
      if a.track == b.track {
        let t = ts.iter().find_first(t => t.key == a.track).unwrap()
        if !t.overlap &&
          a.start < b.start + b.length &&
          b.start < a.start + a.length {
          return false
        }
      }
    }
  }
  true
}

///|
/// What the edit should give, or None when it should be refused.
fn model_edit(
  ts : Array[Track],
  cs : Array[Clip],
  keys : Array[UInt64],
  action : Action,
  d : Int64,
  ripple : Bool,
  min : Int64,
) -> Array[Clip]? {
  let row = (k : UInt64) => {
    let mut r = -1
    for i, t in ts {
      if t.key == k {
        r = i
      }
    }
    r
  }
  let out = cs.copy()
  let touched = []
  for k in keys {
    guard model_find(cs, k) is Some(c) else { return None }
    if c.locked || ts[row(c.track)].locked {
      return None
    }
    let after = match action {
      Move(by) => {
        let r = row(c.track) + by
        if r < 0 || r >= ts.length() || ts[r].locked {
          return None
        }
        { ..c, start: c.start + d, track: ts[r].key, }
      }
      Left =>
        if ripple {
          { ..c, source_in: c.source_in + d, length: c.length - d, }
        } else {
          {
            ..c,
            start: c.start + d,
            source_in: c.source_in + d,
            length: c.length - d,
          }
        }
      Right => { ..c, length: c.length + d, }
    }
    touched.push(k)
    for i, o in out {
      if o.key == k {
        out[i] = after
      }
    }
    if ripple && !(action is Move(_)) && d != 0L {
      let shift = after.length - c.length
      for i, o in out {
        if o.track == c.track &&
          o.key != k &&
          (o.start > c.start || (o.start == c.start && o.key > c.key)) {
          if o.locked {
            return None
          }
          out[i] = { ..o, start: o.start + shift, }
        }
      }
    }
  }
  if model_valid(ts, out, min) {
    Some(out)
  } else {
    None
  }
}

///|
fn by_key(cs : Array[Clip]) -> Array[Clip] {
  let c = cs.copy()
  c.sort_by((a, b) => a.key.compare(b.key))
  c
}

///|
fn show(cs : Array[Clip]) -> String {
  by_key(cs)
  .map(c => {
    "k\{c.key} t\{c.track} [\{c.start},\{c.start+c.length}) in\{c.source_in}/\{c.source_length} l=\{c.locked}"
  })
  .join("; ")
}

///|
test "random edits against a plain model" {
  let r : Rng = { s: 20261223UL, }
  let mut accepted = 0
  let mut refused = 0
  let mut ripples = 0
  let mut groups = 0
  for round in 0..<4000 {
    let nt = 1 + r.next(4)
    let ts = Array::makei(nt, i => {
      Track::new(
        (100 + i).to_uint64(),
        "t",
        locked=r.next(8) == 0,
        overlap=r.next(3) == 0,
      )
    })
    let min = (1 + r.next(3)).to_int64()
    let cs = []
    let mut key = 0UL
    for t in ts {
      let mut at = r.next(6).to_int64()
      for _ in 0..<r.next(7) {
        let len = min + r.next(9).to_int64()
        let si = r.next(5).to_int64()
        key += 1UL
        // Keys are not in the order of time.
        cs.push(
          Clip::new(
            key * 7919UL % 1009UL,
            t.key,
            "c",
            at,
            len,
            source_in=si,
            source_length=si + len + r.next(6).to_int64(),
            locked=r.next(14) == 0,
          ),
        )
        at = if t.overlap {
          at + r.next(5).to_int64()
        } else {
          at + len + r.next(6).to_int64()
        }
      }
    }
    if cs.is_empty() {
      continue
    }
    let mut d = Document::new(ts, cs, minimum=min, length=r.next(60).to_int64())
    let first = d
    let mut model = cs.copy()
    let undo = []
    for _ in 0..<12 {
      let ripple = r.next(2) == 0
      let action = match r.next(3) {
        0 => Move(r.next(5) - 2)
        1 => Left
        _ => Right
      }
      let keys = []
      let n = if action is Move(_) { 1 + r.next(4) } else { 1 }
      for _ in 0..<n {
        let k = model[r.next(model.length())].key
        if !keys.contains(k) {
          keys.push(k)
        }
      }
      let delta = (r.next(21) - 10).to_int64()
      let want = model_edit(ts, model, keys, action, delta, ripple, min)
      let before = d
      let snapshot = show(d.clips())
      let got : Edit? = Some(d.plan(keys, action, delta, ripple~)) catch {
        _ => None
      }
      match (want, got) {
        (Some(w), Some(e)) => {
          accepted += 1
          if ripple && !(action is Move(_)) {
            ripples += 1
          }
          if keys.length() > 1 {
            groups += 1
          }
          d = d.apply(e)
          if by_key(d.clips()) != by_key(w) {
            fail(
              "round \{round} differs\nbefore \{snapshot}\nwant \{show(w)}\ngot \{show(d.clips())}",
            )
          }
          // The original did not change under the new one.
          assert_eq(show(before.clips()), snapshot)
          // Undo gives the exact document, its length and its index too.
          let back = d.apply(e.inverse())
          assert_true(back.clips() == before.clips())
          assert_eq(back.length, before.length)
          for c in before.clips() {
            assert_true(back.clip(c.key) == Some(c))
          }
          // The incremental index is the one a rebuild makes.
          let re = Document::new(
            ts,
            d.clips(),
            minimum=min,
            length=first.extent,
          )
          assert_eq(re.length, d.length)
          for i, l in d.lanes {
            assert_true(l.items == re.lanes[i].items)
            assert_true(l.max_end == re.lanes[i].max_end)
            assert_true(l.tree == re.lanes[i].tree)
            assert_eq(l.last_lock, re.lanes[i].last_lock)
          }
          // The locked keep still.
          for c in before.clips() {
            if c.locked || ts.iter().any(t => t.key == c.track && t.locked) {
              assert_true(d.clip(c.key) == Some(c))
            }
          }
          undo.push(e.inverse())
          model = w
        }
        (None, None) => refused += 1
        (Some(_), None) => {
          let why = try {
            ignore(d.plan(keys, action, delta, ripple~))
            "?"
          } catch {
            Locked(k) => "Locked \{k}"
            Overlap(k) => "Overlap \{k}"
            Bounds(k) => "Bounds \{k}"
            _ => "other"
          }
          fail(
            "round \{round} refused a legal edit \{why} delta \{delta} ripple \{ripple} keys \{keys.map(k => k.to_string()).join(",")}\n\{snapshot}",
          )
        }
        (None, Some(_)) =>
          fail(
            "round \{round} accepted an illegal edit delta \{delta} ripple \{ripple} keys \{keys.map(k => k.to_string()).join(",")}\n\{snapshot}",
          )
      }
      // Queries against the model.
      let m = Mapping::new(60, 400, scale=1).bound(d)
      let f = r.next(50).to_int64()
      let x = f.to_double() + 0.25
      let row = r.next(nt)
      let want_hit = {
        let mut best : Clip? = None
        for c in d.lanes[row].items {
          if c.start <= m.origin + f && c.start + c.length > m.origin + f {
            best = Some(c)
          }
        }
        best
      }
      let y = m.y(row) + 5
      assert_true(d.hit(m, x, y) == want_hit)
      let a = r.next(50).to_int64()
      let b = r.next(50).to_int64()
      let picked = d.box(a, b, 0, nt - 1, [])
      let want_box = model.filter(c => {
        c.start <= a.max(b) && c.start + c.length > a.min(b)
      })
      assert_eq(picked.length(), want_box.length())
      for c in want_box {
        assert_true(picked.contains(c.key))
      }
      let seen = []
      let mz = Mapping::new(20, 400, scale=1, origin=f).bound(d)
      mz.visible(d.lanes[row], 0L, 0, (c, _, _) => seen.push(c.key))
      let want_seen = d.lanes[row].items.filter(c => {
        c.start + c.length > mz.origin && c.start < mz.origin + 20L
      })
      let columns = Map([])
      for c in want_seen {
        columns[c.start.max(mz.origin - 1L)] = true
      }
      assert_eq(seen.length(), columns.length())
      for k in seen {
        assert_true(want_seen.contains(d.clip(k).unwrap()))
      }
      // Jump goes to the next edge. The playhead is never past the end.
      let f = f.min(d.length)
      let edges = [0L, d.length]
      for c in model {
        edges.push(c.start)
        edges.push(c.start + c.length)
      }
      let next = edges
        .iter()
        .filter(e => e > f)
        .fold(init=d.length, (p, e) => p.min(e))
      assert_eq(d.jump(f, true), next.min(d.length))
      let prev = edges
        .iter()
        .filter(e => e < f)
        .fold(init=0L, (p, e) => p.max(e))
      assert_eq(d.jump(f, false), prev)
    }
    // All the way back.
    while undo.pop() is Some(e) {
      d = d.apply(e)
    }
    assert_true(d.clips() == first.clips())
    assert_eq(d.length, first.length)
  }
  println(
    "accepted \{accepted} refused \{refused} ripples \{ripples} groups \{groups}",
  )
}

///|
test "limits do not wrap" {
  let big = 9007199254740991L
  let t = [Track::new(1UL, "a"), Track::new(2UL, "b", overlap=true)]
  let d = Document::new(t, [
    Clip::new(1UL, 1UL, "x", big - 10L, 10L),
    Clip::new(2UL, 1UL, "y", 0L, 5L),
    Clip::new(3UL, 2UL, "z", 0L, big),
  ])
  let mut bad = 0
  for k in [1UL, 2UL, 3UL] {
    for a in [Move(0), Move(1), Move(-1), Left, Right] {
      for ripple in [false, true] {
        for
          v in [
            1L,
            -1L,
            big,
            -big,
            big - 1L,
            9223372036854775807L,
            -9223372036854775807L - 1L,
          ] {
          let e : Edit? = Some(d.plan([k], a, v, ripple~)) catch { _ => None }
          if e is Some(e) {
            let n = d.apply(e)
            for c in n.clips() {
              if c.start < 0L ||
                c.start + c.length > big ||
                c.length < 1L ||
                c.source_in < 0L {
                bad += 1
              }
            }
          }
        }
      }
    }
  }
  assert_eq(bad, 0)
  for w in [0.0, 1.0, 800.0] {
    for s in [0.0, 1.0e-300, 1.0e-16, 1.0, 128.0, 1.0e300] {
      let m = Mapping::new(w, 100, scale=s, origin=big).bound(d)
      let z = m.zoom(d, w / 2, 0).zoom(d, w, 1.0e300).pan(d, 1.0e300, 1.0e300)
      for x in [-1.0e300, 0.0, 400.0, 1.0e300] {
        assert_true(m.frame(x) >= 0L && m.frame(x) <= big)
        assert_true(z.frame(x) >= 0L && z.frame(x) <= big)
        d.hit(z, x, 10) |> ignore
      }
      let m = m.zoom(d, 0, 1)
      let (a, b) = ticks(30L, m.scale)
      assert_true(b > 0L && a > 0L)
      // Ticks drawn in the view.
      assert_true(m.width / (b.to_double() * m.scale) < 400)
    }
  }
}

///|
test "snapping against every edge" {
  let r : Rng = { s: 77UL, }
  let mut snapped = 0
  let mut free = 0

  for round in 0..<20000 {
    let nt = 1 + r.next(3)
    let ts = Array::makei(nt, i => {
      Track::new((100 + i).to_uint64(), "t", overlap=r.next(3) == 0)
    })
    let cs = []
    let mut key = 0UL
    for t in ts {
      let mut at = r.next(40).to_int64()
      for _ in 0..<r.next(6) {
        let len = 1L + r.next(60).to_int64()
        key += 1UL
        cs.push(Clip::new(key * 7919UL % 1009UL, t.key, "c", at, len))
        at = if t.overlap {
          at + r.next(40).to_int64()
        } else {
          at + len + r.next(50).to_int64()
        }
      }
    }
    if cs.is_empty() {
      continue
    }
    let marks = Array::makei(r.next(4), i => {
      (
        { key: i.to_uint64(), name: "m", frame: r.next(300).to_int64(), } :
        Marker)
    })
    let d = Document::new(ts, cs, markers=marks)
    let ripple = r.next(2) == 0
    let action = match r.next(3) {
      0 => Move(0)
      1 => Left
      _ => Right
    }
    let moving = []
    for _ in 0..<(if action is Move(_) { 1 + r.next(3) } else { 1 }) {
      let c = cs[r.next(cs.length())]
      if !moving.contains(c) {
        moving.push(c)
      }
    }
    let scale = [0.05, 0.4, 1.0, 2.0, 7.0, 128.0][r.next(6)]
    let m = Mapping::new(484, 200, scale~).bound(d)
    let head = r.next(300).to_int64()
    let delta = (r.next(121) - 60).to_int64()
    let trim = ripple && !(action is Move(_))
    // Every target that does not move with the edit.
    let targets = () => {
      let out = [0L, head]
      for k in marks {
        out.push(k.frame)
      }
      for c in cs {
        if moving.contains(c) {
          continue
        }
        let own = trim && c.track == moving[0].track
        if own && order(c, moving[0]) > 0 {
          continue
        }
        out.push(c.start)
        out.push(c.end())
      }
      out
    }
    let best = () => {
      let mut b : Int64? = None
      for c in moving {
        // The edge on screen: a ripple trim of the start moves the end the other way.
        let edges = match action {
          Move(_) => [c.start + delta, c.end() + delta]
          Right => [c.end() + delta]
          Left => [if ripple { c.end() - delta } else { c.start + delta }]
        }
        for e in edges {
          for t in targets() {
            let gap = (t - e).abs()
            if gap.to_double() * scale <= 6 && (b is None || gap < b.unwrap()) {
              b = Some(gap)
            }
          }
        }
      }
      b
    }
    let (got, guide) = d.snap(m, moving, action, delta, head, ripple~)
    let moved = (got - delta).abs()
    match (best(), guide) {
      (None, None) => {
        assert_eq(got, delta)
        free += 1
      }
      (Some(g), Some(at)) => {
        if g != moved {
          fail("round \{round}: nearest \{g}, snapped by \{moved}")
        }
        // The guide is on an edge after the edit.
        let on = moving
          .iter()
          .any(c => {
            match action {
              Move(_) => c.start + got == at || c.end() + got == at
              Right => c.end() + got == at
              Left =>
                if ripple {
                  c.end() - got == at
                } else {
                  c.start + got == at
                }
            }
          })
        assert_true(on)
        snapped += 1
      }
      _ =>
        fail(
          "round \{round}: guide \{guide is Some(_)}, model \{best() is Some(_)}",
        )
    }
  }
  assert_true(snapped > 0 && free > 0)
}
