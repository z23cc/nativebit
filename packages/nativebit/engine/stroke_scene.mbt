///|
/// The strokes one node draws, as `count` records ready for a packet.
///
/// `SceneExtState` is in every app, so what it names is too, the web preview's budget included. This
/// is one flat type for that reason.
priv struct StrokeSet {
  bytes : FixedArray[Byte]
  count : Int32
  /// Around all of them, in points of the node.
  x0 : Double
  y0 : Double
  x1 : Double
  y1 : Double
}

///|
fn StrokeSet::run(self : StrokeSet, first : Int32, count : Int32) -> StrokeRun {
  { bytes: self.bytes, at: first * stroke_bytes, count, }
}

///|
/// Leaves out a stroke that is transparent or has a number no packet can carry.
fn StrokeSet::new(strokes : ArrayView[Stroke]) -> StrokeSet {
  let bytes : FixedArray[Byte] = FixedArray::make(
    strokes.length() * stroke_bytes,
    b'\x00',
  )
  let mut count = 0
  let mut left = 1.0e300
  let mut top = 1.0e300
  let mut right = -1.0e300
  let mut bottom = -1.0e300
  for s in strokes {
    let at = count * stroke_bytes
    write_stroke_record(bytes, at, s)
    guard s.color.a() > 0 && stroke_record_ok(bytes, at) else { continue }
    if count > 0 {
      join_stroke_records(bytes, at - stroke_bytes, at)
    }
    let (x0, y0, x1, y1) = s.bounds()
    left = -max_d(-left, -x0)
    top = -max_d(-top, -y0)
    right = max_d(right, x1)
    bottom = max_d(bottom, y1)
    count += 1
  }
  { bytes, count, x0: left, y0: top, x1: right, y1: bottom, }
}

///|
/// Draws `strokes` in the node `id`, over its box and under its text and its children, in points from
/// its top left corner. They may reach outside its box, as a shadow does; a clip cuts them. They
/// change no layout and no hits (`hit_strokes`). An empty list takes them away, and they go with the
/// node.
///
/// A transform of the node or of a node around it moves and scales them, width and dashes too. The
/// curves are not calculated again for that.
///
/// `false` for a dead node and for the strokes it has already.
pub fn Scene::set_strokes(
  self : Scene,
  id : StableId,
  strokes : ArrayView[Stroke],
) -> Bool {
  guard self.is_valid(id) else { return false }
  let pk = pack_stable_id(id)
  let set = StrokeSet::new(strokes)
  let known = self.stroke_sets()
  if set.count == 0 {
    guard known is Some(sets) && sets.contains(pk) else { return false }
    sets.remove(pk)
  } else if known is Some(sets) {
    if sets.get(pk) is Some(old) &&
      old.run(0, old.count) == set.run(0, set.count) {
      return false
    }
    sets[pk] = set
  } else {
    self.ensure_cold().ensure_ext().strokes = Some(Map([(pk, set)]))
  }
  self.mark_slot_paint_dirty(id.idx)
  true
}

///|
fn Scene::stroke_sets(self : Scene) -> Map[UInt64, StrokeSet]? {
  match self.cold {
    Some({ ext: Some(ext), .. }) => ext.strokes
    _ => None
  }
}

///|
/// How many nodes draw strokes.
pub fn Scene::stroke_node_count(self : Scene) -> Int32 {
  match self.stroke_sets() {
    Some(sets) => sets.length()
    None => 0
  }
}

///|
/// Drops the strokes of freed nodes. `true` when a node draws above its own top, so that a list may
/// not stop at the first child below the clip.
fn Scene::prune_strokes(self : Scene) -> Bool {
  guard self.stroke_sets() is Some(sets) else { return false }
  sets.retain((pk, _) => self.is_valid(unpack_stable_id(pk)))
  sets.values().any(set => set.y0 < 0.0)
}

///|
/// Draws `set` with its node's corner at `(x, y)` in points of the scene, before `m`.
fn StrokeSet::encode(
  self : StrokeSet,
  x : Double,
  y : Double,
  m : Affine2D,
  opacity : Float,
  scale : Double,
  clip : PixelClip,
  caps : UInt32,
  enc : PacketEncoder,
  sidecar : SidecarEncoder,
) -> Unit {
  let (px, py) = m.map_point(x, y)
  let ox = px * scale
  let oy = py * scale
  let sx = m.sx * scale
  let sy = m.sy * scale
  // A pixel more all around: half for the smoothed edge, half for a line drawn thicker than it is.
  let x0 = max_d(ox + self.x0 * sx - 1.0, clip.x0.to_double())
  let y0 = max_d(oy + self.y0 * sy - 1.0, clip.y0.to_double())
  let x1 = -max_d(-(ox + self.x1 * sx + 1.0), -clip.x1.to_double())
  let y1 = -max_d(-(oy + self.y1 * sy + 1.0), -clip.y1.to_double())
  guard !clip.is_empty() && x1 > x0 && y1 > y0 else { return }
  let place : StrokePlace = {
    x: Float::from_double(ox),
    y: Float::from_double(oy),
    sx: Float::from_double(sx),
    sy: Float::from_double(sy),
    opacity_u16: (opacity * 65535.0)
    .round()
    .to_int()
    .clamp(min=0, max=65535)
    .reinterpret_as_uint(),
  }
  let quad = stroke_box(x0, y0, x1 - x0, y1 - y0, @nb.Color::transparent())
  guard place.is_valid() && quad.w > 0.0 && quad.h > 0.0 else { return }
  if (caps & host_cap_strokes) == 0U {
    self.encode_boxes(place, opacity, clip, enc)
    return
  }
  for first = 0; first < self.count; first = first + max_entry_strokes {
    let rest = self.count - first
    let ord = enc.push_isolated_quad(quad)
    let count = if rest < max_entry_strokes { rest } else { max_entry_strokes }
    sidecar.push_strokes(
      ord.reinterpret_as_uint(),
      place,
      self.run(first, count),
    )
  }
}

