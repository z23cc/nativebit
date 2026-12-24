///|
/// What a node draws over one of its flat colours: a gradient, slanted lines, or nothing.
///
/// It lies over `bg` and under the border, the text and the children. The corner radii cut it and
/// the node's opacity applies to it and `bg` as one layer. It never changes layout or hits.
/// `on_border` and `on_text` put it over the colour of the border or of the text instead, with
/// its places still counted over the whole box. A node has one fill, so a box with two is two
/// boxes, one in the other.
///
/// - Only a window with a `WorkbenchExt` whose host takes `host_cap_box_fill` draws it
///   (`SceneDriver::surface_ext` makes one in a window with a `SurfaceHost`), and on a border or
///   on text it takes `host_cap_ink_fill` too. Anywhere else the node shows the flat colour, so
///   give that the colour the fill reads as. A box that shows a surface or a picture draws no
///   fill.
/// - The value is immutable and compares by content, so a changed stop is a changed paint.
///
/// Packed into a string because `PaintStyle` is compared on every path: string equality is linked
/// into every app already, and one that builds no fill links nothing of this file. The words, two
/// code units each: `shape | stop_count << 8`, three shape numbers, then an offset and a colour
/// per stop.
#derive(Eq, Debug)
pub struct BoxFill(String)

///|
fn fill_pack(units : FixedArray[UInt16]) -> String = "%string.unsafe_from_uint16_fixedarray"

///|
let fill_linear : UInt32 = 0U

///|
let fill_radial : UInt32 = 1U

///|
let fill_conic : UInt32 = 2U

///|
let fill_stripes : UInt32 = 3U

///|
/// The circle bit of a packed radial, clear of the shape and the stop count.
let fill_circle : UInt32 = 0x10000U

///|
/// The bits that move a packed fill from `bg` to the border or the text.
let fill_border : UInt32 = 0x20000U

///|
let fill_text : UInt32 = 0x40000U

///|
let fill_head_words : Int32 = 4

///|
pub let max_fill_stops : Int32 = 8

///|
/// Keeps every place and angle a finite `Float` that survives the arithmetic of a box.
fn fill_number(v : Double) -> Float {
  if v.is_nan() {
    0.0
  } else {
    Float::from_double(v.clamp(min=-1000.0, max=1000.0))
  }
}

///|
fn BoxFill::pack(
  shape : UInt32,
  a : Float,
  b : Float,
  c : Float,
  stops : Array[@nb.Stop],
) -> BoxFill {
  let n = stops.length()
  let units : FixedArray[UInt16] = FixedArray::make(
    2 * (fill_head_words + 2 * n),
    0,
  )
  let mut at = 0
  let put = (word : UInt32) => {
    units[at] = (word & 0xFFFFU).to_uint16()
    units[at + 1] = (word >> 16).to_uint16()
    at += 2
  }
  put(shape | (n.reinterpret_as_uint() << 8))
  put(a.reinterpret_as_uint())
  put(b.reinterpret_as_uint())
  put(c.reinterpret_as_uint())
  let mut last : Float = -1000.0
  for s in stops {
    // As in CSS, a stop placed before the one ahead of it moves up to it.
    last = max_f(last, fill_number(s.offset))
    put(last.reinterpret_as_uint())
    put(s.color.to_uint())
  }
  BoxFill(fill_pack(units))
}

///|
/// Nothing over `bg`.
pub fn BoxFill::none() -> BoxFill {
  BoxFill("")
}

///|
pub fn BoxFill::is_none(self : BoxFill) -> Bool {
  self.0.length() == 0
}

///|
/// A gradient of two to eight stops, in order. Any other number gives `none`: a longer gradient
/// is drawn with `graphics.drawing`.
pub fn BoxFill::gradient(gradient : @nb.Gradient) -> BoxFill {
  let (shape, a, b, c, stops) = match gradient {
    Linear(angle, stops) =>
      (
        fill_linear,
        fill_number(angle % 360.0),
        (0.0 : Float),
        (0.0 : Float),
        stops,
      )
    Radial(center_x~, center_y~, circle~, stops) =>
      (
        fill_radial | (if circle { fill_circle } else { 0U }),
        fill_number(center_x),
        fill_number(center_y),
        0.0,
        stops,
      )
    Conic(center_x~, center_y~, from~, stops) =>
      (
        fill_conic,
        fill_number(center_x),
        fill_number(center_y),
        fill_number(from % 360.0),
        stops,
      )
  }
  guard stops.length() >= 2 && stops.length() <= max_fill_stops else {
    return BoxFill::none()
  }
  BoxFill::pack(shape, a, b, c, stops)
}

