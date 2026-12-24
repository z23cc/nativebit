///|
#derive(Eq)
pub struct Mapping {
  priv density : Double
  priv offsets : Array[Double]
  origin : Int64
  scale : Double
  width : Double
  scroll : Double
  height : Double
}

///|
const Row : Double = 44.0

///|
pub fn Mapping::new(
  width : Double,
  height : Double,
  scale~ : Double = 2.0,
  origin~ : Int64 = 0L,
  scroll~ : Double = 0.0,
) -> Mapping {
  {
    density: 1,
    offsets: [],
    width: width.max(1),
    height: height.max(1),
    scale: scale.max(1.0e-16).min(128),
    origin: origin.max(0L).min(Limit),
    scroll: scroll.max(0),
  }
}

///|
pub fn Mapping::x(self : Mapping, f : Int64) -> Double {
  (f - self.origin).to_double() * self.scale
}

///|
pub fn Mapping::frame(self : Mapping, x : Double) -> Int64 {
  (self.origin +
  (x / self.scale)
  .round()
  .max(-Limit.to_double())
  .min(Limit.to_double())
  .to_int64())
  .max(0L)
  .min(Limit)
}

///|
fn Mapping::row(self : Mapping, y : Double) -> Int32 {
  if self.offsets.is_empty() {
    return ((self.scroll + y) / Row).floor().to_int()
  }
  lower(self.offsets.length(), i => self.offsets[i] > self.scroll + y) - 1
}

///|
fn Mapping::y(self : Mapping, row : Int32) -> Double {
  self.offsets.get(row).unwrap_or(row.to_double() * Row) - self.scroll
}

///|
fn Mapping::bound(self : Mapping, d : Document) -> Mapping {
  let bottom = (d.offsets[d.lanes.length()] - self.height).max(0)
  let span = (self.width / self.scale).floor().min(Limit.to_double()).to_int64()
  {
    ..self,
    offsets: d.offsets,
    origin: self.origin.min((d.length - span).max(0L)).max(0L),
    scroll: self.scroll.min(bottom).max(0),
  }
}

///|
pub fn Mapping::zoom(
  self : Mapping,
  d : Document,
  x : Double,
  factor : Double,
) -> Mapping {
  let min_scale = 0.01.min(self.width / d.length.max(1L).to_double())
  if factor == 0 {
    return {
      ..self,
      origin: 0L,
      scale: (self.width / d.length.max(1L).to_double()).min(128),
    }.bound(d)
  }
  let scale = (self.scale * factor).max(min_scale).min(128)
  let next = { ..self, scale, origin: 0L, }
  { ..next, origin: self.frame(x) - next.frame(x), }.bound(d)
}

///|
fn Mapping::pan(
  self : Mapping,
  d : Document,
  dx : Double,
  dy : Double,
) -> Mapping {
  { ..self, origin: self.frame(dx), scroll: self.scroll + dy, }.bound(d)
}

///|
fn Mapping::reveal(
  self : Mapping,
  d : Document,
  f : Int64,
  r : Int32?,
) -> Mapping {
  let x = self.x(f)
  let dx = if x < 0 || x >= self.width { x - self.width * 0.25 } else { 0.0 }
  let dy = match r {
    None => 0.0
    Some(i) => self.y(i).min(0) + (self.y(i + 1) - self.height).max(0)
  }
  self.pan(d, dx, dy)
}

///|
pub fn timecode(frame : Int64, rate : Int32) -> String {
  let fps = rate.max(1).to_int64()
  let sec = frame / fps
  let pad = (n : Int64) => if n < 10L { "0\{n}" } else { "\{n}" }
  "\{pad(sec/3600L)}:\{pad(sec/60L%60L)}:\{pad(sec%60L)}:\{pad(frame%fps)}"
}

///|
fn Document::near(
  self : Document,
  f : Int64,
  skip : Map[UInt64, Bool],
  visit : (Int64) -> Unit,
  suffix? : Clip,
) -> Unit {
  let i = lower(self.markers.length(), i => self.markers[i].frame >= f)
  if i > 0 {
    visit(self.markers[i - 1].frame)
  }
  if i < self.markers.length() {
    visit(self.markers[i].frame)
  }
  for l in self.lanes {
    for end in [false, true] {
      let items = if end { l.ends } else { l.items }
      let edge = (i : Int32) => {
        if end {
          items[i].end()
        } else {
          items[i].start
        }
      }
      let n = match suffix {
        Some(c) if c.track == l.track.key =>
          if l.track.overlap && end {
            items.length()
          } else {
            lower(items.length(), i => order(items[i], c) >= 0)
          }
        _ => items.length()
      }
      let p = lower(n, i => edge(i) >= f)
      for j = p; j < n; j = j + 1 {
        if !skip.contains(items[j].key) &&
          (match suffix {
            Some(c) if c.track == l.track.key => order(items[j], c) < 0
            _ => true
          }) {
          visit(edge(j))
          break
        }
      }
      for j = p - 1; j >= 0; j = j - 1 {
        if !skip.contains(items[j].key) &&
          (match suffix {
            Some(c) if c.track == l.track.key => order(items[j], c) < 0
            _ => true
          }) {
          visit(edge(j))
          break
        }
      }
    }
  }
}

///|
fn Document::jump(self : Document, f : Int64, forward : Bool) -> Int64 {
  let mut best = if forward { self.length } else { 0L }
  self.near(if forward { f + 1L } else { f }, Map([]), v => {
    if forward && v > f {
      best = best.min(v)
    }
    if !forward && v < f {
      best = best.max(v)
    }
  })
  best
}

///|
fn Document::snap(
  self : Document,
  m : Mapping,
  clips : Array[Clip],
  action : Action,
  delta : Int64,
  head : Int64,
  ripple~ : Bool = false,
) -> (Int64, Int64?) {
  let trimming = ripple && !(action is Move(_))
  let reverse = trimming && action == Left
  let delta = if reverse { -delta } else { delta }
  let skip = Map([])
  for c in clips {
    skip[c.key] = true
  }
  let mut best = Limit
  let mut guide = None
  for c in clips {
    let edges = match action {
      Left => [if reverse { c.end() } else { c.start }]
      Right => [c.end()]
      Move(_) => [c.start, c.end()]
    }
    for edge in edges {
      let f = edge + delta
      let consider = (v : Int64) => {
        let diff = v - f
        if diff.abs() < best.abs() && diff.abs().to_double() * m.scale <= 6 {
          best = diff
          guide = Some(v)
        }
      }
      consider(head)
      consider(0L)
      self.near(
        f,
        skip,
        consider,
        suffix?=if trimming { Some(c) } else { None },
      )
    }
  }
  let adjusted = if guide is Some(_) { delta + best } else { delta }
  (if reverse { -adjusted } else { adjusted }, guide)
}
