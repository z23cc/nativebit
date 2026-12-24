///|
/// The strokes one node draws, as `count` records ready for a packet.
///
/// `SceneExtState` is in every app, so what it names is too, the web preview's budget included. This
/// is one flat type for that reason.
priv struct StrokeSet {
  bytes : FixedArray[Byte]
  count : Int32
  /// Where each record was in the list the app gave.
  index : Array[Int32]
  /// How many there were beyond what a frame can hold.
  beyond : Int32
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
/// The strokes of one frame. It counts once that frame is the accepted one, so nothing has to be
/// carried over when a host accepts, on whatever way the frame went to it.
priv struct StrokeFrame {
  frame_id : UInt32
  nodes : Map[UInt64, ShownStrokes]
  mut drawn : Int32
  /// How many a frame could not hold.
  mut beyond : Int64
}

///|
/// The strokes the user sees now.
fn Scene::accepted_strokes(self : Scene) -> StrokeFrame? {
  guard self.cold is Some({ ext: Some(ext), .. }) &&
    self.accepted_frame_id != 0U else {
    return None
  }
  for frame in [ext.strokes_next, ext.strokes_shown] {
    if frame is Some(f) && f.frame_id == self.accepted_frame_id {
      return frame
    }
  }
  None
}

///|
/// Leaves out a stroke that is transparent or has a number no packet can carry, and what a frame
/// cannot hold.
fn StrokeSet::new(strokes : ArrayView[Stroke]) -> StrokeSet {
  let room = if strokes.length() < max_frame_strokes {
    strokes.length()
  } else {
    max_frame_strokes
  }
  // One more, to check a record before it counts.
  let bytes : FixedArray[Byte] = FixedArray::make(
    (room + 1) * stroke_bytes,
    b'\x00',
  )
  let index = []
  let mut beyond = 0
  let mut left = 1.0e300
  let mut top = 1.0e300
  let mut right = -1.0e300
  let mut bottom = -1.0e300
  for i, s in strokes {
    let count = index.length()
    let at = count * stroke_bytes
    write_stroke_record(bytes, at, s)
    guard s.color.a() > 0 && stroke_record_ok(bytes, at) else { continue }
    if count == max_frame_strokes {
      beyond += 1
      continue
    }
    if count > 0 {
      join_stroke_records(bytes, at - stroke_bytes, at)
    }
    let (x0, y0, x1, y1) = s.bounds()
    left = -max_d(-left, -x0)
    top = -max_d(-top, -y0)
    right = max_d(right, x1)
    bottom = max_d(bottom, y1)
    index.push(i)
  }
  {
    bytes,
    count: index.length(),
    index,
    beyond,
    x0: left,
    y0: top,
    x1: right,
    y1: bottom,
  }
}

///|
/// The strokes of a node as one frame shows them, for the pointer.
priv struct ShownStrokes {
  set : StrokeSet
  /// How many of them it shows.
  count : Int32
  place : StrokePlace
  /// The group it is in, and there what the clips of the node and around it leave, in px, and the
  /// round ones among them, in points.
  turn : Turn?
  clip : PixelClip
  round_clips : Array[Float]
  /// Px per point of the window.
  scale : Double
}

///|
/// Draws `strokes` in the node `id`, over its box and under its text and its children, in points from
/// its top left corner. They may reach outside its box, as a shadow does; a clip cuts them. They
/// change no layout, and the pointer finds them with `stroke_at` alone. An empty list takes them
/// away, and they go with the node.
///
/// A transform of the node or of a node around it moves and scales them, width and dashes too. The
/// curves are not calculated again for that.
///
/// A frame holds `max_frame_strokes` of all nodes together. It draws that many, in the order they are
/// painted, and `audit_scene_ext` warns of the rest.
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
      old.index == set.index &&
      old.beyond == set.beyond &&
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
/// Draws `set` with its node's corner at `(x, y)` in points of the scene, before `m`, and leaves what
/// it drew in `ext`.
fn StrokeSet::encode(
  self : StrokeSet,
  node : UInt64,
  x : Double,
  y : Double,
  m : Affine2D,
  opacity : Float,
  scale : Double,
  turn : Turn?,
  clip : PixelClip,
  round_clips : Array[Float],
  caps : UInt32,
  ext : SceneExtState,
  enc : PacketEncoder,
  sidecar : SidecarEncoder,
) -> Unit {
  let (px, py) = m.map_point(x, y)
  let ox = px * scale
  let oy = py * scale
  let sx = m.sx * scale
  let sy = m.sy * scale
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
  let edge = stroke_fringe_px
  let x0 = max_d(ox + self.x0 * sx - edge, clip.x0.to_double())
  let y0 = max_d(oy + self.y0 * sy - edge, clip.y0.to_double())
  let x1 = -max_d(-(ox + self.x1 * sx + edge), -clip.x1.to_double())
  let y1 = -max_d(-(oy + self.y1 * sy + edge), -clip.y1.to_double())
  guard !clip.is_empty() && x1 > x0 && y1 > y0 && place.opacity_u16 > 0U else {
    return
  }
  let quad = stroke_box(x0, y0, x1 - x0, y1 - y0, @nb.Color::transparent())
  guard place.is_valid() && quad.w > 0.0 && quad.h > 0.0 else { return }
  let frame = match ext.strokes_next {
    Some(frame) => frame
    None => {
      let frame = {
        frame_id: enc.frame_id,
        nodes: Map([]),
        drawn: 0,
        beyond: 0L,
      }
      ext.strokes_next = Some(frame)
      frame
    }
  }
  let left = max_frame_strokes - frame.drawn
  let shown = if self.count < left { self.count } else { left }
  frame.drawn += shown
  frame.beyond += (self.count - shown + self.beyond).to_int64()
  guard shown > 0 else { return }
  frame.nodes[node] = {
    set: self,
    count: shown,
    place,
    turn,
    clip,
    round_clips: round_clips.copy(),
    scale,
  }
  if (caps & host_cap_strokes) == 0U {
    self.encode_boxes(shown, place, opacity, clip, enc)
    return
  }
  for first = 0; first < shown; first = first + max_entry_strokes {
    let rest = shown - first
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
/// Which stroke of `id`'s list is at a point of the window: the one nearest to it, at most `reach`
/// points away, and of equal ones the one on top. It answers for the last accepted frame, which is
/// what the user sees: its strokes and their place in the list then, their size on the screen under
/// every transform, and the clips of the node and around it. A stroke that frame did not paint is not
/// hit. In a skewed node `reach` is measured before the skew.
pub fn Scene::stroke_at(
  self : Scene,
  id : StableId,
  x : Float,
  y : Float,
  reach~ : Double,
) -> Int32? {
  guard self.is_valid(id) &&
    self.accepted_strokes() is Some(frame) &&
    frame.nodes.get(pack_stable_id(id)) is Some(shown) else {
    return None
  }
  let { set, count, place, turn, clip, round_clips, scale, } = shown
  let (fx, fy) = match turn {
    Some(t) => {
      guard t.is_open_at(x.to_double(), y.to_double()) else { return None }
      t.flat_point(x.to_double(), y.to_double())
    }
    None => (x.to_double(), y.to_double())
  }
  let (x, y) = (Float::from_double(fx), Float::from_double(fy))
  let px = fx * scale
  let py = fy * scale
  guard px >= clip.x0.to_double() &&
    px < clip.x1.to_double() &&
    py >= clip.y0.to_double() &&
    py < clip.y1.to_double() &&
    point_in_rclip_floats(
      round_clips,
      0,
      round_clips.length() / RoundStride,
      x,
      y,
    ) else {
    return None
  }
  let run = set.run(0, count)
  nearest_stroke(
    count,
    i => Some(run.stroke(i)),
    place,
    1.0,
    px,
    py,
    reach * scale,
  ).map(i => set.index[i])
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
/// The most dots and dashes one node's strokes are drawn with where the host has no strokes.
let max_stroke_dots : Int32 = 4096

///|
let max_view_dashes : Double = 65536.0

///|
/// What a host without `host_cap_strokes` shows, so that a line is never missing: the same picture,
/// coarser, in the same order. A stroke along an axis is a box, or one for each dash. Any other is a
/// row of round dots as wide as the line, half a width apart, in each dash one at least. Of more than
/// `max_stroke_dots` in view every second, third and so on is drawn.
fn StrokeSet::encode_boxes(
  self : StrokeSet,
  count : Int32,
  place : StrokePlace,
  opacity : Float,
  clip : PixelClip,
  enc : PacketEncoder,
) -> Unit {
  let mut dots = 0
  self.boxes(count, place, clip, (_, dot) => if dot { dots += 1 })
  let every = (dots + max_stroke_dots - 1) / max_stroke_dots
  let mut n = 0
  self.boxes(count, place, clip, (quad, dot) => {
    if dot {
      n += 1
      guard every <= 1 || n % every == 0 else { return }
    }
    enc.push_clipped_quad(quad, opacity, clip)
  })
}

///|
/// Calls `emit` for each box in the order of painting, `true` with one that counts as a dot. What is
/// outside the clip is not gone through, however long the line is.
fn StrokeSet::boxes(
  self : StrokeSet,
  count : Int32,
  place : StrokePlace,
  clip : PixelClip,
  emit : (NbQuad, Bool) -> Unit,
) -> Unit {
  let sx = place.sx.to_double()
  let sy = place.sy.to_double()
  let unit = -max_d(-sx, -sy)
  let run = self.run(0, count)
  for i in 0..<count {
    let s = run.stroke(i)
    let (x0, y0, x1, y1) = s.bounds()
    guard clip.intersects(
      place.x.to_double() + x0 * sx - stroke_fringe_px,
      place.y.to_double() + y0 * sy - stroke_fringe_px,
      place.x.to_double() + x1 * sx + stroke_fringe_px,
      place.y.to_double() + y1 * sy + stroke_fringe_px,
    ) else {
      continue
    }
    let cuts = s.cuts(place, thinnest=1.0)
    let axis = s.along_axis() && s.width == s.end_width
    let cuts = if axis { [cuts[0], cuts[cuts.length() - 1]] } else { cuts }
    let end = cuts[cuts.length() - 1]
    let dot = (x : Double, y : Double, half : Double) => {
      let half = max_d(0.5, half)
      emit(
        stroke_box(
          x - half,
          y - half,
          2.0 * half,
          2.0 * half,
          s.color,
          radius=half,
        ),
        true,
      )
    }
    if end.along_px <= 0.0 {
      if s.round {
        dot(end.x, end.y, end.half)
      }
      continue
    }
    let period = s.dash + s.gap
    // Dashes too short to be seen are a line, as they are paler ones on the hosts.
    let dashed = s.dash > 0.0 && period * unit >= 1.0
    for k in 1..<cuts.length() {
      let a = cuts[k - 1]
      let b = cuts[k]
      let long = b.along_px - a.along_px
      guard long > 0.0 &&
        clip_part(a, b, clip, max_d(a.half, b.half) + 1.0) is Some((from, to)) else {
        continue
      }
      // Points of the node for a pixel, and the visible part in both.
      let rate = (b.along - a.along) / long
      let start = a.along_px + from * long
      let stop = if k + 1 == cuts.length() && to >= 1.0 {
        // The last piece has its end.
        b.along_px + 1.0
      } else {
        a.along_px + to * long
      }
      let own = (px : Double) => a.along + (px - a.along_px) * rate
      // Both loops below count: far from zero adding one to a number does not change it. More dashes
      // than a view has pixels are in reach only of a line much wider than it, and are a line there.
      let dashes = (stop - start) * rate / period
      let dashed = dashed && dashes < max_view_dashes
      let j = if dashed {
        ((own(start) + s.phase) / period).floor()
      } else {
        0.0
      }
      for n in 0..<=(if dashed { dashes.to_int() + 2 } else { 0 }) {
        // One stretch of ink, from where to where in px along the curve.
        let (low, high) = if dashed {
          let low = (j + n.to_double()) * period - s.phase
          (
            along_to_px(cuts, max_d(0.0, low)),
            along_to_px(cuts, -max_d(-(low + s.dash), -end.along)),
          )
        } else {
          (0.0, end.along_px)
        }
        if low >= stop || low >= end.along_px {
          break
        }
        if high > low {
          if axis {
            emit(axis_box(s, cuts, low, high), dashed)
          } else {
            let inset = if s.round || s.width != s.end_width {
              0.0
            } else {
              max_d(0.5, s.width * unit * 0.5)
            }
            let first = low + inset
            let room = high - inset - first
            let apart = max_d(1.0, (s.width + s.end_width) * unit * 0.25)
            let (first, gaps) = if room > 0.0 {
              (first, (room / apart).ceil())
            } else {
              ((low + high) * 0.5, 0.0)
            }
            let step = if gaps > 0.0 { room / gaps } else { 0.0 }
            let q = if step > 0.0 {
              max_d(0.0, ((start - first) / step).ceil())
            } else {
              0.0
            }
            let dots = if step > 0.0 {
              ((stop - max_d(start, first)) / step).ceil().to_int()
            } else {
              0
            }
            for m in 0..<=dots {
              let q = q + m.to_double()
              let v = first + q * step
              if q > gaps || v >= stop {
                break
              }
              if v >= start {
                let t = ((v - a.along_px) / long).clamp(min=0.0, max=1.0)
                dot(
                  a.x + (b.x - a.x) * t,
                  a.y + (b.y - a.y) * t,
                  a.half + (b.half - a.half) * t,
                )
              }
            }
          }
        }
      }
    }
  }
}

///|
/// The px along the curve where it is `along` points of the node long.
fn along_to_px(cuts : Array[StrokeCut], along : Double) -> Double {
  let mut low = 0
  let mut high = cuts.length() - 1
  while high - low > 1 {
    let mid = (low + high) / 2
    if cuts[mid].along <= along {
      low = mid
    } else {
      high = mid
    }
  }
  let a = cuts[low]
  let b = cuts[high]
  let long = b.along - a.along
  if long <= 0.0 {
    return a.along_px
  }
  a.along_px + (along - a.along) / long * (b.along_px - a.along_px)
}

///|
/// The part of the line from `a` to `b` that is at most `room` px outside `clip`, from 0 to 1.
fn clip_part(
  a : StrokeCut,
  b : StrokeCut,
  clip : PixelClip,
  room : Double,
) -> (Double, Double)? {
  let mut from = 0.0
  let mut to = 1.0
  for
    side in [
      (a.x, b.x, clip.x0.to_double(), clip.x1.to_double()),
      (a.y, b.y, clip.y0.to_double(), clip.y1.to_double()),
    ] {
    let (p, q, low, high) = side
    let low = low - room
    let high = high + room
    if p == q {
      guard p >= low && p <= high else { return None }
      continue
    }
    let t0 = (low - p) / (q - p)
    let t1 = (high - p) / (q - p)
    from = max_d(from, if t0 < t1 { t0 } else { t1 })
    to = -max_d(-to, -max_d(t0, t1))
  }
  if from < to {
    Some((from, to))
  } else {
    None
  }
}

///|
/// The box of a stroke along an axis from `low` to `high` px along it.
fn axis_box(
  s : Stroke,
  cuts : Array[StrokeCut],
  low : Double,
  high : Double,
) -> NbQuad {
  let a = cuts[0]
  let b = cuts[1]
  let half = a.half
  let cap = if s.round { half } else { 0.0 }
  let long = high - low + 2.0 * cap
  let from = low - cap
  if a.y == b.y {
    let x = if b.x > a.x { a.x + from } else { a.x - from - long }
    stroke_box(x, a.y - half, long, 2.0 * half, s.color, radius=cap)
  } else {
    let y = if b.y > a.y { a.y + from } else { a.y - from - long }
    stroke_box(a.x - half, y, 2.0 * half, long, s.color, radius=cap)
  }
}
