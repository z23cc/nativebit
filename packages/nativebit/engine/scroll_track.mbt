///|
/// The scroll and subject are generation-checked IDs. Only acceptance advances
/// the difference accumulator, even when a layout or a packet is retried.
struct ScrollTrack {
  source : StableId
  subject : StableId?
  difference : Bool
  vertical : Bool
  input : (Double, Double)
  output : (Double, Double)
  ease : Ease
  mut layout : Int32
  mut last : Double
  mut next : Double
  mut sum : Double
  mut pending : Double
  mut sample : Double?
  mut current : Double
  mut shown : Double
  mut outside : Bool
}

///|
pub fn ScrollTrack::new(
  source : StableId,
  subject : StableId?,
  difference~ : Bool,
  vertical~ : Bool,
  input~ : (Double, Double),
  output~ : (Double, Double),
  ease~ : Ease,
) -> ScrollTrack? {
  guard (input.1 - input.0).is_finite() &&
    input.0 != input.1 &&
    Float::from_double(output.0).is_finite() &&
    Float::from_double(output.1).is_finite() &&
    ease.valid() else {
    return None
  }
  Some({
    source,
    subject,
    difference,
    vertical,
    input,
    output,
    ease,
    layout: -1,
    last: 0,
    next: 0,
    sum: 0,
    pending: 0,
    sample: None,
    current: output.0,
    shown: output.0,
    outside: false,
  })
}

///|
pub fn ScrollTrack::get(self : ScrollTrack) -> Double {
  self.shown
}

///|
pub fn ScrollTrack::accept(self : ScrollTrack) -> Unit {
  self.last = self.next
  self.sum = self.pending
  self.shown = self.current
}

///|
/// An absolute child still contributes to its parent's scroll extent.
pub fn ScrollTrack::independent(
  self : ScrollTrack,
  s : Scene,
  target : StableId,
) -> Bool {
  s.is_valid(target) &&
  s.layouts[target.idx].grid.absolute is Some(_) &&
  target != self.source &&
  !s.is_ancestor_slot(target.idx, self.source.idx) &&
  !s.is_ancestor_slot(self.source.idx, target.idx)
}

///|
pub fn Scene::set_scroll_size(
  self : Scene,
  target : StableId,
  vertical : Bool,
  x : Double,
) -> Bool {
  guard self.is_valid(target) else { return false }
  let style = self.layouts[target.idx]
  let dim = Pt(Float::from_double(x.max(0)))
  self.set_layout(
    target,
    if vertical {
      style.with_h(dim)
    } else {
      style.with_w(dim)
    },
  )
}

///|
pub fn ScrollTrack::stage(self : ScrollTrack, s : Scene) -> Double? {
  let i = self.source.idx
  guard s.is_valid(self.source) else { return None }
  let vertical = self.vertical
  let rtl = !vertical && s.measure_cache[i].rtl
  let offset = if vertical {
    s.scroll_y[i]
  } else if rtl {
    s.max_scroll_d(i).0 - s.scroll_x[i]
  } else {
    s.scroll_x[i]
  }
  if self.subject is Some(node) && !s.is_valid(node) {
    return None
  }
  if self.next == offset &&
    self.layout == s.layout_count() &&
    self.sample is Some(_) {
    return Some(self.current)
  }
  self.layout = s.layout_count()
  self.next = offset
  let x = if self.subject is Some(node) {
    let r = s.rects[node.idx]
    let viewport = s.rects[i]
    let span = (if vertical { viewport.h } else { viewport.w }).to_double()
    let size = (if vertical { r.h } else { r.w }).to_double()
    let mut start = (if vertical { r.y } else { r.x }).to_double()
    for p = s.parents[node.idx]; ; p = s.parents[p] {
      guard p >= 0 else { return None }
      let (x, y) = s.child_origin_d(p, 0, 0)
      start += if vertical { y } else { x }
      if p == i {
        break
      }
      start += (if vertical { s.rects[p].y } else { s.rects[p].x }).to_double()
    }
    let near = if rtl { span - start - size } else { start }
    self.outside = near >= span || near + size <= 0
    if near >= span {
      0.0
    } else if near + size <= 0 {
      1.0
    } else {
      (span - near) / (span + size)
    }
  } else if self.difference {
    let (a, b) = self.input
    self.pending = (self.sum + (offset - self.last)).clamp(
      min=a.min(b),
      max=a.max(b),
    )
    self.pending
  } else {
    offset
  }
  if self.sample != Some(x) {
    self.sample = Some(x)
    let (a, b) = self.input
    let (lo, hi) = self.output
    let t = ((x - a) / (b - a)).clamp(min=0, max=1)
    let u = self.ease.at(t).0.clamp(min=0, max=1)
    self.current = lo + (hi - lo) * u
  }
  Some(self.current)
}

///|
/// A fully clipped subject needs no opacity candidate. A transform could
/// move it back into view, so only skip opacity for this exact subject.
pub fn ScrollTrack::clipped(self : ScrollTrack, target : StableId) -> Bool {
  self.outside && self.subject == Some(target)
}