///|
/// Lines `width_pt` thick rising to the right at 45 degrees, `gap_pt` apart measured across them.
/// `none` when `width_pt` is not above zero.
pub fn BoxFill::stripes(
  width_pt : Float,
  gap_pt : Float,
  color : @nb.Color,
) -> BoxFill {
  let width = fill_number(width_pt.to_double())
  guard width > 0.0 else { return BoxFill::none() }
  BoxFill::pack(
    fill_stripes,
    max_f(0.01, width),
    max_f(0.0, fill_number(gap_pt.to_double())),
    0.0,
    [{ offset: 0.0, color, }],
  )
}

///|
/// This fill over `border_color`, in the ring that `border_width` leaves. `bg` stays flat.
pub fn BoxFill::on_border(self : BoxFill) -> BoxFill {
  self.over(fill_border)
}

///|
/// This fill over the colour of the text in a `Text` node; on any other node it draws nothing.
///
/// - A range with a colour of its own keeps that colour, and so do colour glyphs, the selection,
///   the caret and every line drawn under or through the text.
/// - It is laid over the box of the node, not over the letters, so it runs on through wrapped
///   lines and stays in place while the text scrolls. A text node as wide as its column shows
///   only the start of a gradient across it: let the node hug its text.
pub fn BoxFill::on_text(self : BoxFill) -> BoxFill {
  self.over(fill_text)
}

///|
fn BoxFill::over(self : BoxFill, target : UInt32) -> BoxFill {
  guard !self.is_none() else { return self }
  let units = FixedArray::makei(self.0.length(), i => self.0.code_unit_at(i))
  let head = (self.word(0) & (fill_border | fill_text).lnot()) | target
  units[1] = (head >> 16).to_uint16()
  BoxFill(fill_pack(units))
}

///|
fn BoxFill::word(self : BoxFill, i : Int32) -> UInt32 {
  self.0.code_unit_at(2 * i).to_uint() |
  (self.0.code_unit_at(2 * i + 1).to_uint() << 16)
}

///|
fn BoxFill::number(self : BoxFill, i : Int32) -> Double {
  Float::reinterpret_from_uint(self.word(i)).to_double()
}

///|
/// How a node's fill is moved from where its paint puts it, by a share of the fill's own length:
/// of the line of a linear gradient, the radius of a radial one, a full turn of a conic one, or
/// one line and gap of the stripes. A linear or radial gradient keeps its end colours beyond its
/// ends, so a light can wait outside the box; the other two come round again.
///
/// With a `period_ns` the shift runs from `from` to `to` again and again. It is a function of the
/// clock alone, so fills with one period move together.
#derive(Eq, Debug)
pub(all) struct FillMotion {
  from : Double
  to : Double
  period_ns : UInt64
}

///|
fn FillMotion::phase(
  self : FillMotion,
  now_ns : UInt64,
  still : Bool,
) -> Double {
  if still || self.period_ns == 0UL {
    return self.from
  }
  self.from +
  (self.to - self.from) *
  ((now_ns % self.period_ns).to_double() / self.period_ns.to_double())
}