///|
fn stroke_box(
  x : Double,
  y : Double,
  w : Double,
  h : Double,
  fill : @nb.Color,
  radius~ : Double = 0.0,
) -> NbQuad {
  let r = Float::from_double(radius)
  {
    x: Float::from_double(x),
    y: Float::from_double(y),
    w: Float::from_double(w),
    h: Float::from_double(h),
    r_tl: r,
    r_tr: r,
    r_br: r,
    r_bl: r,
    fill,
    border: @nb.Color::transparent(),
    border_width: 0.0,
    shadow_blur: 0.0,
    shadow: @nb.Color::transparent(),
    shadow_offset_y: 0.0,
    shadow_offset_x: 0.0,
  }
}

///|
/// The most dots one node's curves are drawn with where the host has no strokes.
let max_stroke_dots : Int32 = 4096

///|
/// What a host without `host_cap_strokes` shows, so that a line is never missing. A solid stroke along
/// an axis is one box. Any other is a row of round dots as wide as the line, half a width apart, which
/// reads as the line; the gaps between dashes stay free. A node with more than `max_stroke_dots` of
/// them in view has them farther apart: its lines are dotted.
fn StrokeSet::encode_boxes(
  self : StrokeSet,
  place : StrokePlace,
  opacity : Float,
  clip : PixelClip,
  enc : PacketEncoder,
) -> Unit {
  let ox = place.x.to_double()
  let oy = place.y.to_double()
  let sx = place.sx.to_double()
  let sy = place.sy.to_double()
  let unit = if sx < sy { sx } else { sy }
  let curves : Array[Stroke] = []
  let mut dots = 0.0
  let gap_px = (s : Stroke) => max_d(1.0, (s.width + s.end_width) * unit * 0.25)
  for s in self.run(0, self.count).strokes() {
    let (x0, y0, x1, y1) = s.bounds()
    guard clip.intersects(
      ox + x0 * sx - 1.0,
      oy + y0 * sy - 1.0,
      ox + x1 * sx + 1.0,
      oy + y1 * sy + 1.0,
    ) else {
      continue
    }
    if s.dash == 0.0 &&
      s.width == s.end_width &&
      s.is_straight() &&
      (s.x0 == s.x3 || s.y0 == s.y3) {
      let thick = max_d(1.0, s.width * unit)
      let half = thick * 0.5
      let cap = if s.round { half } else { 0.0 }
      let left = ox + (if s.x0 < s.x3 { s.x0 } else { s.x3 }) * sx
      let top = oy + (if s.y0 < s.y3 { s.y0 } else { s.y3 }) * sy
      let w = (s.x3 - s.x0).abs() * sx
      let h = (s.y3 - s.y0).abs() * sy
      let quad = if s.y0 == s.y3 {
        stroke_box(
          left - cap,
          top - half,
          w + 2.0 * cap,
          thick,
          s.color,
          radius=cap,
        )
      } else {
        stroke_box(
          left - half,
          top - cap,
          thick,
          h + 2.0 * cap,
          s.color,
          radius=cap,
        )
      }
      enc.push_clipped_quad(quad, opacity, clip)
      continue
    }
    dots += s.length() * max_d(sx, sy) / gap_px(s)
    curves.push(s)
  }
  let sparse = max_d(1.0, dots / max_stroke_dots.to_double())
  for s in curves {
    let apart = gap_px(s) * sparse
    let length = s.length() * max_d(sx, sy)
    let steps = (length / apart * 4.0).clamp(min=8.0, max=16384.0).to_int()
    let mut along = 0.0
    let mut next = 0.0
    let mut last = (s.x0, s.y0)
    for i in 0..<=steps {
      let t = i.to_double() / steps.to_double()
      let p = s.point_at(t)
      along += @math.hypot((p.0 - last.0) * sx, (p.1 - last.1) * sy)
      last = p
      guard along >= next else { continue }
      next += apart
      if s.dash > 0.0 {
        let u = along / unit + s.phase
        let period = s.dash + s.gap
        guard u - (u / period).floor() * period < s.dash else { continue }
      }
      let d = max_d(1.0, (s.width + (s.end_width - s.width) * t) * unit)
      enc.push_clipped_quad(
        stroke_box(
          ox + p.0 * sx - d * 0.5,
          oy + p.1 * sy - d * 0.5,
          d,
          d,
          s.color,
          radius=d * 0.5,
        ),
        opacity,
        clip,
      )
    }
  }
}