///|
/// Moves the fill of `id`, or puts it back with `None`. Asks for a repaint and nothing else: no
/// layout, no hit test and no change to the node's paint. It goes with the node.
pub fn Scene::set_fill_motion(
  self : Scene,
  id : StableId,
  motion : FillMotion?,
) -> Bool {
  guard self.is_valid(id) else { return false }
  let pk = pack_stable_id(id)
  match motion {
    Some(m) => {
      let from = fill_number(m.from).to_double()
      let to = fill_number(m.to).to_double()
      // A loop between one place and itself would keep the window awake for nothing.
      let period_ns = if from == to { 0UL } else { m.period_ns }
      let clean : FillMotion = { from, to, period_ns, }
      let ext = self.ensure_cold().ensure_ext()
      if ext.fill_motions.get(pk) == Some(clean) {
        return false
      }
      ext.fill_motions[pk] = clean
    }
    None => {
      guard self.cold is Some({ ext: Some(ext), .. }) &&
        ext.fill_motions.contains(pk) else {
        return false
      }
      ext.fill_motions.remove(pk)
    }
  }
  self.mark_slot_paint_dirty(id.idx)
  true
}

///|
/// The clock the next packet moves fills by, before every `encode_ext`; `still` holds each one at
/// its `from`.
pub fn Scene::set_fill_clock(
  self : Scene,
  now_ns : UInt64,
  still~ : Bool,
) -> Unit {
  guard self.cold is Some({ ext: Some(ext), .. }) else { return }
  ext.fill_now_ns = now_ns
  ext.fill_still = still
  ext.fill_moving = false
}

///|
/// Whether the last packet drew a fill that will look different at another time. One that is
/// clipped away, transparent, of one colour once laid over `bg`, under its own border, still or
/// refused by the host does not count, so a window sleeps while no light shows. What can bring one into view, a scroll or a paint, stages a frame of
/// its own.
pub fn Scene::has_moving_fill(self : Scene) -> Bool {
  self.cold is Some({ ext: Some(ext), .. }) && ext.fill_moving
}

///|
/// Whether any node has a fill that moves by itself, in view or not.
pub fn Scene::has_fill_loops(self : Scene) -> Bool {
  self.cold is Some({ ext: Some(ext), .. }) &&
  ext.fill_motions.values().any(m => m.period_ns != 0UL)
}

///|
/// Whether a slot needs the extended encoder for what its own columns say, before the icon and
/// surface tables are asked.
fn Scene::slot_is_ext(self : Scene, slot : Int32) -> Bool {
  self.alive[slot] &&
  (
    (self.control_flags[slot] & ctrl_clip_rounded) != 0U ||
    self.resolved_paints[slot].needs_shadow_layers() ||
    (self.had_fill && self.paints[slot] is Some(p) && p.needs_ext())
  )
}

///|
/// Whether the paint has a part only the extended encoder draws.
fn PaintStyle::needs_ext(self : PaintStyle) -> Bool {
  !self.fill.is_none() || self.backdrop_blur_pt > 0.0
}

///|
/// `top` over `under`, both straight sRGB, as one straight colour.
fn color_over(top : @nb.Color, under : @nb.Color) -> @nb.Color {
  let ta = top.a().to_double() / 255.0
  let ua = under.a().to_double() / 255.0 * (1.0 - ta)
  let a = ta + ua
  guard a > 0.0 else { return top }
  let ch = (t : Int32, u : Int32) => {
    ((t.to_double() * ta + u.to_double() * ua) / a).round().to_int()
  }
  @nb.Color::rgba(
    ch(top.r(), under.r()),
    ch(top.g(), under.g()),
    ch(top.b(), under.b()),
    (a * 255.0).round().to_int(),
  )
}

///|
/// Where a fill puts a pixel of a `w` by `h` px box: see `FillShape`. `unit_px` is one point.
fn BoxFill::shape(
  self : BoxFill,
  w : Double,
  h : Double,
  unit_px : Double,
  phase : Double,
) -> FillShape {
  let f = Float::from_double
  let head = self.word(0)
  let a = self.number(1)
  let b = self.number(2)
  let shape = head & 0xFFU
  let turn = (v : Double) => v - v.floor()
  if shape == fill_linear {
    let angle = a * @math.PI / 180.0
    let x = @math.sin(angle)
    let y = -@math.cos(angle)
    let length = w * x.abs() + h * y.abs()
    return Linear(f(0.5 - phase), f(x / length), f(y / length))
  }
  if shape == fill_stripes {
    let width = a * unit_px
    let period = width + b * unit_px
    return Stripes(f(-turn(phase) * period), f(width), f(period))
  }
  let cx = (a - 0.5) * w
  let cy = (b - 0.5) * h
  if shape == fill_conic {
    // In a box with an odd number of pixels a row of centres lies exactly on the seam, and
    // rounding would pick its side on each host. This puts it past the seam on all of them.
    let seam = 1.0 / 32768.0
    return Conic(f(seam - turn(self.number(3) / 360.0 + phase)), f(cx), f(cy))
  }
  let dx = cx.abs() + 0.5 * w
  let dy = cy.abs() + 0.5 * h
  let (rx, ry) = if (head & fill_circle) != 0U {
    let r = (dx * dx + dy * dy).sqrt()
    (r, r)
  } else {
    // The ellipse with the proportions of the farthest sides, grown to the corner.
    (dx * 2.0.sqrt(), dy * 2.0.sqrt())
  }
  Radial(f(-phase), f(cx), f(cy), f(1.0 / rx), f(1.0 / ry))
}

///|
/// The stops as a host draws them: laid over the flat colour `bg` and scaled by `opacity`, so the
/// fill replaces that colour instead of blending with it. Laying a premultiplied
/// interpolation over one colour is the interpolation of its ends laid over it, so nothing is
/// lost, and every host composites the box itself in sRGB.
fn BoxFill::stops_over(
  self : BoxFill,
  bg : @nb.Color,
  opacity : Float,
) -> Array[(Float, @nb.Color)] {
  let head = self.word(0)
  let at = (i : Int32) => {
    let color = @nb.Color(self.word(fill_head_words + 2 * i + 1))
    color_over(color, bg).with_opacity(opacity)
  }
  if (head & 0xFFU) == fill_stripes {
    return [(0.0, bg.with_opacity(opacity)), (1.0, at(0))]
  }
  Array::makei(((head >> 8) & 0xFFU).reinterpret_as_int(), i => {
    (Float::reinterpret_from_uint(self.word(fill_head_words + 2 * i)), at(i))
  })
}

///|
/// Draws the box `quad` of `slot` with its fill over `bg` or the border, as one isolated quad and
/// one sidecar entry. `false` when it has none, or none the host can draw, and the caller draws
/// the flat quad.
///
/// The quad still carries `bg`, its border and its shadow, so a packet read without its sidecar
/// shows the flat box.
fn Scene::push_filled_quad(
  self : Scene,
  slot : Int32,
  pk : UInt64,
  quad : NbQuad,
  unit_px : Float,
  opacity : Float,
  clip : PixelClip,
  ext : SceneExtState,
  caps : UInt32,
  enc : PacketEncoder,
  sidecar : SidecarEncoder,
) -> Bool {
  guard self.paints[slot] is Some({ fill, .. }) && !fill.is_none() else {
    return false
  }
  let place = fill.place()
  let on_border = place == fill_border
  let scaled = sanitize_quad(quad, opacity)
  guard place != fill_text &&
    (caps & fill_caps(place)) == fill_caps(place) &&
    scaled.w > 0.0 &&
    scaled.h > 0.0 &&
    (!on_border || scaled.border_width > 0.0) else {
    return false
  }
  let (x0, y0, x1, y1) = quad_paint_extents_px_d(scaled)
  // Out of view: nothing to draw, and nothing for the flat quad to draw either.
  guard clip.intersects(x0, y0, x1, y1) else { return true }
  let motion = ext.fill_motions.get(pk)
  let shape = fill.shape(
    scaled.w.to_double(),
    scaled.h.to_double(),
    unit_px.to_double(),
    ext.fill_phase(motion),
  )
  let under = if on_border { quad.border } else { quad.fill }
  let stops = fill.stops_over(under, opacity)
  // A host refuses a packet with a bad entry, and the window then does without every capability
  // that packet used, icons and rounded clips too.
  guard shape.is_valid() else { return false }
  let ord = enc.push_isolated_quad(scaled).reinterpret_as_uint()
  sidecar.push_fill(place, ord, shape, stops)
  // Without the margin and the shadow above: a row that ends at the clip's edge shows no light.
  if ext.is_looping(motion) &&
    shape.can_change(stops) &&
    (if on_border {
      clip.shows_ring(scaled)
    } else {
      clip.shows_inset(scaled, scaled.border_width.to_double())
    }) {
    ext.fill_moving = true
  }
  true
}

///|
/// Whether the box of `q`, its sides moved in by `inset`, is in view.
fn PixelClip::shows_inset(self : PixelClip, q : NbQuad, inset : Double) -> Bool {
  let x0 = q.x.to_double() + inset
  let y0 = q.y.to_double() + inset
  let x1 = q.x.to_double() + q.w.to_double() - inset
  let y1 = q.y.to_double() + q.h.to_double() - inset
  x1 > x0 && y1 > y0 && self.intersects(x0, y0, x1, y1)
}

///|
/// Whether any of the border of `q` is in view. The window above a list with a border shows none
/// of it once the clip lies inside; the two boxes cut the corners that its radius rounds.
fn PixelClip::shows_ring(self : PixelClip, q : NbQuad) -> Bool {
  let border = q.border_width.to_double()
  let corner = max_f(max_f(q.r_tl, q.r_tr), max_f(q.r_br, q.r_bl)).to_double()
  let deep = max_d(border, corner)
  let inside = (dx : Double, dy : Double) => {
    self.x0.to_double() >= q.x.to_double() + dx &&
    self.y0.to_double() >= q.y.to_double() + dy &&
    self.x1.to_double() <= q.x.to_double() + q.w.to_double() - dx &&
    self.y1.to_double() <= q.y.to_double() + q.h.to_double() - dy
  }
  self.shows_inset(q, 0.0) && !inside(border, deep) && !inside(deep, border)
}

///|
fn SceneExtState::is_looping(
  self : SceneExtState,
  motion : FillMotion?,
) -> Bool {
  motion is Some(m) && m.period_ns != 0UL && !self.fill_still
}

///|
fn SceneExtState::fill_phase(
  self : SceneExtState,
  motion : FillMotion?,
) -> Double {
  match motion {
    Some(m) => m.phase(self.fill_now_ns, self.fill_still)
    None => 0.0
  }
}

///|
/// What the fill lies over: 0 for `bg`, `fill_border` or `fill_text`.
fn BoxFill::place(self : BoxFill) -> UInt32 {
  self.word(0) & (fill_border | fill_text)
}

///|
/// The fill for the text of a slot, or `none`.
fn Scene::text_fill(self : Scene, slot : Int32, caps : UInt32) -> BoxFill {
  match self.paints[slot] {
    Some({ fill, .. }) if !fill.is_none() &&
      fill.place() == fill_text &&
      (caps & fill_caps(fill_text)) == fill_caps(fill_text) => fill
    _ => BoxFill::none()
  }
}

///|
/// Whether a fill shows in any glyph of a line: not in a space, in a range with a colour of its
/// own or in an emoji. A character of either look counts as a glyph that takes it.
fn Scene::line_takes_fill(
  self : Scene,
  slot : Int32,
  line : ShapedLine,
) -> Bool {
  // The colour of the `…` is the host's to pick.
  if line.cut is Dotted {
    return true
  }
  let text = self.texts[slot]
  let runs = shown_runs(self.text_styles[slot].format.runs)
  let mut run = 0
  let mut at = line.utf16_start
  let end = (at + line.utf16_len).min(text.length())
  while at < end {
    while run < runs.length() &&
          (runs[run].end <= at || (runs[run].attrs & RunColorBit) == 0U) {
      run += 1
    }
    if run < runs.length() && runs[run].start <= at {
      at = runs[run].end
      continue
    }
    let unit = text.code_unit_at(at).to_int()
    let mut next = at + 1
    let mut code = unit
    if (unit & 0xFC00) == 0xD800 && next < end {
      code = 0x10000 +
        ((unit & 0x3FF) << 10) +
        (text.code_unit_at(next).to_int() & 0x3FF)
      next += 1
    }
    // The variation selector after a character picks its look.
    let look = if next < end { text.code_unit_at(next).to_int() } else { 0 }
    let own = look == 0xFE0F ||
      code <= 0x20 ||
      code is (0xA0 | 0x3000 | 0xFE0F) ||
      code is (0x2000..<=0x200F) ||
      (
        look != 0xFE0E &&
        code
        is (0x1F3FB..<=0x1F43E
        | 0x1F442..<=0x1F4FC
        | 0x1F600..<=0x1F64F
        | 0x1F680..<=0x1F6C5
        | 0x1F947..<=0x1F9FF)
      )
    if !own {
      return true
    }
    at = next
  }
  false
}

///|
/// Puts the fill of a text node over its lines: one entry for each of the `DrawShape` commands
/// from `first_cmd` on, all of them lines of `sp`. The commands keep the flat colour, so a packet
/// read without its sidecar shows flat text.
///
/// Every line gets the shape of the whole box, moved to count from the line's own origin: a host
/// knows where it draws a line and nothing of the node around it. The opacity is in the command,
/// not in the stops.
fn Scene::push_text_fill(
  self : Scene,
  slot : Int32,
  fill : BoxFill,
  motion : FillMotion?,
  sp : ShapedParagraph,
  color : @nb.Color,
  box_px : (Double, Double, Double, Double),
  unit_px : Double,
  text_at : (Double, Double),
  text_px : Double,
  first_cmd : Int32,
  clip : PixelClip,
  ext : SceneExtState,
  enc : PacketEncoder,
  sidecar : SidecarEncoder,
) -> Unit {
  let (x, y, w, h) = box_px
  guard w > 0.0 && h > 0.0 else { return }
  let shape = fill.shape(w, h, unit_px, ext.fill_phase(motion))
  let stops = fill.stops_over(color, 1.0)
  let moves = ext.is_looping(motion) && shape.can_change(stops)
  for i in first_cmd..<enc.cmds.length() {
    guard enc.cmds[i] is DrawShape(_, line, _, ox, oy, _, opacity, _) else {
      continue
    }
    let shape = shape.seen_from(
      ox.to_double() - (x + 0.5 * w),
      oy.to_double() - (y + 0.5 * h),
    )
    guard shape.is_valid() else { continue }
    sidecar.push_fill(fill_text, i.reinterpret_as_uint(), shape, stops)
    if moves && opacity != 0U && !ext.fill_moving {
      let ln = sp.lines[line.reinterpret_as_int()]
      let px = (pt : Float) => pt.to_double() * text_px
      let baseline = (text_at.1 + px(ln.baseline_y_pt)).round()
      // `shaped_line_touches_clip` without its margin. A line of no known ink counts as seen.
      if (
          !(ln.ink_right_pt > ln.ink_left_pt && ln.ink_bottom_pt > ln.ink_top_pt) ||
          clip.intersects(
            text_at.0 + px(ln.ink_left_pt),
            baseline + px(ln.ink_top_pt),
            text_at.0 + px(ln.ink_right_pt),
            baseline + px(ln.ink_bottom_pt),
          )
        ) &&
        self.line_takes_fill(slot, ln) {
        ext.fill_moving = true
      }
    }
  }
}

///|
/// The same shape for places counted from a point `dx`, `dy` away from the centre it has now.
fn FillShape::seen_from(
  self : FillShape,
  dx : Double,
  dy : Double,
) -> FillShape {
  let f = Float::from_double
  match self {
    Linear(at, x, y) =>
      Linear(f(at.to_double() + dx * x.to_double() + dy * y.to_double()), x, y)
    Radial(at, x, y, sx, sy) =>
      Radial(at, f(x.to_double() - dx), f(y.to_double() - dy), sx, sy)
    Conic(at, x, y) => Conic(at, f(x.to_double() - dx), f(y.to_double() - dy))
    Stripes(at, width, period) => {
      let u = at.to_double() + (dx + dy) / 2.0.sqrt()
      let p = period.to_double()
      Stripes(f(u - (u / p).ceil() * p), width, period)
    }
  }
}

///|
/// Whether moving this fill over `stops`, the flat colour and opacity already in them, changes
/// any pixel.
fn FillShape::can_change(
  self : FillShape,
  stops : Array[(Float, @nb.Color)],
) -> Bool {
  stops.iter().any(s => s.1.a() > 0) &&
  stops.iter().any(s => s.1 != stops[0].1) &&
  !(self is Stripes(_, width, period) && width == period)
}
